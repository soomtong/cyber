const std = @import("std");
const builtin = @import("builtin");
const build_config = @import("build_config");
const cy = @import("cyber.zig");
const vmc = @import("vmc");
const c = @import("capi.zig");
const logger = cy.log.scoped(.thread);
const stdx = @import("stdx");
const zt = stdx.testing;
const fmt = @import("fmt.zig");
const Value = cy.Value;

pub const CallArgStart: u8 = vmc.CALL_ARG_START;
pub const CalleeStart: u8 = vmc.CALLEE_START;

/// Inits `Generator` in the return registers.
pub fn ret_generator(heap: *cy.Heap, type_id: cy.TypeId, ret_size: u16, frame: []cy.Value, resume_pc: ?*cy.Inst, deinit_pc: ?*cy.Inst) !void {
    // Persists the frame after the ret slots and call info: params, locals and temps (`RET_Y` saves it again).
    const locals = frame[ret_size + 4..];
    const obj: *vmc.Generator = @ptrCast(try heap.new_object_undef(type_id, @sizeOf(vmc.Generator)));
    // A registered buffer so the panic and `single_run` heap sweeps (which skip `Generator.deinit`) free it.
    // At least one slot so every generator has its own address in the registry.
    const buf = try heap.new_byte_buffer(@max(locals.len, 1) * @sizeOf(cy.Value));
    const frame_buf = @as([*]cy.Value, @ptrCast(buf))[0..locals.len];
    @memcpy(frame_buf, locals);
    obj.* = .{
        .frame_ptr = @ptrCast(frame_buf.ptr),
        .frame_len = @intCast(locals.len),
        .resume_pc = @ptrCast(resume_pc),
        .deinit_pc = @ptrCast(deinit_pc),
        .prev_fp = undefined,
        .running = false,
        .done = false,
    };
    frame[0] = Value.initPtr(obj);
}

/// Length of a new stack in values (4 KiB).
const InitStackLen = 511;

/// Length of a new fiber stack in values (512 B). It grows like the thread's stack.
const InitFiberStackLen = 64;

/// Panic. Unwinds to record the stack trace. Then releases all memory tied to the thread.
pub fn panic(t: *Thread, err: cy.Value) !void {
    _ = err;

    logger.tracev("Begin thread panic.", .{});

    // TODO: Run stack error destructors.

    const cx = t.getFiberContext();

    if (cy.Trace and c.verbose()) {
        if (cx.pc) |pc| {
            const sym = cy.debug.getDebugSymByPc(t.c.vm, pc) orelse {
                logger.trace("at pc: {*}", .{cx.pc});
                return error.NoDebugSym;
            };
            if (!c.silent()) {
                t.log("panic pc: {}:{}", .{sym.file, sym.pc});
                cy.thread.print_thread_inst(t, pc) catch @panic("unexpected");
            }
        } else {
            @panic("TODO");
        }
    }
    recordPanicTrace(t, cx) catch |trace_err| {
        // The trace only records the panic. When there is no memory for it, or a frame has no debug symbol, the panic
        // goes on without a trace. Its message is still reported, and the thread's heap still has to be released, or
        // the objects of this run stay until the VM is destroyed.
        logger.tracev("no panic trace: {}", .{trace_err});
        t.stack_trace.deinit(t.alloc);
        t.compact_trace.clearAndFree(t.alloc);
    };

    // The trace is recorded. Back to the root stack before the fibers go away with the heap.
    t.exitFibers();

    _ = try freeHeapPages(t);
    // The frames that hold the borrow marks are gone without the `@deinit` of their marks. A host can use the thread
    // again, and the mark of a map lookup (`core.zig` `mapScans`) would hold for every later statement.
    t.clearBorrowMarks();
    // The futures went away with the heap of the main thread, so nobody can take the results of the threads that ended.
    // They are destructed here, before the cleanups: a handle that a cleanup closed first would be closed twice. A VM
    // that runs on (the REPL) would otherwise keep what they hold, such as a port or a trap.
    if (comptime build_config.threads) {
        if (t == t.c.vm.main_thread) t.c.vm.worker_pool.dropUnclaimedResults();
    }
    // The values that the host cleanups stand in for are gone without their `@deinit`. A thread runs only its own: the
    // other threads still hold theirs (N-59).
    t.c.vm.runThreadCleanups(t);
    // Nothing is left on the heap. Give back the pages it grew to, so that a heap that ran into the memory
    // limit starts the next eval empty.
    t.heap.releaseFreePages();
}

fn recordPanicTrace(t: *Thread, cx: PcFpOff) !void {
    const frames = try allocContextTrace(t, cx);
    t.stack_trace.deinit(t.alloc);
    t.stack_trace.frames = frames;
    // One entry per unwound frame. Deep recursion leaves a list that is not needed again.
    t.compact_trace.clearAndFree(t.alloc);
}

/// Builds the stack trace from `cx`. A running fiber has its own stack, so the walk goes on at the `resume`
/// site of each resumer until it reaches the thread's root context.
fn allocContextTrace(t: *Thread, cx: PcFpOff) ![]c.StackFrame {
    var frames: std.ArrayList(c.StackFrame) = .empty;
    errdefer {
        for (frames.items) |*f| cy.debug.deinit_frame(f, t.alloc);
        frames.deinit(t.alloc);
    }
    var tstack = t.c.stack();
    var cur = cx;
    var opt_fiber = t.c.cur_fiber;
    while (true) {
        _ = try t.unwindStack(tstack, cur);
        const part = try cy.debug.allocStackTraceCapped(t.c.vm, tstack, t.compact_trace.items);
        defer t.alloc.free(part);
        errdefer for (part) |*f| cy.debug.deinit_frame(f, t.alloc);
        try frames.appendSlice(t.alloc, part);

        const fiber = opt_fiber orelse break;
        const prev_stack: [*]Value = @ptrCast(@alignCast(fiber.prev_stack_ptr));
        const prev_fp: [*]Value = @ptrCast(@alignCast(fiber.prev_fp));
        const prev_pc: [*]cy.Inst = @ptrCast(fiber.prev_pc);
        tstack = prev_stack[0..fiber.prev_stack_len];
        cur = .{
            // The `FIBER_RESUME` inst.
            .pc = prev_pc - 3,
            .fp = getStackOffset(prev_stack, prev_fp),
        };
        opt_fiber = fiber.prev_fiber;
    }
    return frames.toOwnedSlice(t.alloc);
}

/// The value of a register as an address of the target. A pointer of a 32-bit target is the low half of the
/// register. The high half can be anything when the pointer is a payload that is narrower than the register
/// (a result of `&T`).
inline fn reg_addr_bits(val: u64) u64 {
    return if (@sizeOf(usize) == 4) val & 0xffffffff else val;
}

/// Whether the tag at `stack[idx - back]` has its bit set in `tags`.
inline fn ptr_slot_tag_in(stack: [*]cy.Value, idx: usize, back: usize, tags: u16) bool {
    const tag = reg_addr_bits(stack[idx - back].val);
    if (tag > cy.bytecode.PtrSlot.max_tag) return false;
    return (tags >> @intCast(tag)) & 1 != 0;
}

/// Whether the tag checks of `slot` hold for the register at `idx` (`bytecode.PtrSlot`). Not for a `split` slot.
fn ptr_slot_tags_hold(stack: [*]cy.Value, idx: usize, slot: cy.bytecode.PtrSlot) bool {
    const checks = [2]struct { back: usize, tags: u16 }{
        .{ .back = slot.back0, .tags = slot.tags0 },
        .{ .back = slot.back1, .tags = slot.tags1 },
    };
    for (checks) |check| {
        if (check.back == 0) continue;
        const tag = reg_addr_bits(stack[idx - check.back].val);
        if (tag > cy.bytecode.PtrSlot.max_tag) return false;
        if ((check.tags >> @intCast(tag)) & 1 == 0) return false;
    }
    return true;
}

/// Patches the pointers that the frame at `fp` in `stack` holds into a stack that moves: `old_bytes` bytes at
/// `old_start`, now at `new_start`. A register is patched when `layout` marks it and it holds an address inside the
/// old stack.
/// `stack` is the new copy of the moved stack, or the stack of a suspended fiber that borrows from it
/// (`Thread.patchFiberPtrs`).
pub fn patch_frame_ptrs(stack: [*]cy.Value, fp: usize, layout: []const cy.bytecode.PtrEntry, old_start: usize, old_bytes: usize, new_start: usize) void {
    for (layout) |entry| {
        const slot = entry.slot;
        const i: usize = entry.reg;
        // A register inside a result, a choice or an option holds the pointer only in its case. The halves of
        // a `split` register have a case each.
        var lo = slot.ptr;
        var hi = slot.ptr_hi;
        if (slot.split) {
            lo = lo and ptr_slot_tag_in(stack, fp + i, slot.back0, slot.tags0);
            hi = hi and ptr_slot_tag_in(stack, fp + i, slot.back0, slot.tags1);
        } else if (!ptr_slot_tags_hold(stack, fp + i, slot)) {
            continue;
        }

        // A marked register can still hold something other than an address: a pointer field that was not set, or a
        // case whose check did not fit. So `patch_addr` changes the value only when it is inside the old stack.
        const val = &stack[fp + i].val;
        if (@sizeOf(usize) == 4) {
            // A 4 byte pointer is one half of the register. The other half is another field, or garbage: it is
            // kept as it is (F-156).
            if (lo) val.* = (val.* & 0xffffffff_00000000) | patch_addr(val.* & 0xffffffff, old_start, old_bytes, new_start);
            if (hi) val.* = (val.* & 0xffffffff) | (patch_addr(val.* >> 32, old_start, old_bytes, new_start) << 32);
        } else if (lo) {
            val.* = patch_addr(val.*, old_start, old_bytes, new_start);
        }
    }
}

/// Returns the address that `addr` has after the stack moved, or `addr` itself when it is not inside the old stack.
inline fn patch_addr(addr: u64, old_start: usize, old_bytes: usize, new_start: usize) u64 {
    if (addr >= old_start and addr < old_start + old_bytes) {
        return new_start + (addr - old_start);
    }
    return addr;
}

/// Makes `owner` the fiber that runs `fiber` (`vmc.Fiber.owner`), or the root context with null. `fiber` is not
/// running. `owner` is the fiber that runs now, so its own owners are all running fibers and the links stay a tree.
pub fn setFiberOwner(fiber: *vmc.Fiber, owner: ?*vmc.Fiber) void {
    if (fiber.owner == owner) return;
    if (fiber.owner) |old| {
        if (fiber.owned_prev) |prev| {
            prev.*.owned_next = fiber.owned_next;
        } else {
            old.*.owned_head = fiber.owned_next;
        }
        if (fiber.owned_next) |next| next.*.owned_prev = fiber.owned_prev;
    }
    fiber.owner = owner;
    fiber.owned_prev = null;
    fiber.owned_next = null;
    if (owner) |new| {
        fiber.owned_next = new.owned_head;
        if (new.owned_head) |head| head.*.owned_prev = fiber;
        new.owned_head = fiber;
    }
}

/// The fiber after `cur` in a walk over the fibers that `root` owns and the ones that they own. Start with
/// `cur = root`. Null at the end.
pub fn nextOwnedFiber(root: *vmc.Fiber, cur: *vmc.Fiber) ?*vmc.Fiber {
    if (cur.owned_head) |first| return first;
    var fiber = cur;
    while (fiber != root) {
        if (fiber.owned_next) |next| return next;
        fiber = fiber.owner.?;
    }
    return null;
}

pub const CancelTarget = union(enum) {
    /// The frame keeps running: it is a destruction routine (`sema_call.CancelPad.keep`).
    keep,
    pad: [*]cy.Inst,
};

