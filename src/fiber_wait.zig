//! Wake-ups of suspended fibers by the futures that they await, and the ready queue of a `Scope`.
//!
//! A fiber that is suspended at an `await` or in `Future.wait_any` is registered in its thread's wait table under
//! each future that it awaits. Completing a future on the thread (`FutureResolver.complete`, `cl_future_complete`)
//! takes its waiters out of the table and wakes them: a fiber of a `Scope` goes to the scope's ready queue, and the
//! fiber that waits for that queue (`@scope_wait`) is woken the same way, up to the first one that is not waiting.
//! A spawned thread cannot touch the table of the owner's thread. The owner checks the futures of spawned threads when
//! the worker pool made progress (`pollShared`).
//!
//! So `Scope.run` resumes the fibers that can go on instead of asking every fiber of the scope in each round
//! (`docs/decisions/project_coroutines.md` "Scope 준비 큐").
//!
//! Timers (`time.after`, `time.sleep` in a fiber) are futures that the thread completes itself at a time of the
//! monotonic clock. Each wait loop fires the timers that are due first (`fireTimers`), and a wait that has only
//! timers left sleeps until the next one instead of handing the eval to the host (`waitTimer`)
//! (`docs/decisions/project_schedule.md` 1층).
//!
//! A socket that a fiber waits for (`net`, `docs/decisions/project_io_blocking_model.md` 규칙 3) is a future of the
//! same kind: the thread completes it when `poll` finds the socket ready. A wait with such futures sleeps in a `poll`
//! of their sockets (`pollFds`). A thread that has fibers to run looks at the sockets at most every millisecond
//! (`fireTimers`), so that a fiber that never waits does not keep the others from their sockets.

const std = @import("std");
const builtin = @import("builtin");
const cy = @import("cyber.zig");
const vmc = @import("vmc");
const stdx = @import("stdx");
const FutureValue = cy.heap.FutureValue;
const Fiber = vmc.Fiber;

/// A timer at `at`, nanoseconds of the monotonic clock: the future of `time.after` is completed, or the deadline
/// of a scope (`Scope.timeout`, `Scope.cancel_after`) is due.
pub const Timer = struct {
    at: i64,
    /// Orders the timers of the same time. It also tells the entry of a freed future from the entry of a later future
    /// at the same address (`Thread.timer_ids`).
    id: u64,
    /// A `*FutureValue` or a `*ScopeQueue`. Not retained: when the future or the queue is freed, its timer is taken
    /// out (`forgetTimer`).
    target: *anyopaque,
    kind: Kind,

    pub const Kind = enum(u8) { future, scope };

    fn order(_: void, a: Timer, b: Timer) std.math.Order {
        if (a.at != b.at) return std.math.order(a.at, b.at);
        return std.math.order(a.id, b.id);
    }
};

pub const TimerQueue = std.PriorityQueue(Timer, void, Timer.order);

/// A socket that a fiber waits for. The future is completed when `poll` finds the socket ready for `events` (`POLLIN`,
/// `POLLOUT`), or with an error or a hang-up. The call that waited then tells what it is.
pub const FdWait = struct {
    fd: i64,
    events: i16,
};

/// Whether the target has sockets to poll.
pub const has_fd_poll = switch (builtin.os.tag) {
    .windows, .linux, .macos, .freebsd, .netbsd, .openbsd, .dragonfly => !builtin.cpu.arch.isWasm(),
    else => false,
};

const WinPollFd = extern struct {
    fd: usize,
    events: i16,
    revents: i16,
};

extern "ws2_32" fn WSAPoll(fds: [*]WinPollFd, n: u32, timeout: i32) callconv(.winapi) i32;

pub const PollFd = if (!has_fd_poll) void else if (builtin.os.tag == .windows) WinPollFd else std.posix.pollfd;

/// How often a thread with fibers to run looks at the sockets that the others wait for.
const fd_look_ns: i64 = std.time.ns_per_ms;

/// The longest sleep between two looks at the interrupt request, like `time.sleep`.
const max_timer_sleep_ns: i64 = 100 * std.time.ns_per_ms;

pub fn nowNs() i64 {
    return @intCast(std.Io.Timestamp.now(stdx.io(), .awake).toNanoseconds());
}

/// Adds a timer that completes `future` after `ns` nanoseconds.
pub fn addTimer(t: *cy.Thread, future: *FutureValue, ns: i64) !void {
    return addTimerOf(t, future, .future, ns);
}

/// Adds a timer that fires for `target` after `ns` nanoseconds. It replaces the timer that `target` already has.
fn addTimerOf(t: *cy.Thread, target: *anyopaque, kind: Timer.Kind, ns: i64) !void {
    const id = t.next_timer_id;
    const res = try t.timer_ids.getOrPut(t.alloc, target);
    const prev = if (res.found_existing) res.value_ptr.* else null;
    res.value_ptr.* = id;
    t.timers.push(t.alloc, .{ .at = nowNs() +| @max(ns, 0), .id = id, .target = target, .kind = kind }) catch |err| {
        if (prev) |p| res.value_ptr.* = p else _ = t.timer_ids.remove(target);
        return err;
    };
    t.next_timer_id += 1;
}

