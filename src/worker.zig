const std = @import("std");
const builtin = @import("builtin");
const cy = @import("cyber.zig");
const log = cy.log.scoped(.worker);
const build_config = @import("build_config");
const stdx = @import("stdx");
const vmc = @import("vmc");

const TaskKind = enum(u8) {
    thread,
};

pub const Task = struct {
    kind: TaskKind,
    node: std.DoublyLinkedList.Node,
    data: union {
        thread: struct {
            thread: *cy.Thread,
            func_ptr: cy.Value,
            fut_sync_state: *cy.sync.FutureSyncState,

            // Byte size, not reg size. void return if ret_size == 0.
            ret_size: u16,
        },
    },
};

/// Bumped when a task is queued or finishes, and on an interrupt. A thread that waits for a spawned thread
/// (`await`, `Future.wait_any`, `Fiber.wait_ready`) sleeps on it instead of spinning.
/// It is not behind `Pool.mutex` because `cl_vm_interrupt` can be called from a signal handler. The process has one
/// counter instead of a field in each `Pool` because `vm.h` mirrors the layout of `VM`. An event of another VM only
/// wakes a waiter once more.
var progress: std.atomic.Value(u32) = .init(0);

pub const Pool = struct {
    vm: *cy.VM,
    alloc: std.mem.Allocator,

    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,

    // Protected by `mutex`.
    workers: []Worker,
    active_workers: usize,
    num_workers: usize,
    // Workers for the CPU: a new worker starts only while fewer than this many run code
    // (`active_workers - blocked_workers`), with one more allowed for each of `waiting_threads`. `workers` has room for
    // `MaxBlockedWorkers` more that wait in a blocking call (a socket, a sleep).
    cpu_workers: usize,
    // Active workers between `enterBlocking` and `exitBlocking` (`c.blocking_begin()`, a socket of `net`), or between
    // `beginWait` and `endWait` (`await`).
    blocked_workers: usize,
    // Tasks in `task_queue`.
    queued_tasks: usize,
    task_queue: std.DoublyLinkedList,
    // Threads that are not workers (the main thread) between `beginWait` and `endWait`. Each of them leaves its CPU to
    // one more worker.
    waiting_threads: usize,
    // Set by `deinit`. Workers that wake up exit instead of waiting again.
    shutdown: bool,

    /// The most workers that wait in blocking calls at once, besides those for the CPU. A thread that waits for a
    /// socket or a timer takes no CPU, so tasks that do I/O (a scan of ports, a server per thread) are not held to
    /// the number of CPUs, as Go starts a thread for a goroutine in a system call.
    pub const MaxBlockedWorkers = 256;

    pub fn init(vm: *cy.VM, max_workers: usize) !Pool {
        return .{
            .vm = vm,
            .alloc = vm.alloc,
            .workers = try vm.alloc.alloc(Worker, if (max_workers == 0) 0 else max_workers + MaxBlockedWorkers),
            .cpu_workers = max_workers,
            .blocked_workers = 0,
            .active_workers = 0,
            .queued_tasks = 0,
            .waiting_threads = 0,
            .task_queue = .{},
            .num_workers = 0,
            .shutdown = false,
        };
    }

    /// Read before checking what to wait for, then pass to `waitProgress`. A change between the read and the
    /// wait makes the wait return at once.
    pub fn progressEpoch(self: *Pool) u32 {
        _ = self;
        return progress.load(.acquire);
    }

    /// Wakes the threads in `waitProgress`.
    pub fn notifyProgress(self: *Pool) void {
        _ = self;
        if (comptime builtin.single_threaded) return;
        _ = progress.fetchAdd(1, .release);
        stdx.io().futexWake(u32, &progress.raw, std.math.maxInt(u32));
        cy.fiber_wait.wakePollers();
    }

    /// `notifyProgress` for a signal handler (`cl_vm_interrupt`). It does not build the process `Io`: `waitProgress`
    /// builds the `Io` before it waits, so without an `Io` there is no thread to wake.
    /// The wake is one system call on Linux, the Apple systems and FreeBSD. Elsewhere the futex can be a userland one
    /// with locks (Windows), so only the epoch moves, and a waiter sees it within the timeout of `waitProgress`.
    pub fn notifyProgressFromSignal(self: *Pool) void {
        _ = self;
        if (comptime builtin.single_threaded) return;
        _ = progress.fetchAdd(1, .release);
        const syscall_wake = comptime builtin.os.tag == .linux or builtin.os.tag == .freebsd or builtin.os.tag.isDarwin();
        if (!syscall_wake) return;
        if (!stdx.ioReady()) return;
        stdx.io().futexWake(u32, &progress.raw, std.math.maxInt(u32));
    }

    /// Sleeps until `notifyProgress` is called after `seen` was read. Also wakes up after a few ms, for what
    /// does not notify (fuel, a spawned thread's own interrupt flag).
    pub fn waitProgress(self: *Pool, seen: u32) void {
        _ = self;
        if (comptime builtin.single_threaded) {
            std.atomic.spinLoopHint();
            return;
        }
        const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(10), .clock = .awake } };
        stdx.io().futexWaitTimeout(u32, &progress.raw, seen, timeout) catch {};
    }

    /// Like `waitProgress`, for at most `ns` nanoseconds: until the next timer of the waiting thread.
    pub fn waitProgressFor(self: *Pool, seen: u32, ns: i64) void {
        _ = self;
        if (comptime builtin.single_threaded) {
            std.atomic.spinLoopHint();
            return;
        }
        if (ns <= 0) return;
        const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromNanoseconds(ns), .clock = .awake } };
        stdx.io().futexWaitTimeout(u32, &progress.raw, seen, timeout) catch {};
    }

    /// Waits until no task is queued or running. Queued tasks are run on the calling thread when
    /// no worker picks them up (a pool without workers, or workers that are all busy).
    pub fn wait_idle(self: *Pool) void {
        while (true) {
            const epoch = self.progressEpoch();
            if (self.run_queued_task()) continue;
            self.mutex.lockUncancelable(stdx.io());
            const idle = self.active_workers == 0 and self.task_queue.first == null;
            self.mutex.unlock(stdx.io());
            if (idle) return;
            self.waitProgress(epoch);
        }
    }

    /// Stops and joins the worker threads. The caller has stopped the tasks first (`VM.stopSpawnedThreads`).
    /// A worker that outlived the VM would wait on the condition inside the freed pool, and a later VM at the same
    /// address could wake it into freed memory.
    pub fn deinit(self: *Pool, alloc: std.mem.Allocator) void {
        if (comptime !builtin.single_threaded) {
            self.mutex.lockUncancelable(stdx.io());
            self.shutdown = true;
            self.mutex.unlock(stdx.io());
            self.cond.broadcast(stdx.io());
            for (self.workers[0..self.num_workers]) |worker| {
                worker.os_thread.join();
            }
        }
        alloc.free(self.workers);
    }

    // Assumes in critical section.
    pub fn request_idle_worker(self: *Pool) !void {
        // A single-threaded target (wasm32) never spawns workers. Keeps `std.Thread.spawn` out of its analysis.
        if (comptime builtin.single_threaded) return error.Unsupported;
        // The CPU is taken: the task waits in the queue for a worker that ends a task or blocks.
        if (self.active_workers - self.blocked_workers + self.queued_tasks >= self.cpu_workers + self.waiting_threads) return;
        // Each idle worker takes one queued task. When the queued tasks already have all the idle workers, the task
        // being added needs a worker of its own. Otherwise a second `spawn` right after a first one waits until a task
        // ends, and a task that waits on the main thread (a server) never ends.
        if (self.active_workers + self.queued_tasks < self.num_workers) return;
        try self.startWorker();
    }

    /// Starts one more worker after a thread began to wait, when tasks wait in the queue, no idle worker can take them,
    /// and fewer workers than CPUs run code.
    // Assumes in critical section.
    fn startWorkerForQueue(self: *Pool) !void {
        const idle = self.num_workers - self.active_workers;
        if (self.queued_tasks <= idle) return;
        if (self.active_workers - self.blocked_workers >= self.cpu_workers + self.waiting_threads) return;
        try self.startWorker();
        self.cond.signal(stdx.io());
    }

    // Assumes in critical section.
    fn startWorker(self: *Pool) !void {
        if (self.num_workers == self.workers.len) return error.Unsupported;

        self.workers[self.num_workers] = .{
            .id = self.num_workers,
            .os_thread = try std.Thread.spawn(.{
                .stack_size = 16 * 1024 * 1024,
                .allocator = self.alloc,
            }, Worker.run, .{&self.workers[self.num_workers], self}),
        };
        self.num_workers += 1;
    }

    pub fn add_thread_task(self: *Pool, thread: *cy.Thread, func_ptr: cy.Value, sync_state: *cy.sync.FutureSyncState, ret_size: usize) !void {
        if (!build_config.threads) {
            @panic("unsupported");
        }
        {
            self.mutex.lockUncancelable(stdx.io());
            defer self.mutex.unlock(stdx.io());

            // Without a new worker the task still runs: on an idle worker, or in an `await` (`beginWait`).
            self.request_idle_worker() catch {};

            const task = try self.alloc.create(Task);
            task.* = .{
                .kind = .thread,
                .node = .{},
                .data = .{ .thread = .{
                    .thread = thread,
                    .func_ptr = func_ptr,
                    .fut_sync_state = sync_state,
                    .ret_size = @intCast(ret_size),
                }},
            };
            self.task_queue.append(&task.node);
            sync_state.queued_task = task;
            self.queued_tasks += 1;
        }

        self.cond.signal(stdx.io());
        // A thread that waits can have to run the task itself (`beginWait`).
        self.notifyProgress();
        log.tracev("signal new thread task", .{});
    }

    // Assumes in critical section.
    fn pop_task(self: *Pool) ?*Task {
        const node = self.task_queue.popFirst() orelse return null;
        const task: *Task = @fieldParentPtr("node", node);
        self.tookTask(task);
        return task;
    }

    // Assumes in critical section.
    fn tookTask(self: *Pool, task: *Task) void {
        self.queued_tasks -= 1;
        task.data.thread.fut_sync_state.queued_task = null;
    }

    /// Runs the task of `state` on the calling OS thread when no worker has taken it yet. Returns false when the task
    /// is not in the queue. For a thread that waits only for this task and would do nothing else until the task ends.
    pub fn runTaskOf(self: *Pool, state: *cy.sync.FutureSyncState) bool {
        if (comptime builtin.single_threaded) return false;
        self.mutex.lockUncancelable(stdx.io());
        const task: *Task = @ptrCast(@alignCast(state.queued_task orelse {
            self.mutex.unlock(stdx.io());
            return false;
        }));
        self.task_queue.remove(&task.node);
        self.tookTask(task);
        self.mutex.unlock(stdx.io());
        self.run_task(task);
        return true;
    }

    /// Marks the calling thread as waiting for other threads, until `endWait`. The thread leaves its place for the CPU
    /// to a worker, and one more worker starts when the queue needs it.
    /// The thread does not run the queued tasks itself: a task runs to its end before the wait looks again, and the
    /// task can wait for what the calling thread does next (a server whose client is the calling thread).
    /// Returns false when `can_help` is set and no worker can take the queued tasks because the pool cannot grow. The
    /// thread then does not wait and runs one of them (`run_queued_task`), so that threads that wait on each other's
    /// queued tasks go on.
    pub fn beginWait(self: *Pool, can_help: bool) bool {
        if (comptime builtin.single_threaded) return true;
        self.mutex.lockUncancelable(stdx.io());
        defer self.mutex.unlock(stdx.io());
        self.leaveCpu();
        var can_start = self.num_workers < self.workers.len;
        self.startWorkerForQueue() catch {
            can_start = false;
        };
        if (!can_help or self.queued_tasks == 0 or self.num_workers > self.active_workers or can_start) return true;
        self.takeCpu();
        return false;
    }

    /// Ends the wait of `beginWait`.
    pub fn endWait(self: *Pool) void {
        if (comptime builtin.single_threaded) return;
        self.mutex.lockUncancelable(stdx.io());
        defer self.mutex.unlock(stdx.io());
        self.takeCpu();
    }

    // Assumes in critical section.
    fn leaveCpu(self: *Pool) void {
        if (current_pool != self) {
            self.waiting_threads += 1;
            return;
        }
        blocking_depth += 1;
        if (blocking_depth == 1) self.blocked_workers += 1;
    }

    // Assumes in critical section.
    fn takeCpu(self: *Pool) void {
        if (current_pool != self) {
            self.waiting_threads -= 1;
            return;
        }
        blocking_depth -= 1;
        if (blocking_depth == 0) self.blocked_workers -= 1;
    }

    /// Runs one queued task on the calling OS thread, for a wait that no worker can help (`beginWait`) and for
    /// `wait_idle`, which waits for all of them. Returns false when the queue was empty.
    pub fn run_queued_task(self: *Pool) bool {
        if (comptime builtin.single_threaded) return false;
        self.mutex.lockUncancelable(stdx.io());
        const task = self.pop_task() orelse {
            self.mutex.unlock(stdx.io());
            return false;
        };
        self.mutex.unlock(stdx.io());
        self.run_task(task);
        return true;
    }

    /// Runs a thread task to completion and frees it. The task's future state is set to
    /// 2 (completed), 3 (panicked), 4 (stopped) or 7 (cancelled by its scope).
    fn run_task(pool: *Pool, task: *Task) void {
        if (comptime builtin.single_threaded) return;
        defer pool.alloc.destroy(task);
        switch (task.kind) {
            .thread => {
                const thread = task.data.thread.thread;
                const ret_byte_size = task.data.thread.ret_size;
                const ret_reg_size = (task.data.thread.ret_size + 7) >> 3;

                // Ensure `fp_end` is set.
                thread.c.fp_end = thread.c.stack_ptr + 1;
                const sync_state = task.data.thread.fut_sync_state;
                const ret = thread.callFunc2(thread.c.stack_ptr, ret_reg_size, task.data.thread.func_ptr) catch |err| {
                    // The thread already unwound and freed its heap. Mark the future so `await` stops
                    // waiting, instead of aborting the host: 4 when it was stopped (interrupt, fuel), 3 otherwise.
                    // A panic message is handed to the awaiting thread through the sync state.
                    log.tracev("thread task failed: {}", .{err});
                    // 7 for a thread of a scope that ended because the scope cancelled it (`@thread_cancelled`).
                    const failed: u8 = if (sync_state.cancelled != 0) 7 else if (err == error.Interrupted) 4 else 3;
                    var msg: ?[]const u8 = null;
                    var trace: ?[]const u8 = null;
                    if (failed == 3) {
                        if (thread.panic_text()) |thread_msg| {
                            msg = pool.alloc.dupe(u8, thread_msg) catch null;
                        }
                        trace = allocPanicTrace(pool.alloc, thread);
                    }
                    if (msg) |m| {
                        sync_state.panic_msg_ptr = m.ptr;
                        sync_state.panic_msg_len = m.len;
                    }
                    if (trace) |tr| {
                        sync_state.panic_trace_ptr = tr.ptr;
                        sync_state.panic_trace_len = tr.len;
                    }
                    sync_state.outcome = failed;
                    if (@cmpxchgStrong(u8, &sync_state.state, 0, failed, .acq_rel, .monotonic) != null) {
                        // The owner destructed the future (6). Nobody reads the message, unless a `Scope` waits for
                        // the thread: the scope panics with the message.
                        if (sync_state.scoped == 0) if (msg) |m| {
                            sync_state.panic_msg_ptr = null;
                            sync_state.panic_msg_len = 0;
                            pool.alloc.free(m);
                        };
                        if (trace) |tr| {
                            sync_state.panic_trace_ptr = null;
                            sync_state.panic_trace_len = 0;
                            pool.alloc.free(tr);
                        }
                    }
                    thread.deinit(false);
                    pool.alloc.destroy(thread);
                    pool.vm.releaseProducer(sync_state);
                    pool.notifyProgress();
                    return;
                };

                // The result stays in this thread's heap. Nothing here touches the owner's heap or its
                // `FutureValue`: the owner copies the result out on its own thread (`Future.await`).
                // The bytes move out of the stack, which can move while the drop function runs on it.
                var result: ?[*]align(8) u8 = null;
                if (ret_byte_size > 0) {
                    const buf = pool.alloc.alignedAlloc(u8, .@"8", ret_byte_size) catch {
                        // No room to keep the result. Sweep the thread's heap like a panic does.
                        _ = cy.thread.freeHeapPages(thread) catch {};
                        // Abandoned (6) when this fails. Nobody waits then.
                        _ = @cmpxchgStrong(u8, &sync_state.state, 0, 3, .acq_rel, .monotonic);
                        sync_state.outcome = 3;
                        thread.deinit(false);
                        pool.alloc.destroy(thread);
                        pool.vm.releaseProducer(sync_state);
                        pool.notifyProgress();
                        return;
                    };
                    @memcpy(buf, @as([*]const u8, @ptrCast(ret))[0..ret_byte_size]);
                    result = buf.ptr;
                }
                sync_state.thread = thread;
                sync_state.result = result;
                sync_state.result_len = ret_byte_size;

                if (@cmpxchgStrong(u8, &sync_state.state, 0, 2, .acq_rel, .acquire)) |actual| {
                    // The owner destructed the future while the thread ran (6). The thread drops its result.
                    std.debug.assert(actual == 6);
                    pool.dropThreadResultQuiet(sync_state);
                }
                // The producer is done with the state. The owner can free it from here on.
                pool.vm.releaseProducer(sync_state);
                pool.notifyProgress();
            },
        }
    }

    /// Destructs a done thread's result in the thread's own heap and frees the thread. The caller owns the
    /// thread exclusively: the producer after the owner abandoned the future (6), or the owner after 2.
    /// The thread's drop function runs on the calling OS thread, like a task of `run_queued_task`.
    /// After it nothing of the thread holds a heap object, so what is left is a `^T` cycle (`Thread.check_memory`).
    /// `dropThreadResult` returns the panic message of such a cycle, allocated with `pool.alloc`, and sweeps the heap
    /// without `@deinit`. The message of a destructor that panicked is returned the same way.
    pub fn dropThreadResult(pool: *Pool, sync_state: *cy.sync.FutureSyncState) ?[]const u8 {
        const thread: *cy.Thread = @ptrCast(@alignCast(sync_state.thread orelse return null));
        const result = sync_state.result;
        const result_len = sync_state.result_len;
        sync_state.thread = null;
        sync_state.result = null;
        sync_state.result_len = 0;

        // The drop runs to its end even while the VM stops its spawned threads (`stopSpawnedThreads`) or the
        // thread's fuel ran low: stopping it would leak the result.
        var no_interrupt: u8 = 0;
        thread.c.interrupt = &no_interrupt;
        thread.c.fuel_limit = 0;
        thread.resetFuel();

        // The thread's body ended. Before the drop the VM takes over the cleanups that the thread still holds.
        // Otherwise a panic of the result's `@deinit` would release a `File` that a user `@send` made for another
        // thread.
        thread.c.vm.disownThreadCleanups(thread);

        const prev_thread = vmc.cur_thread;
        defer vmc.cur_thread = prev_thread;
        thread.c.fp_end = thread.c.stack_ptr + 1;
        // `@thread_drop(res Ptr[T])` returns `void`. Its argument is right after the call info.
        thread.c.stack_ptr[cy.thread.CallArgStart] = cy.Value{ .val = @intFromPtr(result) };
        var cycle_msg: ?[]const u8 = null;
        if (thread.callFunc2(thread.c.stack_ptr, 0, .{ .val = sync_state.drop_func })) |_| {
            const check = thread.check_memory() catch cy.fatal();
            if (check.num_cyc_objects > 0) {
                // Objects that the host kept with `cl_thread_retain` are alive without a cycle. They go with the
                // thread's heap as before.
                if (!thread.host_retained) {
                    cycle_msg = thread.allocCycleMsg(pool.alloc, "after the thread ended") catch
                        (pool.alloc.dupe(u8, "Reference cycle.") catch null);
                }
                _ = cy.thread.freeHeapPages(thread) catch {};
            }
            if (cy.Trace) {
                const grc = thread.heap.c.refCounts;
                if (grc != 0) {
                    cy.C.thread_dump_live_objects(@ptrCast(thread));
                    cy.panicFmt("unreleased refcount: {}", .{grc});
                }
            }
        } else |err| {
            // A destructor panicked, such as a `@deinit` that used a global of the main thread (`global_addr`). The
            // thread already unwound and freed its heap. The awaiting thread panics with the message.
            log.tracev("thread result drop failed: {}", .{err});
            const msg = thread.panic_text() orelse "Unknown panic.";
            cycle_msg = std.fmt.allocPrint(pool.alloc, "The result's destructor panicked: {s}", .{msg}) catch null;
        }
        if (result) |ptr| {
            pool.alloc.free(ptr[0..result_len]);
        }
        thread.deinit(false);
        pool.alloc.destroy(thread);
        return cycle_msg;
    }

    /// `dropThreadResult` for a future that was abandoned or never awaited: no thread is there to panic, so the message
    /// is only logged. A cycle is swept all the same.
    fn dropThreadResultQuiet(pool: *Pool, sync_state: *cy.sync.FutureSyncState) void {
        if (pool.dropThreadResult(sync_state)) |msg| {
            log.tracev("{s}", .{msg});
            pool.alloc.free(msg);
        }
    }

    /// Marks the result of a done thread as received (2 -> 5) and frees the thread, after the owner took the result
    /// (`Future.await`). Returns the panic message of a cycle that the thread left (`dropThreadResult`).
    pub fn claimThreadResult(pool: *Pool, sync_state: *cy.sync.FutureSyncState) ?[]const u8 {
        // Only the owner moves the state on from 2.
        std.debug.assert(@atomicLoad(u8, &sync_state.state, .acquire) == 2);
        @atomicStore(u8, &sync_state.state, 5, .release);
        return pool.dropThreadResult(sync_state);
    }

    /// Gives up the owner's claim on a spawned thread when its future is destructed. Whichever of the owner and the
    /// producer ends last frees the thread. A pending future is marked abandoned (0 -> 6), and the producer drops its
    /// result when it ends. The thread of a done future is freed here (2 -> 5).
    pub fn dropFuture(pool: *Pool, sync_state: *cy.sync.FutureSyncState) void {
        if (@cmpxchgStrong(u8, &sync_state.state, 0, 6, .acq_rel, .acquire)) |actual| {
            if (actual == 2) {
                if (pool.claimThreadResult(sync_state)) |msg| {
                    log.tracev("{s}", .{msg});
                    pool.alloc.free(msg);
                }
            }
            // 3, 4, 7: the producer freed the thread. 5: the result was received.
        }
    }

    /// Frees the done threads whose futures were neither awaited nor destructed (a main local that the eval
    /// does not release, a future in an object that a panic sweep freed). Called after `stopSpawnedThreads`,
    /// while the compiled code still exists.
    pub fn dropUnclaimedResults(pool: *Pool) void {
        // The `@deinit` of a result can add and remove states. So the list is read again for each state, until a pass
        // finds nothing to free. It can also spawn a thread that runs on after it. That thread is stopped before the
        // list is read again: it would await its own threads while their results are taken here.
        pool.vm.stopSpawnedThreads();
        var found = true;
        while (found) {
            found = false;
            var i: usize = 0;
            while (pool.stateAt(i)) |sync_state| : (i += 1) {
                if (@atomicLoad(u8, &sync_state.state, .acquire) != 2) continue;
                found = true;
                if (pool.claimThreadResult(sync_state)) |msg| {
                    log.tracev("{s}", .{msg});
                    pool.alloc.free(msg);
                }
                pool.vm.stopSpawnedThreads();
            }
        }
    }

    fn stateAt(pool: *Pool, i: usize) ?*cy.sync.FutureSyncState {
        const vm = pool.vm;
        vm.shared_state_mutex.lockUncancelable(stdx.io());
        defer vm.shared_state_mutex.unlock(stdx.io());
        return if (i < vm.shared_states.items.len) vm.shared_states.items[i] else null;
    }
};