/// The cancel pad of the site at `pc` (`bytecode.PcCancelPad`), or null when the site has none.
pub fn get_cancel_pad(vm: *cy.VM, pc: [*]cy.Inst) ?CancelTarget {
    const table_idx = cy.debug.indexOfTableEntry(vm.debug_tables, pc) orelse return null;
    const entry = vm.debug_tables[table_idx];
    const table = entry.chunk.buf.cancel_table.items;
    const pc_off = pc - entry.ptr;
    const S = struct {
        fn cmp(cx: usize, o: cy.bytecode.PcCancelPad) std.math.Order {
            return std.math.order(cx, o.pc);
        }
    };
    const idx = std.sort.binarySearch(cy.bytecode.PcCancelPad, table, pc_off, S.cmp) orelse return null;
    if (table[idx].pad == cy.bytecode.PcCancelPad.keep) return .keep;
    return .{ .pad = entry.ptr + table[idx].pad };
}

const UnwindTarget = union(enum) {
    keep,
    pad: [*]cy.Inst,
    /// The pc is the start of a pad: an earlier unwind sent the frame there, and every frame under it to its own
    /// pad. Nothing is left to do from this frame down.
    unwound,
};

/// `get_cancel_pad` for a frame of a fiber that is unwound. Returns `.unwound` when `pc` is the start of a pad: a
/// return address that an earlier cancel already sent there. It happens when a `@deinit` that a pad called stops
/// again and the fiber is unwound once more. Only then is the table searched for the pad, and only once per unwind,
/// because the walk ends there.
fn get_unwind_target(vm: *cy.VM, pc: [*]cy.Inst) ?UnwindTarget {
    if (get_cancel_pad(vm, pc)) |target| {
        return switch (target) {
            .keep => .keep,
            .pad => |pad| .{ .pad = pad },
        };
    }
    const table_idx = cy.debug.indexOfTableEntry(vm.debug_tables, pc) orelse return null;
    const entry = vm.debug_tables[table_idx];
    const pc_off = pc - entry.ptr;
    for (entry.chunk.buf.cancel_table.items) |site| {
        if (site.pad == pc_off) return .unwound;
    }
    return null;
}

pub fn get_ptr_layout(vm: *cy.VM, pc: [*]cy.Inst) ?[]const cy.bytecode.PtrEntry {
    const table_idx = cy.debug.indexOfTableEntry(vm.debug_tables, pc) orelse return null;
    const entry = vm.debug_tables[table_idx];
    const table = entry.chunk.buf.ptr_table.items;
    const pc_off = pc - entry.ptr;
    const S = struct {
        fn cmp(cx: usize, o: cy.bytecode.PcPtrLayout) std.math.Order {
            if (cx == o.pc) {
                return .eq;
            }
            if (cx < o.pc) {
                return .lt;
            } else {
                return .gt;
            }
        }
    };
    const idx = std.sort.binarySearch(cy.bytecode.PcPtrLayout, table, pc_off, S.cmp) orelse return null;
    return entry.chunk.buf.ptr_layouts.items[table[idx].layout];
}

const FreeHeapResult = struct {
    num_freed: u32,
};

/// Sweep frees each heap object disregarding any dependencies. Triggered from fatal error.
/// Only critical destructors should be invoked.
pub fn freeHeapPages(t: *cy.Thread) !FreeHeapResult {
    const res = FreeHeapResult{
        .num_freed = 0,
    };

    // The threads that a `spawn` made and did not start go with the heap of the thread that made them.
    t.dropUnstarted();

    // The `Fiber` values go away with the heap without their `@deinit`.
    t.exitFibers();
    t.freeAllFibers();

    logger.tracev("Free heap pages.", .{});
    for (t.heap.heapPages.items, 0..) |page, j| {
        _ = j;
    
        var i: u32 = 0;
        while (i < page.objects.len) {
            const pobj = &page.objects[i];
            if (pobj.head.free_span.meta != cy.NullId) {
                var obj: *cy.HeapObject = @ptrCast(&pobj.data);
                if (pobj.head.free_span.meta == cy.heap.BigObjectPtrType) {
                    obj = @ptrCast(@alignCast(obj.pointer.ptr));
                }

                logger.tracev("free: {s}, rc={} {*}", .{t.heap.getType(obj.getTypeId()).name(), obj.rc(), obj});
                if (cy.Trace) {
                    if (t.heap.checkDoubleFree(obj)) {
                        var buf: [128]u8 = undefined;
                        const pc: [*]cy.Inst = @ptrFromInt(@as(usize, @intCast(t.heap.c.ctx)));
                        const msg = std.mem.print(&buf, "{*} at pc: {}({s})", .{
                            obj, t.heap.c.ctx, @tagName(pc[0].opcode()),
                        }) catch @panic("error");

                        var w = std.Io.Writer.Allocating.init(t.alloc);
                        defer w.deinit();
                        cy.debug.write_trace_at_pc(t.c.vm, &w.writer, pc, "double free", msg) catch @panic("error");
                        cy.debug.write_object_trace(t, &w.writer, obj) catch @panic("error");
                        t.c.vm.log(w.written());
                        cy.fatal();
                    }
                    t.heap.c.refCounts -= obj.rc();
                }

                t.heap.destroyObject(obj, true);
            }
            i += 1;
        }
    }

    t.heap.freeAllBuffers();

    logger.tracev("free result: num_freed={}", .{res.num_freed});
    return res;
}

// `vm.h` mirrors these offsets with padding measured per build mode. See the same check in `vm.zig`.
comptime {
    if (@offsetOf(Thread, "c") != @offsetOf(vmc.ZThread, "c") or @offsetOf(Thread, "heap") != @offsetOf(vmc.ZThread, "heap")) {
        @compileError(std.fmt.comptimePrint("ZThread padding: Zig Thread.c/heap are at {}/{}, C ZThread.c/heap are at {}/{}", .{
            @offsetOf(Thread, "c"), @offsetOf(Thread, "heap"), @offsetOf(vmc.ZThread, "c"), @offsetOf(vmc.ZThread, "heap"),
        }));
    }
}

test "thread internals." {
    try zt.eq(8, @alignOf(Thread));
    try zt.eq(@sizeOf(ThreadC), @sizeOf(vmc.Thread));

    inline for (@typeInfo(ThreadC).@"struct".field_names) |field_name| {
        try zt.eq(@offsetOf(ThreadC, field_name), @offsetOf(vmc.Thread, field_name));
    }

    // Check Zig/C structs.
    try zt.eq(@offsetOf(Thread, "c"), @offsetOf(vmc.ZThread, "c"));
    try zt.eq(@offsetOf(Thread, "heap"), @offsetOf(vmc.ZThread, "heap"));
}

/// Default `ThreadC.stack_limit` in slots: 128 MiB of `Value`s. Deep but finite recursion still fits
/// (about a million frames of 16 slots), while runaway recursion stops with a panic instead of taking the
/// host's memory (F-40). `cl_vm_set_stack_limit` changes it.
pub const default_stack_limit: usize = 16 * 1024 * 1024;

/// Mimic layout but with zig types.
pub const ThreadC = extern struct {
    id: usize,
    vm: *cy.VM,

    pc: [*]cy.Inst,
    fp: [*]cy.Value,
    fp_end: ?[*]cy.Value,

    stack_ptr: [*]cy.Value,
    stack_len: usize,
    stack_end: [*]cy.Value,
    stack_limit: usize,

    panic_payload: u64,
    /// Mirrors `panic_len` of `Thread` in `vm.h`.
    panic_len: u64,
    panic_type: u8,
    host_alloc_failed: u8,
    /// Mirrors `check_globals` of `Thread` in `vm.h`.
    check_globals: u8,

    trace: *vmc.TraceInfo,
    trace_pc: [*]cy.Inst,
    trace_fp: [*]cy.Value,

    fuel: i64,
    fuel_limit: i64,
    interrupt: *u8,
    interrupt_flag: u8,

    cur_fiber: ?*vmc.Fiber,
    fibers: ?*vmc.Fiber,
    host_depth: u32,
    /// `core.cy` `@no_suspend`, mirrored from `vm.h`.
    no_suspend: u32,
    root_has_started: bool,

    /// The places that calls, loops and locals up the stack borrow (`builtins/core.zig` `borrowMark`). An assignment to
    /// a place that overlaps one panics. `BORROW_MARK` of `vm.c` pushes a shared mark itself when no mark is exclusive
    /// and there is room, and `BORROW_END` pops the last one. `Thread` manages the memory.
    marks: [*]BorrowMark,
    marks_len: u32,
    marks_cap: u32,
    /// How many of the marks are exclusive.
    marks_ex: u32,
    next_mark: i64,

    pub fn stack(self: *ThreadC) []Value {
        return self.stack_ptr[0..self.stack_len];
    }
};

/// A place that a call, a loop or a local borrows (`ThreadC.marks`). Mirrors `BorrowMark` in `vm.h`.
pub const BorrowMark = extern struct {
    id: i64,
    addr: usize,
    size: usize,
    /// The source text of the place, a string literal of the program.
    what_ptr: [*]const u8,
    what_len: usize,
    ex: bool,
    /// Whether a local keeps the borrow (`r := &a.*[0]`), not a call or a loop.
    local: bool,
    /// Holds only while a map of the thread looks for an entry (`core.zig` `mapScans`).
    entry: bool = false,
    /// Set while the statement that made the mark checks a write through the borrow that the mark is for
    /// (`core.zig` `borrow_own`). The check passes the mark.
    own: bool = false,

    pub fn what(self: *const BorrowMark) []const u8 {
        return self.what_ptr[0..self.what_len];
    }
};

