const std = @import("std");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const zt = stdx.testing;
const is_wasm = @import("util.zig").is_wasm;

test "cl_vm_set_stack_limit turns runaway recursion into a panic." {
    // F-40. Leak-checking allocator: the panic sweep frees the values left in the abandoned frames.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    C.vm_set_stack_limit(vm, 1024 * 1024);
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorPanic, C.vm_eval(vm,
        \\fn f(n int) -> int:
        \\  return f(n + 1) + 1
        \\_ = f(0)
    , &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: Stack overflow. The stack limit is 1048576 bytes."));
        // The trace keeps both ends and elides the middle.
        try zt.expect(std.mem.indexOf(u8, report, "frames omitted") != null);
        try zt.expect(std.mem.indexOf(u8, report, " main:") != null);
    }

    // Managed arguments in the abandoned frames.
    try zt.eq(C.ErrorPanic, C.vm_eval(vm,
        \\fn g(s str, n int) -> int:
        \\  return g(s, n + 1) + 1
        \\_ = g('abc' + 'def', 0)
    , &res));

    // Recursion that fits the limit, and the VM is still usable.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\fn depth(n int) -> int:
        \\  if n == 0:
        \\    return 0
        \\  return depth(n - 1) + 1
        \\use test
        \\test.eq(1000, depth(1000))
    , &res));

    // 200000 levels need more than 1 MiB. Removing the limit lets the stack grow again.
    try zt.eq(C.ErrorPanic, C.vm_eval(vm,
        \\fn depth(n int) -> int:
        \\  if n == 0:
        \\    return 0
        \\  return depth(n - 1) + 1
        \\_ = depth(200000)
    , &res));
    C.vm_set_stack_limit(vm, 0);
    try zt.eq(C.Success, C.vm_eval(vm,
        \\fn depth(n int) -> int:
        \\  if n == 0:
        \\    return 0
        \\  return depth(n - 1) + 1
        \\use test
        \\test.eq(200000, depth(200000))
    , &res));
}

/// Host allocator of the memory limit tests: records the most bytes the VM held at once.
const PeakAlloc = struct {
    child: std.mem.Allocator,
    held: std.atomic.Value(usize) = .init(0),
    peak: std.atomic.Value(usize) = .init(0),

    fn allocator(self: *PeakAlloc) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn grew(self: *PeakAlloc, old_len: usize, new_len: usize) void {
        if (new_len >= old_len) {
            const now = self.held.fetchAdd(new_len - old_len, .monotonic) + (new_len - old_len);
            _ = self.peak.fetchMax(now, .monotonic);
        } else {
            _ = self.held.fetchSub(old_len - new_len, .monotonic);
        }
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *PeakAlloc = @ptrCast(@alignCast(ctx));
        const ptr = self.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.grew(0, len);
        return ptr;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *PeakAlloc = @ptrCast(@alignCast(ctx));
        if (!self.child.rawResize(memory, alignment, new_len, ret_addr)) return false;
        self.grew(memory.len, new_len);
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *PeakAlloc = @ptrCast(@alignCast(ctx));
        const ptr = self.child.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
        self.grew(memory.len, new_len);
        return ptr;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *PeakAlloc = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
        self.grew(memory.len, 0);
    }
};

test "The memory of a compile grows with the length of a chain of comparisons, not with its square." {
    // Each `if x >= k: return` tells the code after it something more (`mir_prop.Less`).
    var peaks: [2]usize = undefined;
    for ([_]usize{ 500, 2000 }, &peaks) |n, *peak| {
        var src = std.Io.Writer.Allocating.init(zt.alloc);
        defer src.deinit();
        try src.writer.writeAll("fn f(x int) -> int:\n");
        for (0..n) |i| try src.writer.print("    if x >= {}: return {}\n", .{ i, i });
        try src.writer.writeAll("    return -1\n_ = f(-3)\n");

        var host = PeakAlloc{ .child = zt.alloc };
        const vm = C.vm_initx(host.allocator());
        defer C.vm_deinit(vm);
        // Without the core module, which both have.
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, "_ = 1", &res));
        const before = host.held.load(.monotonic);
        host.peak.store(before, .monotonic);
        try zt.eq(C.Success, C.vm_compile(vm, "main", src.written(), C.defaultCompileConfig()));
        peak.* = host.peak.load(.monotonic) - before;
    }
    if (peaks[1] >= peaks[0] * 8) std.debug.print("peaks {any}\n", .{peaks});
    try zt.expect(peaks[1] < peaks[0] * 8);
}