/// Takes out the timer of a future or a queue that is freed before the timer fired. The entry in `Thread.timers` stays
/// and is skipped when it comes up. When most of the entries are of this kind, they are compacted. The socket wait of a
/// future is taken out too (a fiber that was cancelled while it waited).
pub fn forgetTimer(t: *cy.Thread, target: *anyopaque) void {
    _ = t.fd_waits.swapRemove(@ptrCast(@alignCast(target)));
    if (!t.timer_ids.remove(target)) return;
    const live = t.timer_ids.count();
    if (t.timers.count() > 64 and t.timers.count() > 2 * live) {
        var i: usize = 0;
        while (i < t.timers.count()) {
            const timer = t.timers.items[i];
            if (liveTimer(t, timer)) {
                i += 1;
            } else {
                _ = t.timers.popIndex(i);
            }
        }
    }
}

fn liveTimer(t: *const cy.Thread, timer: Timer) bool {
    return (t.timer_ids.get(timer.target) orelse return false) == timer.id;
}

/// Whether the thread completes `future` itself: a timer or a socket wait. A wait for it is not handed to the host.
pub fn isTimer(t: *const cy.Thread, future: *const FutureValue) bool {
    return t.timer_ids.contains(@ptrCast(@constCast(future))) or t.fd_waits.contains(@constCast(future));
}

/// Completes `future` when the socket `fd` is ready for `events` (`net` in a fiber).
pub fn addFdWait(t: *cy.Thread, future: *FutureValue, fd: i64, events: i16) !void {
    try t.fd_waits.put(t.alloc, future, .{ .fd = fd, .events = events });
}

/// Ends the waits for the socket `fd` because the socket is closed (`net`). Otherwise a fiber would go on waiting for
/// another socket that gets the same number. The fiber goes on, maybe after the number went to another
/// socket, so its call looks at the handle again (`net.check_open`).
pub fn wakeFd(t: *cy.Thread, fd: i64) void {
    var i = t.fd_waits.count();
    while (i > 0) {
        i -= 1;
        if (t.fd_waits.values()[i].fd != fd) continue;
        const future = t.fd_waits.keys()[i];
        t.fd_waits.swapRemoveAt(i);
        completeTimer(t, future);
    }
}

/// Whether the target has wake pipes. A spawned thread that makes progress writes to the pipe (`wakePollers`), so that
/// a thread that polls the sockets of its fibers sees the future of a spawned thread at once instead of at the end of
/// the poll. Windows cannot poll a pipe with `WSAPoll`, so there the poll lasts at most 1 ms while a fiber awaits a
/// spawned thread.
const has_wake_pipe = has_fd_poll and builtin.os.tag != .windows and !builtin.single_threaded;

/// The write ends of the wake pipes of the threads that are in a poll which the progress of a spawned thread ends. The
/// process has one list, like it has one progress epoch (`worker.zig`).
var wake_lock: std.Io.Mutex = .init;
var wake_fds: std.ArrayList(std.posix.fd_t) = .empty;
var wake_count: std.atomic.Value(u32) = .init(0);

/// Ends the polls of the threads that wait for a spawned thread (`worker.Pool.notifyProgress`).
pub fn wakePollers() void {
    if (comptime !has_wake_pipe) return;
    if (wake_count.load(.acquire) == 0) return;
    const io = stdx.io();
    wake_lock.lockUncancelable(io);
    defer wake_lock.unlock(io);
    for (wake_fds.items) |fd| {
        // A pipe that is full already wakes its thread.
        _ = std.c.write(fd, "x", 1);
    }
}

fn wakeAdd(fd: std.posix.fd_t) bool {
    const io = stdx.io();
    wake_lock.lockUncancelable(io);
    defer wake_lock.unlock(io);
    wake_fds.append(std.heap.smp_allocator, fd) catch return false;
    _ = wake_count.fetchAdd(1, .release);
    return true;
}

fn wakeRemove(fd: std.posix.fd_t) void {
    const io = stdx.io();
    wake_lock.lockUncancelable(io);
    defer wake_lock.unlock(io);
    for (wake_fds.items, 0..) |w, i| {
        if (w != fd) continue;
        _ = wake_fds.swapRemove(i);
        _ = wake_count.fetchSub(1, .release);
        return;
    }
}

/// The wake pipe of the thread, made the first time that it polls while a fiber awaits a spawned thread.
fn wakePipe(t: *cy.Thread) ?[2]std.posix.fd_t {
    if (comptime !has_wake_pipe) return null;
    if (t.wake_pipe[0] < 0) {
        var fds: [2]std.posix.fd_t = undefined;
        if (std.c.pipe(&fds) != 0) return null;
        for (fds) |fd| {
            const fl = std.c.fcntl(fd, std.posix.F.GETFL);
            _ = std.c.fcntl(fd, std.posix.F.SETFL, fl | @as(c_int, @bitCast(std.posix.O{ .NONBLOCK = true })));
            _ = std.c.fcntl(fd, std.posix.F.SETFD, @as(c_int, std.posix.FD_CLOEXEC));
        }
        t.wake_pipe = fds;
    }
    return t.wake_pipe;
}

fn drainPipe(fd: std.posix.fd_t) void {
    var buf: [64]u8 = undefined;
    while (std.c.read(fd, &buf, buf.len) > 0) {}
}