/// The pool of the worker that runs on this thread. Null on the main thread and on threads of the host.
threadlocal var current_pool: ?*Pool = null;
/// The number of `enterBlocking` calls on this worker that have no `exitBlocking` yet. Only the first one counts in the
/// pool. A task can leave a call without its pair: an error or a panic between the two in a script, or
/// `c.blocking_begin()` without its end. The worker takes such calls back after the task, so the counts stay right.
threadlocal var blocking_depth: u32 = 0;

/// Marks this worker as waiting in a blocking call (`c.blocking_begin()`), so that its place for the CPU is free while
/// it waits. When tasks wait in the queue and no idle worker can take them, one more worker starts. Does nothing on the
/// main thread.
pub fn enterBlocking() void {
    if (comptime builtin.single_threaded) return;
    const pool = current_pool orelse return;
    blocking_depth += 1;
    if (blocking_depth > 1) return;
    pool.mutex.lockUncancelable(stdx.io());
    defer pool.mutex.unlock(stdx.io());
    pool.blocked_workers += 1;
    pool.startWorkerForQueue() catch {};
}

/// Ends the blocking call of `enterBlocking`.
pub fn exitBlocking() void {
    if (comptime builtin.single_threaded) return;
    const pool = current_pool orelse return;
    if (blocking_depth == 0) return;
    blocking_depth -= 1;
    if (blocking_depth > 0) return;
    pool.mutex.lockUncancelable(stdx.io());
    defer pool.mutex.unlock(stdx.io());
    pool.blocked_workers -= 1;
}

