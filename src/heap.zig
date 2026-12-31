/// Heap objects, object allocation and deinitializers.
const cy = @import("cyber.zig");
const heap_value = @import("heap_value.zig");
const C = @import("capi.zig");
const vmc = cy.vmc;
const rt = cy.rt;
const bt = cy.types.BuiltinTypes;
const Value = cy.Value;
const build_config = @import("build_config");
const stdx = @import("stdx");
const t = stdx.testing;
const std = @import("std");
const DynLib = @import("dynlib.zig").DynLib;
const builtin = @import("builtin");
const tcc = @import("tcc");
const log = cy.log.scoped(.heap);
const NullId = std.math.maxInt(u32);
const NullU8 = std.math.maxInt(u8);
const log_mem = build_config.log_mem;

pub const ObjectTrace = struct {
    /// Triggered at a specific event_id.
    alloc_event: u64,

    /// Info about where the allocation was triggered. Can be the pc if allocated from VM.
    alloc_ctx: u64,

    /// Info about where the free was triggered.
    /// `NullId` indicates allocation from outside the VM.
    free_ctx: ?u64,

    /// Type when freed.
    free_type: ?cy.TypeId,

    free_event: u64,
};

/// The purpose of Value life cycle operations (destroy, destruct, copy)
/// is to be used for CTE or bindings that use simple types.
/// It tries to mirror the runtime behavior as defined in `builtins.cy`
/// but will not be able to handle custom type operations defined by the user.
pub const Heap = struct {
    alloc: std.mem.Allocator, 

    /// Object heap pages.
    heapPages: std.ArrayList(*cy.heap.HeapPage),

    /// Trace mode. The last slot of the free list, whose head is `freeHead`.
    heapFreeTail: ?*HeapObject,

    buffers: std.AutoHashMapUnmanaged([*]align(8) u8, usize),

    /// Still depend on sema for type info, symbol names, writeTypeName.
    sema: *cy.Sema,

    /// Tracks object's lifecycle. For trace mode.
    objectTraceMap: std.AutoHashMapUnmanaged(*HeapObject, ObjectTrace),

    // Trace mode.
    countFrees: bool,
    numFreed: u32,

    c: vmc.Heap,

    /// Live pinned closures. Their captured values are borrows (`&T`) that can point into a stack of this
    /// thread, so `Thread.growStackPrecise` patches them when the stack moves (`patchPinnedClosures`).
    /// After `c`, which C reads at a fixed offset.
    pinned_closures: std.AutoHashMapUnmanaged(*HeapObject, void),

    /// The allocator of the memory that the owner of the heap allocates and the heap only frees: template instances and
    /// the compile-time parameters of a resolve context. On the compiler's heap this is the compiler's allocator, while
    /// `alloc` counts the values of compile-time evaluation (`Compiler.eval_account`).
    table_alloc: std.mem.Allocator,

    /// The bytes that the account of the compiler's heap (`Compiler.eval_account`) held when the compile began
    /// (`Compiler.resetCtLimits`), and the bytes that it had ever allocated by then (`eval_allocated_start`). `reserve`
    /// measures the growth of compile-time evaluation from these two counts.
    eval_used_start: usize = 0,
    eval_allocated_start: usize = 0,
    /// The limit with which `reserve` refused a growth of compile-time evaluation. The `error.OutOfMemory` it
    /// returned is reported as a compile error where the evaluation of an expression ends (`cte.reportEvalMemory`).
    eval_limit_hit: EvalLimit = .none,
    /// Whether a refusal of `reserve` ended an evaluation at an arbitrary allocation, which can abandon a half-built
    /// value. The compiler then sweeps the heap when it is torn down or reset (`Compiler.deinit`).
    eval_abandoned: bool = false,


    pub fn init(vm: *cy.VM, thread: ?*cy.Thread, alloc: std.mem.Allocator, sema: *cy.Sema) !Heap {
        var new = Heap{
            .alloc = alloc,
            .table_alloc = alloc,
            .sema = sema,
            .heapPages = .empty,
            .buffers = .empty,
            .pinned_closures = .empty,
            .heapFreeTail = if (cy.Trace) null else undefined,
            .objectTraceMap = .empty,
            .countFrees = false,
            .numFreed = 0,
            .c = .{
                .vm = @ptrCast(vm),
                .thread = @ptrCast(thread),
                .ctx = cy.NullId,
                .numRetains = 0,
                .numReleases = 0,
                .refCounts = 0,
                .trace_event = 1,
                .free_head = null,
                .sending = 0,
            },
        };

        // Initialize heap.
        errdefer new.heapPages.deinit(alloc);
        const list = try new.growHeapPages(1);
        new.setFreeHead(list.head);
        if (cy.Trace) {
            new.heapFreeTail = list.tail;
        }
        return new;
    }

    /// The first free slot of the object pages. `vm.c` takes and gives back slots here too.
    fn freeHead(self: *const Heap) ?*HeapObject {
        return @ptrCast(@alignCast(self.c.free_head));
    }

    fn setFreeHead(self: *Heap, obj: ?*HeapObject) void {
        self.c.free_head = @ptrCast(obj);
    }

    pub fn deinit(self: *Heap, reset: bool) void {
        if (self.buffers.size > 0) {
            if (cy.Trace) {
                var wa = std.Io.Writer.Allocating.init(self.alloc);
                defer wa.deinit();
                var w = &wa.writer;

                var iter = self.buffers.iterator();
                while (iter.next()) |e| {
                    w.print("unfreed: {*}\n", .{e.key_ptr.*}) catch @panic("error");
                }

                const vm: *cy.VM = @ptrCast(@alignCast(self.c.vm));
                vm.log(wa.written());
            }
            std.debug.panic("Unfreed raw buffers: {}", .{self.buffers.size});
        }
        if (!reset) {
            self.buffers.deinit(self.alloc);
            self.pinned_closures.deinit(self.alloc);
        } else {
            self.pinned_closures.clearRetainingCapacity();
        }

        if (reset) {
            // Does not clear heap pages so objects can persist.
        } else {
            for (self.heapPages.items) |page| {
                self.alloc.destroy(page);
            }
            self.heapPages.deinit(self.alloc);
        }

        if (reset) {
            self.objectTraceMap.clearRetainingCapacity();
        } else {
            self.objectTraceMap.deinit(self.alloc);
        }
    }

    /// Frees every raw buffer that is still registered. Part of `thread.freeHeapPages`, which runs
    /// after a panic and at teardown when the main block's release ops were skipped.
    pub fn freeAllBuffers(self: *Heap) void {
        var iter = self.buffers.iterator();
        while (iter.next()) |e| {
            freeBig(self.alloc, e.key_ptr.*[0..e.value_ptr.*]);
        }
        self.buffers.clearRetainingCapacity();
        // The sweep that follows frees the pinned closures without the free path that unregisters them.
        self.pinned_closures.clearRetainingCapacity();
    }

    /// Patches the captured values of pinned closures that point into the old stack after the stack
    /// `[old_start, old_start + old_bytes)` moved to `new_start`. A pinned closure keeps its captured values on the
    /// heap, out of reach of the frame pointer layouts. A captured value of a pinned closure is a reference (`^T` or
    /// `&T`), and nothing but the stack lives in the old range, so the range check alone finds the stack borrows.
    pub fn patchPinnedClosures(self: *Heap, old_start: usize, old_bytes: usize, new_start: usize) void {
        var iter = self.pinned_closures.keyIterator();
        while (iter.next()) |obj_ptr| {
            const func = &obj_ptr.*.func;
            const num_captured: usize = @intCast(func.data.closure.numCaptured);
            for (func.getCapturedValuesPtr()[0..num_captured]) |*val| {
                // On a 32-bit target the pointer is the lower half. The upper half can be garbage (F-156).
                const hi_mask: u64 = if (@sizeOf(usize) == 4) 0xffffffff_00000000 else 0;
                const addr = val.val & ~hi_mask;
                if (addr >= old_start and addr < old_start + old_bytes) {
                    val.val = (val.val & hi_mask) | (addr - old_start + new_start);
                }
            }
        }
    }

    /// Frees every live object and every registered raw buffer without following references, like
    /// `thread.freeHeapPages` does for a thread's heap. For the compile-time heap of a failed compile.
    pub fn sweep(self: *Heap) void {
        for (self.heapPages.items) |page| {
            var i: u32 = 0;
            while (i < page.objects.len) : (i += 1) {
                const pobj = &page.objects[i];
                if (pobj.head.free_span.meta == cy.NullId) {
                    continue;
                }
                var obj: *HeapObject = @ptrCast(&pobj.data);
                if (pobj.head.free_span.meta == BigObjectPtrType) {
                    obj = @ptrCast(@alignCast(obj.pointer.ptr));
                }
                if (cy.Trace) {
                    self.c.refCounts -= obj.rc();
                }
                self.destroyObject(obj, true);
            }
        }
        self.freeAllBuffers();
    }

    pub fn next_trace_event(self: *Heap) u64 {
        defer self.c.trace_event += 1;
        if (cy.Trace and self.c.trace_panic_at_event == self.c.trace_event) {
            std.debug.panic("stop at heap event: {}", .{self.c.trace_panic_at_event});
        }
        return self.c.trace_event;
    }

    pub fn count_objects(self: *Heap) usize {
        var count: usize = 0;
        for (self.heapPages.items) |page| {
            var i: u32 = 0;
            while (i < page.objects.len) {
                const obj = &page.objects[i];
                if (obj.head.free_span.meta != cy.NullId) {
                    count += 1;
                }
                i += 1;
            }
        }
        return count;
    }

    /// Generic dump. VM has its own dump that recovers an allocation trace.
    pub fn dumpLiveObjects(self: *Heap) void {
        var iter = self.objectTraceMap.iterator();
        while (iter.next()) |it| {
            const trace = it.value_ptr.*;
            if (trace.free_ctx == null) {
                const obj = it.key_ptr.*;
                std.debug.print("Unfreed {*} {}, rc={}, ev={}\n", .{
                    obj, obj.getTypeId(), obj.rc(), trace.alloc_event
                });
            }
        }
    }

    pub fn getType(self: *const Heap, id: cy.TypeId) *cy.Type {
        return self.sema.types.items[id];
    }

    pub fn getSymbolName(self: *const Heap, id: u64) []const u8 {
        // Bits of another value read as a symbol (a case that changed under a borrow) name no symbol.
        if (id >= self.sema.symbols.items.len) return "<invalid symbol>";
        return self.sema.symbols.items[@intCast(id)];
    }

    pub fn freeBigObject(self: *cy.Heap, obj: *HeapObject, len: usize) void {
        if (self.c.sending != 0) {
            if (self.foreignFree(obj)) |owner| return owner.freeBigObject(obj, len);
        }
        const header = obj.bigHeader();
        freePoolObject(self, header.obj());
        if (cy.Trace) {
            if (self.objectTraceMap.getPtr(obj)) |trace| {
                trace.free_ctx = self.c.ctx;
                trace.free_type = obj.getTypeId();
                trace.free_event = self.next_trace_event();
            } else {
                log.trace("Missing object trace {*} {}", .{obj, obj.getTypeId()});
            }
        }
        const HeaderSize = 8 + 8;
        const slice: []align(8) u8 = @alignCast(@as([*]u8, @ptrCast(header))[0..len+HeaderSize]);
        freeBig(self.alloc, slice);
    }

    // Free the object given its byte size.
    pub fn freeObject(self: *Heap, obj: *HeapObject, size: usize) void {
        if (size <= 4 * 8) {
            freePoolObject(self, obj);
        } else {
            freeBigObject(self, obj, size);
        }
    }

    /// typeId should be cleared in trace mode since tracking may still hold a reference to the object.
    /// The gc also needs it for now to traverse objects in pages.
    pub fn freePoolObject(self: *Heap, obj: *HeapObject) void {
        if (self.c.sending != 0) {
            if (self.foreignFree(obj)) |owner| return owner.freePoolObject(obj);
        }
        if (cy.Trace) {
            if (self.objectTraceMap.getPtr(obj)) |trace| {
                trace.free_ctx = self.c.ctx;
                trace.free_type = obj.getTypeId();
                trace.free_event = self.next_trace_event();
            } else {
                log.trace("Missing object trace {*} {}", .{obj, obj.getTypeId()});
            }
        }
        const pobj = obj.asPoolObject();
        if (cy.Trace) {
            // Clear any memory unused by freeSpan to help surface dangling pointer access.
            pobj.data = @splat(0);

            // Tracing performs LRU allocation to surface double free errors better.
            // When an object is constantly reused, the most recent traced alloc/free info
            // can mask an earlier alloc/free on the same object pointer.

            pobj.head.free_span = .{
                .meta = NullId,
                .len = 0,
            };
            obj.free_span.next = null;
            if (self.heapFreeTail == null) {
                self.heapFreeTail = obj;
                self.setFreeHead(obj);
            } else {
                self.heapFreeTail.?.free_span.next = obj;
            }
        } else {
            // Prepend free slot to MRU free list.
            pobj.head.free_span = .{
                .meta = NullId,
                .len = 0,
            };
            obj.free_span.next = self.freeHead();
            self.setFreeHead(obj);
        }
    }

    pub fn checkDoubleFree(self: *Heap, obj: *cy.HeapObject) bool {
        if (isObjectAlreadyFreed(self, obj)) {
            return true;
        }

        // Assumes this function is invoked before the actual rc release.
        if (self.objectTraceMap.get(obj).?.alloc_event == self.c.trace_track_object_event) {
            const thread: *cy.Thread = @ptrCast(self.c.thread);
            thread.log("track object: release rc={} ev={}", .{obj.rc() - 1, self.c.trace_event});
            const trace = thread.alloc_stack_trace() catch @panic("error");
            defer thread.alloc.free(trace);
            thread.log("{s}", .{trace});
        }

        return false;
    }

    /// The heap that counts `obj` in a build with traces: during a transfer the running thread can retain and release a
    /// copy that it made in the heap of another thread (`send_memo.zig`).
    pub fn traceOwner(self: *Heap, obj: *cy.HeapObject) *Heap {
        if (self.c.sending != 0) {
            const thread = self.ownThread();
            if (thread.send_memo.foreignOwner(obj)) |owner| return &owner.heap;
            if (thread.send_memo.abandoned.get(obj)) |owner| return &owner.heap;
            if (thread.send_memo.sourceOwner(obj)) |owner| return &owner.heap;
        }
        return self;
    }

    fn ownThread(self: *Heap) *cy.Thread {
        return @ptrCast(@alignCast(self.c.thread));
    }

    /// The heap that frees `obj` instead of this one, which runs a transfer of `spawn` or abandoned a thread
    /// (`send_memo.zig`, `project_send_verify.md`). Also forgets `obj` in the memo.
    fn foreignFree(self: *Heap, obj: *cy.HeapObject) ?*Heap {
        const thread = self.ownThread();
        thread.send_memo.forget(obj);
        if (thread.send_memo.takeForeign(obj)) |owner| return &owner.heap;
        if (thread.send_memo.abandoned.fetchRemove(obj)) |kv| return &kv.value.heap;
        if (thread.send_memo.takeSource(obj)) |owner| return &owner.heap;
        return null;
    }

    pub fn checkRetainDanglingPointer(self: *cy.Heap, obj: *cy.HeapObject) bool {
        if (isObjectAlreadyFreed(self, obj)) {
            return true;
        }

        if (!self.objectTraceMap.contains(obj)) {
            std.debug.panic("Retaining untracked heap object: {*}", .{obj});
        }

        // Assumes this function is invoked before the actual rc retain.
        if (self.objectTraceMap.get(obj).?.alloc_event == self.c.trace_track_object_event) {
            const thread: *cy.Thread = @ptrCast(self.c.thread);
            thread.log("track object: retain rc={} ev={}", .{obj.rc() + 1, self.c.trace_event});
            const trace = thread.alloc_stack_trace() catch @panic("error");
            defer thread.alloc.free(trace);
            thread.log("{s}", .{trace});
        }

        return false;
    }

    pub fn newRes(self: *Heap, res_t: *cy.types.Result, val: cy.Value) !cy.Value {
        const new = try self.new_object_undef(res_t.base.id(), res_t.size);
        const dst = new.object.getValuesPtr();
        dst[0] = Value.initInt(0);

        const child_t = res_t.child_t;
        try self.copyValueTo2(child_t, @ptrCast(dst+1), val);
        self.destructValue2(child_t, val);
        return Value.initPtr(new);
    }

    pub fn newErr(self: *Heap, res_t: *cy.types.Result, err: cy.Value) !cy.Value {
        const new = try self.new_object_undef(res_t.base.id(), res_t.size);
        const dst = new.object.getValuesPtr();
        dst[0] = Value.initInt(1);
        dst[1] = err;
        return Value.initPtr(new);
    }

    /// Arguments are consumed.
    pub fn newInstance(self: *Heap, type_: *cy.Type, field_inits: []const C.FieldInit) !Value {
        if (type_.kind() != .struct_t) {
            cy.panicFmt("Expected struct type. Found `{}`.", .{type_.kind()});
        }

        const struct_t = type_.cast(.struct_t);
        const fields = struct_t.fields();

        const new = try self.new_object_undef(type_.id(), type_.size());
        const dst = new.object.getBytePtr();

        const mod = type_.sym().getMod();
        for (field_inits) |finit| {
            const name = C.from_bytes(finit.name);
            const sym = mod.getSym(name) orelse {
                cy.panicFmt("No such field `{s}`.", .{name});
            };
            if (sym.type != .field) {
                cy.panicFmt("`{s}` is not a field.", .{name});
                return self.prepPanic("Not a field.");
            }
            const field = fields[sym.cast(.field).idx];

            const val = Value{ .val = @bitCast(finit.value) };
            self.moveValueTo(field.type, dst + field.offset, val);
        }
        return Value.initPtr(new);
    }

    pub fn newNone(self: *Heap, option_t: *cy.types.Option) !cy.Value {
        if (option_t.zero_union) {
            return Value.initInt(0);
        } else {
            const new = try self.new_object_undef(option_t.base.id(), option_t.size);
            const dst = new.object.getValuesPtr();
            dst[0] = Value.initInt(0);
            dst[1] = Value.initInt(0);
            return Value.initPtr(new);
        }
    }

    // Consumes `val`.
    pub fn newSome(self: *Heap, option_t: *cy.types.Option, val: cy.Value) !cy.Value {
        if (option_t.zero_union) {
            return val;
        } else {
            const new = try self.new_object_undef(option_t.base.id(), option_t.size);
            const dst = new.object.getValuesPtr();
            dst[0] = Value.initInt(1);

            const child_t = option_t.child_t;
            self.moveValueTo(child_t, @ptrCast(dst+1), val);
            return Value.initPtr(new);
        }
    }

    pub fn newChoice(self: *Heap, new_t: *cy.Type, tag_name: []const u8, val: cy.Value) !cy.Value {
        if (new_t.kind() != .choice) {
            return cy.panicFmt("Expected choice type. Found `{}`.", .{new_t.kind()});
        }
        const choice_t = new_t.cast(.choice);

        const sym = new_t.sym().getMod().getSym(tag_name) orelse {
            return cy.panicFmt("Can not find case `{s}`.", .{tag_name});
        };
        if (sym.type != .choice_case) {
            return cy.panicFmt("`{s}` is not choice case.", .{tag_name});
        }
        const case = sym.cast(.choice_case);

        const new = try self.new_object_undef(new_t.id(), choice_t.size);
        const dst = new.object.getValuesPtr();
        dst[0] = Value.initInt(@intCast(case.val));

        try self.copyValueTo2(case.payload_t, @ptrCast(dst+1), val);
        self.destructValue2(case.payload_t, val);
        return Value.initPtr(new);
    }

    /// The memory account of the VM, when this is the heap of a thread. Null for the heap on which the compiler
    /// evaluates compile-time values, because the compiler is not prepared to stop at an arbitrary allocation.
    fn limitAccount(self: *const Heap) ?*cy.MemAccount {
        if (self.c.thread == null) return null;
        return cy.MemAccount.of(self.alloc);
    }

    /// Fails a growth of `size` bytes that would take the VM over its memory limit (`cl_vm_set_memory_limit`).
    /// Callers turn the error into `panic: OutOfMemory`. On the compiler's heap it fails a growth that would take
    /// compile-time evaluation over `MaxEvalLiveBytes` or `MaxEvalAllocBytes`, and the compiler reports it.
    pub fn reserve(self: *Heap, size: usize) error{OutOfMemory}!void {
        if (self.c.thread == null) return self.reserveEval(size);
        const acct = self.limitAccount() orelse return;
        if (!acct.fits(size)) return error.OutOfMemory;
    }

    fn reserveEval(self: *Heap, size: usize) error{OutOfMemory}!void {
        const acct = cy.MemAccount.of(self.alloc) orelse return;
        // A count below the start is no growth: the compile freed memory that earlier compiles left, or memory was
        // freed through this account that another account allocated.
        const diff: isize = @bitCast(acct.used.load(.monotonic) -% self.eval_used_start);
        const live: usize = if (diff > 0) @intCast(diff) else 0;
        if (live +| size > MaxEvalLiveBytes) {
            self.eval_limit_hit = .live;
            return error.OutOfMemory;
        }
        // In 64 bits: on a 32-bit target a saturating sum stops at the limit and is never over it.
        const allocated: u64 = acct.allocated.load(.monotonic) -% self.eval_allocated_start;
        if (allocated + size > MaxEvalAllocBytes) {
            self.eval_limit_hit = .allocated;
            return error.OutOfMemory;
        }
    }

    /// Adds up to `numPages` pages and returns their free slots as one list. Fewer pages are added when the
    /// memory limit or the allocator has no room for all of them. Fails when not even one page fits.
    pub fn growHeapPages(self: *Heap, numPages: usize) !HeapObjectList {
        var num_pages = numPages;
        if (self.limitAccount()) |acct| {
            if (acct.room()) |room| {
                num_pages = @min(num_pages, room / @sizeOf(HeapPage));
                if (num_pages == 0) return error.OutOfMemory;
            }
        }
        try self.heapPages.ensureUnusedCapacity(self.alloc, num_pages);

        // Allocate first page.
        var page = try self.alloc.create(HeapPage);
        self.heapPages.appendAssumeCapacity(page);

        const first = initHeapPage(page);
        var last = first;
        var i: usize = 1;
        while (i < num_pages) : (i += 1) {
            page = self.alloc.create(HeapPage) catch break;
            self.heapPages.appendAssumeCapacity(page);
            const next = initHeapPage(page);
            last.tail.free_span.next = next.head;
            last = next;
        }
        return .{
            .head = first.head,
            .tail = last.tail,
        };
    }

    /// Returns every page but the first to the allocator. Every pool slot must be free, which holds after
    /// `thread.freeHeapPages`. Otherwise a heap that grew until a panic stopped it (the memory limit in particular)
    /// would keep its pages, and their bytes would count against the limit of every later eval.
    pub fn releaseFreePages(self: *Heap) void {
        const pages = self.heapPages.items;
        for (pages[1..]) |page| {
            self.alloc.destroy(page);
        }
        self.heapPages.shrinkAndFree(self.alloc, 1);
        const list = initHeapPage(self.heapPages.items[0]);
        self.setFreeHead(list.head);
        if (cy.Trace) {
            self.heapFreeTail = list.tail;
        }
    }

    pub const init_str = Root.init_str;
    pub const init_astr = Root.init_astr;
    pub const init_astr_undef = Root.init_astr_undef;
    pub const init_ustr = Root.init_ustr;
    pub const init_ustr_undef = Root.init_ustr_undef;
    pub const init_astr_concat = Root.init_astr_concat;
    pub const init_ustr_concat = Root.init_ustr_concat;
    pub const init_astr_concat3 = Root.init_astr_concat3;
    pub const init_ustr_concat3 = Root.init_ustr_concat3;
    pub const newStr = Root.newStr;
    pub const init_eval_str = Root.init_eval_str;
    pub const init_eval_str_undef = Root.init_eval_str_undef;
    pub const init_eval_str_concat = Root.init_eval_str_concat;
    pub const init_empty_str = Root.init_empty_str;
    pub const newAstr = Root.newAstr;
    pub const newUstr = Root.newUstr;
    pub const newAstrConcat = Root.newAstrConcat;
    pub const newUstrConcat = Root.newUstrConcat;
    pub const newAstrConcat3 = Root.newAstrConcat3;
    pub const newUstrConcat3 = Root.newUstrConcat3;
    pub const init_astr_slice = Root.init_astr_slice;
    pub const init_ustr_slice = Root.init_ustr_slice;
    pub const newUstrSlice = Root.newUstrSlice;
    pub const new_byte_buffer = Root.new_byte_buffer;
    pub const free_byte_buffer = Root.free_byte_buffer;
    pub const allocHostFuncUnion = Root.allocHostFuncUnion;
    pub const allocMapZero = Root.allocMapZero;
    pub const newEmptyArray = Root.newEmptyArray;
    pub const newArray = Root.newArray;
    pub const init_slice_undef = Root.init_slice_undef;
    pub const new_slice = Root.new_slice;
    pub const new_raw_buffer = Root.new_raw_buffer;
    pub const new_buffer = Root.new_buffer;
    pub const new_buffer_empty = Root.new_buffer_empty;
    pub const new_buffer_undef = Root.new_buffer_undef;
    pub const new_eval_buffer_undef = Root.new_eval_buffer_undef;
    pub const allocInt = Root.allocInt;
    pub const allocBool = Root.allocBool;
    pub const allocBoxValue = Root.allocBoxValue;
    pub const allocPoolObject = Root.allocPoolObject;
    pub const allocBigObject = Root.allocBigObject;
    pub const newSmallObjectUndef = Root.newSmallObjectUndef;
    pub const newBigObjectUndef = Root.newBigObjectUndef;
    pub const lift = Root.lift;
    pub const new_object_undef = Root.new_object_undef;
    pub const newAstrUndef = Root.newAstrUndef;
    pub const newUstrUndef = Root.newUstrUndef;
    pub const allocObjectSmall = Root.allocObjectSmall;
    pub const allocObject = Root.allocObject;
    pub const allocObject2 = Root.allocObject2;
    pub const newStringBufferUndef = Root.newStringBufferUndef;
    pub const allocFunc = Root.allocFunc;
    pub const allocClosure = Root.allocClosure;
    pub const allocTccState = Root.allocTccState;

    pub const destroyObject = heap_value.destroyObject;
    pub const destructStr = heap_value.destructStr;
    pub const destructValue = heap_value.destructValue;
    pub const destructValue2 = heap_value.destructValue2;
    pub const destructValueAt = heap_value.destructValueAt;
    pub const moveValueTo = heap_value.moveValueTo;
    pub const copy_str = heap_value.copy_str;
    pub const copy_value = heap_value.copyValue;
    pub const copyValue2 = heap_value.copyValue2;
    pub const copyValue3 = heap_value.copyValue3;
    pub const copyValueTo = heap_value.copyValueTo;
    pub const copyValueTo2 = heap_value.copyValueTo2;
    pub const copyStructTo = heap_value.copyStructTo;
    pub const freeOnly = heap_value.freeOnly;
    pub const release = heap_value.release;
    pub const release_object_opt = heap_value.release_object_opt;
    pub const releaseOnly = heap_value.releaseOnly;
    pub const releaseObject = heap_value.releaseObject;
    pub const retain = heap_value.retain;
    pub const retainObject = heap_value.retainObject;
    pub const retainObjectOpt = heap_value.retainObjectOpt;
    pub const unbox = heap_value.unbox;
    pub const unwrap_option_or = heap_value.unwrap_option_or;
    pub const unwrapChoice = heap_value.unwrapChoice;
    pub const get_or_buf_print_object = heap_value.get_or_buf_print_object;
    pub const get_or_buf_print_object2 = heap_value.get_or_buf_print_object2;
    pub const bufPrintValueShortStr = heap_value.bufPrintValueShortStr;
    pub const bufPrintBoxValueShortStr = heap_value.bufPrintBoxValueShortStr;
    pub const writeValue = heap_value.writeValue;
};