pub const Thread = struct {
    alloc: std.mem.Allocator,
    c: ThreadC,
    heap: cy.Heap,

    unwinding: bool,

    /// Records a minimal trace when walking the stack.
    /// Stack frames are then constructed from them.
    compact_trace: std.ArrayList(vmc.CompactFrame),

    stack_trace: cy.StackTrace,

    /// The host kept a reference with `cl_thread_retain` during this eval (main thread) or this thread's run
    /// (spawned thread). The objects that the reference holds are alive without a cycle, so the end of the eval or
    /// run does not look for cycles (`VM.checkCycles`, `Pool.dropThreadResult`). When the reference is still held at
    /// the next eval, the heap is not empty at its start, which skips the check there too.
    host_retained: bool = false,

    /// The number of objects on the main thread's heap when the eval started: the main locals that `persist_main`
    /// carried over and values that the host owns. When it is not zero, the end of the eval cannot tell these objects
    /// from a cycle (`VM.checkCycles`).
    objects_at_eval_start: usize = 0,

    /// The suspended fibers by the futures that they await (`fiber_wait.zig`).
    waits: std.AutoHashMapUnmanaged(*cy.heap.FutureValue, cy.fiber_wait.WaitEntry) = .empty,
    /// The futures of spawned threads in `waits`.
    shared_waits: std.ArrayList(*cy.heap.FutureValue) = .empty,
    /// The progress epoch of the worker pool at the last check of `shared_waits`.
    shared_epoch: u32 = 0,
    /// The queues of the thread's `Scope` values.
    scope_queues: ?*cy.fiber_wait.ScopeQueue = null,
    /// The threads of the queues (`ScopeQueue.threads`) that the scopes have not seen end.
    scope_threads: usize = 0,
    /// The timers of `time.after` by time (`fiber_wait.zig`). An entry of a future that was freed stays until it
    /// comes up.
    timers: cy.fiber_wait.TimerQueue = .empty,
    /// The live timers: the id of the entry in `timers` of each future and scope queue.
    timer_ids: std.AutoHashMapUnmanaged(*anyopaque, u64) = .empty,
    next_timer_id: u64 = 1,
    /// The sockets that fibers wait for, by the future that is completed when one is ready (`fiber_wait.pollFds`).
    fd_waits: std.AutoArrayHashMapUnmanaged(*cy.heap.FutureValue, cy.fiber_wait.FdWait) = .empty,
    /// The `pollfd` list of the last poll, kept for the next.
    fd_scratch: std.ArrayList(cy.fiber_wait.PollFd) = .empty,
    /// The monotonic time of the last poll of `fd_waits`.
    fd_poll_at: i64 = 0,
    /// The pipe that ends a poll of `fd_waits` when a spawned thread makes progress (`fiber_wait.wakePipe`), POSIX.
    wake_pipe: [2]i32 = .{ -1, -1 },
    /// The futures that a wait of a spawned thread collects from its fibers (`core.awaitBuf`).
    await_scratch: std.ArrayListUnmanaged(*cy.heap.FutureValue) = .empty,
    /// The state of the thread's generator for the functions of the `random` module, seeded on first use
    /// (`std/random.zig`). Each thread has its own, so spawned threads do not share one.
    rng: ?[4]u64 = null,
    /// The threads that a `spawn` of this thread made (`@new_thread`) and has not started yet (`@start_thread`).
    /// Nobody else frees them before they start (N-125).
    unstarted: std.ArrayListUnmanaged(*Thread) = .empty,

    /// The boxes that the transfers of `spawn` this thread runs have copied (`send_memo.zig`).
    send_memo: cy.send_memo.SendMemo = .{},

    /// Sends the frees of this thread's heap through `Heap.foreignFree` while a transfer runs or a thread is abandoned.
    pub fn updateSending(self: *Thread) void {
        self.heap.c.sending = @intFromBool(self.send_memo.depth() > 0 or self.send_memo.abandoned_threads.items.len > 0);
    }

    /// Abandons the thread that the current transfer sends to: it does not start, and its heap lives until the end of
    /// the VM, since this thread may hold its objects (`project_send_verify.md`).
    pub fn abandonSendTarget(self: *Thread) !void {
        const table = self.send_memo.top() orelse return;
        const dst = table.dst;
        const memo = &self.send_memo;
        try memo.abandoned_threads.ensureUnusedCapacity(self.alloc, 1);
        try memo.abandoned.ensureUnusedCapacity(self.alloc, table.foreign.count());
        try self.c.vm.addAbandonedThread(dst);
        self.startedThread(dst);
        var it = table.foreign.keyIterator();
        while (it.next()) |obj| memo.abandoned.putAssumeCapacity(obj.*, dst);
        memo.abandoned_threads.appendAssumeCapacity(dst);
        self.updateSending();
    }

    /// The marks of borrows that are alive (`ThreadC.marks`).
    pub fn borrowMarks(self: *Thread) []BorrowMark {
        return self.c.marks[0..self.c.marks_len];
    }

    pub fn pushBorrowMark(self: *Thread, m: BorrowMark) !void {
        if (self.c.marks_len == self.c.marks_cap) {
            const cap: u32 = @max(16, self.c.marks_cap * 2);
            const mem = if (self.c.marks_cap == 0)
                try self.alloc.alloc(BorrowMark, cap)
            else
                try self.alloc.realloc(self.c.marks[0..self.c.marks_cap], cap);
            self.c.marks = mem.ptr;
            self.c.marks_cap = cap;
        }
        self.c.marks[self.c.marks_len] = m;
        // Only `core.zig` `borrow_own` passes a mark, for one check. A copied mark starts checked.
        self.c.marks[self.c.marks_len].own = false;
        self.c.marks_len += 1;
        if (m.ex) self.c.marks_ex += 1;
    }

    pub fn removeBorrowMark(self: *Thread, idx: usize) void {
        const marks = self.borrowMarks();
        if (marks[idx].ex) self.c.marks_ex -= 1;
        std.mem.copyForwards(BorrowMark, marks[idx .. marks.len - 1], marks[idx + 1 ..]);
        self.c.marks_len -= 1;
    }

    pub fn clearBorrowMarks(self: *Thread) void {
        self.c.marks_len = 0;
        self.c.marks_ex = 0;
    }

    /// Leaves nothing allocated when it fails.
    pub fn init(self: *Thread, id: usize, alloc: std.mem.Allocator, vm: *cy.VM) !void {
        self.* = .{
            .heap = try cy.Heap.init(self.c.vm, self, alloc, vm.sema),
            .alloc = alloc,
            .c = .{
                .id = id,
                .vm = vm,
                .pc = undefined,
                .fp = undefined,
                .fp_end = null,
                .stack_ptr = undefined,
                .stack_len = 0,
                .stack_end = undefined,
                .stack_limit = default_stack_limit,
                .panic_payload = undefined,
                .panic_len = 0,
                .panic_type = vmc.PANIC_NONE,
                .host_alloc_failed = 0,
                .check_globals = @intFromBool(id != 0),
                .trace = undefined,
                .trace_pc = undefined,
                .trace_fp = undefined,
                .fuel = std.math.maxInt(i64),
                .fuel_limit = 0,
                .interrupt = undefined,
                .interrupt_flag = 0,
                .cur_fiber = null,
                .root_has_started = false,
                .fibers = null,
                .host_depth = 0,
                .no_suspend = 0,
                .marks = undefined,
                .marks_len = 0,
                .marks_cap = 0,
                .marks_ex = 0,
                .next_mark = 1,
            },

            .unwinding = false,

            .compact_trace = .empty,
            .stack_trace = .{},
        };

        errdefer self.heap.deinit(false);

        // Spawned threads share the main thread's flag (`new_thread`).
        self.c.interrupt = &self.c.interrupt_flag;

        // 4KB default stack size. 
        try self.stackEnsureTotalCapacityPrecise(InitStackLen);
        errdefer self.alloc.free(self.c.stack());
        self.c.fp = self.c.stack_ptr;

        if (cy.Trace) {
            self.c.trace = try alloc.create(vmc.TraceInfo);
        }
    }

    pub fn deinit(self: *Thread, reset: bool) void {
        if (reset) self.send_memo.clear(self) else self.send_memo.deinit(self);
        defer {
            // The VM frees the threads themselves (`VM.freeAbandonedThreads`).
            if (reset) {
                self.send_memo.abandoned.clearRetainingCapacity();
                self.send_memo.abandoned_threads.clearRetainingCapacity();
            } else {
                self.send_memo.abandoned.deinit(self.alloc);
                self.send_memo.abandoned_threads.deinit(self.alloc);
            }
            self.updateSending();
        }
        self.dropUnstarted();
        self.unstarted.deinit(self.alloc);
        self.unstarted = .empty;
        // A cleanup that the thread registered and did not remove stands for a value that another thread may hold:
        // a user `@send` can make a `File` or a `Trap` on this thread for the thread that it sends to. So the VM takes
        // over the cleanup and runs it at a panic of the main thread or at the end of the VM. If the cleanup stayed
        // with this thread, a panic of the next thread at the same address would run it.
        if (self != self.c.vm.main_thread) self.c.vm.disownThreadCleanups(self);
        self.free_panic();
        self.heap.deinit(reset);
        self.stack_trace.deinit(self.alloc);

        if (reset) {
            // The next program seeds from the system again.
            self.rng = null;
            self.compact_trace.clearRetainingCapacity();
            self.clearBorrowMarks();
        } else {
            self.compact_trace.deinit(self.alloc);
            if (self.c.marks_cap > 0) self.alloc.free(self.c.marks[0..self.c.marks_cap]);
            self.c.marks_cap = 0;
            self.clearBorrowMarks();
        }

        if (cy.Trace) {
            if (!reset) {
                self.alloc.destroy(self.c.trace);
            }
        }

        self.exitFibers();
        self.freeAllFibers();
        cy.fiber_wait.deinit(self, reset);

        if (!reset) {
            self.alloc.free(self.c.stack());
            self.c.stack_len = 0;
        }
    }

    /// Frees the threads that a `spawn` of this thread made and did not start: a panic or a stop of this thread came
    /// between `@new_thread` and `@start_thread`, such as a panic of an argument's `@send` (N-125). Nothing ran on
    /// them. What they hold are the arguments that `@send` made for them, and their cleanups (the handle of a `File`
    /// or a `Conn`) run now: no thread will take these values.
    pub fn dropUnstarted(self: *Thread) void {
        while (self.unstarted.pop()) |thread| {
            _ = freeHeapPages(thread) catch {};
            self.c.vm.runThreadCleanups(thread);
            thread.deinit(false);
            self.alloc.destroy(thread);
        }
    }

    /// Removes a thread that started from `unstarted`. The worker pool frees it from here on.
    pub fn startedThread(self: *Thread, thread: *Thread) void {
        const i = std.mem.lastIndexOfScalar(*Thread, self.unstarted.items, thread) orelse return;
        _ = self.unstarted.orderedRemove(i);
    }

    /// Creates a suspended fiber whose first `resume` enters `entry` (a bytecode function that returns `void`).
    /// `args` are copied to the entry frame, which is the root frame of the fiber's own stack: it sits at
    /// offset 0, so the frame walkers (`getFrame`) treat it like the main frame and stop there.
    pub fn newFiber(self: *Thread, entry: [*]cy.Inst, first_arg: Value, args: []const Value) !*vmc.Fiber {
        const len = @max(InitFiberStackLen, CallArgStart + 1 + args.len + 8);
        if (cy.MemAccount.of(self.alloc)) |acct| {
            if (!acct.fits(len * @sizeOf(Value) + @sizeOf(vmc.Fiber))) return error.OutOfMemory;
        }
        const fiber = try self.alloc.create(vmc.Fiber);
        errdefer self.alloc.destroy(fiber);
        const fstack = try self.alloc.alloc(Value, len);
        if (builtin.is_test or cy.Trace) {
            @memset(fstack, Value.initPtr(&DummyPoolObject.data));
        }
        fstack[0] = buildCallInfo(true, 0, 0);
        fstack[1] = Value{ .retPcPtr = @ptrCast(&vmc.fiber_end_code) };
        fstack[2] = Value{ .retFramePtr = fstack.ptr };
        fstack[CallArgStart] = first_arg;
        @memcpy(fstack[CallArgStart + 1..CallArgStart + 1 + args.len], args);
        fiber.* = .{
            .stack_ptr = @ptrCast(fstack.ptr),
            .stack_len = fstack.len,
            .pc = @ptrCast(entry),
            .fp = @ptrCast(fstack.ptr),
            .prev_stack_ptr = null,
            .prev_stack_len = 0,
            .prev_fp = null,
            .prev_pc = null,
            .prev_fiber = null,
            .list_prev = null,
            .list_next = self.c.fibers,
            .host_depth = 0,
            .no_suspend = 0,
            .prev_dst = 0,
            .state = vmc.FIBER_SUSPENDED,
            .started = false,
            .cancelled = false,
            .await_single = null,
            .await_ptr = null,
            .await_len = 0,
            .await_owned = false,
            .await_fibers = false,
            .has_started = false,
            .await_yielded = false,
            .owner = null,
            .owned_head = null,
            .owned_prev = null,
            .owned_next = null,
            .wait_registered = false,
            .parked = false,
            .queued = false,
            .scope = null,
            .scope_prev = null,
            .scope_next = null,
            .ready_prev = null,
            .ready_next = null,
            .waiting_in = null,
        };
        if (self.c.fibers) |head| {
            head.list_prev = fiber;
        }
        self.c.fibers = fiber;
        if (self.c.cur_fiber) |cur| {
            cur.*.has_started = true;
        } else {
            self.c.root_has_started = true;
        }
        return fiber;
    }

    /// Prepares a suspended fiber to end without running the rest of its code: every frame is sent to the
    /// cancel pad of the site it is at, which destructs the frame's locals and returns. The next `resume`
    /// then runs the pads from the top frame down to the entry frame and the fiber is done.
    /// Returns false and changes nothing when the fiber cannot be unwound this way: it is not suspended, or a
    /// frame has no pad.
    /// A fiber that stopped again in a `@deinit` that a pad called is unwound again. The call sites inside the pads
    /// are `.keep`, and the walk ends at the first frame that already returns to a pad (`.unwound`). So the frames of
    /// a fiber are walked once however often it stops again.
    pub fn unwindFiber(self: *Thread, fiber: *vmc.Fiber) bool {
        if (fiber.state != vmc.FIBER_SUSPENDED or !fiber.started) return false;
        const fstack_ptr: [*]Value = @ptrCast(@alignCast(fiber.stack_ptr));
        const fstack = fstack_ptr[0..fiber.stack_len];
        const top_pc: [*]cy.Inst = @ptrCast(fiber.pc orelse return false);
        const top_fp = getStackOffset(fstack_ptr, @ptrCast(@alignCast(fiber.fp)));

        // First pass: every frame needs a pad.
        var pc = top_pc;
        var fp = top_fp;
        while (true) {
            const target = get_unwind_target(self.c.vm, pc) orelse return false;
            if (target == .unwound or fp == 0) break;
            const frame = getFrame(self, fstack, fp, pc);
            // A generator body (`.gen`) returns through `RET_Y` to the address in the same slot.
            if (frame.frame_type() != .vm and frame.frame_type() != .gen) return false;
            const prev = frame.prev_context();
            pc = prev.pc orelse return false;
            fp = getStackOffset(fstack_ptr, prev.fp);
        }

        // Second pass: the top frame continues at its pad, and each frame returns to the pad of its caller.
        // A frame of a destruction routine has no pad (`.keep`): it finishes destructing, then returns to the pad
        // of its own caller.
        pc = top_pc;
        fp = top_fp;
        switch (get_unwind_target(self.c.vm, pc).?) {
            .keep => {},
            .pad => |pad| fiber.pc = @ptrCast(pad),
            // Unwound, and not resumed since.
            .unwound => return true,
        }
        while (fp != 0) {
            const frame = getFrame(self, fstack, fp, pc);
            const prev = frame.prev_context();
            const base = frame.base.?;
            switch (get_unwind_target(self.c.vm, prev.pc.?).?) {
                .unwound => break,
                .keep => {},
                .pad => |pad| {
                    base[1] = Value{ .retPcPtr = @ptrCast(pad) };
                    // The return address is no call site anymore.
                    base[0].call_info.call_inst_off = 0;
                },
            }
            pc = prev.pc.?;
            fp = getStackOffset(fstack_ptr, prev.fp);
        }
        // A `Scope` that a pad destructs cancels its fibers instead of joining them (`@fiber_cancelled`).
        fiber.cancelled = true;
        return true;
    }

    /// Frees a fiber that is not running.
    pub fn freeFiber(self: *Thread, fiber: *vmc.Fiber) void {
        cy.fiber_wait.forgetFiber(self, fiber);
        // The fibers that it owned have no owner until one resumes them.
        setFiberOwner(fiber, null);
        while (fiber.owned_head) |owned| setFiberOwner(owned, null);
        if (fiber.list_prev) |prev| {
            prev.*.list_next = fiber.list_next;
        } else {
            self.c.fibers = fiber.list_next;
        }
        if (fiber.list_next) |next| {
            next.*.list_prev = fiber.list_prev;
        }
        if (fiber.await_owned) {
            // The list of a `Future.wait_any` that is not resumed anymore. The references are not given back:
            // a fiber is freed in this state after a panic or with the thread, when its heap is gone.
            const list: [*]*cy.heap.FutureValue = @ptrCast(@alignCast(fiber.await_ptr));
            self.alloc.free(list[0..fiber.await_len]);
        }
        const fstack: [*]Value = @ptrCast(@alignCast(fiber.stack_ptr));
        self.alloc.free(fstack[0..fiber.stack_len]);
        self.alloc.destroy(fiber);
    }

    /// Leaves every running fiber and puts the thread back on its root stack. For a panic or an interrupt
    /// that ends the eval while a fiber runs. The fibers are left as `done`: their frames are abandoned.
    pub fn exitFibers(self: *Thread) void {
        self.exitFibersTo(null);
    }

    /// Leaves the running fibers up to `stop`, which keeps running: a fiber that resumed them, or null for the
    /// thread's root context. The fibers left are done.
    pub fn exitFibersTo(self: *Thread, stop: ?*vmc.Fiber) void {
        var cur = self.c.cur_fiber;
        while (cur != stop) {
            const fiber = cur.?;
            fiber.stack_ptr = @ptrCast(self.c.stack_ptr);
            fiber.stack_len = self.c.stack_len;
            fiber.state = vmc.FIBER_DONE;
            self.c.stack_ptr = @ptrCast(@alignCast(fiber.prev_stack_ptr));
            self.c.stack_len = fiber.prev_stack_len;
            self.c.stack_end = self.c.stack_ptr + self.c.stack_len;
            self.c.fp = @ptrCast(@alignCast(fiber.prev_fp));
            self.c.pc = @ptrCast(fiber.prev_pc);
            cur = fiber.prev_fiber;
        }
        self.c.cur_fiber = stop;
    }

    /// Frees every fiber of the thread. The `Fiber` values that own them are gone without their `@deinit`
    /// (heap sweep after a panic, teardown).
    pub fn freeAllFibers(self: *Thread) void {
        std.debug.assert(self.c.cur_fiber == null);
        while (self.c.fibers) |fiber| {
            self.freeFiber(fiber);
        }
        cy.fiber_wait.freeAllQueues(self);
    }

    pub fn checkGlobalRC(self: *cy.Thread) !void {
        const rc = getGlobalRC(self);
        if (rc != 0) {
            std.debug.print("unreleased refcount: {}\n", .{rc});
            c.thread_dump_live_objects(@ptrCast(self));

            // var iter = cy.vm.traceObjRetains.iterator();
            // while (iter.next()) |e| {
            //     const msg = std.mem.print(&cy.tempBuf, "pc={} retains={}", .{e.key_ptr.*, e.value_ptr.*}) catch cy.fatal();
            //     cy.debug.printTraceAtPc(vm, e.key_ptr.*, "retain", msg) catch cy.fatal();
            // }

            return error.UnreleasedReferences;
        }
    }

    pub fn getGlobalRC(t: *const cy.Thread) usize {
        if (cy.Trace) {
            return t.heap.c.refCounts;
        } else {
            cy.panic("Enable Trace.");
        }
    }

    /// Assumes `func` is a FuncPtr value.
    /// Assumes arguments have correct types that match the function's parameters.
    pub fn callFunc(self: *Thread, ret_: [*]Value, ret_size: u16, func_ptr: Value, args: []const Value) ![*]Value {
        const fpOff = getStackOffset(self.c.stack_ptr, ret_);

        // Since the compiler isn't aware of a re-entry call, it cannot predetermine the stack size required
        // for the arguments.
        try ensureTotalStackCapacity(self, fpOff + CallArgStart + args.len);

        // Copy callee + args to a new blank frame.
        @memcpy(ret_[ret_size+CallArgStart..ret_size+CallArgStart+args.len], args);

        return self.callFunc2(ret_, ret_size, func_ptr);
    }

    pub fn callFunc2(self: *Thread, ret_: [*]Value, ret_size: u16, func_ptr: Value) ![*]Value {
        return self.callFunc3(ret_, ret_size, func_ptr, true);
    }

    /// With `handle_panic` false, a panic or a stop of the VM function returns before it unwinds: the context is
    /// left at the panic and the heap is not freed (`host_call_func`).
    pub fn callFunc3(self: *Thread, ret_: [*]Value, ret_size: u16, func_ptr: Value, handle_panic: bool) ![*]Value {
        // Save context to restore afterwards.
        // In particular, `fp_end` is altered by host functions by invoking `param()` to consume parameters.
        // Without a restore, the stack can continue to grow without bounds. 
        // Also preserve the stack offset since the stack could have been relocated.
        const cur_pc: [*]cy.Inst = @ptrCast(self.c.pc);
        const fp_save: usize = self.c.fp - self.c.stack_ptr;
        const fp_end_save: usize = self.c.fp_end.? - self.c.stack_ptr;

        // Stack may have been relocated after the call.
        const ret_off = ret_ - self.c.stack_ptr;

        // This is similar to `callSym` except it does not patch any bytecode.
        const host_func = (func_ptr.val >> 63) != 0;
        if (host_func) {
            self.enterHostFrame(ret_ + ret_size, cur_pc, ret_ + ret_size);
            const ptr: vmc.HostFn = @ptrFromInt(@as(usize, @truncate(func_ptr.val & ~(@as(u64, 1) << 63))));
            const res = self.hostCallResult(ptr.?(@ptrCast(self)));
            if (res != 0) {
                return error.Panic;
            }

            // Restore context upon success.
            self.c.pc = @ptrCast(cur_pc);
            self.c.fp = self.c.stack_ptr + fp_save;
            self.c.fp_end = self.c.stack_ptr + fp_end_save;
        } else {
            var end = [1]cy.Inst{.initOpCode(.end)};
            ret_[ret_size] = buildCallInfo(false, 0, 0);
            ret_[ret_size + 1] = Value{ .retPcPtr = &end };
            ret_[ret_size + 2] = Value{ .retFramePtr = self.c.fp };

            // Load context.
            const ptr: [*]cy.Inst = @ptrFromInt(@as(usize, @truncate(func_ptr.val)));
            self.c.pc = ptr;
            self.c.fp = ret_ + ret_size;

            // A panic inside can leave the fibers (`exitFibers`), so the depth is restored, not decremented.
            const host_depth = self.c.host_depth;
            self.c.host_depth = host_depth + 1;
            defer self.c.host_depth = host_depth;
            try exec_auto(self, handle_panic);

            // Restore context upon success.
            self.c.pc = @ptrCast(cur_pc);
            self.c.fp = self.c.stack_ptr + fp_save;
            self.c.fp_end = self.c.stack_ptr + fp_end_save;
        }
        return self.c.stack_ptr + ret_off;
    }

    pub fn getFiberContext(self: *const cy.Thread) PcFpOff {
        return .{
            .pc = self.c.pc,
            .fp = getStackOffset(self.c.stack_ptr, self.c.fp),
        };
    }

    pub fn getTraceFiberContext(self: *const cy.Thread) PcFpOff {
        return .{
            .pc = @ptrCast(self.c.trace_pc),
            .fp = getStackOffset(@ptrCast(self.c.stack_ptr), @ptrCast(self.c.trace_fp)),
        };
    }

    fn panic(self: *Thread, msg: []const u8) error{Panic, OutOfMemory} {
        @branchHint(.cold);
        const dupe = try self.alloc.dupe(u8, msg);
        self.setPanicMsg(dupe);
        logger.tracev("{s}", .{dupe});
        return error.Panic;
    }

    fn panicFmt(self: *Thread, format: []const u8, args: []const fmt.FmtValue) error{Panic} {
        @branchHint(.cold);
        const msg = fmt.allocFormat(self.alloc, format, args) catch |err| {
            if (err == error.OutOfMemory) {
                self.c.curFiber.panicType = vmc.PANIC_INFLIGHT_OOM;
                return error.Panic;
            } else {
                cy.panic("unexpected");
            }
        };
        self.setPanicMsg(msg);
        logger.tracev("{s}", .{msg});
        return error.Panic;
    }

    pub fn handleExecResult(self: *Thread, res: vmc.ResultCode) !void {
        logger.tracev("handle exec error: {}", .{res});
        if (res == vmc.RES_PANIC) {
            try handleInterrupt(self);
        } else if (res == vmc.RES_UNKNOWN) {
            logger.tracev("Unknown error code.", .{});
            try handleInterrupt(self);
        }
    }

    /// If successful, execution should continue.
    pub fn handleInterrupt(self: *Thread) !void {
        if (self == self.c.vm.main_thread) {
            // Spawned threads can write to the main heap (their futures), so stop them before it is freed.
            self.c.vm.stopSpawnedThreads();
        }
        if (self.unwinding) {
            // Abort.
            std.debug.panic("Panic during unwinding. TODO: Abort.", .{});
        } else {
            self.unwinding = true;
        }
        // Also after an error: a host that uses the VM again would abort at its next panic (N-143).
        defer self.unwinding = false;
        try @call(.never_inline, cy.thread.panic, .{ self, Value.initRaw(self.c.panic_payload) });
        return error.Panic;
    }

    /// Unwinds like a panic, with the stop reason as the message, but reports `error.Interrupted`.
    fn handleStop(self: *Thread, handle_panic: bool) !void {
        const msg = if (@atomicLoad(u8, self.c.interrupt, .acquire) == 1) "Interrupted." else "Out of fuel.";
        _ = self.ret_panic(msg);
        // The request is handled, so it is cleared: host calls into the VM after this eval should not stop at once.
        // A VM function that a host function called (a C callback) leaves the request set for the VM below the host
        // call, which stops at its next check (`host_call_func`).
        defer if (self == self.c.vm.main_thread and self.c.host_depth == 0) @atomicStore(u8, self.c.interrupt, 0, .release);
        if (handle_panic) {
            handleInterrupt(self) catch |err| {
                if (err == error.Panic) return error.Interrupted;
                return err;
            };
        }
        return error.Interrupted;
    }

    /// Prepares a new eval: clears an earlier interrupt and refills the fuel.
    pub fn resetStop(self: *Thread) void {
        @atomicStore(u8, self.c.interrupt, 0, .release);
        self.resetFuel();
    }

    pub fn resetFuel(self: *Thread) void {
        self.c.fuel = if (self.c.fuel_limit > 0) self.c.fuel_limit else std.math.maxInt(i64);
    }

    /// To reduce the amount of code inlined in the hot loop, handle StackOverflow at the top and resume execution.
    /// This is also the entry way for native code to call into the VM, assuming pc, framePtr, and virtual registers are already set.
    pub fn exec_auto(self: *Thread, handle_panic: bool) error{OutOfMemory, Panic, Interrupted, NoDebugSym, Unexpected, Await, End}!void {
        logger.tracev("begin eval loop", .{});

        if (comptime build_config.vmEngine == .zig) {
            return error.Unsupported;
        } else if (comptime build_config.vmEngine == .c) {
            // A thread that waits runs queued spawned threads itself (`Future.await`). Their C glue finds the
            // thread with `cur_thread`, so `cur_thread` is set back to the waiter when the inner thread is done.
            // Otherwise a later C callback of the waiter would use the spawned thread's state.
            const prev_thread = vmc.cur_thread;
            vmc.cur_thread = @ptrCast(self);
            defer vmc.cur_thread = prev_thread;
            while (true) {
                const res = vmc.execBytecode(@ptrCast(self));

                if (res == vmc.RES_SUCCESS) {
                    break;
                }

                if (res == vmc.RES_AWAIT) {
                    return error.Await;
                }

                if (res == vmc.RES_STACK_OVERFLOW) {
                    try @call(.never_inline, cy.Thread.growStackAuto, .{self, handle_panic});
                    continue;
                }

                if (res == vmc.RES_INTERRUPT) {
                    try @call(.never_inline, handleStop, .{self, handle_panic});
                }

                if (handle_panic) {
                    try @call(.never_inline, handleExecResult, .{self, res});
                } else {
                    return error.Panic;
                }
            }
        } else {
            @compileError("Unsupported engine.");
        }
    }

    pub fn getByte(self: *Thread, idx: u32) u8 {
        return self.getValue(idx).asByte();
    }

    pub fn getI8(self: *Thread, idx: u32) i8 {
        return self.getValue(idx).asI8();
    }

    pub fn getU8(self: *Thread, idx: u32) u8 {
        return self.getValue(idx).asU8();
    }

    pub fn getU16(self: *Thread, idx: u32) u16 {
        return self.getValue(idx).asU16();
    }

    pub fn getI16(self: *Thread, idx: u32) i16 {
        return self.getValue(idx).asI16();
    }

    pub fn getI32(self: *Thread, idx: u32) i32 {
        return self.c.fp[CallArgStart + idx].asI32();
    }

    pub fn getInt(self: *Thread, idx: u32) i64 {
        return self.getValue(idx).asInt();
    }

    pub fn getR64(self: *Thread, idx: u32) u64 {
        return self.getValue(idx).val;
    }

    pub fn setInt(self: *Thread, idx: u32, i: i64) void {
        self.c.fp[CallArgStart + idx] = Value.initInt(i);
    }    

    pub fn ret(self: *Thread, comptime Ret: type) *Ret {
        return @ptrCast(@alignCast(self.ret_sized(@sizeOf(Ret))));
    }

    pub fn ret_sized(self: *Thread, byte_size: usize) *anyopaque {
        const reg_size = (byte_size + 7) >> 3;
        // Need to advance `fp_end` so that an extern calling back knows where push a new frame.
        self.c.fp_end = self.c.fp + 4;
        return self.c.fp - reg_size;
    }

    pub fn param_sized(self: *Thread, byte_size: usize) []Value {
        const res = @as([*]Value, @ptrCast(self.c.fp_end));
        const reg_size = (byte_size + 7) >> 3;
        self.c.fp_end = self.c.fp_end.? + reg_size;
        return res[0..reg_size];
    }

    pub fn param(self: *Thread, comptime A: type) A {
        const res = @as(*A, @ptrCast(self.c.fp_end)).*;
        const arg_size = (@sizeOf(A) + 7) >> 3;
        self.c.fp_end = self.c.fp_end.? + arg_size;
        return res;
    }

    pub fn getPtr(self: *Thread, comptime Ptr: type, idx: u32) Ptr {
        return self.getValue(idx).asPtr(Ptr);
    }

    pub fn getAnyPtr(self: *Thread, idx: u32) ?*anyopaque {
        return self.getValue(idx).asAnyPtr();
    }

    pub fn getFloat(self: *Thread, idx: u32) f64 {
        return self.getValue(idx).asF64();
    }

    pub fn getF32(self: *Thread, idx: u32) f32 {
        return self.getValue(idx).asF32();
    }

    pub fn getString(self: *Thread, idx: u32) []const u8 {
        return self.getValue(idx).asString();
    }

    pub fn getBool(self: *Thread, idx: u32) bool {
        return self.getValue(idx).asBool();
    }

    pub fn setBool(self: *Thread, idx: u32, b: bool) void {
        self.c.fp[CallArgStart + idx] = Value.initBool(b);
    }    

    pub fn getSymbol(self: *Thread, idx: u32) u64 {
        return self.getValue(idx).asSymbol();
    }

    pub fn setSymbol(self: *Thread, idx: u32, id: u64) void {
        self.c.fp[CallArgStart + idx] = Value.initSymbol(id);
    }    

    /// This can be used to get boxed values.
    pub fn getValue(self: *Thread, idx: u32) Value {
        return self.c.fp[CallArgStart + idx];
    }

    pub fn callUnion(self: *Thread, callee: Value, args: []const Value) !cy.Value {
        {
            return error.TODO;
        }
        const ret_ = self.getNewCallFuncRet();
        if (ret_ == 0) {
            self.c.framePtr = self.c.stack;
        }

        const cur_pc = self.c.pc;
        const cur_fp = self.c.framePtr;

        // Copy callee + args to a new blank frame.
        @memcpy(cur_fp[ret_+CallArgStart..ret_+CallArgStart+args.len], args);

        const func = callee.asPtr(*cy.heap.Func);
        switch (func.kind) {
            .pinned_closure,
            .closure => {
                if (@intFromPtr(cur_fp + ret_ + func.stack_size) >= @intFromPtr(self.c.stackEndPtr)) {
                    return error.StackOverflow;
                }

                const new_fp = cur_fp + ret_;
                // Copy closure to local.
                new_fp[1] = buildCallInfo(false, 0, @intCast(func.stack_size));
                new_fp[2] = Value{ .retPcPtr = cur_pc };
                new_fp[3] = Value{ .retFramePtr = cur_fp };
                new_fp[4] = callee;

                self.c.pc = func.data.closure.pc;
                self.c.framePtr = new_fp;
            },
            .bc => {
                if (@intFromPtr(cur_fp + ret_ + func.stack_size) >= @intFromPtr(self.c.stackEndPtr)) {
                    return error.StackOverflow;
                }

                const new_fp = cur_fp + ret_;
                new_fp[1] = buildCallInfo(false, 0, @intCast(func.stack_size));
                new_fp[2] = Value{ .retPcPtr = cur_pc };
                new_fp[3] = Value{ .retFramePtr = cur_fp };

                self.c.pc = func.data.bc.pc;
                self.c.framePtr = new_fp;
            },
            .host => {
                self.c.pc = cur_pc;
                self.c.framePtr = cur_fp + ret_;
                cur_fp[ret_ + 1] = buildHostCallInfo(false);
                cur_fp[ret_ + 2] = Value{ .retPcPtr = cur_pc };
                cur_fp[ret_ + 3] = Value{ .retFramePtr = cur_fp };
                const res = Value{ .val = @bitCast(func.data.host.ptr.?(@ptrCast(self))) };
                if (res.isInterrupt()) {
                    return error.Panic;
                }
                return @bitCast(res);
            },
        }

        self.main_thread.evalLoopGrowStack(false) catch |err| {
            if (err == error.Await) {
                return error.Await;
            } else if (err == error.Panic) {
                return error.Panic;
            } else {
                @panic("Unsupported result code.");
            }
        };
        // Restore context upon success.
        self.c.pc = cur_pc;
        self.c.framePtr = cur_fp;
        return cur_fp[ret];
    }

    /// Sets up the frame of a host function call at `frame` and makes it the current frame. `fp_end` points at the
    /// first parameter, so a host function can read its parameters before or after it takes the return slot
    /// (`cl_thread_ret` sets the same). `vm.c` `CALL_HOST` does the same for a direct call.
    inline fn enterHostFrame(self: *Thread, frame: [*]Value, ret_pc: [*]cy.Inst, ret_fp: [*]Value) void {
        frame[0] = buildHostCallInfo(false);
        frame[1] = Value{ .retPcPtr = ret_pc };
        frame[2] = Value{ .retFramePtr = ret_fp };
        self.c.fp = @ptrCast(frame);
        self.c.fp_end = @ptrCast(frame + CallArgStart);
    }

    pub fn callPtrInst(self: *Thread, pc: [*]cy.Inst, fp: [*]Value, base: u16) !PcFp {
        const base_ptr = fp + base;
        const callee = base_ptr[3];
        const addr: usize = @intCast(callee.val & ~(@as(u64, 1) << 63));
        const ptr: *anyopaque = @ptrFromInt(addr);
        const host_func = (callee.val >> 63) != 0;
        if (host_func) {
            self.c.pc = @ptrCast(pc);
            self.enterHostFrame(base_ptr, pc, fp);
            const fp_off = fp - self.c.stack_ptr;
            const host_fn: vmc.HostFn = @ptrCast(@alignCast(ptr));
            const res: c.Ret = self.hostCallResult(host_fn.?(@ptrCast(self)));
            if (res != 0) {
                return error.Panic;
            }
            // The host function can run the VM again, which can move the stack (N-77).
            return PcFp{
                .pc = pc + cy.bytecode.CallPtrInstLen,
                .fp = self.c.stack_ptr + fp_off,
            };
        } else {
            base_ptr[0] = buildCallInfo(true, cy.bytecode.CallPtrInstLen, 0);
            base_ptr[1] = Value{ .retPcPtr = pc + cy.bytecode.CallPtrInstLen };
            base_ptr[2] = Value{ .retFramePtr = fp };
            return PcFp{
                .pc = @ptrCast(@alignCast(ptr)),
                .fp = base_ptr,
            };
        }
    }

    pub fn callTraitSymInst(
        self: *Thread, pc: [*]cy.Inst, fp: [*]Value, func_ptr: *anyopaque, host_func: bool, base: u16,
    ) !PcFp {
        if (host_func) {
            // // Optimize.
            // pc[0] = cy.Inst.initOpCode(.call_host_ic);
            // @as(*align(1) u48, @ptrCast(pc + 4)).* = @intCast(@intFromPtr(func.data.host_func));

            self.c.pc = @ptrCast(pc);
            self.enterHostFrame(fp + base, pc, fp);
            const fp_off = fp - self.c.stack_ptr;

            const ptr: vmc.HostFn = @ptrCast(@alignCast(func_ptr));
            const res: c.Ret = self.hostCallResult(@bitCast(ptr.?(@ptrCast(self))));
            if (res != 0) {
                return error.Panic;
            }
            return PcFp{
                .pc = pc + cy.bytecode.CallTraitInstLen,
                .fp = self.c.stack_ptr + fp_off,
            };
        } else {
            // // Optimize.
            // pc[0] = cy.Inst.initOpCode(.call_ic);
            // pc[10] = cy.Inst{ .val = @intCast(func.data.func.stackSize) };
            // @as(*align(1) u48, @ptrCast(pc + 4)).* = @intCast(@intFromPtr(func.data.func.pc));

            const base_ptr = fp + base;
            base_ptr[0] = buildCallInfo(true, cy.bytecode.CallTraitInstLen, 0);
            base_ptr[1] = Value{ .retPcPtr = pc + cy.bytecode.CallTraitInstLen };
            base_ptr[2] = Value{ .retFramePtr = fp };
            return PcFp{
                .pc = @ptrCast(@alignCast(func_ptr)),
                .fp = base_ptr,
            };
        }
    }

    pub fn callUnionInst(self: *Thread, pc: [*]cy.Inst, fp: [*]Value, base: u16) !PcFp {
        const base_ptr = fp + base;
        const callee = base_ptr[3];
        const func = callee.asPtr(*cy.heap.Func);
        switch (func.kind) {
            .pinned_closure,
            .closure => {
                // Copy closure to local.
                base_ptr[0] = buildCallInfo(true, cy.bytecode.CallUnionInstLen, 0);
                base_ptr[1] = Value{ .retPcPtr = pc + cy.bytecode.CallUnionInstLen };
                base_ptr[2] = Value{ .retFramePtr = fp };
                return PcFp{
                    .pc = func.data.closure.pc,
                    .fp = base_ptr,
                };
            },
            .bc => {
                base_ptr[0] = buildCallInfo(true, cy.bytecode.CallUnionInstLen, 0);
                base_ptr[1] = Value{ .retPcPtr = pc + cy.bytecode.CallUnionInstLen };
                base_ptr[2] = Value{ .retFramePtr = fp };
                return PcFp{
                    .pc = func.data.bc.pc,
                    .fp = base_ptr,
                };
            },
            .host => {
                self.c.pc = @ptrCast(pc);
                self.enterHostFrame(fp + base, pc, fp);
                const fp_off = fp - self.c.stack_ptr;
                const res: c.Ret = self.hostCallResult(@bitCast(func.data.host.ptr.?(@ptrCast(self))));
                if (res != 0) {
                    return error.Panic;
                }
                return PcFp{
                    .pc = pc + cy.bytecode.CallUnionInstLen,
                    .fp = self.c.stack_ptr + fp_off,
                };
            },
        }
    }

    /// Panics with `msg`, which `alloc` of the thread allocated. `free_panic` frees it.
    pub fn setPanicMsg(self: *Thread, msg: []const u8) void {
        self.c.panic_payload = @intFromPtr(msg.ptr);
        self.c.panic_len = msg.len;
        self.c.panic_type = vmc.PANIC_MSG;
    }

    /// Panics with `msg`, a constant that is not freed.
    pub fn setPanicStaticMsg(self: *Thread, msg: []const u8) void {
        self.c.panic_payload = @intFromPtr(msg.ptr);
        self.c.panic_len = msg.len;
        self.c.panic_type = vmc.PANIC_STATIC_MSG;
    }

    fn panicBytes(self: *const Thread) []const u8 {
        const ptr: [*]const u8 = @ptrFromInt(@as(usize, @intCast(self.c.panic_payload)));
        return ptr[0..@intCast(self.c.panic_len)];
    }

    /// The current panic message, when the panic carries one.
    pub fn panic_msg(self: *const Thread) ?[]const u8 {
        const panicT: PanicType = @fromBackingInt(@intCast(self.c.panic_type));
        if (panicT != .msg) return null;
        return self.panicBytes();
    }

    /// The message of the panic, also one that is a constant and not allocated (`ret_panic`, such as a division by
    /// zero). Unlike that of `panic_msg` it must not be freed.
    pub fn panic_text(self: *const Thread) ?[]const u8 {
        const panicT: PanicType = @fromBackingInt(@intCast(self.c.panic_type));
        if (panicT == .inflightOom) return "OutOfMemory";
        if (panicT != .msg and panicT != .staticMsg) return null;
        return self.panicBytes();
    }

    /// Frees the message of the panic and forgets the panic, so that a `deinit` after a reset does not free the
    /// message again.
    pub fn free_panic(self: *Thread) void {
        if (self.panic_msg()) |msg| {
            self.alloc.free(msg);
        }
        self.c.panic_type = vmc.PANIC_NONE;
    }

    pub fn ret_panic_fmt(self: *cy.Thread, format: []const u8, args: []const fmt.FmtValue) c.Ret {
        @branchHint(.cold);
        const msg = fmt.allocFormat(self.alloc, format, args) catch return self.ret_panic_no_msg();
        self.setPanicMsg(msg);
        return c.RetInterrupt;
    }

    /// The result of a host function, checked after it returns: when a value-creating C API function failed to
    /// allocate during the call (`host_alloc_failed`), the call ends with `panic: OutOfMemory`, unless the host
    /// already returned a panic of its own (`cl_thread_ret_panic`).
    pub fn hostCallResult(self: *cy.Thread, res: c.Ret) c.Ret {
        if (self.c.host_alloc_failed == 0) return res;
        self.c.host_alloc_failed = 0;
        if (res == c.RetInterrupt) return res;
        return self.ret_panic_no_msg();
    }

    /// Records that a value-creating C API function could not allocate. See `hostCallResult`.
    pub fn hostAllocFailed(self: *cy.Thread) void {
        self.c.host_alloc_failed = 1;
    }

    /// Panics with the static message `OutOfMemory`, which needs no memory: when there is no memory for the message of
    /// a panic, which it masks, or when a C API function could not allocate (`hostCallResult`).
    fn ret_panic_no_msg(self: *cy.Thread) c.Ret {
        const msg: []const u8 = "OutOfMemory";
        self.setPanicStaticMsg(msg);
        return c.RetInterrupt;
    }

    pub fn ret_panic(self: *cy.Thread, msg: []const u8) c.Ret {
        @branchHint(.cold);
        const dupe = self.alloc.dupe(u8, msg) catch return self.ret_panic_no_msg();
        self.setPanicMsg(dupe);
        return c.RetInterrupt;
    }

    /// Shrinks the stack of the thread back to its initial length. The thread must have unwound to its base and its
    /// frames must be dead, which holds for the main thread after an eval that panicked or was stopped. Without this
    /// the stack of a deep recursion would keep counting against the memory limit in every later eval.
    pub fn resetStack(self: *cy.Thread) void {
        if (self.c.stack_len <= InitStackLen) return;
        const new_stack = self.alloc.realloc(self.c.stack(), InitStackLen) catch return;
        self.c.stack_ptr = new_stack.ptr;
        self.c.stack_len = new_stack.len;
        self.c.stack_end = self.c.stack_ptr + new_stack.len;
        self.c.fp = self.c.stack_ptr;
    }

    pub inline fn stackEnsureTotalCapacity(self: *cy.Thread, newCap: usize) !void {
        if (newCap > self.c.stack_len) {
            try stackGrowTotalCapacity(self, newCap);
        }
    }

    pub fn stackEnsureTotalCapacityPrecise(self: *cy.Thread, newCap: usize) !void {
        if (newCap > self.c.stack_len) {
            try stackGrowTotalCapacityPrecise(self, newCap);
        }
    }

    pub fn stackGrowTotalCapacity(self: *cy.Thread, newCap: usize) !void {
        var betterCap = self.c.stack_len;
        while (true) {
            betterCap +|= betterCap / 2 + 8;
            if (betterCap >= newCap) {
                break;
            }
        }
        try stackGrowTotalCapacityPrecise(self, betterCap);
    }

    pub fn stackGrowTotalCapacityPrecise(self: *cy.Thread, newCap: usize) !void {
        if (self.alloc.resize(self.c.stack(), newCap)) {
            self.c.stack_len = newCap;
            self.c.stack_end = self.c.stack_ptr + newCap;
        } else {
            const new_stack = try self.alloc.realloc(self.c.stack(), newCap);
            self.c.stack_ptr = new_stack.ptr;
            self.c.stack_len = new_stack.len;
            self.c.stack_end = self.c.stack_ptr + newCap;

            if (builtin.is_test or cy.Trace) {
                // Fill the stack with null heap objects to surface undefined access better.
                @memset(self.c.stack(), Value.initPtr(&DummyPoolObject.data));
            }
        }
    }

    // Performs stackGrowTotalCapacityPrecise in addition to patching the frame pointers.
    // Stops at `stack_limit` with a `Stack overflow.` panic (F-40).
    pub fn growStackAuto(self: *Thread, handle_panic: bool) !void {
        @branchHint(.cold);
        if (self.c.stack_len >= self.c.stack_limit) {
            var buf: [96]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "Stack overflow. The stack limit is {} bytes.", .{self.c.stack_limit * @sizeOf(Value)}) catch unreachable;
            return self.stack_panic(handle_panic, msg);
        }
        // Grow by 50% with minimum of 16.
        var growSize = self.c.stack_len / 2;
        if (growSize < 16) {
            growSize = 16;
        }
        var newCap = self.c.stack_len + growSize;
        if (newCap > self.c.stack_limit) {
            newCap = self.c.stack_limit;
        }
        if (cy.MemAccount.of(self.alloc)) |acct| {
            // The stack counts against the memory limit of the VM like the heap does.
            if (!acct.fits((newCap - self.c.stack_len) * @sizeOf(Value))) {
                return self.stack_panic(handle_panic, "OutOfMemory");
            }
        }
        logger.tracev("grow stack to size={}", .{newCap});
        self.growStackPrecise(newCap) catch |err| switch (err) {
            // Nothing was changed. The frame is abandoned like any other that does not fit.
            error.OutOfMemory => return self.stack_panic(handle_panic, "OutOfMemory"),
        };
    }

    /// Panics with `msg` because the current frame does not fit in the stack: the stack is at `stack_limit`, or growing
    /// it would pass the memory limit. Unwinds like a panic.
    /// At `CHK_STK` the callee frame has no debug symbol yet (its first failable instruction has not run), so the
    /// panic is attributed to the call site: `pc` and `fp` are moved to the caller's context. `GEN_NEXT` / `GEN_END`
    /// are failable instructions in the caller and are left alone.
    fn stack_panic(self: *Thread, handle_panic: bool, msg: []const u8) !void {
        @branchHint(.cold);
        if (self.c.pc[0].opcode() == .chk_stk) {
            const fp_off = getStackOffset(self.c.stack_ptr, self.c.fp);
            const frame = getFrame(self, self.c.stack(), fp_off, self.c.pc);
            if (frame.frame_type() != .init) {
                var prev = frame.prev_context();
                if (prev.pc == null) {
                    // The entry of a C callback (`callFunc2`): its caller is the host frame, which has no pc. The
                    // panic goes to the call of the C function.
                    const host = getFrame(self, self.c.stack(), getStackOffset(self.c.stack_ptr, prev.fp), null);
                    prev = host.prev_context();
                }
                self.c.pc = prev.pc.?;
                self.c.fp = prev.fp;
            }
        }
        _ = self.ret_panic(msg);
        if (handle_panic) {
            try handleInterrupt(self);
        }
        return error.Panic;
    }

    /// Patches the pointers that suspended fibers hold into a stack that moves. A fiber of a `scope` block can hold
    /// borrows of the stack that started it (`sema.checkScopeStart`).
    /// The fibers that borrow from the moving stack are suspended: the stack that runs is the one that grows, and a
    /// fiber is only resumed through the scope that the borrowed frame holds. So the frames of every suspended fiber
    /// are walked. The site of each frame has a pointer layout: a call, the `SUSPEND` or `AWAIT` that the fiber
    /// stopped at, or the entry of a fiber that did not start yet.
    /// A borrow leaves a stack only through the arguments of a fiber that is started on it, or of a fiber that such a
    /// fiber starts in turn. So nothing is walked for a stack that started no fiber. Otherwise, with N fibers asleep,
    /// the growth of the stack of each new fiber would walk all the others (N-144).
    fn patchFiberPtrs(self: *Thread, old_start: usize, old_bytes: usize, new_start: usize) void {
        if (!(if (self.c.cur_fiber) |cur| cur.*.has_started else self.c.root_has_started)) return;
        var opt_fiber = self.c.fibers;
        while (opt_fiber) |fiber| : (opt_fiber = fiber.list_next) {
            if (fiber.state != vmc.FIBER_SUSPENDED) continue;
            const fstack_ptr: [*]Value = @ptrCast(@alignCast(fiber.stack_ptr));
            const fstack = fstack_ptr[0..fiber.stack_len];
            var pc: ?[*]cy.Inst = @ptrCast(fiber.pc orelse continue);
            var fp = getStackOffset(fstack_ptr, @ptrCast(@alignCast(fiber.fp)));
            while (true) {
                if (pc) |site_pc| {
                    if (get_ptr_layout(self.c.vm, site_pc)) |layout| {
                        patch_frame_ptrs(fstack_ptr, fp, layout, old_start, old_bytes, new_start);
                    }
                }
                if (fp == 0) break;
                const frame = getFrame(self, fstack, fp, pc);
                if (frame.frame_type() == .init) break;
                const prev = frame.prev_context();
                pc = prev.pc;
                fp = getStackOffset(fstack_ptr, prev.fp);
            }
        }
    }

    fn growStackPrecise(self: *Thread, newCap: usize) error{OutOfMemory}!void {
        // The overflow is reported by a `CHK_STK` (function entry) or by `GEN_NEXT` / `GEN_END`
        // (resuming a generator frame). `CHK_STK` has already moved `fp` down to the ret slots and runs
        // again after the growth, so `fp` is reverted to the frame base. The generator insts leave `fp` alone.
        const at_chk_stk = switch (self.c.pc[0].opcode()) {
            .chk_stk => true,
            .gen_next, .gen_end => false,
            else => unreachable,
        };
        if (self.alloc.resize(self.c.stack(), newCap)) {
            self.c.stack_len = newCap;
            self.c.stack_end = self.c.stack_ptr + newCap;
            // `alloc.resize` has pointer stability. No more work left.

            if (at_chk_stk) {
                const ret_size = @as(*const align(1) u16, @ptrCast(self.c.pc + 1)).*;
                self.c.fp += ret_size;
            }
        } else {
            // The stack moves: the old and the new one are held until the copy is done.
            if (cy.MemAccount.of(self.alloc)) |acct| {
                if (!acct.fits(newCap * @sizeOf(Value))) return error.OutOfMemory;
            }
            const newStack = try self.alloc.alloc(Value, newCap);

            // Copy to new stack.
            @memcpy(newStack[0..self.c.stack_len], self.c.stack());

            // Patch frame ptrs and ptr values.
            const old_start = @intFromPtr(self.c.stack_ptr);
            const old_bytes = self.c.stack_len * @sizeOf(Value);
            var pc: ?[*]cy.Inst = self.c.pc;
            var fp = getStackOffset(self.c.stack_ptr, self.c.fp);
            const top_fp_off = fp;
            var frame = getFrame(self, self.c.stack(), fp, pc);
            // The root frame of a fiber's stack sits at offset 0 like the main frame (`newFiber`), so `getFrame`
            // gives it no base. Its entry `CHK_STK` can still grow the stack (N-100): the base is above the ret slots.
            const top_base_off = if (frame.base) |base| getStackOffset(self.c.stack_ptr, base) else blk: {
                std.debug.assert(fp == 0);
                break :blk if (at_chk_stk) @as(*const align(1) u16, @ptrCast(self.c.pc + 1)).* else 0;
            };
            while (true) {
                if (pc) |site_pc| {
                    if (get_ptr_layout(self.c.vm, site_pc)) |layout| {
                        patch_frame_ptrs(newStack.ptr, fp, layout, old_start, old_bytes, @intFromPtr(newStack.ptr));
                    }
                }
                // The main frame (`.init`) has no caller to walk to, but its own pointers are patched like any
                // other frame's (F-10: the walk used to stop before it).
                if (frame.frame_type() == .init) break;
                const prev = frame.prev_context();
                const prev_fp_off = getStackOffset(self.c.stack_ptr, prev.fp);
                // Patch where the caller's fp is kept: the frame's slot in the new stack, or `Generator.prev_fp`
                // for a running generator frame (the `Generator` is on the heap, so it is patched in place).
                if (frame.frame_type() == .gen) {
                    frame.prev_fp_slot().* = newStack.ptr + prev_fp_off;
                } else {
                    const base_off = getStackOffset(self.c.stack_ptr, frame.base.?);
                    newStack[base_off + 2].retFramePtr = newStack.ptr + prev_fp_off;
                }
                pc = prev.pc;
                fp = prev_fp_off;
                frame = getFrame(self, self.c.stack(), fp, pc);
            }

            self.patchFiberPtrs(old_start, old_bytes, @intFromPtr(newStack.ptr));
            self.heap.patchPinnedClosures(old_start, old_bytes, @intFromPtr(newStack.ptr));

            // Free old stack.
            self.alloc.free(self.c.stack());

            // `CHK_STK` runs again from the frame base. The generator insts run again from the same fp.
            self.c.fp = newStack.ptr + if (at_chk_stk) top_base_off else top_fp_off;
            self.c.stack_ptr = newStack.ptr;
            self.c.stack_len = newStack.len;
            self.c.stack_end = self.c.stack_ptr + newCap;
        }
    }

    pub fn ensureTotalStackCapacity(self: *cy.Thread, newCap: usize) !void {
        if (newCap > self.c.stack_len) {
            var betterCap = self.c.stack_len;
            while (true) {
                betterCap +|= betterCap / 2 + 8;
                if (betterCap >= newCap) {
                    break;
                }
            }
            try self.growStackPrecise(betterCap);
        }
    }

    /// Walks the stack and records each frame.
    pub fn recordCurFrames(self: *cy.Thread) !void {
        @branchHint(.cold);
        logger.tracev("recordCompactFrames", .{});

        var fp = getStackOffset(self.c.stack_ptr, self.c.fp);
        var pc: ?[*]cy.Inst = self.c.pc;
        while (true) {
            const frame = getFrame(self, self.c.stack(), fp, pc);
            const frame_t = frame.frame_type();
            logger.tracev("record on pc={*}, fp={}, type={}", .{pc, fp, frame_t});

            // A running generator body is a VM frame for the trace. `prev_context` follows `Generator.prev_fp`.
            if (fp == 0 or frame_t == .vm or frame_t == .gen) {
                try self.compact_trace.append(self.alloc, .{
                    .pc = @ptrCast(pc),
                    .fpOffset = fp,
                });
                if (fp == 0) {
                    // Main.
                    break;
                } else {
                    const prev = frame.prev_context();
                    fp = getStackOffset(self.c.stack_ptr, prev.fp);
                    pc = prev.pc;
                }
            } else {
                if (frame_t == .host) {
                    try self.compact_trace.append(self.alloc, .{
                        .pc = null,
                        .fpOffset = fp,
                    });
                }
                const prev = frame.prev_context();
                fp = getStackOffset(self.c.stack_ptr, prev.fp);
                pc = prev.pc;
            }
        }
    }

    /// Unwind from `ctx` and release each frame.
    /// TODO: See if releaseFiberStack can resuse the same code.
    pub fn unwindStack(self: *cy.Thread, tstack: []Value, cx: PcFpOff) !PcFpOff {
        logger.tracev("panic unwind {*}", .{tstack.ptr + cx.fp});
        var pc = cx.pc;
        var fp = cx.fp;

        self.compact_trace.clearRetainingCapacity();

        while (true) {
            const frame = getFrame(self, tstack, fp, pc);
            const frame_t = frame.frame_type();
            logger.tracev("unwind on frame pc={*}, fp={}, type={}", .{pc, fp, frame_t});
            if (frame_t == .init) {
                try self.compact_trace.append(self.alloc, .{
                    .pc = @ptrCast(pc),
                    .fpOffset = fp,
                });
                // Done, at main block.
                return PcFpOff{ .pc = pc, .fp = fp };
            }
            if (frame_t == .host) {
                // Record host frames.
                try self.compact_trace.append(self.alloc, .{
                    .pc = null,
                    .fpOffset = fp,
                });
            } else {
                // A VM function or a running generator body.
                try self.compact_trace.append(self.alloc, .{
                    .pc = @ptrCast(pc),
                    .fpOffset = fp,
                });
            }
            const prev = frame.prev_context();
            pc = prev.pc;
            fp = getStackOffset(tstack.ptr, prev.fp);
        }
    }

    /// Counts the objects that a `^T` cycle keeps alive (the docs' "Cycle detection"). The count is valid only where
    /// nothing of the program holds a heap object any more: at the end of an eval after the main block and the globals
    /// were released, and in a spawned thread after its result was destructed. Every object still on the heap is then
    /// kept alive by other objects on the heap, so the count needs no roots and no walk of the object graph.
    pub fn check_memory(self: *cy.Thread) !c.MemoryCheck {
        self.log_tracev("check memory.", .{});
        return c.MemoryCheck{
            .num_cyc_objects = @intCast(self.heap.count_objects()),
        };
    }

    /// The panic message of a cycle that `check_memory` found: how many objects, and of which types.
    /// `when` says when the check ran, as in 'after the program ended'.
    pub fn allocCycleMsg(self: *cy.Thread, alloc: std.mem.Allocator, when: []const u8) ![]const u8 {
        var counts: std.AutoArrayHashMapUnmanaged(cy.TypeId, u32) = .empty;
        defer counts.deinit(alloc);
        var total: usize = 0;
        for (self.heap.heapPages.items) |page| {
            for (&page.objects) |*pobj| {
                if (pobj.head.free_span.meta == cy.NullId) continue;
                var obj: *cy.HeapObject = @ptrCast(&pobj.data);
                if (pobj.head.free_span.meta == cy.heap.BigObjectPtrType) {
                    obj = @ptrCast(@alignCast(obj.pointer.ptr));
                }
                const res = try counts.getOrPut(alloc, obj.getTypeId());
                if (!res.found_existing) res.value_ptr.* = 0;
                res.value_ptr.* += 1;
                total += 1;
            }
        }
        // The types of the program first: a cycle can keep many strings and buffers alive, which would hide
        // the type that forms it.
        const core = self.c.vm.compiler.builtins_chunk;
        const Sort = struct {
            keys: []const cy.TypeId,
            vals: []const u32,
            heap: *cy.Heap,
            core: *cy.Chunk,
            fn isCore(ctx: @This(), id: cy.TypeId) bool {
                const type_ = ctx.heap.getType(id);
                if (type_.kind() == .null) return true;
                return type_.sym().head.getRootChunk() == ctx.core;
            }
            pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
                const a_core = ctx.isCore(ctx.keys[a]);
                const b_core = ctx.isCore(ctx.keys[b]);
                if (a_core != b_core) return b_core;
                return ctx.vals[a] > ctx.vals[b];
            }
        };
        counts.sort(Sort{ .keys = counts.keys(), .vals = counts.values(), .heap = &self.heap, .core = core });

        var w = std.Io.Writer.Allocating.init(alloc);
        defer w.deinit();
        const noun = if (total == 1) "object is" else "objects are";
        // Objects that hold no reference cannot form a cycle: something did not release them (N-154).
        const has_ref = for (counts.keys()) |id| {
            if (id == cy.types.BuiltinTypes.StrBuffer) continue;
            const type_ = self.heap.getType(id);
            const leaf = switch (type_.kind()) {
                .int, .raw, .float, .bool, .enum_t, .struct_t => type_.sym().head.getRootChunk() != core and !type_.isManaged(),
                else => false,
            };
            if (!leaf) break true;
        } else false;
        // Whether all the objects are of builtin types, such as the buffer of a list. Then a list that holds itself and
        // a list that a host function did not release look the same here.
        const only_core = Sort.isCore(.{ .keys = counts.keys(), .vals = counts.values(), .heap = &self.heap, .core = core }, counts.keys()[0]);
        const kind: []const u8 = if (has_ref and !only_core) "Reference cycle" else "Memory leak";
        try w.writer.print("{s}: {} heap {s} still alive {s}: ", .{kind, total, noun, when});
        const max_listed = 4;
        for (counts.keys(), counts.values(), 0..) |type_id, n, i| {
            if (i == max_listed) {
                try w.writer.print(", ...", .{});
                break;
            }
            if (i > 0) try w.writer.writeAll(", ");
            try w.writer.print("`{s}` x{}", .{self.heap.getType(type_id).name(), n});
        }
        const them = if (total == 1) "it" else "them";
        if (!has_ref) {
            try w.writer.print(". No cycle of `^T` references keeps {s} alive. A host function did not release a value that it " ++
                "owns, such as a `[]T` parameter (`cl_slice_deinit`), or this is a bug of Cyber.", .{them});
            return w.toOwnedSlice();
        }
        if (only_core) {
            try w.writer.print(". Either a cycle of references keeps {s} alive (a list or a closure that holds itself), or a host " ++
                "function did not release a list or a string that it owns (`cl_slice_deinit`, `cl_str_deinit`).", .{them});
            return w.toOwnedSlice();
        }
        const their = if (total == 1) "its" else "their";
        try w.writer.print(". A cycle of `^T` references keeps {s} alive, and {s} `@deinit` did not run. " ++
            "Point back to a parent with an index or a key instead of a `^T`.", .{them, their});
        return w.toOwnedSlice();
    }

    pub fn dump_stats(self: *const Thread) !void {
        const S = struct {
            fn opCountLess(_: void, a: vmc.OpCount, b: vmc.OpCount) bool {
                return a.count > b.count;
            }
        };
        var wa = std.Io.Writer.Allocating.init(self.alloc);
        defer wa.deinit();
        var w = &wa.writer;

        try w.print("main ops evaled: {}\n", .{self.c.trace.totalOpCounts});
        std.sort.pdq(vmc.OpCount, &self.c.trace.opCounts, {}, S.opCountLess);
        var i: u32 = 0;

        while (i < vmc.NumCodes) : (i += 1) {
            if (self.c.trace.opCounts[i].count > 0) {
                const op = std.enums.fromInt(cy.OpCode, self.c.trace.opCounts[i].code) orelse continue;
                try w.print("\t{s} {}\n", .{@tagName(op), self.c.trace.opCounts[i].count});
            }
        }
        self.c.vm.log(wa.written());
    }

    pub fn log(self: *cy.Thread, comptime format: []const u8, args: anytype) void {
        const msg = self.alloc.print(format, args) catch @panic("error");
        defer self.alloc.free(msg);
        self.c.vm.log(msg);
    }

    pub fn log_tracev(self: *cy.Thread, comptime format: []const u8, args: anytype) void {
        if (cy.Trace and c.verbose()) {
            self.log(format, args);
        }
    }

    pub fn alloc_stack_trace(self: *cy.Thread) ![]const u8 {
        var lw = std.Io.Writer.Allocating.init(self.alloc);
        defer lw.deinit();
        const w = &lw.writer;

        const cx = self.getTraceFiberContext();

        const frames = try allocContextTrace(self, cx);
        var trace = cy.StackTrace{ .frames = frames };
        defer trace.deinit(self.alloc);
        try cy.debug.writeStackFrames(self.c.vm, w, frames);

        return lw.toOwnedSlice();
    }
};