/// Polls the sockets of the fibers for up to `ns` nanoseconds (0 only looks), and completes the futures of the sockets
/// that are ready. With `epoch`, a spawned thread that makes progress after the epoch was read ends the poll.
fn pollFds(t: *cy.Thread, ns_: i64, epoch: ?u32) void {
    if (comptime !has_fd_poll) return;
    const count = t.fd_waits.count();
    if (count == 0) return;
    var ns = @max(ns_, 0);
    const wake = if (epoch != null and ns > 0 and t.shared_waits.items.len > 0) wakePipe(t) else null;
    if (epoch != null and t.shared_waits.items.len > 0 and comptime !has_wake_pipe) ns = @min(ns, std.time.ns_per_ms);
    t.fd_scratch.resize(t.alloc, count + 1) catch {
        failPoll(t, ns);
        return;
    };
    var fds = t.fd_scratch.items[0..count];
    for (t.fd_waits.values(), fds) |w, *p| {
        p.* = .{ .fd = @intCast(w.fd), .events = w.events, .revents = 0 };
    }
    if (comptime has_wake_pipe) {
        if (wake) |pipe| {
            if (wakeAdd(pipe[1])) {
                fds = t.fd_scratch.items[0 .. count + 1];
                fds[count] = .{ .fd = pipe[0], .events = std.posix.POLL.IN, .revents = 0 };
                // Progress made before the pipe was listed wrote to no pipe.
                if (t.c.vm.worker_pool.progressEpoch() != epoch.?) ns = 0;
            }
        }
    }
    defer if (comptime has_wake_pipe) {
        if (fds.len > count) {
            wakeRemove(wake.?[1]);
            drainPipe(wake.?[0]);
        }
    };
    // Rounded up, so that the wait does not end just before the timer that ends it.
    const ms: i32 = @intCast(@min(@divFloor(ns + std.time.ns_per_ms - 1, std.time.ns_per_ms), std.math.maxInt(i32)));
    const n: i64 = if (comptime builtin.os.tag == .windows)
        WSAPoll(fds.ptr, @intCast(fds.len), ms)
    else
        if (std.posix.poll(fds, ms)) |k| @intCast(k) else |_| -1;
    t.fd_poll_at = nowNs();
    if (n < 0) {
        failPoll(t, ns);
        return;
    }
    if (n == 0) return;
    // From the end, so that `swapRemoveAt` moves an entry that was looked at already.
    var i = count;
    while (i > 0) {
        i -= 1;
        if (fds[i].revents == 0) continue;
        const future = t.fd_waits.keys()[i];
        t.fd_waits.swapRemoveAt(i);
        completeTimer(t, future);
    }
}

/// Handles a poll that failed: no memory for the list, or more sockets than the process can poll. Sleeps for the time
/// of the poll, then lets each fiber go on to its call, which waits again or tells the error. Otherwise the thread
/// would spin or the fibers would wait forever.
fn failPoll(t: *cy.Thread, ns: i64) void {
    if (ns > 0) std.Io.sleep(stdx.io(), .fromNanoseconds(ns), .awake) catch {};
    while (t.fd_waits.count() > 0) {
        const future = t.fd_waits.keys()[t.fd_waits.count() - 1];
        t.fd_waits.swapRemoveAt(t.fd_waits.count() - 1);
        completeTimer(t, future);
    }
}

/// The next live timer, after dropping the entries of freed futures before it.
fn peekTimer(t: *cy.Thread) ?Timer {
    while (t.timers.peek()) |timer| {
        if (liveTimer(t, timer)) return timer;
        _ = t.timers.pop();
    }
    return null;
}

/// Completes the futures of the timers that are due and wakes the fibers that await them.
pub fn fireTimers(t: *cy.Thread) void {
    if (t.fd_waits.count() == 0 and t.timer_ids.count() == 0) return;
    const now = nowNs();
    if (t.fd_waits.count() > 0 and now - t.fd_poll_at >= fd_look_ns) pollFds(t, 0, null);
    if (t.timer_ids.count() == 0) return;
    while (peekTimer(t)) |timer| {
        if (timer.at > now) return;
        _ = t.timers.pop();
        _ = t.timer_ids.remove(timer.target);
        switch (timer.kind) {
            .future => completeTimer(t, @ptrCast(@alignCast(timer.target))),
            .scope => deadlineDue(@ptrCast(@alignCast(timer.target))),
        }
    }
}

/// Completes `future`, a `Future[void]`: the `data ?void` of its `FutureValue` becomes `some`.
fn completeTimer(t: *cy.Thread, future: *FutureValue) void {
    if (future.completed) return;
    const obj: *cy.HeapObject = @ptrCast(@alignCast(future));
    const value_t = t.c.vm.sema.getType(obj.getTypeId());
    const option_t = value_t.cast(.struct_t).fields()[5].type.cast(.option);
    if (!option_t.zero_union) {
        @as(*u64, @ptrCast(&future.data)).* = 1;
    }
    future.completed = true;
    wakeFuture(t, future);
}

/// Marks the deadline of the scope of `q` as due. The fiber that waits in the scope's `@scope_wait` goes on, and
/// `Scope.run` cancels the fibers that are not done.
/// When the waiting fiber belongs to a scope itself, it goes to the ready queue of that scope. Any other waiter keeps
/// `waiting_in`, so that the loop that resumes it sees that it can go on (`deadlineWakes`). Its `@scope_wait` lets go
/// when it resumes.
fn deadlineDue(q: *ScopeQueue) void {
    q.deadline_due = true;
    const waiter = q.waiter orelse return;
    if (ScopeQueue.of(waiter) != null) {
        q.waiter = null;
        waiter.waiting_in = null;
    }
    wakeFiber(waiter);
}