pub const PoolObject = extern struct {
    head: PoolObjectHeader,
    data: [32]u8 align(8),
};

// Keep it just under 4kb page.
pub const HeapPage = struct {
    objects: [102]PoolObject,
};

const HeapObjectId = u32;

const BigObjectHeader = extern struct {
    obj_addr: u64,
    meta: u32,
    rc: u32,

    pub fn obj(self: *BigObjectHeader) *HeapObject {
        return @ptrFromInt(@as(usize, @intCast(self.obj_addr)));
    }
};

pub const PoolObjectHeader = extern union {
    object: extern struct {
        meta: u32 align(8),
        rc: u32,
    },
    free_span: extern struct {
        meta: u32 align(8),
        len: u32,
    },
};

/// Can be allocated in pool by gpa depending on the size.
pub const HeapObject = extern union {
    free_span: extern struct {
        unused: u64 = 0,
        next: ?*HeapObject,
    },
    raw_buffer: RawBuffer,
    buffer: Buffer,
    eval_buffer: EvalBuffer,
    array: Array,
    map: MapValue,
    mapIter: MapIterator,
    range: Range,

    // Functions.
    func: Func,

    string: Str,
    eval_str: EvalStr,
    object: Object,
    trait: Trait,
    tccState: if (cy.hasFFI) TccState else void,
    pointer: Pointer,
    integer: Int,
    byte: Byte,
    symbol: u32,

    pub inline fn bigHeader(self: *HeapObject) *BigObjectHeader {
        return @ptrFromInt(@intFromPtr(self) - 16);
    }

    pub inline fn header(self: *HeapObject) *PoolObjectHeader {
        return @ptrFromInt(@intFromPtr(self) - 8);
    }

    pub inline fn asPoolObject(self: *HeapObject) *PoolObject {
        return @ptrFromInt(@intFromPtr(self) - 8);
    }

    pub inline fn rc(self: *HeapObject) u32 {
        const head = self.header();
        return head.object.rc;
    }

    pub inline fn release(self: *HeapObject) void {
        const head = self.header();
        head.object.rc -= 1;
    }

    pub inline fn retain(self: *HeapObject) void {
        const head = self.header();
        head.object.rc += 1;
    }

    pub inline fn getTypeId(self: *HeapObject) cy.TypeId {
        const head = self.header();
        return head.object.meta & vmc.TYPE_MASK;
    }

    pub inline fn isFreed(self: *HeapObject) bool {
        const head = self.header();
        return head.object.meta == cy.NullId;
    }

    pub inline fn isGcMarked(self: *HeapObject) bool {
        const head = self.header();
        return (head.object.meta & vmc.GC_MARK_BIT) != 0;
    }

    pub inline fn setGcMarked(self: *HeapObject) void {
        const head = self.header();
        head.object.meta = head.object.meta | vmc.GC_MARK_BIT;
    }

    pub inline fn resetGcMarked(self: *HeapObject) void {
        const head = self.header();
        head.object.meta = head.object.meta & ~vmc.GC_MARK_BIT;
    }

    pub inline fn isExternalObject(self: *HeapObject) bool {
        const head = self.header();
        return (head.object.meta & vmc.EXTERNAL_TYPE_BIT) == vmc.EXTERNAL_TYPE_BIT;
    }
};