const FrameInfo = struct {
    base: ?[*]cy.Value,

    pub fn frame_type(self: *const FrameInfo) FrameType {
        if (self.base) |base| {
            return base[0].call_info.type;
        } else {
            return .init;
        }
    }

    pub fn prev_context(self: *const FrameInfo) PcFp {
        const base = self.base.?;
        if (base[0].call_info.type == .vm and base[0].call_info.ret_flag) {
            // A VM function that a host function called (`callFunc2`): its ret pc is an `end` inst outside the
            // bytecode, and its caller is the host frame, whose fp is at its base (N-77).
            return PcFp{ .pc = null, .fp = base[2].retFramePtr };
        }
        const ret_pc: ?[*]cy.Inst = base[1].retPcPtr;
        const pc: ?[*]cy.Inst = if (ret_pc) |pc| pc - base[0].call_info.call_inst_off else null;
        return PcFp{ .pc = pc, .fp = self.prev_fp_slot().* };
    }

    /// Where the caller's fp is kept. A running generator frame (`GEN_NEXT` / `GEN_END`) keeps the
    /// `Generator` in the slot that normally holds the ret frame ptr, and the caller's fp in `Generator.prev_fp`.
    pub fn prev_fp_slot(self: *const FrameInfo) *[*]cy.Value {
        const base = self.base.?;
        if (base[0].call_info.type == .gen) {
            const gen = base[2].asPtr(*vmc.Generator);
            return @ptrCast(&gen.prev_fp);
        }
        return &base[2].retFramePtr;
    }
};