/// Marks that a thread of the scope of `q` ended. The fiber that waits in the scope's `@scope_wait` goes on like at a
/// due deadline.
fn threadsEnded(q: *ScopeQueue) void {
    q.threads_ended = true;
    const waiter = q.waiter orelse return;
    if (ScopeQueue.of(waiter) != null) {
        q.waiter = null;
        waiter.waiting_in = null;
    }
    wakeFiber(waiter);
}

/// Whether `fiber` waits in `@scope_wait` and can go on because the deadline of the scope is due or a thread of the
/// scope ended.
pub fn deadlineWakes(fiber: *const Fiber) bool {
    const ptr = fiber.waiting_in orelse return false;
    const q: *const ScopeQueue = @ptrCast(@alignCast(ptr));
    return q.deadline_due or q.threads_ended;
}

/// Whether `fiber` waits in `@scope_wait` of a scope with threads that did not end, so that a spawned thread wakes it.
pub fn waitsForThreads(fiber: *const Fiber) bool {
    const ptr = fiber.waiting_in orelse return false;
    const q: *const ScopeQueue = @ptrCast(@alignCast(ptr));
    for (q.threads.items) |state| {
        if (state.scope_seen == 0) return true;
    }
    return false;
}

/// Records that `t` saw the scope thread of `state` end. The scope thread no longer counts as something that can wake a
/// wait.
fn seeEnd(t: *cy.Thread, state: *cy.sync.FutureSyncState) void {
    if (state.scope_seen != 0) return;
    state.scope_seen = 1;
    t.scope_threads -= 1;
}

/// Marks the scopes of the thread whose threads ended (`threadsEnded`).
pub fn pollScopeThreads(t: *cy.Thread) void {
    var it = t.scope_queues;
    while (it) |q| : (it = q.next) {
        for (q.threads.items) |state| {
            if (state.scope_seen != 0) continue;
            if (@atomicLoad(u8, &state.ended, .acquire) == 0) continue;
            seeEnd(t, state);
            if (!q.threads_ended) threadsEnded(q);
        }
    }
}

/// Releases the uses that the thread's queues hold of their scope threads. The VM calls it before it frees the states
/// that are left, because the queues of the main thread are freed only after that.
pub fn releaseAllScopeThreads(t: *cy.Thread) void {
    var it = t.scope_queues;
    while (it) |q| : (it = q.next) q.releaseThreads(t);
}

/// Sets the deadline of a scope for `Scope.timeout` (`mode` 1) and `Scope.cancel_after` (2): the fibers that are not
/// done after `ns` nanoseconds are cancelled. A later call replaces the deadline.
pub fn setDeadline(t: *cy.Thread, q: *ScopeQueue, ns: i64, mode: u8) !void {
    try addTimerOf(t, q, .scope, ns);
    q.deadline_mode = mode;
    q.deadline_due = false;
}

/// Whether every future in `pending` that a spawned thread does not complete is a timer. Then only time can wake the
/// wait, and the host is not asked.
pub fn onlyTimers(t: *const cy.Thread, pending: []const *FutureValue) bool {
    if (t.timer_ids.count() == 0 and t.fd_waits.count() == 0) return false;
    var any = false;
    for (pending) |future| {
        if (future.shared_state != null or future.completed) continue;
        if (!isTimer(t, future)) return false;
        any = true;
    }
    return any;
}

/// Whether a wait for `pending` sleeps until the next timer instead of handing the futures to the host. True in two
/// cases:
/// - Only timers are left.
/// - The eval cannot leave the VM (a spawned thread, inside a host call), and a fiber that sleeps can still complete
///   one of the other futures.
pub fn sleepsForTimers(t: *cy.Thread, pending: []const *FutureValue) bool {
    if (onlyTimers(t, pending)) return true;
    if (cy.vm.evalCanLeave(t)) return false;
    for (pending) |future| {
        if (!future.completed and isTimer(t, future)) return true;
    }
    return nextWakeNs(t) != null;
}

/// Nanoseconds until the next timer that can wake a wait: one whose future a fiber awaits, or the deadline of a
/// scope with fibers. A timer future that a variable only holds wakes nothing. Null without such a timer.
pub fn nextWakeNs(t: *cy.Thread) ?i64 {
    var at: ?i64 = null;
    for (t.timers.items) |timer| {
        if (!liveTimer(t, timer)) continue;
        const wakes = switch (timer.kind) {
            .future => t.waits.contains(@ptrCast(@alignCast(timer.target))),
            .scope => @as(*ScopeQueue, @ptrCast(@alignCast(timer.target))).count > 0,
        };
        if (!wakes) continue;
        if (at == null or timer.at < at.?) at = timer.at;
    }
    // A socket can be ready at any time: the wait looks again after the longest sleep.
    for (t.fd_waits.keys()) |future| {
        if (!t.waits.contains(future)) continue;
        const look = nowNs() + max_timer_sleep_ns;
        if (at == null or look < at.?) at = look;
        break;
    }
    return @max((at orelse return null) - nowNs(), 0);
}