pub const Range = extern struct {
    start: i64,
    end: i64,
};

pub const EvalBuffer = extern struct {
    ptr: u64,
    len: u64,

    pub fn init_elem(self: *EvalBuffer, heap: *cy.Heap, elem_t: *cy.Type, idx: usize, src: [*]u8) !void {
        const addr: usize = @intCast(self.ptr);
        const byte_dst: [*]u8 = @ptrFromInt(addr);
        const dst = byte_dst + idx * elem_t.size();
        try heap.copyValueTo(elem_t, dst, src);
    }
};

pub const Buffer = extern struct {
    base: u64,
    len: u64,
    header: u64,

    pub fn slice(self: *Buffer, comptime T: type) []T {
        return @as([*]T, @ptrFromInt(self.base))[0..self.len];
    }

    pub fn cap(self: *Buffer) usize {
        return @intCast(self.header & ~(@as(u64, 3) << 62));
    }

    pub fn initElem(self: *Buffer, heap: *cy.Heap, elem_t: *cy.Type, idx: usize, src: [*]u8) !void {
        const addr: usize = @intCast(self.base);
        const byte_dst: [*]u8 = @ptrFromInt(addr);
        const dst = byte_dst + idx * elem_t.size();
        try heap.copyValueTo(elem_t, dst, src);
    }
};