// Determine whether it's a vm or host frame.
pub fn getFrame(t: *cy.Thread, stack: []Value, fp_off: u32, opt_pc: ?[*]cy.Inst) FrameInfo {
    if (opt_pc) |pc| {
        if (fp_off == 0) {
            return .{
                .base = null,
            };
        }
        // Recover frame base by obtaining the current function's return address.
        const metadata = cy.debug.get_pc_func_metadata(t.c.vm, pc);
        return .{
            .base = stack.ptr + fp_off + metadata.ret_size,
        };
    } else {
        // Assume `fp_off` is at frame base.
        return .{
            .base = stack.ptr + fp_off,
        };
    }
}

pub const FrameType = enum(u2) {
    vm,
    host,
    init,
    gen,
};

pub const PcFp = struct {
    pc: ?[*]cy.Inst,
    fp: [*]Value,
};

pub const PcFpOff = struct {
    pc: ?[*]cy.Inst,
    fp: u32,
};

pub inline fn getStackOffset(from: [*]const Value, to: [*]const Value) u32 {
    // Divide by eight.
    return @intCast((@intFromPtr(to) - @intFromPtr(from)) >> 3);
}

pub inline fn buildHostCallInfo(comptime cont: bool) Value {
    return .{ .call_info = .{
        .ret_flag = !cont,
        .call_inst_off = 0,
        .stack_size = 4,
        .type = .host,
    }};
}