/// Nanoseconds until the next timer, 0 when one is due, or null without timers and sockets.
/// When there are sockets to wait for and no timer comes before, the longest sleep (`max_timer_sleep_ns`).
pub fn nextTimerNs(t: *cy.Thread) ?i64 {
    const fd_ns: ?i64 = if (t.fd_waits.count() > 0) max_timer_sleep_ns else null;
    const timer = peekTimer(t) orelse return fd_ns;
    return @min(@max(timer.at - nowNs(), 0), fd_ns orelse std.math.maxInt(i64));
}

/// Sleeps until the next timer, for at most 100 ms so that the caller looks at the interrupt request in between,
/// and fires the timers that are due. A spawned thread that makes progress ends the sleep early.
pub fn waitTimer(t: *cy.Thread, epoch: u32) void {
    const ns = @min(nextTimerNs(t) orelse return, max_timer_sleep_ns);
    if (t.fd_waits.count() > 0) {
        // The sleep is a `poll` of the sockets, which a spawned thread that makes progress ends (`wakePollers`).
        cy.worker.enterBlocking();
        defer cy.worker.exitBlocking();
        pollFds(t, ns, epoch);
    } else if (ns > 0) {
        // A spawned thread that sleeps leaves its place for the CPU to another task, like `time.sleep`.
        cy.worker.enterBlocking();
        defer cy.worker.exitBlocking();
        if (comptime builtin.single_threaded) {
            std.Io.sleep(stdx.io(), .fromNanoseconds(ns), .awake) catch {};
        } else {
            t.c.vm.worker_pool.waitProgressFor(epoch, ns);
        }
    }
    fireTimers(t);
}

/// Whether fibers of the thread wait for timers or sockets. A wait then leaves the queued tasks of spawned threads to
/// the workers. A task that this thread ran itself would hold up those fibers until it ends, such as a request of
/// `http` that a fiber handed to the pool.
pub fn needsThread(t: *const cy.Thread) bool {
    return t.fd_waits.count() > 0 or t.timer_ids.count() > 0;
}

/// `cl_vm_wait`: the host waits up to `ns` for the sockets and the spawned threads of a suspended eval.
pub fn hostWait(t: *cy.Thread, ns: i64) void {
    if (ns <= 0) return;
    if (t.fd_waits.count() > 0) {
        const epoch = t.c.vm.worker_pool.progressEpoch();
        pollFds(t, ns, epoch);
        return;
    }
    if (comptime builtin.single_threaded) {
        std.Io.sleep(stdx.io(), .fromNanoseconds(ns), .awake) catch {};
    } else {
        t.c.vm.worker_pool.waitProgressFor(t.c.vm.worker_pool.progressEpoch(), ns);
    }
}

/// How long a wait for spawned threads sleeps at most: until the next timer, but no longer than 10 ms.
pub fn progressWaitNs(t: *cy.Thread) i64 {
    const default_ns: i64 = 10 * std.time.ns_per_ms;
    return @min(nextTimerNs(t) orelse default_ns, default_ns);
}

/// Whether the scope thread of `state` was asked to stop: by the scope that owns it, or by a scope above it
/// (`FutureSyncState.parent`).
pub fn cancelChainRequested(state: *const cy.sync.FutureSyncState) bool {
    var opt: ?*const cy.sync.FutureSyncState = state;
    while (opt) |s| : (opt = s.parent) {
        if (@atomicLoad(u8, &s.cancel, .acquire) != 0) return true;
    }
    return false;
}

/// Waits for spawned threads: sleeps until one makes progress, for at most `progressWaitNs`. With sockets that fibers
/// wait for, it polls them that long instead, and the progress ends the poll (`wakePollers`).
pub fn waitProgress(t: *cy.Thread, epoch: u32) void {
    if (t.fd_waits.count() > 0) {
        cy.worker.enterBlocking();
        defer cy.worker.exitBlocking();
        pollFds(t, progressWaitNs(t), epoch);
        fireTimers(t);
        return;
    }
    t.c.vm.worker_pool.waitProgressFor(epoch, progressWaitNs(t));
}

pub const WaitEntry = struct {
    /// The fibers that await the future. A fiber of `Future.wait_any` can be in it more than once.
    fibers: std.ArrayList(*Fiber) = .empty,
    /// The index in `Thread.shared_waits` of a future of a spawned thread.
    shared_idx: ?u32 = null,
};