pub const RawBuffer = extern struct {
    len: u64,
    data: void,

    pub fn slice(self: *RawBuffer, comptime T: type) []T {
        return @as([*]T, @ptrCast(&self.data))[0..self.len];
    }

    pub fn elemsPtr(self: *RawBuffer) [*]Value {
        return @ptrCast(&self.data);
    }

    pub fn getElemPtr(self: *RawBuffer, idx: usize, elem_size: usize) [*]u8 {
        const dst: [*]u8 = @ptrCast(&self.data);
        return dst + idx * elem_size;
    }

    pub fn index(self: *RawBuffer, heap: *Heap, elem_t: *cy.Type, idx: usize) !cy.Value {
        const src = self.getElemPtr(idx, elem_t.size());
        return heap.copyValue3(elem_t, @ptrCast(@alignCast(src)));
    }

    pub fn initElem(self: *RawBuffer, heap: *cy.Heap, elem_t: *cy.Type, idx: usize, src: [*]Value) !void {
        const byte_dst: [*]u8 = @ptrCast(&self.data);
        const dst = byte_dst + idx * elem_t.size();
        try heap.copyValueTo(elem_t, dst, @ptrCast(src));
    }
};

pub const Slice = extern struct {
    buf: ?*RawBuffer,
    ptr: *anyopaque,
    len: u64, 
    header: u64,

    pub fn items(self: *const Slice, comptime T: type) []T {
        var buf: [*]T = @ptrCast(@alignCast(self.ptr));
        return buf[0..@intCast(self.len)];
    }
};

pub const Span = extern struct {
    ptr: u64,  // *void
    len: u64, 

    pub fn items(self: *const Span, comptime T: type) []T {
        // An empty slice has no buffer: its pointer can be 0, which `@ptrFromInt` does not take.
        if (self.len == 0) return &.{};
        // On wasm32 the pointer only fills the low 4 bytes and the rest is padding.
        const addr: usize = @truncate(self.ptr);
        var buf: [*]T = @ptrFromInt(addr);
        return buf[0..@intCast(self.len)];
    }
};

pub const Array = extern struct {
    ptr: u64,  // *void
    len: u64, 
    cap: u64,

    pub fn items(self: *Array, comptime T: type) []T {
        var buf: [*]T = @ptrFromInt(self.ptr);
        return buf[0..self.len];
    }
};

pub const NumberFormatConfig = extern struct {
    pad: cy.value.Option(u8) = .{},
    width: cy.value.Option(i64) = .{},
    sep: cy.value.Option(u8) = .{},
};

/// `NumberFormatConfig` with the digits after the point. The shared fields come first in the same order.
pub const FloatFormatConfig = extern struct {
    pad: cy.value.Option(u8) = .{},
    width: cy.value.Option(i64) = .{},
    sep: cy.value.Option(u8) = .{},
    places: cy.value.Option(i64) = .{},
    digits: cy.value.Option(i64) = .{},
    exp: cy.value.Option(bool) = .{},

    pub fn number(self: FloatFormatConfig) NumberFormatConfig {
        return .{ .pad = self.pad, .width = self.width, .sep = self.sep };
    }
};

pub const MapValue = extern struct {
    meta: [*]u64,
    keys: [*]u64,
    vals: [*]u64,
    size: u64,
    nvac: u64,
    cap: u64,

    // pub fn get(self: *Table, key: Value) ?Value {
    //     return self.map().get(key);
    // }

};

pub const MapIterator = extern struct {
    map: Value,
    nextIdx: u32,
};

pub const PtrSpan = extern struct {
    ptr: u64,
    len: u64,

    pub fn items(self: *const PtrSpan, comptime T: type) []T {
        // An empty slice has no buffer: its pointer can be 0, which `@ptrFromInt` does not take.
        if (self.len == 0) return &.{};
        // On wasm32 the pointer only fills the low 4 bytes and the rest is padding.
        const addr: usize = @truncate(self.ptr);
        var buf: [*]T = @ptrFromInt(addr);
        return buf[0..@intCast(self.len)];
    }
};

pub const EvalStr = extern struct {
    ptr: u64,  // [*]u8
    header: u64,

    pub fn ascii(self: *const EvalStr) bool {
        return self.header & (1 << 63) != 0;
    }

    pub fn slice(self: *const EvalStr) []const u8 {
        const addr: usize = @intCast(self.ptr);
        return @as([*]const u8, @ptrFromInt(addr))[0..self.len()];
    }

    pub fn mut_slice(self: *const EvalStr) []u8 {
        const addr: usize = @intCast(self.ptr);
        return @as([*]u8, @ptrFromInt(addr))[0..self.len()];
    }

    pub fn len(self: *const EvalStr) usize {
        return @intCast(self.header & ~(@as(u64, 1) << 63));
    }
};

pub const StrBuffer = RawBuffer;
pub const Str = extern struct {
    buf: ?*StrBuffer,
    ptr: [*]const u8,  // *void
    len_: u64, // sign bit indicates ascii

    pub fn ascii(self: *const Str) bool {
        return self.len_ & (1 << 63) != 0;
    }

    pub fn slice(self: *const Str) []const u8 {
        return self.ptr[0..self.len()];
    }

    pub fn mutSlice(self: *const Str) []u8 {
        return @constCast(self.ptr[0..self.len()]);
    }

    pub fn len(self: *const Str) u32 {
        return @intCast(self.len_ & ~(@as(u64, 1) << 63));
    }
};

pub const Trait = extern struct {
    vtable: u64,
    impl: Value,
};