test "cl_vm_set_memory_limit turns runaway allocation into a panic." {
    // F-41. Leak-checking allocator below the VM: the panic frees what the script allocated.
    var host = PeakAlloc{ .child = zt.alloc };
    const vm = C.vm_initx(host.allocator());
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    // The first eval loads `core`. The limit is set on top of what the VM holds after it.
    try zt.eq(C.Success, C.vm_eval(vm, "a := 1", &res));
    // The count is what the host allocator holds, less the `VM` object and the counter itself.
    // `core` parses its function bodies only when they are reached: about 0.8 MiB on wasm32.
    try zt.expect(C.vm_memory_used(vm) > 512 * 1024);
    try zt.expect(C.vm_memory_used(vm) < host.held.load(.monotonic));
    try zt.expect(host.held.load(.monotonic) - C.vm_memory_used(vm) < 64 * 1024);

    const room = 4 * 1024 * 1024;
    const srcs = [_][]const u8{
        // Array buffer.
        \\a := Array[int]{}
        \\for 0..100000000 |i|:
        \\  a << i
        ,
        // Map buffers.
        \\m := Map[int, int]{}
        \\for 0..100000000 |i|:
        \\  m[i] = i
        ,
        // One string that doubles, and many strings that stay.
        \\s := 'abcdefgh'
        \\for 0..100 |i|:
        \\  s += s
        ,
        \\a := Array[str]{}
        \\for 0..100000000 |i|:
        \\  a << str(i)
        ,
        // Pool objects: the heap pages.
        \\type Node:
        \\  value int
        \\  next ?^Node
        \\head := ?^Node(none)
        \\for 0..100000000 |i|:
        \\  head = ^Node{value: i, next: head}
        ,
        // Objects larger than a pool slot.
        \\type Big:
        \\  a int
        \\  b int
        \\  c int
        \\  d int
        \\  e int
        \\  next ?^Big
        \\head := ?^Big(none)
        \\for 0..100000000 |i|:
        \\  head = ^Big{a: i, b: i, c: i, d: i, e: i, next: head}
        ,
        // The stack.
        \\fn f(n int) -> int:
        \\  return f(n + 1) + 1
        \\_ = f(0)
        ,
    };
    for (srcs) |src| {
        const before = C.vm_memory_used(vm);
        const limit = before + room;
        C.vm_set_memory_limit(vm, @intCast(limit));
        host.peak.store(0, .monotonic);
        try zt.eq(C.ErrorPanic, C.vm_eval(vm, src, &res));
        {
            const report = C.vm_error_summary(vm);
            defer C.vm_freeb(vm, report);
            try zt.eq(true, std.mem.startsWith(u8, report, "panic: OutOfMemory\n"));
        }
        if (!cy.Trace) {
            // The host never held much more than the limit. The slack is what a panic records (the frames of the
            // runaway recursion) and what the compiler allocated for this eval.
            try zt.expect(host.peak.load(.monotonic) < limit + room / 2);
            // The script got most of its room before it was stopped.
            try zt.expect(host.peak.load(.monotonic) > before + room / 4);
            // The panic gave back the heap pages and the stack.
            try zt.expect(C.vm_memory_used(vm) < before + 256 * 1024);
        }
        // A Trace build keeps a record of every object that was allocated, and the records count as well.
        if (cy.Trace) C.vm_set_memory_limit(vm, @intCast(C.vm_memory_used(vm) + room));
        // The VM is usable with the limit still in place.
        try zt.eq(C.Success, C.vm_eval(vm,
            \\use test
            \\a := Array[str]{}
            \\for 0..1000 |i|:
            \\  a << str(i)
            \\test.eq(1000, a.len())
        , &res));
    }

    // A limit below what the VM already holds: the script cannot allocate, and the compiler is not refused.
    C.vm_set_memory_limit(vm, 1);
    try zt.eq(C.ErrorPanic, C.vm_eval(vm,
        \\a := Array[int]{}
        \\for 0..100000 |i|:
        \\  a << i
    , &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: OutOfMemory\n"));
    }
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use test
        \\fn add(a int, b int) -> int:
        \\  return a + b
        \\test.eq(3, add(1, 2))
    , &res));

    // Zero or less removes the limit.
    for ([_]i64{ 0, -1 }) |no_limit| {
        C.vm_set_memory_limit(vm, 1);
        C.vm_set_memory_limit(vm, no_limit);
        try zt.eq(C.Success, C.vm_eval(vm,
            \\use test
            \\a := Array[int]{}
            \\for 0..1000000 |i|:
            \\  a << i
            \\test.eq(1000000, a.len())
        , &res));
    }
}

test "cl_vm_set_memory_limit covers spawned threads." {
    if (is_wasm) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm, "a := 1", &res));
    const src =
        \\fn grow(n int) -> int:
        \\  a := Array[int]{}
        \\  for 0..n |i|:
        \\    a << i
        \\  return a.len()
        \\use test
        \\test.eq(1000, spawn grow(1000).await())
        \\_ = spawn grow(100000000).await()
    ;
    C.vm_set_memory_limit(vm, @intCast(C.vm_memory_used(vm) + 4 * 1024 * 1024));
    try zt.eq(C.ErrorPanic, C.vm_eval(vm, src, &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: Spawned thread panicked: OutOfMemory\n"));
    }
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use test
        \\fn grow(n int) -> int:
        \\  a := Array[int]{}
        \\  for 0..n |i|:
        \\    a << i
        \\  return a.len()
        \\test.eq(1000, spawn grow(1000).await())
    , &res));
}