/// The fibers of a `Scope`. Allocated by `@scope_queue_new` and linked from `Thread.scope_queues`, so a panic that
/// frees the heap without the `Scope`'s `@deinit` frees it with the thread's fibers.
pub const ScopeQueue = struct {
    /// The fibers that are not done, in the order they were started (`Fiber.scope_next`).
    first: ?*Fiber = null,
    last: ?*Fiber = null,
    count: usize = 0,
    /// The fibers that can run (`Fiber.ready_next`).
    ready_head: ?*Fiber = null,
    ready_tail: ?*Fiber = null,
    /// The fiber that is suspended in `@scope_wait` of this queue.
    waiter: ?*Fiber = null,
    /// 0 without a deadline, 1 for `Scope.timeout`, 2 for `Scope.cancel_after`.
    deadline_mode: u8 = 0,
    /// The timer of the deadline fired (`deadlineDue`). `Scope.run` takes it (`@scope_deadline_due`).
    deadline_due: bool = false,
    /// The threads of `Scope.spawn` that `Scope.run` has not taken out. The scope holds a use of each state. The
    /// threads whose end the owner of this queue (the thread that runs the scope) has not seen count in
    /// `Thread.scope_threads` (`FutureSyncState.scope_seen`).
    threads: std.ArrayList(*cy.sync.FutureSyncState) = .empty,
    /// A thread of `threads` ended (`pollScopeThreads`). `Scope.run` takes them (`@scope_threads_poll`).
    threads_ended: bool = false,
    /// The first error that a thread of the scope returned, until `Scope.run` takes it (`@scope_thread_err`).
    thread_err: ?u64 = null,
    /// Set for a scope that runs on a scope's thread: the state of the thread, whose `cancel` the owner's scope sets.
    /// The scope that runs the entry of the thread gets it from `@scope_link_cancel`, and a scope made inside it from
    /// `newQueue`. `Scope.run` takes the request to stop once, like a due `cancel_after` deadline.
    cancel_src: ?*cy.sync.FutureSyncState = null,
    /// Set for the scope that runs the entry of a scope's thread (`@scope_link_cancel`): the state of the thread. It
    /// stays set, while `cancel_src` is cleared when the request is taken.
    /// A blocking call of a standard module in the fiber of this scope runs on the thread, as it did before the entry
    /// ran in a fiber (`@offload_blocking`). The waits of this scope see requests to stop as they come
    /// (`waitForThreads`). The threads that the scopes of the thread start link to this state
    /// (`FutureSyncState.parent`, `entryState`).
    entry_state: ?*cy.sync.FutureSyncState = null,
    prev: ?*ScopeQueue = null,
    next: ?*ScopeQueue = null,

    pub fn of(fiber: *const Fiber) ?*ScopeQueue {
        return @ptrCast(@alignCast(fiber.scope));
    }

    /// Adds a fiber that was just started. It can run.
    pub fn add(q: *ScopeQueue, fiber: *Fiber) void {
        fiber.scope = q;
        fiber.scope_prev = q.last;
        fiber.scope_next = null;
        if (q.last) |last| last.*.scope_next = fiber else q.first = fiber;
        q.last = fiber;
        q.count += 1;
        q.push(fiber);
    }

    /// Puts a fiber at the end of the ready queue.
    pub fn push(q: *ScopeQueue, fiber: *Fiber) void {
        if (fiber.queued) return;
        fiber.queued = true;
        fiber.parked = false;
        fiber.ready_prev = q.ready_tail;
        fiber.ready_next = null;
        if (q.ready_tail) |tail| tail.*.ready_next = fiber else q.ready_head = fiber;
        q.ready_tail = fiber;
    }

    pub fn pop(q: *ScopeQueue) ?*Fiber {
        const fiber = q.ready_head orelse return null;
        q.unqueue(fiber);
        return fiber;
    }

    fn unqueue(q: *ScopeQueue, fiber: *Fiber) void {
        if (!fiber.queued) return;
        if (fiber.ready_prev) |prev| prev.*.ready_next = fiber.ready_next else q.ready_head = fiber.ready_next;
        if (fiber.ready_next) |next| next.*.ready_prev = fiber.ready_prev else q.ready_tail = fiber.ready_prev;
        fiber.ready_prev = null;
        fiber.ready_next = null;
        fiber.queued = false;
    }

    /// Takes a fiber out of the scope, when it is freed.
    pub fn remove(q: *ScopeQueue, fiber: *Fiber) void {
        q.unqueue(fiber);
        if (fiber.scope_prev) |prev| prev.*.scope_next = fiber.scope_next else q.first = fiber.scope_next;
        if (fiber.scope_next) |next| next.*.scope_prev = fiber.scope_prev else q.last = fiber.scope_prev;
        fiber.scope_prev = null;
        fiber.scope_next = null;
        fiber.scope = null;
        fiber.parked = false;
        q.count -= 1;
    }

    pub const ThreadEnd = union(enum) {
        /// The threads that ended returned. An error that one returned goes to `thread_err`, unless it holds one
        /// already.
        returned,
        /// A thread panicked. Holds its message, or "" when it has none.
        panicked: []const u8,
        /// A thread was stopped by an interrupt, or its fuel ran out. `await` stops the eval for it too.
        stopped,
    };

    /// Takes out the threads that ended, in the order they were started. A thread that panicked or was stopped stays
    /// in the list, which is released with the queue: the eval does not go on from here.
    pub fn takeEndedThreads(q: *ScopeQueue, t: *cy.Thread) ThreadEnd {
        q.threads_ended = false;
        var i: usize = 0;
        while (i < q.threads.items.len) {
            const state = q.threads.items[i];
            if (@atomicLoad(u8, &state.ended, .acquire) == 0) {
                i += 1;
                continue;
            }
            switch (state.outcome) {
                3 => return .{ .panicked = state.panic_msg() orelse "" },
                4 => return .stopped,
                // 7: the scope cancelled the thread. It ended as asked, without a result and without an error.
                else => {},
            }
            if (state.err_set != 0 and q.thread_err == null) {
                q.thread_err = state.err_val;
            }
            _ = q.threads.orderedRemove(i);
            seeEnd(t, state);
            t.c.vm.releaseSharedState(state);
        }
        return .returned;
    }

    /// Releases the scope's uses of its threads. The scope does not wait for them anymore.
    pub fn releaseThreads(q: *ScopeQueue, t: *cy.Thread) void {
        for (q.threads.items) |state| {
            seeEnd(t, state);
            t.c.vm.releaseSharedState(state);
        }
        q.threads.clearRetainingCapacity();
        q.threads_ended = false;
    }

    /// The state of the scope thread that `t` runs, taken from its entry queue. Null when `t` is not a scope thread.
    /// Also null after the thread took a request to stop (`cancel_src`), so that what it starts while it is cancelled
    /// (a `@deinit` that flushes on a thread) is not cancelled with it.
    pub fn entryState(t: *cy.Thread) ?*cy.sync.FutureSyncState {
        var it = t.scope_queues;
        while (it) |q| : (it = q.next) {
            if (q.entry_state) |state| return if (q.cancel_src != null) state else null;
        }
        return null;
    }

    /// Whether the scope's thread was asked to stop and the scope has not taken the request yet (`cancel_src`).
    pub fn cancelRequested(q: *const ScopeQueue) bool {
        const state = q.cancel_src orelse return false;
        return cancelChainRequested(state);
    }

    /// Puts every parked fiber in the ready queue. For a wait that has nothing to wait for.
    pub fn wakeAll(q: *ScopeQueue) void {
        var it = q.first;
        while (it) |fiber| : (it = fiber.scope_next) {
            if (fiber.parked) q.push(fiber);
        }
    }
};