pub const Object = extern struct {
    firstValue: Value,

    pub inline fn getValuesConstPtr(self: *const Object) [*]const Value {
        return @ptrCast(&self.firstValue);
    }

    pub inline fn getValuesPtr(self: *Object) [*]Value {
        return @ptrCast(&self.firstValue);
    }

    pub inline fn getBytePtr(self: *Object) [*]u8 {
        return @ptrCast(&self.firstValue);
    }

    pub inline fn getValuePtr(self: *Object, idx: u32) *Value {
        return @ptrCast(@as([*]Value, @ptrCast(&self.firstValue)) + idx);
    }

    pub inline fn getValue(self: *const Object, idx: u32) Value {
        return @as([*]const Value, @ptrCast(&self.firstValue))[idx];
    }
};

const AsyncTaskType = enum(u8) {
    /// Invoke callback on a new fiber.
    callback,

    /// Resumes a fiber.
    cont,

    dead,
};

pub const ContinuationTask = struct {
    thread: *cy.Thread,
};

pub const AsyncTaskNode = struct {
    /// Tasks are linked together by a Future's continuation.
    next: u64,

    task: AsyncTask,
};

pub const AsyncTask = struct {
    type: AsyncTaskType,
    data: union {
        callback: Value,
        cont: ContinuationTask,
    },
};

pub const FutureResolver = extern struct {
    future: *Future,
};

pub const Future = extern struct {
    inner: *FutureValue,
};

pub const FutureValue = extern struct {
    cont_head: u64,
    cont_tail: u64,
    shared_state: ?*cy.sync.FutureSyncState,
    completed: bool,
    /// The host's tag (`cl_future_new`), 0 for a future that the host did not create.
    tag: u64,
    data: u64,
};

const FuncKind = enum(u8) {
    bc,
    host,
    closure,
    pinned_closure,
};

// Currently an object but will be turned into a value instead.
pub const Func = extern struct {
    kind: FuncKind align(8),
    padding: u8 = undefined,
    padding2: u16 = undefined,
    padding3: u32 = undefined,

    data: extern union {
        host: extern struct {
            ptr: vmc.HostFn,
        },
        bc: extern struct {
            pc: [*]cy.Inst,
        },
        closure: extern struct {
            pc: [*]cy.Inst,

            /// 8-byte aligned like the `u64` it was, so that the captured values stay aligned on a 32-bit target.
            numCaptured: u32 align(8),
            /// The captured values that a pinned closure owns and releases: bit `i` for the value `i`. A pinned
            /// closure holds the rest without a reference. A closure that is not pinned owns all of them.
            owned: u32,

            // Begins array of boxed values.
            // Each captured ptr is 8-bytes in case we need to encode info.
            firstCapturedVal: void,
        },
    },

    pub inline fn getCapturedValuesPtr(self: *Func) [*]Value {
        return @ptrCast(@alignCast(&self.data.closure.firstCapturedVal));
    }
};

pub const FuncSym = extern struct {
    func: *cy.Func align(8),
};

const TccState = extern struct {
    state: *tcc.TCCState align(8),
    lib: *DynLib,
    hasDynLib: bool,
};

pub const Pointer = extern struct {
    ptr: ?*anyopaque align(8),
};

pub const Int = extern struct {
    val: i64,
};

pub const Byte = extern struct {
    val: u8,
};

/// Initializes the page with freed object slots and returns the pointer to the first slot.
fn initHeapPage(page: *HeapPage) HeapObjectList {
    // Set next up to the last slot.
    for (page.objects[0..page.objects.len-1]) |*pool_obj| {
        pool_obj.head.free_span = .{
            .meta = NullId,
            .len = 0,
        };
        const obj: *HeapObject = @ptrCast(&pool_obj.data);
        obj.free_span = .{
            .next = @ptrFromInt(@intFromPtr(obj) + @sizeOf(PoolObject)),
        };
    }
    const last = &page.objects[page.objects.len-1];
    last.head.free_span = .{
        .meta = NullId,
        .len = 0,
    };
    const last_obj: *HeapObject = @ptrCast(&last.data);
    last_obj.free_span = .{
        .next = null,
    };
    return .{
        .head = @ptrCast(&page.objects[0].data),
        .tail = last_obj,
    };
}

/// The most bytes by which the compiler's heap may grow in one compile, for the values of compile-time evaluation that
/// are alive at once. Without this limit `s = s + s` in a compile-time loop took the compiler to 7 GB and a panic
/// (findings N-30). A string literal has at most 64 KiB (`bc_emit.max_str_literal_len`).
pub const MaxEvalLiveBytes: usize = 256 * 1024 * 1024;

/// The most bytes that the compiler's heap may allocate in one compile, including bytes that are freed again. Each step
/// of evaluation (`sema_resolve.MaxInlineEvalSteps`) can copy a value up to `MaxEvalLiveBytes`, so the steps alone do
/// not bound the time. Building the longest string literal one byte at a time allocates about 2 GiB.
/// The type is `u64` because the `usize` of a 32-bit target cannot hold the value. The counter of such a target wraps
/// at 4 GiB, so there the difference of two counts stays below the limit.
pub const MaxEvalAllocBytes: u64 = 4 * 1024 * 1024 * 1024;

pub const EvalLimit = enum { none, live, allocated };

const HeapObjectList = struct {
    head: *HeapObject,
    tail: *HeapObject,
};

pub const BigObjectPtrType = cy.NullId - 1;

/// Whether big objects and byte buffers are filled with `undefined` when they are allocated and freed, as
/// `std.mem.Allocator` does in a safe build. The fill shows a use after free, but ReleaseSafe spent about 2/3 of the time
/// of a string built with `+=` on it. Debug and trace builds keep it.
const fill_big = builtin.mode == .debug or cy.Trace;
/// The alignment of big objects and byte buffers: 8, the alignment of `HeapObject`.
const big_align = std.mem.Alignment.@"8";
comptime {
    std.debug.assert(@alignOf(HeapObject) == big_align.toByteUnits());
}

/// `alloc.alignedAlloc`, without the fill unless `fill_big`.
fn allocBig(alloc: std.mem.Allocator, len: usize) ![]align(8) u8 {
    if (fill_big or len == 0) return alloc.alignedAlloc(u8, big_align, len);
    const ptr = alloc.rawAlloc(len, big_align, @returnAddress()) orelse return error.OutOfMemory;
    return @alignCast(ptr[0..len]);
}

/// Frees what `allocBig` allocated.
fn freeBig(alloc: std.mem.Allocator, slice: []align(8) u8) void {
    if (fill_big or slice.len == 0) return alloc.free(slice);
    alloc.rawFree(slice, big_align, @returnAddress());
}

pub fn allocBigObject(self: *Heap, type_id: cy.TypeId, size: usize) !*HeapObject {
    // Meta type field, rc field, and a pointer to the pointer object.
    const HeaderSize = 8 + 8;

    try self.reserve(size + HeaderSize);

    // Allocate pointer object to keep track of the big object.
    const ptr_obj = try allocBigObjectPtr(self);

    // Align with HeapObject so it can be casted.
    const slice = allocBig(self.alloc, size + HeaderSize) catch |err| {
        // The slot has no object to point at. If it stayed allocated, the sweep after a panic would follow its pointer.
        self.freePoolObject(ptr_obj);
        return err;
    };
    const obj: *HeapObject = @ptrFromInt(@intFromPtr(slice.ptr) + HeaderSize);
    const header: *BigObjectHeader = @ptrCast(slice.ptr);
    header.* = .{
        .obj_addr = @intFromPtr(ptr_obj),
        .meta = type_id,
        .rc = 1,
    };
    ptr_obj.pointer.ptr = obj;

    log.tracevIf(log_mem, "0 +1 alloc big object: {*} type={} size={} evt={}", .{obj, type_id, size, cy.event_id});
    if (cy.Trace) {
        traceAlloc(self, obj) catch |err| {
            freeBig(self.alloc, slice);
            self.freePoolObject(ptr_obj);
            return err;
        };
        self.c.refCounts += 1;
        self.c.numRetains += 1;
    }
    return obj;
}

/// Puts back a slot that was just taken from the head of the free list, when its trace record could not be stored.
/// Otherwise the sweep after a panic would visit a slot with no object. Trace mode only.
fn untakePoolObject(self: *Heap, ptr: *HeapObject) void {
    ptr.header().free_span = .{
        .meta = NullId,
        .len = 0,
    };
    self.setFreeHead(ptr);
}

pub fn allocBigObjectPtr(self: *Heap) !*HeapObject {
    if (self.freeHead() == null) {
        const list = try self.growHeapPages(@max(1, self.heapPages.items.len));
        self.setFreeHead(list.head);
        if (cy.Trace) {
            self.heapFreeTail = list.tail;
        }
    }
    const ptr = self.freeHead().?;

    self.setFreeHead(ptr.free_span.next);
    const header = ptr.header();
    header.object = .{
        .meta = BigObjectPtrType,
        .rc = 0,
    };

    if (cy.Trace) {
        traceAlloc(self, ptr) catch |err| {
            untakePoolObject(self, ptr);
            return err;
        };
        if (self.heapFreeTail == ptr) {
            // Ensure tail is updated if it was the same segment as head.
            self.heapFreeTail = self.freeHead();
        }
    }
    log.tracevIf(log_mem, "alloc big object ptr: {*}", .{ptr});

    return ptr;
}