/// The memory functions of a C host, on top of an allocator that checks the size and alignment of every free.
const CMem = struct {
    child: std.mem.Allocator,
    held: std.atomic.Value(usize) = .init(0),
    blocks: std.atomic.Value(usize) = .init(0),
    allocs: std.atomic.Value(usize) = .init(0),
    max_align: std.atomic.Value(usize) = .init(0),
    // Returns null from this allocation on (counted from 1). 0: never.
    fail_from: usize = 0,
    // When set, the first allocation of at least `stop_size` bytes interrupts `stop_vm` and fills the block with
    // 0xAA, the bytes of `undefined`: the VM stops right after the host call that allocated it.
    stop_vm: ?*C.VM = null,
    stop_size: usize = 0,
    stopped: bool = false,

    fn funcs(self: *CMem) C.MemFuncs {
        return .{ .ctx = self, .alloc = alloc, .free = free };
    }

    fn alloc(ctx: ?*anyopaque, size: usize, alignment: usize) callconv(.c) ?*anyopaque {
        const self: *CMem = @ptrCast(@alignCast(ctx));
        if (size == 0 or !std.math.isPowerOfTwo(alignment)) return null;
        if (self.fail_from != 0 and self.allocs.load(.monotonic) + 1 >= self.fail_from) return null;
        const ptr = self.child.rawAlloc(size, .fromByteUnits(alignment), @returnAddress()) orelse return null;
        _ = self.held.fetchAdd(size, .monotonic);
        _ = self.blocks.fetchAdd(1, .monotonic);
        _ = self.allocs.fetchAdd(1, .monotonic);
        _ = self.max_align.fetchMax(alignment, .monotonic);
        if (self.stop_vm) |vm| {
            if (!self.stopped and size >= self.stop_size) {
                self.stopped = true;
                @memset(ptr[0..size], 0xAA);
                C.vm_interrupt(vm);
            }
        }
        return ptr;
    }

    fn free(ctx: ?*anyopaque, ptr: ?*anyopaque, size: usize, alignment: usize) callconv(.c) void {
        const self: *CMem = @ptrCast(@alignCast(ctx));
        const bytes: [*]u8 = @ptrCast(ptr.?);
        self.child.rawFree(bytes[0..size], .fromByteUnits(alignment), @returnAddress());
        _ = self.held.fetchSub(size, .monotonic);
        _ = self.blocks.fetchSub(1, .monotonic);
    }
};

test "cl_vm_init_mem runs a VM on the C memory functions of a host." {
    // F-41. A C host cannot fill in a `CLAllocator`, which is a Zig vtable.
    var host = CMem{ .child = zt.alloc };
    {
        const vm = C.vm_init_mem(host.funcs());
        defer C.vm_deinit(vm);
        C.setSilent(true);
        defer C.setSilent(false);

        var res: C.EvalResult = undefined;
        // Buffers that grow are reallocated: without in-place growth that is a new block, a copy and a free.
        try zt.eq(C.Success, C.vm_eval(vm,
            \\use test
            \\a := Array[str]{}
            \\m := Map[int, int]{}
            \\s := ''
            \\for 0..20000 |i|:
            \\  a << str(i)
            \\  m[i] = i
            \\  s += 'x'
            \\test.eq(20000, a.len())
            \\test.eq(20000, m.size())
            \\test.eq(20000, s.len())
        , &res));
        try zt.expect(host.allocs.load(.monotonic) > 1000);

        // The host holds what the VM counts, and the `VM` object, the counter and the functions on top.
        const used = C.vm_memory_used(vm);
        try zt.expect(used > 1024 * 1024);
        try zt.expect(used < host.held.load(.monotonic));
        try zt.expect(host.held.load(.monotonic) - used < 64 * 1024);

        // The memory limit works the same on top of the host's functions.
        C.vm_set_memory_limit(vm, @intCast(used + 4 * 1024 * 1024));
        try zt.eq(C.ErrorPanic, C.vm_eval(vm,
            \\a := Array[int]{}
            \\for 0..100000000 |i|:
            \\  a << i
        , &res));
        {
            const report = C.vm_error_summary(vm);
            defer C.vm_freeb(vm, report);
            try zt.eq(true, std.mem.startsWith(u8, report, "panic: OutOfMemory\n"));
        }
        try zt.eq(C.Success, C.vm_eval(vm, "print('still alive')", &res));

        // Memory a host function takes from the VM comes from the same functions.
        const before = host.held.load(.monotonic);
        const buf = C.vm_allocb(vm, 4096);
        try zt.eq(before + 4096, host.held.load(.monotonic));
        C.vm_freeb(vm, buf);
        try zt.eq(before, host.held.load(.monotonic));
    }
    // `cl_vm_deinit` returned everything, the `VM` object and the functions included.
    try zt.eq(@as(usize, 0), host.blocks.load(.monotonic));
    try zt.eq(@as(usize, 0), host.held.load(.monotonic));
}

test "cl_vm_init_mem returns null when the host runs out of memory, and the host gets every block back." {
    // The memory functions return null from the `n`-th allocation on. The first allocation is the VM's own record of
    // these functions.
    var n: usize = 1;
    while (true) : (n += 1) {
        var host = CMem{ .child = zt.alloc, .fail_from = n };
        const vm = C.c.cl_vm_init_mem(host.funcs()) orelse {
            try zt.eq(@as(usize, 0), host.blocks.load(.monotonic));
            continue;
        };
        C.vm_deinit(vm);
        try zt.eq(@as(usize, 0), host.blocks.load(.monotonic));
        // The init never reached the failing allocation.
        if (host.allocs.load(.monotonic) < n) break;
    }
    try zt.expect(n > 10);
}