pub const CallInfo = packed struct(u64) {
    /// Whether a ret op should return from the VM loop.
    ret_flag: bool,

    /// Since there are different call insts with varying lengths,
    /// the call convention prefers to advance the pc before saving it so
    /// stepping over the call will already have the correct pc.
    /// An offset is stored to the original call inst for stack unwinding.
    call_inst_off: u7,

    /// Stack size of the function.
    /// Used to dynamically push stack frames when calling into the VM.
    stack_size: u8,

    type: FrameType,
    padding: u14 = undefined,
    payload: u32 = undefined,
};

pub inline fn buildCallInfo2(cont: bool, comptime callInstOffset: u8, stack_size: u8) Value {
    return .{ .call_info = .{
        .ret_flag = !cont,
        .call_inst_off = callInstOffset,
        .stack_size = stack_size,
        .type = .vm,
    }};
}

pub inline fn buildCallInfo(comptime cont: bool, comptime callInstOffset: u8, stack_size: u8) Value {
    return .{ .call_info = .{
        .ret_flag = !cont,
        .call_inst_off = callInstOffset,
        .stack_size = stack_size,
        .type = .vm,
    }};
}

pub const PanicPayload = u64;

pub const PanicType = enum(u8) {
    err = vmc.PANIC_ERROR,
    staticMsg = vmc.PANIC_STATIC_MSG,
    msg = vmc.PANIC_MSG,
    inflightOom = vmc.PANIC_INFLIGHT_OOM,
    none = vmc.PANIC_NONE,
};