/// Allocates with RC = 1.
pub fn allocPoolObject(self: *Heap, type_id: cy.TypeId) !*HeapObject {
    if (self.freeHead() == null) {
        const list = try self.growHeapPages(@max(1, self.heapPages.items.len));
        self.setFreeHead(list.head);
        if (cy.Trace) {
            self.heapFreeTail = list.tail;
        }
    }
    const ptr = self.freeHead().?;

    self.setFreeHead(ptr.free_span.next);
    const header = ptr.header();
    header.object = .{
        .meta = type_id,
        .rc = 1,
    };

    log.tracevIf(log_mem, "0 +1 alloc pool object: {*} type={} {s} evt={}", .{ptr, type_id, self.sema.types.items[type_id].name(), cy.event_id});
    if (cy.Trace) {
        traceAlloc(self, ptr) catch |err| {
            untakePoolObject(self, ptr);
            return err;
        };
        if (self.heapFreeTail == ptr) {
            // Ensure tail is updated if it was the same segment as head.
            self.heapFreeTail = self.freeHead();
        }
        self.c.refCounts += 1;
        self.c.numRetains += 1;
    }
    return ptr;
}

pub fn new_eval_buffer_undef(self: *Heap, buffer_t: *cy.Type, len: usize) !Value {
    const elem_t = buffer_t.sym().instance.?.params[0].asPtr(*cy.Type);
    const ptr = try self.new_byte_buffer(elem_t.size() * len);
    errdefer self.free_byte_buffer(ptr);

    const object = try self.new_object_undef(buffer_t.id(), @sizeOf(EvalBuffer));
    object.eval_buffer = .{
        .ptr = @intFromPtr(ptr),
        .len = len,
    };
    return Value.initPtr(object);
}

pub fn new_buffer_undef(self: *Heap, buffer_t: *cy.Type, len: usize) !Value {
    const elem_t = buffer_t.sym().instance.?.params[0].asPtr(*cy.Type);
    const ptr = try self.new_byte_buffer(elem_t.size() * len);
    errdefer self.free_byte_buffer(ptr);
    return self.newInstance(buffer_t, &.{
        field_init("base", Value.initPtr(ptr)),
        field_init("length", Value.initInt(@intCast(len))),
        field_init("header", Value.initInt(@intCast(len))),
    });
}

pub fn new_buffer_empty(self: *Heap, buffer_t: *cy.Type, cap: usize) !Value {
    const elem_t = buffer_t.sym().instance.?.params[0].asPtr(*cy.Type);
    const ptr = try self.new_byte_buffer(elem_t.size() * cap);
    errdefer self.free_byte_buffer(ptr);
    return self.newInstance(buffer_t, &.{
        field_init("base", Value.initPtr(ptr)),
        field_init("length", Value.initInt(0)),
        field_init("header", Value.initInt(@intCast(cap))),
    });
}

pub fn field_init(name: []const u8, val: Value) C.FieldInit {
    return .{ .name = C.to_bytes(name), .value = val.val };
}

pub fn new_buffer(self: *Heap, buffer_t: *cy.Type, args: []Value) !Value {
    const elem_t = buffer_t.sym().instance.?.params[0].asPtr(*cy.Type);
    const ptr = try self.new_byte_buffer(elem_t.size() * args.len);
    errdefer self.free_byte_buffer(ptr);
    for (args, 0..) |arg, i| {
        const dst: [*]u8 = @ptrCast(ptr + i * elem_t.size());
        try self.copyValueTo2(elem_t, dst, arg);
    }

    return self.newInstance(buffer_t, &.{
        field_init("base", Value.initPtr(ptr)),
        field_init("length", Value.initInt(@intCast(args.len))),
        field_init("header", Value.initInt(@intCast(args.len))),
    });
}

pub fn new_raw_buffer(self: *Heap, buffer_t: cy.TypeId, n: usize, elem_size: usize) !*cy.HeapObject {
    var obj: *HeapObject = undefined;
    const nbytes = n * elem_size;
    const size = 8 + nbytes;
    if (size <= 4 * 8) {
        obj = try allocPoolObject(self, buffer_t);
    } else {
        obj = try allocBigObject(self, buffer_t, size);
    }
    obj.raw_buffer.len = n;
    return obj;
}

/// Byte offset of the elements in a `Slice` buffer. The first 8 bytes hold the number of
/// initialized elements, which `Slice.@deinit` destructs (see `new_slice_buffer` in core.cy).
pub const SliceBufferElemsOffset = 8;

/// Allocates a `Slice` buffer for `n` elements and records all `n` as initialized.
/// The caller must initialize every element.
fn new_slice_buffer(self: *Heap, byte_buffer_t: cy.TypeId, n: usize, elem_size: usize) !*cy.HeapObject {
    const buffer = try self.new_raw_buffer(byte_buffer_t, SliceBufferElemsOffset + n * elem_size, 1);
    const count: *u64 = @ptrCast(buffer.raw_buffer.elemsPtr());
    count.* = n;
    return buffer;
}

fn slice_buffer_elems(buffer: *cy.HeapObject) [*]u8 {
    const data: [*]u8 = @ptrCast(buffer.raw_buffer.elemsPtr());
    return data + SliceBufferElemsOffset;
}

pub fn init_slice_undef(self: *Heap, byte_buffer_t: cy.TypeId, n: usize, elem_size: usize) !Slice {
    const buffer = try new_slice_buffer(self, byte_buffer_t, n, elem_size);
    return .{
        .buf = @ptrCast(buffer),
        .ptr = slice_buffer_elems(buffer),
        .len = n,
        .header = n,
    };
}

pub fn new_slice(self: *Heap, slice_t: *cy.Type, args: []Value) !Value {
    const elem_t = slice_t.sym().instance.?.params[0].asPtr(*cy.Type);
    const raw_buffer_t = slice_t.cast(.struct_t).fields()[0].type.cast(.option).child_t.cast(.pointer).child_t;
    // The buffer is `RawBuffer[byte]`, so size it by the slice's element type.
    const raw_buffer = try new_slice_buffer(self, raw_buffer_t.id(), args.len, elem_t.size());
    const dst: [*]u8 = slice_buffer_elems(raw_buffer);
    for (args, 0..) |arg, i| {
        try self.copyValueTo2(elem_t, dst + i * elem_t.size(), arg);
    }
    return self.newInstance(slice_t, &.{
        field_init("buf", Value.initPtr(raw_buffer)),
        field_init("ptr", Value.initPtr(dst)),
        field_init("_len", Value.initInt(@intCast(args.len))),
        field_init("header", Value.initInt(@intCast(args.len))),
    });
}

pub fn newArray(self: *Heap, arr_t: *cy.Type, args: []Value) !Value {
    const elem_t = arr_t.sym().instance.?.params[0].asPtr(*cy.Type);
    try self.reserve(elem_t.size() * args.len);
    const buf = try self.alloc.alloc(u8, elem_t.size() * args.len);
    for (args, 0..) |arg, i| {
        const dst: [*]u8 = @ptrCast(buf.ptr + i * elem_t.size());
        try self.copyValueTo2(elem_t, dst, arg);
    }

    return self.newInstance(arr_t, &.{
        field_init("buf", Value.initPtr(buf.ptr)),
        field_init("length", Value.initInt(@intCast(args.len))),
        field_init("header", Value.initInt(@intCast(args.len))),
    });
}

pub fn newEmptyArray(self: *Heap, type_id: cy.TypeId) !Value {
    const obj = try allocPoolObject(self, type_id);
    obj.array = .{
        .ptr = undefined,
        .len = 0,
        .cap = 0,
    };
    return Value.initPtr(obj);
}

pub fn newStringBufferUndef(self: *Heap, nbytes: usize) !*cy.HeapObject {
    var obj: *HeapObject = undefined;
    const size = 8 + nbytes;
    if (size <= 4 * 8) {
        obj = try allocPoolObject(self, bt.StrBuffer);
    } else {
        obj = try allocBigObject(self, bt.StrBuffer, size);
    }
    obj.raw_buffer.len = nbytes;
    return obj;
}

/// Allocates a raw byte buffer. Does not have reference counting unlike `RawBuffer`.
pub fn new_byte_buffer(self: *Heap, size: usize) ![*]align(8) u8 {
    try self.reserve(size);
    const slice = try allocBig(self.alloc, size);
    errdefer freeBig(self.alloc, slice);
    // @as(*u64, @ptrCast(slice.ptr)).* = size;
    // self.num_ex_buffers += 1;
    // return slice.ptr + 8;
    log.tracevIf(log_mem, "alloc byte buffer: {*}", .{slice.ptr});
    try self.buffers.put(self.alloc, slice.ptr, slice.len);
    return slice.ptr;
}

pub fn free_byte_buffer(self: *Heap, opt_ptr: ?[*]align(8) u8) void {
    const ptr = opt_ptr orelse {
        return;
    };
    // const header = ptr - 8;
    // const size = @as(*u64, @ptrCast(header)).*;
    // self.num_ex_buffers -= 1;
    // self.alloc.free(header[0..8+size]);
    const e = self.buffers.fetchRemove(ptr) orelse {
        // A copy that a transfer of arguments made in the heap of the new thread (`send_memo.zig`).
        if (self.c.sending != 0) {
            const thread = self.ownThread();
            if (thread.send_memo.bufferOwner(self, ptr)) |owner| return owner.heap.free_byte_buffer(ptr);
            for (thread.send_memo.abandoned_threads.items) |owner| {
                if (owner.heap.buffers.contains(ptr)) return owner.heap.free_byte_buffer(ptr);
            }
        }
        unreachable;
    };
    freeBig(self.alloc, ptr[0..e.value]);
}

pub fn allocArrayUndef(heap: *Heap, type_id: cy.TypeId, size: usize) !*cy.HeapObject {
    var arr: *HeapObject = undefined;
    if (size <= 8 * 4) {
        arr = try allocPoolObject(heap, type_id);
    } else {
        arr = try allocBigObject(heap, type_id, size);
    }
    return arr;
}