test "A stop right after a buffer is allocated frees the buffer with its length." {
    // N-121. `RawBuffer.@init` and the `str` builders used to take the memory in one host call and write the length a
    // statement later. After a stop between the two the length was undefined bytes, and the sweep freed that much.
    if (is_wasm) return;
    const S = struct {
        var host: *CMem = undefined;
        var vm_: *C.VM = undefined;
        fn mod_arm(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            host.stop_vm = vm_;
            return C.RetOk;
        }
        fn loader(vm: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "mod")) {
                C.mod_add_func(mod, "arm", C.BIND_FUNC(&mod_arm));
                res[0].src = C.to_bytes("#[bind] fn arm()");
                return true;
            }
            return C.default_loader(vm, mod, uri, res);
        }
    };
    const scripts = [_][]const u8{
        // A slice buffer (`new_slice_buffer`).
        \\use mod
        \\mod.arm()
        \\xs := []int(100000, 0)
        \\print(xs.len())
        ,
        // A string buffer (`@init_astr_undef`).
        \\use mod
        \\s := 'x'.repeat(300000)
        \\mod.arm()
        \\z := str.initz(s)
        \\print(z.len())
        ,
        // A string buffer with non-ASCII bytes (`@init_ustr_undef`).
        \\use mod
        \\s := 'é'.repeat(150000)
        \\mod.arm()
        \\z := str.initz(s)
        \\print(z.len())
        ,
    };
    for (scripts) |src| {
        var host = CMem{ .child = zt.alloc, .stop_size = 300000 };
        const vm = C.vm_init_mem(host.funcs());
        S.host = &host;
        S.vm_ = vm;
        C.vm_set_loader(vm, @ptrCast(&S.loader));
        C.setSilent(true);
        var res: C.EvalResult = undefined;
        const code = C.vm_eval(vm, src, &res);
        C.setSilent(false);
        // Before the checks: a failed check would otherwise leave the blocks to the leak report.
        C.vm_deinit(vm);
        try zt.eq(C.ErrorInterrupt, code);
        try zt.eq(true, host.stopped);
        // Every block came back with the size it was taken with: the testing allocator checks the size of a free.
        try zt.eq(@as(usize, 0), host.blocks.load(.monotonic));
        try zt.eq(@as(usize, 0), host.held.load(.monotonic));
    }
}

test "cl_vm_set_fuel stops runaway loops and recursion." {
    // Leak-checking allocator: stopping unwinds like a panic and frees the heap.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    C.vm_set_fuel(vm, 10000);
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\s := 'abcdefghijklmnopqrstuvwxyz' + '0123456789'
        \\i := 0
        \\while true:
        \\  i += 1
    , &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: Out of fuel."));
    }
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\fn f(n int) -> int:
        \\  return f(n + 1)
        \\_ = f(0)
    , &res));
    // A loop without a condition and with an empty body is a jump to itself.
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\while:
        \\  pass
    , &res));

    // Enough fuel for a bounded loop, and the VM is still usable.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\sum := 0
        \\for 0..100 |i|:
        \\  sum += i
        \\use test
        \\test.eq(4950, sum)
    , &res));

    // No limit.
    C.vm_set_fuel(vm, 0);
    try zt.eq(C.Success, C.vm_eval(vm,
        \\sum := 0
        \\for 0..100000 |i|:
        \\  sum += 1
    , &res));
}

test "cl_vm_add_cleanup runs when the heap is swept without the values' destructors." {
    const vm = C.vm_initx(zt.alloc);
    var deinited = false;
    defer if (!deinited) C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var runs: usize = 0;
        var removed_runs: usize = 0;
        fn cleanup(_: ?*anyopaque) callconv(.c) void {
            runs += 1;
        }
        fn removed_cleanup(_: ?*anyopaque) callconv(.c) void {
            removed_runs += 1;
        }
        // Registers a cleanup, and one that it removes at once.
        fn mod_reg(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            const vm_ = C.thread_vm(t_);
            _ = C.vm_add_cleanup(vm_, cleanup, null);
            const id = C.vm_add_cleanup(vm_, removed_cleanup, null);
            C.vm_remove_cleanup(vm_, id);
            C.vm_remove_cleanup(vm_, id);
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "mod")) {
                C.mod_add_func(mod, "reg", C.BIND_FUNC(&mod_reg));
                res[0].src = C.to_bytes("#[bind] fn reg()");
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    var res: C.EvalResult = undefined;

    // An eval that ends as usual keeps it.
    try zt.eq(C.Success, C.vm_eval(vm, "use mod\nmod.reg()", &res));
    try zt.eq(0, S.runs);
    // A panic runs it, once.
    try zt.eq(C.ErrorPanic, C.vm_eval(vm, "use mod\npanic('boom')", &res));
    try zt.eq(1, S.runs);
    try zt.eq(C.ErrorPanic, C.vm_eval(vm, "use mod\nmod.reg()\npanic('boom')", &res));
    try zt.eq(2, S.runs);
    // So does an interrupt.
    C.vm_set_fuel(vm, 1000);
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm, "use mod\nmod.reg()\nwhile true:\n  pass", &res));
    try zt.eq(3, S.runs);
    C.vm_set_fuel(vm, 0);
    // And the deinit of the VM.
    try zt.eq(C.Success, C.vm_eval(vm, "use mod\nmod.reg()", &res));
    C.vm_deinit(vm);
    deinited = true;
    try zt.eq(4, S.runs);
    try zt.eq(0, S.removed_runs);
}

