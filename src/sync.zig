const std = @import("std");

/// Contains synchronized state between a thread that owns and consumes the future's result
/// and the thread that produces the result.
/// `FutureValue.completed` is set once the owner received the result.
///
/// The producer never touches the owner's heap or the owner's `FutureValue`: a thread heap is not thread-safe,
/// and the owner can destruct the future at any time. The result stays in the spawned thread's heap (`thread`, with
/// the returned value's bytes in `result`) until the owner takes it: `await` copies it into the owner's heap with
/// `@send` on the owner's thread, then drops the spawned thread (`worker.dropThreadResult`).
///
/// 0, pending: Initially marked as pending. At this point, the future's result cannot be read.
/// 2, completed: Transition from `pending` by the producer once `thread` and `result` are set.
/// 3, failed: Transition from `pending` by the worker when the spawned thread panicked.
///    `panic_msg` carries the thread's panic message when it had one.
/// 4, stopped: Transition from `pending` by the worker when the spawned thread was interrupted or ran out of fuel.
/// 5, received: Transition from `completed` by the owner once it took the result (or dropped it) and freed
///    the spawned thread. `await` reads the future's own `data` from then on.
/// 6, abandoned: Transition from `pending` by the owner when the future is destructed before the thread ended.
///    The producer drops the result and frees the spawned thread itself instead of completing.
/// 7, cancelled: Transition from `pending` by the worker when a thread of a `Scope` ended because the scope cancelled
///    it (`cancel`, then `cancelled`). `await` panics.
/// Only the 0 -> 2/3/4/7 (producer) and 0 -> 6 (owner) transitions race. The side that loses the `cmpxchg` on 0
/// sees the other's state, which says who frees the spawned thread: the owner for 2, the producer for 6.
/// (1 was a writing state when the producer wrote into the owner's future. It is no longer used.)
///
/// `state` is the first field: `core.cy` holds the state as `Ptr[byte]` and writes the initial 0 through it.
/// `VM.shared_states` lists every state. `refs` counts the uses of the state:
/// - The owner: the `FutureValue`, until it is destructed.
/// - The producer: the queued or running task, until `run_task` ends.
/// - For a thread of a `Scope` (`Scope.spawn`), the scope, until it saw the thread end (`ended`).
/// - Each scope thread that a scope of this thread started, until that thread ended (`parent`).
/// The side that drops the last use frees the state (`VM.releaseSharedState`). A state whose owner was never
/// destructed (a main local without release ops, a future in an object that a panic sweep freed) is freed with the VM
/// or its reset.
pub const FutureSyncState = extern struct {
    state: u8,
    refs: u32 = 2,
    /// Set by the producer when its task ended, on every path, before it drops its use. A `Scope` waits for it:
    /// `state` stays 6 when the future was dropped while the thread ran.
    ended: u8 = 0,
    /// How the task ended, for a `Scope` that reads it after `ended`: 0 returned, 3 panicked, 4 stopped, 7 cancelled.
    /// Unlike `state`, also set when the future was dropped (6).
    outcome: u8 = 0,
    /// The scope asks its thread to stop (`@scope_cancel_threads`). The thread looks at it where its entry fiber
    /// waits (`@scope_link_cancel`). Written by the scope's thread, read by the producer.
    cancel: u8 = 0,
    /// The producer ended because of `cancel`, without a result (`@thread_cancelled`). Written before `ended`.
    cancelled: u8 = 0,
    /// The state of the scope thread whose scope started this thread (`ScopeQueue.entryState`), or null. Through it a
    /// cancel of an ancestor reaches this thread where it waits, also while the threads between are busy
    /// (`ScopeQueue.cancelRequested`). Set before the thread starts. This thread holds a use of the parent's state
    /// until this thread ended (`VM.releaseProducer`), because a parent that panicked does not wait for it.
    parent: ?*FutureSyncState = null,
    /// The thread belongs to a `Scope` (`@scope_add_thread`). The producer keeps the panic message for the scope
    /// when the future was dropped.
    scoped: u8 = 0,
    /// The scope's thread saw `ended` (`fiber_wait.ScopeQueue`): it no longer counts in `Thread.scope_threads`.
    /// Read and written only by the thread of the scope.
    scope_seen: u8 = 0,
    /// The entry of a scope's thread returned an error (`@scope_thread_entry`): `err_val` is the `error` value,
    /// which holds no reference. Written by the producer before `ended`.
    err_set: u8 = 0,
    err_val: u64 = 0,
    /// The `worker.Task` of the thread while it waits in the queue of the pool, for `Pool.runTaskOf`. Protected by
    /// `Pool.mutex`.
    queued_task: ?*anyopaque = null,
    /// The position in `VM.shared_states`, for an O(1) removal. Protected by `VM.shared_state_mutex`.
    index: usize = 0,
    panic_msg_ptr: ?[*]const u8 = null,
    panic_msg_len: usize = 0,
    /// The stack trace of a thread that panicked, as a panic report writes its frames (`Future.panic_trace`). Freed
    /// with the message.
    panic_trace_ptr: ?[*]const u8 = null,
    panic_trace_len: usize = 0,

    /// Set by the producer before the transition to 2. A `*cy.Thread` that finished its entry function.
    thread: ?*anyopaque = null,
    /// The returned value's bytes, allocated with the pool's allocator. Not in the spawned thread's stack,
    /// which can move while the drop function runs on it.
    result: ?[*]align(8) u8 = null,
    result_len: usize = 0,
    /// The bytecode function `@thread_drop[Sig]` that destructs a result in the spawned thread's heap.
    /// Set by `@start_thread`.
    drop_func: u64 = 0,

    pub fn panic_msg(self: *const FutureSyncState) ?[]const u8 {
        const ptr = self.panic_msg_ptr orelse return null;
        return ptr[0..self.panic_msg_len];
    }

    pub fn panic_trace(self: *const FutureSyncState) ?[]const u8 {
        const ptr = self.panic_trace_ptr orelse return null;
        return ptr[0..self.panic_trace_len];
    }
};