pub fn allocMapZero(self: *Heap, type_id: cy.TypeId) !Value {
    const obj = try allocBigObject(self, type_id, 6 * @sizeOf(Value));
    obj.map = .{
        .meta = undefined,
        .keys = undefined,
        .vals = undefined,
        .size = 0,
        .nvac = 0,
        .cap = 0,
    };
    return Value.initPtr(obj);
}

/// The bit of a captured register operand of `CLOSURE` that hands the value over to the closure.
pub const owned_capture_bit: u16 = 0x8000;
/// A pinned closure owns at most this many captured values (`closure.owned`).
pub const max_pinned_owned: usize = 32;

/// Allocates a closure. Captured values are retained during alloc, except for the values that are handed over
/// (`owned_capture_bit`).
pub fn allocClosure(
    self: *Heap, fp: [*]Value, func_pc: [*]cy.Inst, union_t: cy.TypeId, captured: [*]const cy.Inst, num_captured: u16, pinned_closure: bool,
) !Value {
    if (pinned_closure) {
        try self.pinned_closures.ensureUnusedCapacity(self.alloc, 1);
    }
    var obj: *HeapObject = undefined;
    if (num_captured <= 1) {
        obj = try allocPoolObject(self, union_t);
    } else {
        obj = try allocBigObject(self, union_t, (3 + num_captured) * @sizeOf(Value));
    }
    obj.func = .{
        .kind = if (pinned_closure) .pinned_closure else .closure,
        .data = .{ .closure = .{
            .pc = func_pc,
            .numCaptured = @intCast(num_captured),
            .owned = 0,
            .firstCapturedVal = undefined,
        } },
    };
    const dst = obj.func.getCapturedValuesPtr();
    for (0..num_captured) |i| {
        // The high bit marks a new value that the closure takes over (the `^T` copy of a local): it is not retained.
        const owned = (captured[i].val & owned_capture_bit) != 0;
        const reg = captured[i].val & ~owned_capture_bit;
        if (owned) {
            if (pinned_closure) {
                obj.func.data.closure.owned |= @as(u32, 1) << @intCast(i);
            }
        } else if (!pinned_closure) {
            self.retain(fp[reg]);
        }
        dst[i] = fp[reg];
    }
    if (pinned_closure) {
        self.pinned_closures.putAssumeCapacity(obj, {});
    }
    return Value.initPtr(obj);
}

pub fn allocBcFuncUnion(self: *Heap, union_t: cy.TypeId, pc: [*]cy.Inst) !Value {
    const obj = try allocPoolObject(self, union_t);
    obj.func = .{
        .kind = .bc,
        .data = .{ .bc = .{
            .pc = pc,
        }},
    };
    return Value.initPtr(obj);
}

pub fn init_empty_str(self: *Heap) !Str {
    const empty = "";
    return self.init_astr_slice(empty, null);
} 

pub fn init_eval_str_undef(self: *Heap, len: usize, ascii: bool) !*EvalStr {
    try self.reserve(len);
    const buf = try self.alloc.alloc(u8, len);
    errdefer self.alloc.free(buf);
    const obj = try allocPoolObject(self, bt.EvalStr);
    obj.eval_str = .{
        .ptr = @intFromPtr(buf.ptr),
        .header = len,
    };
    if (ascii) {
        obj.eval_str.header |= 1 << 63;
    }
    return &obj.eval_str;
}

pub fn init_eval_str(self: *Heap, str: []const u8) !Value {
    const obj = try self.init_eval_str_undef(str.len, cy.string.isAstring(str));
    @memcpy(obj.mut_slice(), str);
    return Value.initPtr(obj);
}

pub fn init_str(self: *Heap, str: []const u8) !Str {
    if (cy.string.isAstring(str)) {
        return self.init_astr(str);
    } else {
        return self.init_ustr(str);
    }
}

pub fn newStr(self: *Heap, str: []const u8) !Value {
    if (cy.string.isAstring(str)) {
        return self.newAstr(str);
    } else {
        return self.newUstr(str);
    }
}

pub fn newUstr(self: *Heap, str: []const u8) !Value {
    const obj = try newUstrUndef(self, str.len);
    const dst = obj.string.mutSlice();
    @memcpy(dst, str);
    return Value.initPtr(obj);
}

pub fn newAstr(self: *Heap, str: []const u8) !Value {
    const val = try newAstrUndef(self, str.len);
    const dst = val.string.mutSlice();
    @memcpy(dst, str);
    return Value.initPtr(val);
}

pub fn init_astr(self: *Heap, str: []const u8) !Str {
    const res = try init_astr_undef(self, str.len);
    const dst = res.mutSlice();
    @memcpy(dst, str);
    return res;
}

pub fn init_ustr(self: *Heap, str: []const u8) !Str {
    const res = try init_ustr_undef(self, str.len);
    const dst = res.mutSlice();
    @memcpy(dst, str);
    return res;
}

pub fn init_eval_str_concat(self: *Heap, str: []const u8, str2: []const u8, ascii: bool) !Value {
    const res = try init_eval_str_undef(self, str.len + str2.len, ascii);
    const dst = res.mut_slice();
    @memcpy(dst[0..str.len], str);
    @memcpy(dst[str.len..], str2);
    return Value.initPtr(res);
}

pub fn init_astr_concat(self: *Heap, str: []const u8, str2: []const u8) !Str {
    const res = try init_astr_undef(self, str.len + str2.len);
    const dst = res.mutSlice();
    @memcpy(dst[0..str.len], str);
    @memcpy(dst[str.len..], str2);
    return res;
}

pub fn newAstrConcat(self: *Heap, str: []const u8, str2: []const u8) !Value {
    const obj = try newAstrUndef(self, str.len + str2.len);
    const dst = obj.string.mutSlice();
    @memcpy(dst[0..str.len], str);
    @memcpy(dst[str.len..], str2);
    return Value.initPtr(obj);
}

pub fn init_astr_concat3(self: *Heap, str1: []const u8, str2: []const u8, str3: []const u8) !Str {
    const res = try init_astr_undef(self, str1.len + str2.len + str3.len);
    const dst = res.mutSlice();
    @memcpy(dst[0..str1.len], str1);
    @memcpy(dst[str1.len..str1.len+str2.len], str2);
    @memcpy(dst[str1.len+str2.len..], str3);
    return res;
}

pub fn newAstrConcat3(self: *Heap, str1: []const u8, str2: []const u8, str3: []const u8) !Value {
    const obj = try newAstrUndef(self, str1.len + str2.len + str3.len);
    const dst = obj.string.mutSlice();
    @memcpy(dst[0..str1.len], str1);
    @memcpy(dst[str1.len..str1.len+str2.len], str2);
    @memcpy(dst[str1.len+str2.len..], str3);
    return Value.initPtr(obj);
}

pub fn init_ustr_concat3(self: *Heap, str1: []const u8, str2: []const u8, str3: []const u8) !Str {
    const res = try init_ustr_undef(self, str1.len + str2.len + str3.len);
    const dst = res.mutSlice();
    @memcpy(dst[0..str1.len], str1);
    @memcpy(dst[str1.len..str1.len+str2.len], str2);
    @memcpy(dst[str1.len+str2.len..], str3);
    return res;
}

pub fn newUstrConcat3(self: *Heap, str1: []const u8, str2: []const u8, str3: []const u8) !Value {
    const obj = try newUstrUndef(self, str1.len + str2.len + str3.len);
    const dst = obj.string.mutSlice();
    @memcpy(dst[0..str1.len], str1);
    @memcpy(dst[str1.len..str1.len+str2.len], str2);
    @memcpy(dst[str1.len+str2.len..], str3);
    return Value.initPtr(obj);
}

pub fn init_ustr_concat(self: *Heap, str: []const u8, str2: []const u8) !Str {
    const res = try init_ustr_undef(self, str.len + str2.len);
    const dst = res.mutSlice();
    @memcpy(dst[0..str.len], str);
    @memcpy(dst[str.len..], str2);
    return res;
}

pub fn newUstrConcat(self: *Heap, str: []const u8, str2: []const u8) !Value {
    const obj = try newUstrUndef(self, str.len + str2.len);
    const dst = obj.string.mutSlice();
    @memcpy(dst[0..str.len], str);
    @memcpy(dst[str.len..], str2);
    return Value.initPtr(obj);
}

const Root = @This();

pub fn newBigObjectUndef(self: *cy.Heap, type_id: cy.TypeId, size: usize) !*cy.HeapObject {
    // First slot holds the typeId and rc.
    const obj = try allocBigObject(self, type_id, size);
    obj.object = .{
        .firstValue = undefined,
    };
    return obj;
}

pub fn lift(self: *cy.Heap, type_id: cy.TypeId, value: anytype) !Value {
    const val_t = @TypeOf(value);
    const object = try self.new_object_undef(type_id, @sizeOf(val_t));
    const ptr: *val_t = @ptrCast(object);
    ptr.* = value;
    return Value.initPtr(object);
}

pub fn new_object_undef(self: *cy.Heap, type_id: cy.TypeId, size: usize) !*cy.HeapObject {
    if (size <= 4 * 8) {
        return self.newSmallObjectUndef(type_id);
    } else {
        return self.newBigObjectUndef(type_id, size);
    }
}

pub fn init_astr_undef(self: *Heap, len: usize) !Str {
    const buf = try newStringBufferUndef(self, len);
    return .{
        .buf = @ptrCast(buf),
        .ptr = @ptrCast(&buf.raw_buffer.data),
        .len_ = @as(u64, len) | (1 << 63),
    };
}

pub fn newAstrUndef(self: *Heap, len: usize) !*cy.HeapObject {
    const obj = try allocPoolObject(self, bt.Str);
    obj.string = try init_astr_undef(self, len);
    return obj;
}