test "cl_thread_add_cleanup runs when its spawned thread panics." {
    if (is_wasm) return;
    const vm = C.vm_initx(zt.alloc);
    var deinited = false;
    defer if (!deinited) C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var runs = std.atomic.Value(i64).init(0);
        var main_runs = std.atomic.Value(i64).init(0);
        fn cleanup(_: ?*anyopaque) callconv(.c) void {
            _ = runs.fetchAdd(1, .acq_rel);
        }
        fn main_cleanup(_: ?*anyopaque) callconv(.c) void {
            _ = main_runs.fetchAdd(1, .acq_rel);
        }
        // Registers a cleanup for a value of the calling thread.
        fn mod_reg(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            _ = C.thread_add_cleanup(t_, cleanup, null);
            return C.RetOk;
        }
        fn mod_reg_main(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            _ = C.thread_add_cleanup(t_, main_cleanup, null);
            return C.RetOk;
        }
        fn mod_runs(t_: *C.Thread) callconv(.c) C.Ret {
            const ret = C.thread_ret(t_, i64);
            ret.* = runs.load(.acquire);
            return C.RetOk;
        }
        fn mod_main_runs(t_: *C.Thread) callconv(.c) C.Ret {
            const ret = C.thread_ret(t_, i64);
            ret.* = main_runs.load(.acquire);
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "mod")) {
                C.mod_add_func(mod, "reg", C.BIND_FUNC(&mod_reg));
                C.mod_add_func(mod, "reg_main", C.BIND_FUNC(&mod_reg_main));
                C.mod_add_func(mod, "runs", C.BIND_FUNC(&mod_runs));
                C.mod_add_func(mod, "main_runs", C.BIND_FUNC(&mod_main_runs));
                res[0].src = C.to_bytes(
                    \\#[bind] fn reg()
                    \\#[bind] fn reg_main()
                    \\#[bind] fn runs() -> int
                    \\#[bind] fn main_runs() -> int
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    var res: C.EvalResult = undefined;

    // The panic of the spawned thread runs the cleanup of that thread, though its future is not awaited. The cleanup
    // of the main thread stays.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use mod
        \\use time
        \\use test
        \\fn work() -> int:
        \\  mod.reg()
        \\  panic('boom')
        \\  return 1
        \\mod.reg_main()
        \\_ = spawn work()
        \\for 0..1000:
        \\  if mod.runs() > 0: break
        \\  time.sleep(time.millis(5))
        \\test.eq(1, mod.runs())
        \\test.eq(0, mod.main_runs())
    , &res));
    // A cleanup that is still registered when its thread ends passes to the VM and runs at the deinit of the VM.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use mod
        \\use test
        \\fn work() -> int:
        \\  mod.reg()
        \\  return 7
        \\test.eq(7, spawn work().await())
        \\test.eq(1, mod.runs())
        \\test.eq(0, mod.main_runs())
    , &res));
    C.vm_deinit(vm);
    deinited = true;
    try zt.eq(2, S.runs.load(.acquire));
    try zt.eq(1, S.main_runs.load(.acquire));
}

test "cl_vm_interrupt stops a running eval." {
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var started = std.atomic.Value(bool).init(false);
        var calls: usize = 0;

        // Interrupts from inside the eval on the 100th call.
        fn mod_tick(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            calls += 1;
            if (calls == 100) {
                C.vm_interrupt(C.thread_vm(t_));
            }
            return C.RetOk;
        }
        // Lets the other thread know the loop is running.
        fn mod_started(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            started.store(true, .release);
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "tick", C.BIND_FUNC(&mod_tick));
                C.mod_add_func(mod, "started", C.BIND_FUNC(&mod_started));
                res[0].src = C.to_bytes(
                    \\#[bind] fn tick()
                    \\#[bind] fn started()
                );
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
        fn interrupter(vm_: *C.VM) void {
            while (!started.load(.acquire)) {
                std.atomic.spinLoopHint();
            }
            C.vm_interrupt(vm_);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));

    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\use mod
        \\while true:
        \\  mod.tick()
    , &res));
    try zt.eq(100, S.calls);
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: Interrupted."));
    }

    // The next eval starts with the request cleared.
    try zt.eq(C.Success, C.vm_eval(vm, "use mod\nmod.tick()", &res));

    // From another thread.
    if (cy.isWasm) return;
    const thread = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\use mod
        \\mod.started()
        \\while true:
        \\  pass
    , &res));
    thread.join();
}

test "cl_vm_interrupt stops a peg match without a failed match." {
    if (is_wasm) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var started = std.atomic.Value(bool).init(false);
        var failed = false;
        fn mod_started(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            started.store(true, .release);
            return C.RetOk;
        }
        fn mod_failed(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            failed = true;
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "started", C.BIND_FUNC(&mod_started));
                C.mod_add_func(mod, "failed", C.BIND_FUNC(&mod_failed));
                res[0].src = C.to_bytes("#[bind] fn started()\n#[bind] fn failed()");
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
        fn interrupter(vm_: *C.VM) void {
            while (!started.load(.acquire)) {
                std.atomic.spinLoopHint();
            }
            C.vm_interrupt(vm_);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));

    // The match backtracks for a very long time. The interrupt stops the eval, and the script never sees it as a
    // failed match. The matcher has a separate result for an interrupt, and `peg.cy` loops to the checkpoint.
    const thread = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\use mod
        \\use peg
        \\p := peg.compile("s <- 'a' s 'x' / 'a' s 'y' / 'a'")!
        \\s := 'a'.repeat(40) + 'z'
        \\mod.started()
        \\if p.match(s) == none:
        \\    mod.failed()
    , &res));
    thread.join();
    try zt.eq(false, S.failed);
}

test "cl_vm_interrupt stops a matrix product." {
    if (is_wasm) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var started = std.atomic.Value(bool).init(false);
        var ended = false;
        fn mod_started(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            started.store(true, .release);
            return C.RetOk;
        }
        fn mod_ended(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            ended = true;
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "started", C.BIND_FUNC(&mod_started));
                C.mod_add_func(mod, "ended", C.BIND_FUNC(&mod_ended));
                res[0].src = C.to_bytes("#[bind] fn started()\n#[bind] fn ended()");
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
        fn interrupter(vm_: *C.VM) void {
            while (!started.load(.acquire)) {
                std.atomic.spinLoopHint();
            }
            // The script is in the kernel by then.
            std.Io.sleep(stdx.io(), .fromMilliseconds(50), .awake) catch {};
            C.vm_interrupt(vm_);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));

    // The whole product takes 5 seconds in a release build and minutes in a Debug build. The kernel looks at the
    // request between blocks. Without that, the eval would stop too, but only after the product.
    const start = std.Io.Timestamp.now(stdx.io(), .awake).toNanoseconds();
    const thread = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\use mod
        \\use numeric
        \\a := numeric.ones(4000, 4000)
        \\mod.started()
        \\_ = a.matmul(a)
        \\mod.ended()
    , &res));
    thread.join();
    try zt.eq(false, S.ended);
    const ns = std.Io.Timestamp.now(stdx.io(), .awake).toNanoseconds() - start;
    try zt.eq(true, ns < 2500 * std.time.ns_per_ms);
}