pub const SeqLock = packed struct(u8) {
    value: u8 = 0,

    pub fn read_start(self: *SeqLock) ?u8 {
        const state = @atomicLoad(SeqLock, self, .acquire);
        if (state.value & 1 == 1) {
            return null;
        }
        return state.value;
    }

    pub fn read_needs_retry(self: *SeqLock, start: u8) bool {
        return @atomicLoad(SeqLock, self, .acquire).value == start;
    }

    pub fn write_lock(self: *SeqLock) u8 {
        // A failed exchange loads the state again: another writer may have changed it.
        while (true) {
            const state = @atomicLoad(SeqLock, self, .monotonic);
            if (state.value & 1 != 0) {
                std.atomic.spinLoopHint();
                continue;
            }
            const new = SeqLock{.value=state.value +% 1};
            if (@cmpxchgWeak(SeqLock, self, state, new, .acquire, .monotonic) == null) return state.value;
        }
    }

    pub fn write_unlock(self: *SeqLock, start: u8) void {
        @atomicStore(SeqLock, self, .{.value=start +% 2}, .release);
    }
};

pub const RWLock = packed struct(u8) {
    readers: u7 = 0,
    writing: u1 = 0,

    pub fn read_lock(self: *RWLock) void {
        // A failed exchange loads the state again: another reader may have come or gone. A retry with the old state
        // would spin forever once the count had moved on.
        while (true) {
            const state = @atomicLoad(RWLock, self, .monotonic);
            if (state.writing != 0) {
                std.atomic.spinLoopHint();
                continue;
            }
            const new = RWLock{.readers=state.readers+1, .writing=0};
            if (@cmpxchgWeak(RWLock, self, state, new, .acquire, .monotonic) == null) return;
        }
    }

    pub fn read_unlock(self: *RWLock) void {
        _ = @atomicRmw(u8, @as(*u8, @ptrCast(self)), .Sub, 1, .release);
    }

    pub fn write_lock(self: *RWLock) void {
        while (true) {
            const state = @atomicLoad(RWLock, self, .monotonic);
            if (state.readers != 0 or state.writing != 0) {
                std.atomic.spinLoopHint();
                continue;
            }
            const new = RWLock{.readers=0, .writing=1};
            if (@cmpxchgWeak(RWLock, self, state, new, .acquire, .monotonic) == null) return;
        }
    }

    pub fn write_unlock(self: *RWLock) void {
        @atomicStore(RWLock, self, .{.readers=0, .writing=0}, .release);
    }
};