fn futures(fiber: *const Fiber) []const *FutureValue {
    if (fiber.await_len == 0) return &.{};
    const ptr: [*]const *FutureValue = @ptrCast(@alignCast(fiber.await_ptr));
    return ptr[0..fiber.await_len];
}

/// Registers a suspended fiber under the futures that it awaits.
pub fn register(t: *cy.Thread, fiber: *Fiber) !void {
    if (fiber.wait_registered) return;
    fiber.wait_registered = true;
    errdefer unregister(t, fiber);
    for (futures(fiber)) |future| {
        const res = try t.waits.getOrPut(t.alloc, future);
        if (!res.found_existing) {
            res.value_ptr.* = .{};
            if (future.shared_state != null) {
                t.shared_waits.append(t.alloc, future) catch |err| {
                    t.waits.removeByPtr(res.key_ptr);
                    return err;
                };
                res.value_ptr.shared_idx = @intCast(t.shared_waits.items.len - 1);
            }
        }
        try res.value_ptr.fibers.append(t.alloc, fiber);
    }
}

/// Takes a fiber out of the wait table. Only reads the fiber's own list: a future can already be freed when the
/// thread is torn down.
pub fn unregister(t: *cy.Thread, fiber: *Fiber) void {
    if (!fiber.wait_registered) return;
    fiber.wait_registered = false;
    for (futures(fiber)) |future| {
        const entry = t.waits.getPtr(future) orelse continue;
        for (entry.fibers.items, 0..) |item, i| {
            if (item == fiber) {
                _ = entry.fibers.swapRemove(i);
                break;
            }
        }
        if (entry.fibers.items.len == 0) removeEntry(t, future);
    }
}

fn removeEntry(t: *cy.Thread, future: *FutureValue) void {
    var kv = t.waits.fetchRemove(future) orelse return;
    dropShared(t, &kv.value);
    kv.value.fibers.deinit(t.alloc);
}

fn dropShared(t: *cy.Thread, entry: *WaitEntry) void {
    const idx = entry.shared_idx orelse return;
    entry.shared_idx = null;
    _ = t.shared_waits.swapRemove(idx);
    if (idx < t.shared_waits.items.len) {
        const moved = t.shared_waits.items[idx];
        t.waits.getPtr(moved).?.shared_idx = idx;
    }
}

/// Wakes the fibers that await a future that was completed on this thread.
pub fn wakeFuture(t: *cy.Thread, future: *FutureValue) void {
    var kv = t.waits.fetchRemove(future) orelse return;
    dropShared(t, &kv.value);
    defer kv.value.fibers.deinit(t.alloc);
    for (kv.value.fibers.items) |fiber| {
        // The other futures of a `Future.wait_any` do not wake it again.
        unregister(t, fiber);
        wakeFiber(fiber);
    }
}

/// Wakes a fiber that waited and can go on. A fiber of a scope goes to the scope's ready queue, and the fiber that
/// waits for that queue is woken too. A fiber in `Fiber.wait_ready` is woken when a fiber that it runs is woken.
pub fn wakeFiber(fiber: *Fiber) void {
    var it = fiber;
    while (true) {
        if (ScopeQueue.of(it)) |q| {
            if (!it.parked) return;
            q.push(it);
            const waiter = q.waiter orelse return;
            q.waiter = null;
            waiter.waiting_in = null;
            it = waiter;
            continue;
        }
        const owner = it.owner orelse return;
        if (owner.*.state != vmc.FIBER_SUSPENDED or !owner.*.await_fibers) return;
        it = owner;
    }
}