test "cl_vm_set_fuel counts the work of a matrix product." {
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const src =
        \\use numeric
        \\a := numeric.ones(200, 200)
        \\_ = a.matmul(a)
    ;
    var res: C.EvalResult = undefined;
    // 8,000,000 multiplications are 62,500 checkpoints.
    C.vm_set_fuel(vm, 60000);
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm, src, &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: Out of fuel."));
    }
    C.vm_set_fuel(vm, 70000);
    try zt.eq(C.Success, C.vm_eval(vm, src, &res));
}

test "cl_vm_interrupt stops time.sleep." {
    if (is_wasm) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var started = std.atomic.Value(bool).init(false);
        var woke = false;
        fn mod_started(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            started.store(true, .release);
            return C.RetOk;
        }
        fn mod_woke(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            woke = true;
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "started", C.BIND_FUNC(&mod_started));
                C.mod_add_func(mod, "woke", C.BIND_FUNC(&mod_woke));
                res[0].src = C.to_bytes("#[bind] fn started()\n#[bind] fn woke()");
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
        fn interrupter(vm_: *C.VM) void {
            while (!started.load(.acquire)) {
                std.atomic.spinLoopHint();
            }
            C.vm_interrupt(vm_);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));

    // An hour of sleep ends at the next slice once the host asks the VM to stop.
    const thread = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\use mod
        \\use time
        \\mod.started()
        \\time.sleep(time.hours(1))
        \\mod.woke()
    , &res));
    thread.join();
    try zt.eq(false, S.woke);
}

test "cl_vm_interrupt stops a regex search without a failed search." {
    if (is_wasm) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var started = std.atomic.Value(bool).init(false);
        var failed = false;
        fn mod_started(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            started.store(true, .release);
            return C.RetOk;
        }
        fn mod_failed(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            failed = true;
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "started", C.BIND_FUNC(&mod_started));
                C.mod_add_func(mod, "failed", C.BIND_FUNC(&mod_failed));
                res[0].src = C.to_bytes("#[bind] fn started()\n#[bind] fn failed()");
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
        fn interrupter(vm_: *C.VM) void {
            while (!started.load(.acquire)) {
                std.atomic.spinLoopHint();
            }
            C.vm_interrupt(vm_);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));

    // The search runs for a long time. The interrupt stops the eval, and the script never sees it as a failed search.
    // The search has a separate result for an interrupt, and `regex.cy` loops to the checkpoint.
    const thread = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\use mod
        \\use regex
        \\r := regex.compile('(a|b|ab)*c')!
        \\s := 'ab'.repeat(1 << 24)
        \\mod.started()
        \\if !r.is_match(s):
        \\    mod.failed()
    , &res));
    thread.join();
    try zt.eq(false, S.failed);
}

/// How many sync states of spawned threads are left.
fn liveStates(zv: *cy.VM) usize {
    zv.shared_state_mutex.lockUncancelable(stdx.io());
    defer zv.shared_state_mutex.unlock(stdx.io());
    return zv.shared_states.items.len;
}

/// Waits until no spawned thread is left, for 10 s at most. Returns how many are left.
fn waitSpawnedIdle(zv: *cy.VM) usize {
    var n = liveStates(zv);
    var i: usize = 0;
    while (n > 0 and i < 1000) : (i += 1) {
        std.Io.sleep(stdx.io(), .fromMilliseconds(10), .awake) catch {};
        n = liveStates(zv);
    }
    return n;
}

test "Futures dropped without await free their spawned threads." {
    if (is_wasm) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    const zvm: *cy.VM = @ptrCast(@alignCast(vm));
    var res: C.EvalResult = undefined;
    // Each eval drops 300 futures, some before their thread ended and some after. The threads that
    // are still queued or running when the eval ends hold memory, so measure when none is left.
    const src =
        \\use test
        \\fn label(n int) -> str:
        \\  return 'item-' + n.fmt()
        \\for 0..300 |i|:
        \\  _ = spawn label(i)
        \\test.eq('item-7', spawn label(7).await())
    ;
    try zt.eq(C.Success, C.vm_eval(vm, src, &res));
    try zt.eq(0, waitSpawnedIdle(zvm));
    const used = C.vm_memory_used(vm);
    for (0..4) |_| {
        try zt.eq(C.Success, C.vm_eval(vm, src, &res));
    }
    try zt.eq(0, waitSpawnedIdle(zvm));
    // A thread that nobody freed would hold its stack and heap: 1200 of them are several MiB.
    const grown = C.vm_memory_used(vm) -| used;
    if (grown > 2 * 1024 * 1024) {
        std.debug.print("grown: {}\n", .{grown});
        return error.TestUnexpectedResult;
    }
}