var DummyPoolObject = cy.heap.PoolObject{
    .head = .{
        .object = .{
            .meta = cy.NullId,
            .rc = 0,
        },
    },
    .data = undefined,
};

/// Assumes `v` is a cyclable pointer.
fn markValue(t: *cy.Thread, v: cy.Value) void {
    const obj = v.asHeapObject();
    if (!obj.isGcMarked()) {
        // obj.setGcMarked();
    } else {
        // Already marked.
        return;
    }
    // Visit children.
    const typeId = obj.getTypeId();
    switch (typeId) {
        else => {
            const type_ = t.c.vm.sema.types.items[typeId];
            switch (type_.kind()) {
                .struct_t => {
                    // User type.
                    const fields = type_.cast(.struct_t).fields();
                    for (fields, 0..) |field, i| {
                        if (fields[i].type.isObject()) {
                            const member_ptr: *cy.Value = @ptrCast(@alignCast(v.asPtr([*]u8) + field.offset));
                            markValue(t, member_ptr.*);
                        }
                    }
                },
                .ref_trait => {
                    markValue(t, obj.trait.impl);
                },
                .func => {
                    const vals = obj.func.getCapturedValuesPtr()[0..obj.func.data.closure.numCaptured];
                    for (vals) |val| {
                        // TODO: Can this be assumed to always be a Box value?
                        markValue(t, val);
                    }
                },
                else => {},
            }
        },
    }
}

fn HostFrame(comptime T: type) type {
    return extern struct {
        ret: *T,
        arg_ptr: [*]Value,
    };
}

pub fn print_thread_inst(t: *cy.Thread, pc: [*]const cy.Inst) !void {
    var buf: [256]u8 = undefined;
    var w = std.Io.Writer.fixed(&buf);
    cy.thread.write_thread_inst(t, &w, pc) catch @panic("error");
    t.c.vm.log(w.buffered());
}

pub fn write_thread_inst(t: *cy.Thread, w: *std.Io.Writer, pc: [*]const cy.Inst) !void {
    var buf: [16]u8 = undefined;
    const prefix = try std.mem.print(&buf, "t{}", .{t.c.id});
    try cy.bytecode.write_inst(t.c.vm, w, pc[0].opcode(), null, null, pc, .{
        .prefix = prefix,
        .extra = null,
    });
}