pub const Worker = struct {
    id: usize,
    os_thread: std.Thread,

    pub fn run(self: *Worker, pool: *Pool) void {
        // Never spawned on a single-threaded target (wasm32); its `@fieldParentPtr` does not type-check there.
        if (comptime builtin.single_threaded) return;
        current_pool = pool;
        pool.mutex.lockUncancelable(stdx.io());
        defer pool.mutex.unlock(stdx.io());
        while (true) {
            if (pool.shutdown) return;
            const task = pool.pop_task() orelse {
                log.tracev("w{}: cond wait", .{self.id});
                pool.cond.waitUncancelable(stdx.io(), &pool.mutex);
                log.tracev("w{}: woke up", .{self.id});
                continue;
            };
            pool.active_workers += 1;
            pool.mutex.unlock(stdx.io());
            defer {
                pool.mutex.lockUncancelable(stdx.io());
                pool.active_workers -= 1;
                // When the task ended between `enterBlocking` and `exitBlocking`, its place is taken back here.
                if (blocking_depth > 0) {
                    blocking_depth = 0;
                    pool.blocked_workers -= 1;
                }
                // `wait_idle` waits for this.
                pool.notifyProgress();
            }
            pool.run_task(task);
        }
    }
};

/// The frames of the panic of `thread`, as the report of a panic writes them, or null without memory for them.
fn allocPanicTrace(alloc: std.mem.Allocator, thread: *cy.Thread) ?[]const u8 {
    var buf = std.Io.Writer.Allocating.init(alloc);
    defer buf.deinit();
    cy.debug.writeStackFrames(thread.c.vm, &buf.writer, thread.stack_trace.frames) catch return null;
    return buf.toOwnedSlice() catch null;
}