test "The sync states of spawned threads are freed when both sides are done." {
    if (is_wasm) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    const zvm: *cy.VM = @ptrCast(@alignCast(vm));
    var res: C.EvalResult = undefined;
    // Awaited and dropped futures, and a thread that spawns its own. The list of sync states used to grow
    // by one entry per spawn for the VM's lifetime.
    const src =
        \\use test
        \\fn sq(n int) -> int:
        \\  return n * n
        \\fn fan(n int) -> int:
        \\  s := 0
        \\  for 0..n |i|:
        \\    s += spawn sq(i).await()
        \\  return s
        \\total := 0
        \\for 0..2000 |i|:
        \\  total += spawn sq(i % 10).await()
        \\  _ = spawn sq(i)
        \\test.eq(57000, total)
        \\test.eq(285, spawn fan(10).await())
    ;
    // Dropped futures leave threads that run on after the eval ends. Their stacks and heaps count in the
    // memory used until they end, so measure only when no spawned thread is left (a slow runner can still
    // have dozens queued).
    try zt.eq(C.Success, C.vm_eval(vm, src, &res));
    _ = waitSpawnedIdle(zvm);
    const used = C.vm_memory_used(vm);
    for (0..4) |_| {
        try zt.eq(C.Success, C.vm_eval(vm, src, &res));
    }
    // Every state is freed once its thread ends: none is left after the threads end.
    const states = waitSpawnedIdle(zvm);
    if (states > 0) {
        std.debug.print("shared states: {}\n", .{states});
        return error.TestUnexpectedResult;
    }
    // 4 evals spawn 16044 threads, and a state left behind for each would be several MiB. An eval also grows
    // the VM without any spawn (about 20 to 40 KiB per eval, more on Linux), so the bound is loose: the
    // count of states above is the exact check.
    const grown = C.vm_memory_used(vm) -| used;
    if (grown > 2 * 1024 * 1024) {
        std.debug.print("grown: {}\n", .{grown});
        return error.TestUnexpectedResult;
    }
}

test "A spawned thread runs to its end when its future is dropped before it started." {
    if (is_wasm) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    const S = struct {
        var calls = std.atomic.Value(i64).init(0);
        fn mod_bump(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            _ = calls.fetchAdd(1, .acq_rel);
            return C.RetOk;
        }
        fn mod_calls(t_: *C.Thread) callconv(.c) C.Ret {
            C.thread_ret(t_, i64).* = calls.load(.acquire);
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "bump", C.BIND_FUNC(&mod_bump));
                C.mod_add_func(mod, "calls", C.BIND_FUNC(&mod_calls));
                res[0].src = C.to_bytes(
                    \\#[bind] fn bump()
                    \\#[bind] fn calls() -> int
                );
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    var res: C.EvalResult = undefined;
    // Most of the 100 futures are dropped while their task is still queued. Each task still runs on a worker (fire
    // and forget). The pool has at least two workers, so the loop ends on a machine with one CPU too.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use mod
        \\fn job(n int) -> int:
        \\  mod.bump()
        \\  return n
        \\fn idle(n int) -> int:
        \\  return n
        \\for 0..100 |i|:
        \\  _ = spawn job(i)
        \\while mod.calls() < 100:
        \\  _ = spawn idle(0).await()
    , &res));
    try zt.eq(100, S.calls.load(.acquire));
}

test "A spawned function returns only what await can copy." {
    if (is_wasm) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);
    var res: C.EvalResult = undefined;
    // An option is sent only when its payload can be sent: `^void` is the handle of an object of unknown type.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\fn opt(n int) -> ?^void:
        \\  return none
        \\_ = spawn opt(1)
    , &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "CompileError: Expected sendable: `?^void`."));
    }
    // The arguments follow the same rule as the result.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\fn first(a !^void) -> int:
        \\  return 1
        \\_ = spawn first(error.Nope)
    , &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "CompileError: Expected sendable: `!^void`."));
    }
    // A closure is sent with what it captured, also in an option.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use test
        \\fn opt(n int) -> ?Func[fn() -> int]:
        \\  return fn() -> int => n
        \\f := spawn opt(4).await().?
        \\test.eq(4, f())
    , &res));
    // Boxes are copied into the heap of the other thread.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use test
        \\type P:
        \\  s ^int
        \\fn mk(n int) -> P:
        \\  return P{s: ^n}
        \\fn opt(n int) -> ?^int:
        \\  return ^n
        \\fn first(a !^int) -> int:
        \\  return (a !else ^0).*
        \\test.eq(1, spawn mk(1).await().s.*)
        \\test.eq(2, (spawn opt(2).await()).?.*)
        \\test.eq(3, spawn first(^3).await())
    , &res));
    // Values without references are copied as they are.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use test
        \\fn sym(n int) -> symbol:
        \\  return if (n > 0) symbol.up else symbol.down
        \\fn res(n int) -> !int:
        \\  if n > 0:
        \\    return n * 2
        \\  return error.Neg
        \\test.eq(symbol.up, spawn sym(1).await())
        \\test.eq(6, spawn res(3).await()!)
        \\test.eq(-7, spawn res(-1).await() !else -7)
        \\fn twice(n ?int) -> int:
        \\  return (n ?else 0) * 2
        \\test.eq(8, spawn twice(4).await())
        \\test.eq(0, spawn twice(none).await())
    , &res));
}