/// Wakes the fibers that await a future of a spawned thread that is done. Checks only when the worker pool made
/// progress since the last check, or with `force`.
/// The threads of the thread's scopes are checked the same way (`pollScopeThreads`).
pub fn pollShared(t: *cy.Thread, force: bool) void {
    if (t.shared_waits.items.len == 0 and t.scope_threads == 0) return;
    const epoch = t.c.vm.worker_pool.progressEpoch();
    // Without threads the epoch does not move: a task runs on the waiting thread itself.
    if (!force and !builtin.single_threaded and epoch == t.shared_epoch) return;
    t.shared_epoch = epoch;
    if (t.scope_threads > 0) pollScopeThreads(t);
    var i = t.shared_waits.items.len;
    while (i > 0) {
        i -= 1;
        // `wakeFuture` moves the last entry to `i`, which was checked already.
        if (i >= t.shared_waits.items.len) continue;
        const future = t.shared_waits.items[i];
        if (cy.vm.futureDone(future)) wakeFuture(t, future);
    }
}

/// Parks a fiber of a scope that was resumed and suspended again, until it is woken. A fiber that can already run again
/// goes to the ready queue instead.
pub fn park(t: *cy.Thread, q: *ScopeQueue, fiber: *Fiber) void {
    _ = t;
    if (fiber.await_len > 0) {
        // The fiber can run again: a future is done already, or no completion would wake the fiber.
        if (!fiber.wait_registered or anyDone(fiber)) return q.push(fiber);
        fiber.parked = true;
        return;
    }
    if (fiber.await_fibers) {
        if (fiber.waiting_in != null) {
            // In `@scope_wait` of a scope of its own, which had nothing to run. Its deadline can be due already.
            if (deadlineWakes(fiber)) return q.push(fiber);
            fiber.parked = true;
            return;
        }
        // In `Fiber.wait_ready`, which gives control back once even when a future of the fibers that it runs
        // is done.
        if (ownedReady(fiber)) return q.push(fiber);
        fiber.parked = true;
        return;
    }
    // Stopped at `suspend`.
    q.push(fiber);
}

fn anyDone(fiber: *const Fiber) bool {
    for (futures(fiber)) |future| {
        if (cy.vm.futureDone(future)) return true;
    }
    return false;
}

fn ownedReady(root: *Fiber) bool {
    var it = root;
    while (cy.thread.nextOwnedFiber(root, it)) |fiber| : (it = fiber) {
        if (fiber.state == vmc.FIBER_SUSPENDED and (anyDone(fiber) or deadlineWakes(fiber))) return true;
    }
    return false;
}

/// Frees a queue. A fiber that is left in it (it could not be cancelled and was not run to its end) no longer belongs
/// to a scope.
pub fn freeQueue(t: *cy.Thread, q: *ScopeQueue) void {
    forgetTimer(t, q);
    // A thread that did not end is not waited for: the scope went away in a panic, or the eval stopped.
    q.releaseThreads(t);
    q.threads.deinit(t.alloc);
    while (q.first) |fiber| q.remove(fiber);
    if (q.waiter) |waiter| waiter.waiting_in = null;
    if (q.prev) |prev| prev.next = q.next else t.scope_queues = q.next;
    if (q.next) |next| next.prev = q.prev;
    t.alloc.destroy(q);
}

pub fn newQueue(t: *cy.Thread) !*ScopeQueue {
    const q = try t.alloc.create(ScopeQueue);
    // A scope inside a scope's thread stops when a scope above cancels the thread (`cancelRequested`), so that its
    // fibers and the code that waits for it are cancelled where they wait.
    q.* = .{ .next = t.scope_queues, .cancel_src = ScopeQueue.entryState(t) };
    if (t.scope_queues) |head| head.prev = q;
    t.scope_queues = q;
    return q;
}

/// Takes a fiber that is about to be freed out of its scope and the wait table.
pub fn forgetFiber(t: *cy.Thread, fiber: *Fiber) void {
    unregister(t, fiber);
    if (ScopeQueue.of(fiber)) |q| q.remove(fiber);
    if (fiber.waiting_in) |ptr| {
        const q: *ScopeQueue = @ptrCast(@alignCast(ptr));
        q.waiter = null;
        fiber.waiting_in = null;
    }
}

/// Frees the queues whose `Scope` went away without its `@deinit` (a panic, the end of the thread). The futures
/// of the timers go away the same way.
pub fn freeAllQueues(t: *cy.Thread) void {
    while (t.scope_queues) |q| freeQueue(t, q);
    t.timers.clearRetainingCapacity();
    t.timer_ids.clearRetainingCapacity();
    t.fd_waits.clearRetainingCapacity();
}

pub fn deinit(t: *cy.Thread, reset: bool) void {
    if (reset) {
        t.timers.clearRetainingCapacity();
        t.timer_ids.clearRetainingCapacity();
        t.fd_waits.clearRetainingCapacity();
    } else {
        t.timers.deinit(t.alloc);
        t.timer_ids.deinit(t.alloc);
        t.fd_waits.deinit(t.alloc);
        t.fd_scratch.deinit(t.alloc);
        if (comptime has_wake_pipe) {
            if (t.wake_pipe[0] >= 0) {
                _ = std.c.close(t.wake_pipe[0]);
                _ = std.c.close(t.wake_pipe[1]);
                t.wake_pipe = .{ -1, -1 };
            }
        }
        t.await_scratch.deinit(t.alloc);
    }
    var it = t.waits.valueIterator();
    while (it.next()) |entry| entry.fibers.deinit(t.alloc);
    if (reset) {
        t.waits.clearRetainingCapacity();
        t.shared_waits.clearRetainingCapacity();
    } else {
        t.waits.deinit(t.alloc);
        t.shared_waits.deinit(t.alloc);
    }
}