pub fn init_ustr_undef(self: *Heap, len: usize) !Str {
    const buf = try newStringBufferUndef(self, len);
    return .{
        .buf = @ptrCast(buf),
        .ptr = @ptrCast(&buf.raw_buffer.data),
        .len_ = len,
    };
}

pub fn newUstrUndef(self: *Heap, len: usize) !*HeapObject {
    const obj = try allocPoolObject(self, bt.Str);
    obj.string = try init_ustr_undef(self, len);
    return obj;
}

/// Consumes `buf` +1.
pub fn newUstrSlice(self: *Heap, slice: []const u8, buf: ?*StrBuffer) !Value {
    const obj = try allocPoolObject(self, bt.Str);
    obj.string = .{
        .buf = buf,
        .ptr = slice.ptr,
        .len_ = slice.len,
    };
    return Value.initPtr(obj);
}

/// Consumes `buf` +1.
pub fn init_ustr_slice(self: *Heap, slice: []const u8, buf: ?*StrBuffer) !Str {
    _ = self;
    return .{
        .buf = buf,
        .ptr = slice.ptr,
        .len_ = slice.len,
    };
}

/// Consumes `buf` +1.
pub fn init_astr_slice(self: *Heap, slice: []const u8, buf: ?*StrBuffer) !Str {
    _ = self;
    return .{
        .buf = buf,
        .ptr = slice.ptr,
        .len_ = @as(u64, slice.len) | (1 << 63),
    };
}

pub fn allocHostFuncUnion(self: *Heap, union_t: cy.TypeId, func: cy.ZHostFn) !Value {
    const obj = try allocPoolObject(self, union_t);
    obj.func = .{
        .kind = .host,
        .data = .{ .host = .{
            .ptr = @ptrCast(func),
        }},
    };
    return Value.initPtr(obj);
}

pub fn allocTccState(self: *Heap, state: *tcc.TCCState, optLib: ?*DynLib) !Value {
    // Without FFI the `tccState` object field is `void`, and nothing calls this.
    if (comptime !cy.hasFFI) return error.Unsupported;
    const obj = try allocPoolObject(self, bt.TccState);
    obj.tccState = .{
        .state = state,
        .lib = undefined,
        .hasDynLib = false,
    };
    if (optLib) |lib| {
        obj.tccState.lib = lib;
        obj.tccState.hasDynLib = true;
    }
    return Value.initPtr(obj);
}

pub fn allocBool(self: *Heap, pred: bool) !Value {
    const obj = try allocPoolObject(self, bt.Bool);
    obj.integer = .{
        .val = @intFromBool(pred),
    };
    return Value.initPtr(obj);
}

pub fn allocInt(self: *Heap, val: i64) !Value {
    const obj = try allocPoolObject(self, bt.I64);
    obj.integer = .{
        .val = val,
    };
    return Value.initPtr(obj);
}

pub fn allocBoxValue(self: *Heap, type_id: cy.TypeId, value: Value) !Value {
    const obj = try allocPoolObject(self, type_id);
    obj.object = .{
        .firstValue = value,
    };
    return Value.initPtr(obj);
}

pub fn allocObject2(self: *Heap, type_id: cy.TypeId, size: usize, fields: []const Value) !Value {
    if (size <= 4) {
        return self.allocObjectSmall(type_id, fields);
    } else {
        return self.allocObject(type_id, fields);
    }
}

/// Allocates an object outside of the object pool.
pub fn allocObject(self: *Heap, type_id: cy.TypeId, fields: []const Value) !Value {
    // First slot holds the typeId and rc.
    const obj = try allocBigObject(self, type_id, fields.len * @sizeOf(Value));
    obj.object = .{
        .firstValue = undefined,
    };
    const dst = obj.object.getValuesPtr();
    @memcpy(dst[0..fields.len], fields);

    return Value.initPtr(obj);
}

pub fn allocObjectSmall(self: *Heap, type_id: cy.TypeId, fields: []const Value) !Value {
    const obj = try allocPoolObject(self, type_id);
    obj.object = .{
        .firstValue = undefined,
    };

    const dst = obj.object.getValuesPtr();
    @memcpy(dst[0..fields.len], fields);

    return Value.initPtr(obj);
}

pub fn newSmallObjectUndef(self: *Heap, type_id: cy.TypeId) !*HeapObject {
    const obj = try allocPoolObject(self, type_id);
    obj.object = .{
        .firstValue = undefined,
    };
    return obj;
}

pub fn allocFunc(self: *Heap, union_t: cy.TypeId, func_ptr: Value) !Value {
    if (func_ptr.val >> 63 != 0) {
        const ptr = func_ptr.val & ~(@as(u64, 1) << 63);
        const addr: usize = @intCast(ptr);
        return allocHostFuncUnion(self, union_t, @ptrFromInt(addr));
    } else {
        const addr: usize = @intCast(func_ptr.val);
        return allocBcFuncUnion(self, union_t, @ptrFromInt(addr));
    }
}

// User bytes excludes the type header.
pub const MaxPoolObjectUserBytes = @sizeOf(PoolObject) - 8;

pub fn traceAlloc(self: *Heap, ptr: *HeapObject) !void {
    // log.tracev("alloc {*} {} {}", .{ptr, ptr.getTypeId(), vm.c.debugPc});
    const event_id = self.next_trace_event();
    try self.objectTraceMap.put(self.alloc, ptr, .{
        .alloc_event = event_id,
        .alloc_ctx = self.c.ctx,
        .free_ctx = null,
        .free_type = null,
        .free_event = 0,
    });
}

pub fn getObjectAllocEvent(vm: *Heap, ptr: *HeapObject) u64 {
    return vm.objectTraceMap.get(ptr).?.alloc_event;
}

pub fn isObjectAlreadyFreed(self: *Heap, obj: *cy.HeapObject) bool {
    // NOTE: Cannot check pointer contents since it could be an invalidated big object.
    if (self.objectTraceMap.get(obj)) |trace| {
        // For external objects check for trace entry.
        if (trace.free_ctx != null) {
            return true;
        }
    }
    return false;
}

test "Free object invalidation." {
    var vm: cy.VM = undefined;
    try vm.init(t.alloc);
    defer vm.deinit(false);

    // Invalidation only happens in trace mode.
    if (cy.Trace) {
        // Free pool object with no previous free slot invalidates object pointer.
        var obj = try vm.main_thread.heap.allocPoolObject(0);
        vm.main_thread.heap.freePoolObject(obj);
        try t.eq(obj.header().object.meta, cy.NullId);

        // Free pool object with previous free slot invalidates object pointer.
        var obj1 = try vm.main_thread.heap.allocPoolObject(0);
        var obj2 = try vm.main_thread.heap.allocPoolObject(0);
        vm.main_thread.heap.freePoolObject(obj1); // Previous slot is freed.
        vm.main_thread.heap.freePoolObject(obj2);
        try t.eq(obj1.header().object.meta, cy.NullId);
        try t.eq(obj2.header().object.meta, cy.NullId);

        // Free external object invalidates object pointer.
        obj = try vm.main_thread.heap.allocBigObject(0, 40);
        vm.main_thread.heap.c.ctx = 123;
        vm.main_thread.heap.freeBigObject(obj, 40);
        try t.eq(isObjectAlreadyFreed(&vm.main_thread.heap, obj), true);
    }
}

// `vm.h` mirrors this offset with padding measured per build mode. See the same check in `vm.zig`.
comptime {
    if (@offsetOf(Heap, "c") != @offsetOf(vmc.ZHeap, "c")) {
        @compileError(std.fmt.comptimePrint("ZHeap padding: Zig Heap.c is at {}, C ZHeap.c is at {}", .{ @offsetOf(Heap, "c"), @offsetOf(vmc.ZHeap, "c") }));
    }
}

test "heap internals." {
    try t.eq(@offsetOf(Heap, "c"), @offsetOf(vmc.ZHeap, "c"));

    // `AsyncTask` holds a bare union, which carries a hidden tag only with runtime safety.
    try t.eq(if (std.debug.runtime_safety) 24 else 16, @sizeOf(AsyncTask));
    if (cy.is32Bit) {
        try t.eq(40, @sizeOf(MapValue));
        try t.eq(16, @sizeOf(MapIterator));
    } else {
        if (builtin.target.os.tag != .windows) {
            try t.eq(48, @sizeOf(MapValue));
            try t.eq(16, @sizeOf(MapIterator));
        }
    }

    if (builtin.target.os.tag != .windows) { 
        try t.eq(@sizeOf(Func), 24);
        if (cy.is32Bit) {
            try t.eq(@sizeOf(Str), 16);
        } else {
            try t.eq(@sizeOf(Str), 24);
        }
        try t.eq(@sizeOf(Object), 8);
        if (cy.hasFFI) {
            try t.eq(@sizeOf(TccState), 24);
        }
    }

    try t.eq(@sizeOf(PoolObject), 40);
    try t.eq(@alignOf(HeapObject), 8);
    try t.eq(@sizeOf(HeapPage), 40 * 102);
    try t.eq(@alignOf(HeapPage), 8);

    var func_u: Func = undefined;
    const c_func_u: *vmc.FuncUnion = @ptrCast(&func_u);
    try t.eq(@intFromPtr(&func_u.data.closure.pc), @intFromPtr(&c_func_u.data.closure.pc));
    try t.eq(&func_u.data.closure.numCaptured, &c_func_u.data.closure.numCaptured);
    try t.eq(@intFromPtr(&func_u.data.closure.firstCapturedVal), @intFromPtr(&c_func_u.data.closure.firstCapturedVal));
    try t.eq(@intFromPtr(&func_u.data.closure.firstCapturedVal), @intFromPtr(&func_u) + 24);
}