test "Spawned threads stop with the eval and do not abort the host." {
    if (is_wasm) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var started = std.atomic.Value(bool).init(false);
        fn mod_started(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            started.store(true, .release);
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "started", C.BIND_FUNC(&mod_started));
                res[0].src = C.to_bytes("#[bind] fn started()");
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
        fn interrupter(vm_: *C.VM) void {
            while (!started.load(.acquire)) {
                std.atomic.spinLoopHint();
            }
            C.vm_interrupt(vm_);
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    var res: C.EvalResult = undefined;

    // A spawned thread inherits the fuel limit.
    C.vm_set_fuel(vm, 10000);
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\fn spin(start int) -> int:
        \\  i := start
        \\  while true:
        \\    i += 1
        \\  return i
        \\_ = spawn spin(0).await()
    , &res));
    // A thread of a scope that runs out of fuel stops the eval at the join, like `await` does, also when its
    // future was dropped.
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\fn spin(start int) -> int:
        \\  i := start
        \\  while true:
        \\    i += 1
        \\  return i
        \\fn run() -> !void:
        \\  scope |s|:
        \\    _ = s.spawn(spin, {0})
        \\run()!
    , &res));
    C.vm_set_fuel(vm, 0);

    // A host interrupt reaches the main thread waiting in `await` and the spawned thread.
    const thread = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\use mod
        \\fn spin(start int) -> int:
        \\  mod.started()
        \\  i := start
        \\  while true:
        \\    i += 1
        \\  return i
        \\_ = spawn spin(0).await()
    , &res));
    thread.join();

    // A panic in a spawned thread fails the eval with the thread's message instead of aborting the process.
    try zt.eq(C.ErrorPanic, C.vm_eval(vm,
        \\fn boom(n int) -> int:
        \\  panic('boom')
        \\  return n
        \\_ = spawn boom(1).await()
    , &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: Spawned thread panicked: boom\n"));
    }

    // `await` inside a spawned thread blocks that thread. A panic below it reaches the main thread through
    // each awaiting thread. (Before, the nested `await` was a Zig `@panic("TODO")` that aborted the host.)
    try zt.eq(C.ErrorPanic, C.vm_eval(vm,
        \\fn boom(n int) -> int:
        \\  panic('boom')
        \\  return n
        \\fn mid(n int) -> int:
        \\  return spawn boom(n).await() + 1
        \\_ = spawn mid(1).await()
    , &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.eq(true, std.mem.startsWith(u8, report, "panic: Spawned thread panicked: Spawned thread panicked: boom\n"));
    }

    // The fuel limit stops a thread below a nested `await` and the eval reports the interrupt.
    C.vm_set_fuel(vm, 10000);
    try zt.eq(C.ErrorInterrupt, C.vm_eval(vm,
        \\fn spin(start int) -> int:
        \\  i := start
        \\  while true:
        \\    i += 1
        \\  return i
        \\fn mid(n int) -> int:
        \\  return spawn spin(n).await() + 1
        \\_ = spawn mid(0).await()
    , &res));
    C.vm_set_fuel(vm, 0);

    // Still usable, including nested `await`.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\fn add(a int, b int) -> int:
        \\  return a + b
        \\fn mid(a int) -> int:
        \\  return spawn add(a, 3).await() * 10
        \\use test
        \\test.eq(5, spawn add(2, 3).await())
        \\test.eq(50, spawn mid(2).await())
    , &res));
}

test "Spawn without args works in every VM." {
    // `FnTuple[Sig]` loops zero times for a function without params. The compile-time body
    // used to read an unset loop result, which crashed later VMs in ReleaseSafe.
    if (is_wasm) return;
    for (0..2) |_| {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm,
            \\fn zero() -> int:
            \\  return 7
            \\use test
            \\test.eq(7, spawn zero().await())
        , &res));
    }
}

test "A thread that awaits a spawned thread sleeps instead of spinning." {
    if (is_wasm or @import("builtin").os.tag == .windows) return;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    const S = struct {
        fn nap(ms: i64) void {
            std.Io.sleep(stdx.io(), .fromMilliseconds(ms), .awake) catch {};
        }
        fn mod_nap(t_: *C.Thread) callconv(.c) C.Ret {
            _ = C.thread_ret(t_, void);
            nap(C.thread_int(t_));
            return C.RetOk;
        }
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            const name = C.from_bytes(uri);
            if (std.mem.eql(u8, name, "mod")) {
                C.mod_add_func(mod, "nap", C.BIND_FUNC(&mod_nap));
                res[0].src = C.to_bytes("#[bind] fn nap(ms int)");
                return true;
            } else {
                return C.default_loader(vm_, mod, uri, res);
            }
        }
        fn cpuMicros() i64 {
            const ru = std.posix.getrusage(std.posix.rusage.SELF);
            return @as(i64, @intCast(ru.utime.sec + ru.stime.sec)) * 1000000 + @as(i64, @intCast(ru.utime.usec + ru.stime.usec));
        }
    };
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    var res: C.EvalResult = undefined;

    // The short nap lets a worker take the task, so `await` has to wait for another thread.
    // A waiting thread used to spin: the process used about as much cpu time as the wait took.
    const src =
        \\use mod
        \\use test
        \\fn work(n int) -> int:
        \\  mod.nap(400)
        \\  return n
        \\f := spawn work(1)
        \\mod.nap(30)
        \\test.eq(1, f.await())
        \\fs := {spawn work(2)}
        \\mod.nap(30)
        \\test.eq(0, Future.wait_any(fs.span()))
    ;
    // The first eval compiles the modules, which takes most of 200ms of cpu time in a Debug build on a slow machine.
    // Only the second one is measured: it compiles the main source alone.
    try zt.eq(C.Success, C.vm_eval(vm, src, &res));
    const start = S.cpuMicros();
    try zt.eq(C.Success, C.vm_eval(vm, src, &res));
    const used = S.cpuMicros() - start;
    try zt.expect(used < 200000);
}
