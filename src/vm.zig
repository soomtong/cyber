const std = @import("std");
const DynLib = @import("dynlib.zig").DynLib;
const builtin = @import("builtin");
const build_config = @import("build_config");
const aarch64 = builtin.target.cpu.arch == .aarch64;
const stdx = @import("stdx");
const fatal = cy.fatal;
const zt = stdx.testing;
const tcc = @import("tcc");

const vmc = @import("vmc");
const fmt = @import("fmt.zig");
const v = fmt.v;
const cy = @import("cyber.zig");
const C = @import("capi.zig");
const bt = cy.types.BuiltinTypes;
const sema = cy.sema;
const types = cy.types;
const worker = cy.worker;
const core = @import("builtins/core.zig");
const bindings = @import("builtins/bindings.zig");
const Value = cy.Value;
const debug = @import("debug.zig");
const http = @import("http.zig");
const HeapObject = cy.HeapObject;
const UserVM = cy.UserVM;

const logger = cy.log.scoped(.vm);

// Tracing for the main thread.
const trace_panic_at_event: u64 = 0;
const trace_track_object_event: u64 = 0;

const VMC = extern struct {
    rw_lock: cy.sync.RWLock,

    types_ptr: [*]vmc.TypeInfo,
    types_len: usize,

    vtables: ?[*]vmc.VTable,
};

/// Cleanups that hosts registered with `cl_vm_add_cleanup` or `cl_thread_add_cleanup`. They run when the
/// main thread's heap is swept (a panic or an interrupt of the eval) and when the VM is deinited. The cleanups of a
/// spawned thread (`owner`) run when that thread panics, since its values went away with its heap (N-59). A result that
/// was not awaited is destructed first (`Pool.dropUnclaimedResults`), which removes the cleanups of its values. When the thread
/// is freed, the VM takes over the cleanups that are left. A host function on any thread of the VM may add or remove a
/// cleanup.
/// Kept in `VM.data` ("cleanups"), because a field of `VM` would move `VM.c`, whose offset `vm.h` mirrors.
pub const Cleanups = struct {
    list: std.ArrayList(Cleanup) = .empty,
    /// The threads that a `spawn` abandoned (`Thread.abandonSendTarget`), under the same lock. They never run. Their
    /// heaps live until the end of the VM, because the thread that spawned them may hold their objects.
    abandoned: std.ArrayList(*cy.Thread) = .empty,
    locked: std.atomic.Value(bool) = .init(false),
    next_id: u64 = 1,

    pub const Cleanup = struct {
        id: u64,
        func: C.CleanupFn,
        ctx: ?*anyopaque,
        /// The thread whose value the cleanup stands in for, or null for one of the VM.
        owner: ?*cy.Thread,
    };

    fn lock(self: *Cleanups) void {
        while (self.locked.cmpxchgWeak(false, true, .acquire, .monotonic) != null) {
            std.atomic.spinLoopHint();
        }
    }

    fn unlock(self: *Cleanups) void {
        self.locked.store(false, .release);
    }
};

pub const VM = struct {
    c: VMC,

    alloc: std.mem.Allocator,

    main_thread: *cy.Thread,

    // Not protected for incremental compilation.
    globals: std.ArrayList(*GlobalSym),

    shared_states: std.ArrayList(*cy.sync.FutureSyncState),

    // Protects `shared_states`.
    // TODO: Make lock-free.
    shared_state_mutex: std.Io.Mutex = .init,


    /// Functions are relocated at compile-time except extern functions which are generated at runtime.
    funcSyms: std.ArrayList(FuncSymbol),

    /// Host func ptr to rt func id.
    host_funcs: std.AutoHashMapUnmanaged(*anyopaque, usize),

    /// `TRACE` mode only.
    types: std.ArrayList(TypeInfo),

    funcSymDetails: std.ArrayList(FuncSymDetail),

    /// Stores insts that were modified to restore them later.
    inlineSaves: std.AutoHashMapUnmanaged(u32, [*]const u8),

    /// For REPL to persist locals from previous run.
    env_local_saves: std.ArrayList(LocalSave),
    env_local_saves_map: std.StringHashMapUnmanaged(usize),

    dyn_libs: if (cy.hasFFI) std.ArrayList(*DynLib) else std.ArrayList(*anyopaque),

    next_thread_id: usize,

    u8Buf: std.ArrayList(u8),

    /// Tasks in this queue are ready to be executed (not in a waiting state).
    /// `queueTask` appends tasks here.
    task_nodes: std.ArrayList(cy.heap.AsyncTaskNode),

    /// vtables for trait impls, each vtable contains func ids.
    vtables: std.ArrayList(vmc.VTable),

    /// Sorted by buffer pointer.
    debug_tables: []const cy.DebugTableEntry, 

    worker_pool: worker.Pool,

    compiler: *cy.Compiler,
    sema: *cy.sema.Sema,

    /// User data ptr. Useful for embedders.
    userData: ?*anyopaque,

    /// Map of arbitrary data pointers.
    data: std.StringHashMapUnmanaged(?*anyopaque),

    /// Host write hook.
    print: C.PrintFn,
    print_err: C.PrintErrorFn,
    log_fn: C.LogFn,

    /// One TCC state for each `@initBindLib` that ran. A state cannot compile again after it was relocated, and
    /// its code stays in use, so a session that binds extern functions in a later eval adds a state.
    tcc_states: if (cy.hasFFI) std.ArrayList(*tcc.TCCState) else std.ArrayList(*anyopaque),
    placeholder: Value = undefined,

    config: C.EvalConfig,

    /// Whether this VM is already deinited. Used to skip the next deinit to avoid using undefined memory.
    deinited: bool,
    padding7: bool = undefined,

    tempBuf: [128]u8 align(4),

    last_res: C.ResultCode,

    num_evals: u32,

    /// Save vm state at the end of execution so that a subsequent eval knows where it left off
    /// from a the previous bytecode buffer.
    num_cont_evals: u32,

    /// Inits the VM. `child` is the host's allocator. Everything the VM allocates goes through a `MemAccount` on top of
    /// `child`. `deinit` frees the `MemAccount` and puts `child` back in its place, because the host frees the VM
    /// itself with `child`.
    /// Leaves nothing allocated when it fails: the host frees `self` with `child`.
    pub fn init(self: *VM, child: std.mem.Allocator) !void {
        // Once the main thread and the data exist, `deinit` frees whatever else the init built.
        var whole = false;
        errdefer if (whole) self.deinit(false);
        const acct = try child.create(cy.MemAccount);
        errdefer if (!whole) child.destroy(acct);
        acct.* = .{ .child = child };
        const alloc = acct.allocator();

        var num_cpus: usize = 1;
        if (build_config.threads) {
            // At least 2 workers: a task that waits for a socket holds its worker, and two servers on threads
            // (a test, an example with pretend servers) must not wait on each other on a machine with 1 or 2 CPUs.
            // The count is unknown when a sandbox denies the call.
            num_cpus = @max(std.Thread.getCpuCount() catch 1, 3);
        }
        self.* = .{
            .alloc = alloc,
            .compiler = undefined,
            .sema = undefined,
            .worker_pool = try worker.Pool.init(self, num_cpus-1),
            .globals = .empty,
            .shared_states = .empty,
            .c = .{
                .types_ptr = undefined,
                .types_len = 0,
                .vtables = null,
                .rw_lock = .{},
            },
            .next_thread_id = 1,
            .main_thread = undefined,
            .funcSyms = .empty,
            .host_funcs = .empty,
            .types = .empty,
            .funcSymDetails = .empty,
            .inlineSaves = .empty,
            .u8Buf = .empty,
            .debug_tables = &.{},
            .deinited = false,
            .config = C.defaultEvalConfig(),
            .userData = null,
            .data = .empty,
            .print = default_print,
            .print_err = default_print_err,
            .log_fn = default_log,
            .tempBuf = undefined,
            .last_res = C.Success,
            .num_evals = 0,
            .num_cont_evals = 0,
            .task_nodes = .empty,
            .vtables = .empty,
            .env_local_saves = .empty,
            .env_local_saves_map = .empty,
            .dyn_libs = .empty,
            .tcc_states = .empty,
        };
        errdefer if (!whole) self.worker_pool.deinit(self.alloc);
        self.compiler = try self.alloc.create(cy.Compiler);
        errdefer if (!whole) self.alloc.destroy(self.compiler);
        self.sema = &self.compiler.sema;
        try self.compiler.init(self);
        errdefer if (!whole) self.compiler.deinit(false);

        self.main_thread = try self.alloc.create(cy.Thread);
        errdefer if (!whole) self.alloc.destroy(self.main_thread);
        try self.main_thread.init(0, alloc, self);
        errdefer if (!whole) self.main_thread.deinit(false);
        if (cy.Trace) {
            self.main_thread.heap.c.trace_panic_at_event = trace_panic_at_event;
            self.main_thread.heap.c.trace_track_object_event = trace_track_object_event;
        }

        try self.data.ensureTotalCapacity(self.alloc, 2);
        errdefer if (!whole) self.data.deinit(self.alloc);
        const data = try self.alloc.create(cy.core.BuiltinsData);
        errdefer if (!whole) self.alloc.destroy(data);
        const cleanups = try self.alloc.create(Cleanups);
        cleanups.* = .{};
        self.data.putAssumeCapacity("builtins", data);
        self.data.putAssumeCapacity("cleanups", cleanups);
        whole = true;

        try self.funcSyms.ensureTotalCapacityPrecise(self.alloc, 255);
        try @call(.never_inline, cy.bindings.bindCore, .{self});
    }

    pub fn deinit(self: *VM, reset: bool) void {
        if (self.deinited) {
            return;
        }

        // A suspended eval still owns its stack values. Unwind it like an interrupt first.
        if (self.isSuspended()) {
            self.abandonEval();
            // Nobody reads the panic of the abandoned eval, and the thread deinit below frees its message.
            self.main_thread.free_panic();
            self.main_thread.c.panic_type = vmc.PANIC_NONE;
        }

        // A future that was never awaited can leave a spawned thread running or queued. Stop it before
        // the worker threads are joined.
        self.stopSpawnedThreads();
        // The scopes of the main thread let go of their threads now: their queues are freed after the states.
        cy.fiber_wait.releaseAllScopeThreads(self.main_thread);
        // A done thread keeps its result until its future is awaited or destructed. Free the threads whose future was
        // neither, while their drop functions still exist. The `@deinit` of a `File` or a `Conn` in a result removes its
        // cleanup, so this comes before the cleanups: a handle that a cleanup closed first would be closed twice.
        if (comptime build_config.threads) {
            self.worker_pool.dropUnclaimedResults();
        }
        // A `spawn` of the main thread that has not started its thread frees it while the types of its values still
        // exist (N-125).
        self.main_thread.dropUnstarted();
        // Before the sweep below frees the values that the cleanups stand in for.
        self.runCleanups();

        // The REPL result shares its heap objects with an abandoned main local, so it is released before the
        // sweep below frees them.
        self.dropMainResult(true);
        if (self.config.single_run or self.config.persist_main) {
            // Release ops for the main block were skipped (`sema_local.shouldGenMainScopeReleaseOps`), so its
            // locals still own heap objects and raw buffers. Sweep them like the panic path does, before
            // the compiler deinit frees the types that give each object's size.
            _ = cy.thread.freeHeapPages(self.main_thread) catch cy.fatal();
        }
        // Before the types go: the sweep of a heap needs the size of each object.
        self.freeAbandonedThreads(reset);

        if (!reset) {
            const data = self.getData(*cy.core.BuiltinsData, "builtins");
            self.alloc.destroy(data);
            _ = self.data.remove("builtins");
            const cleanups = self.getData(*Cleanups, "cleanups");
            cleanups.list.deinit(self.alloc);
            self.alloc.destroy(cleanups);
            _ = self.data.remove("cleanups");
        }

        if (!reset) {
            if (cy.hasFFI) {
                for (self.tcc_states.items) |state| {
                    tcc.tcc_delete(state);
                }
                self.tcc_states.deinit(self.alloc);
                for (self.dyn_libs.items) |lib| {
                    lib.close();
                    self.alloc.destroy(lib);
                }
                self.dyn_libs.deinit(self.alloc);
            }
        }

        for (self.env_local_saves.items) |save| {
            save.deinit(self.alloc);
        }
        if (reset) {
            self.env_local_saves.clearRetainingCapacity();
            self.env_local_saves_map.clearRetainingCapacity();
        } else {
            self.env_local_saves.deinit(self.alloc);
            self.env_local_saves_map.deinit(self.alloc);
        }

        // Deinit compiler first since it depends on buffers from parser.
        if (reset) {
            self.compiler.deinit(true);
        } else {
            self.compiler.deinit(false);
            self.alloc.destroy(self.compiler);
        }

        if (reset) {
            self.task_nodes.clearRetainingCapacity();
        } else {
            self.task_nodes.deinit(self.alloc);
        }

        for (self.types.items) |*info| {
            info.deinit(self.alloc);
        }

        if (reset) {
            self.funcSyms.clearRetainingCapacity();
            self.host_funcs.clearRetainingCapacity();
            self.types.clearRetainingCapacity();
            self.funcSymDetails.clearRetainingCapacity();
        } else {
            self.funcSyms.deinit(self.alloc);
            self.host_funcs.deinit(self.alloc);
            self.types.deinit(self.alloc);
            self.funcSymDetails.deinit(self.alloc);
        }

        for (self.shared_states.items) |state| {
            if (state.panic_msg()) |msg| {
                self.alloc.free(msg);
            }
            if (state.panic_trace()) |trace| {
                self.alloc.free(trace);
            }
            self.alloc.destroy(state);
        }
        if (reset) {
            self.shared_states.clearRetainingCapacity();
        } else {
            self.shared_states.deinit(self.alloc);
        }

        for (self.globals.items) |global| {
            global.deinit(self.alloc);
            self.alloc.destroy(global);
        }
        if (reset) {
            self.globals.clearRetainingCapacity();
        } else {
            self.globals.deinit(self.alloc);
        }

        self.c.types_len = 0;

        if (reset) {
            self.u8Buf.clearRetainingCapacity();
        } else {
            self.u8Buf.deinit(self.alloc);
        }

        var iter = self.inlineSaves.valueIterator();
        while (iter.next()) |it| {
            switch (@as(cy.bindings.QuickenType, @fromBackingInt(@intCast(it.*[0])))) {
                // .binOp => {
                //     self.alloc.free(it.*[0..vmc.CALL_OBJ_SYM_INST_LEN + 1]);
                // },
                _ => unreachable,
            }
        }
        if (reset) {
            self.inlineSaves.clearRetainingCapacity();
        } else {
            self.inlineSaves.deinit(self.alloc);
        }

        for (self.vtables.items) |vtable| {
            self.alloc.free(vtable.ptr[0..vtable.len]);
        }
        if (reset) {
            self.vtables.clearRetainingCapacity();
        } else {
            self.vtables.deinit(self.alloc);
        }

        if (!reset) {
            self.data.deinit(self.alloc);
        }

        if (!reset) {
            self.deinited = true;
        }

        if (!reset) {
            self.worker_pool.deinit(self.alloc);
        }

        self.main_thread.deinit(reset);
        if (reset) self.main_thread.c.check_globals = 0;
        if (!reset) {
            self.alloc.destroy(self.main_thread);
        }

        if (!reset) {
            const acct = cy.MemAccount.of(self.alloc).?;
            self.alloc = acct.child;
            self.alloc.destroy(acct);
        }
    }

    pub fn memAccount(self: *const VM) *cy.MemAccount {
        return cy.MemAccount.of(self.alloc).?;
    }

    /// Checks `src` against the current session. The persisted locals and the declarations of earlier evals are
    /// visible. Nothing is run, and nothing the source declares is kept for the next eval (`Compiler.main_discarded`).
    /// Unlike `compile`, this does not reset the VM (F-05).
    /// Code is still generated, so that a module that this source is the first to load (`use math`) is complete. The
    /// next eval that runs initializes the module (`emit_program_init_func`).
    pub fn validate(self: *VM, srcUri: []const u8, src: ?[]const u8, config: C.ValidateConfig) !void {
        _ = config;
        if (self.isSuspended()) {
            return error.Suspended;
        }
        if (self.compiler.first_compile_failed or self.compiler.alloc_failed) {
            // Same as `eval`: start over instead of compiling on top of the half-built first compile (F-04).
            try self.resetVM();
        }
        try self.compiler.reinitPerRun();

        var compile_c = C.defaultCompileConfig();
        compile_c.single_run = self.config.single_run;
        compile_c.gen_all_debug_syms = cy.Trace;
        compile_c.persist_main = self.config.persist_main;
        compile_c.deny_raw_ptrs = self.config.deny_raw_ptrs;
        compile_c.deny_spawn = self.config.deny_spawn;
        compile_c.deny_ffi = self.config.deny_ffi;
        defer self.compiler.main_discarded = true;
        _ = try self.compiler.compile(srcUri, src, compile_c);
        // A method that the source declares for a type of an earlier eval is not kept either (F-199).
        self.compiler.discardLateDecls();
    }

    /// Compiles `src` as a whole program and resets the VM first. See `validate` to check source against the
    /// current session.
    pub fn compile(self: *VM, srcUri: []const u8, src: ?[]const u8, config: C.CompileConfig) !cy.CompileResult {
        if (self.isSuspended()) {
            return error.Suspended;
        }
        try self.resetVM();
        self.config = C.defaultEvalConfig();
        self.config.single_run = config.single_run;
        self.config.gen_all_debug_syms = true;
        // A program compiled here may run, and `validate` compiles with these.
        self.config.deny_raw_ptrs = config.deny_raw_ptrs;
        self.config.deny_spawn = config.deny_spawn;
        self.config.deny_ffi = config.deny_ffi;

        var tt = cy.debug.timer();
        const res = try self.compiler.compile(srcUri, src, config);

        // Sync debug table for debug output.
        if (!config.skip_codegen) {
            self.debug_tables = self.compiler.debug_tables.items;
        }
        tt.endPrintVerbose("compile");
        return res;
    }

    pub fn resetVM(self: *VM) !void {
        self.deinit(true);
        try @call(.never_inline, cy.bindings.bindCore, .{self});

        self.num_cont_evals = 0;

        // Reset flags for next reset/deinit.
        self.deinited = false;

        // Before reinit, everything in VM, VMcompiler should be cleared.

        try self.compiler.reinitPerRun();
        self.compiler.cont = false;
        self.compiler.first_compile_failed = false;
        self.compiler.alloc_failed = false;
        self.compiler.host_error = null;
        self.compiler.last_compile_failed = false;
        self.compiler.main_discarded = false;
    }

    /// Marks every chunk with generated code as initialized after a program ran: this program or an earlier one ran the
    /// `@init` and the extern binding of the chunk. See `compiler.emit_program_init_func` (F-05).
    fn markChunksInited(self: *VM) void {
        for (self.compiler.chunks.items) |chunk| {
            if (chunk.rt_ready) chunk.rt_inited = true;
        }
    }

    /// The producer of `state` ended: marks it (`ended`) and drops its use, and that of the parent's state.
    pub fn releaseProducer(self: *VM, state: *cy.sync.FutureSyncState) void {
        const parent = state.parent;
        @atomicStore(u8, &state.ended, 1, .release);
        self.releaseSharedState(state);
        if (parent) |p| self.releaseSharedState(p);
    }

    /// Drops one use of a spawned thread's future state (`FutureSyncState.refs`): the owner's when the `FutureValue` is
    /// destructed, the producer's when its task ends, or that of a scope or a child thread. The last one removes the
    /// state from `shared_states` and frees it, so a script that spawns in a loop does not grow the list.
    pub fn releaseSharedState(self: *VM, state: *cy.sync.FutureSyncState) void {
        if (@atomicRmw(u32, &state.refs, .Sub, 1, .acq_rel) != 1) return;
        {
            self.shared_state_mutex.lockUncancelable(stdx.io());
            defer self.shared_state_mutex.unlock(stdx.io());
            const idx = state.index;
            std.debug.assert(self.shared_states.items[idx] == state);
            _ = self.shared_states.swapRemove(idx);
            if (idx < self.shared_states.items.len) {
                self.shared_states.items[idx].index = idx;
            }
        }
        if (state.panic_msg()) |msg| {
            self.alloc.free(msg);
        }
        if (state.panic_trace()) |trace| {
            self.alloc.free(trace);
        }
        self.alloc.destroy(state);
    }

    pub fn addCleanup(self: *VM, func: C.CleanupFn, ctx: ?*anyopaque, owner: ?*cy.Thread) !u64 {
        const cleanups = self.getData(*Cleanups, "cleanups");
        cleanups.lock();
        defer cleanups.unlock();
        const id = cleanups.next_id;
        try cleanups.list.append(self.alloc, .{ .id = id, .func = func, .ctx = ctx, .owner = owner });
        cleanups.next_id += 1;
        return id;
    }

    pub fn removeCleanup(self: *VM, id: u64) void {
        const cleanups = self.getData(*Cleanups, "cleanups");
        cleanups.lock();
        defer cleanups.unlock();
        // The ids only grow and the list keeps its order. A server can hold thousands of sockets.
        const items = cleanups.list.items;
        const i = std.sort.lowerBound(Cleanups.Cleanup, items, id, struct {
            fn order(want: u64, item: Cleanups.Cleanup) std.math.Order {
                return std.math.order(want, item.id);
            }
        }.order);
        if (i < items.len and items[i].id == id) _ = cleanups.list.orderedRemove(i);
    }

    /// Runs the registered cleanups, newest first, and forgets them. A cleanup may add or remove others.
    pub fn runCleanups(self: *VM) void {
        const cleanups = self.getData(*Cleanups, "cleanups");
        while (true) {
            cleanups.lock();
            const cleanup = cleanups.list.pop();
            cleanups.unlock();
            const c = cleanup orelse break;
            if (c.func) |func| func(c.ctx);
        }
    }

    /// Runs the cleanups that `owner` registered, newest first, and forgets them: its heap was swept.
    /// The others stay. A cleanup may add or remove others.
    /// For the main thread it also runs those of the VM (no owner), after `dropUnclaimedResults`.
    pub fn addAbandonedThread(self: *VM, thread: *cy.Thread) !void {
        const cleanups = self.getData(*Cleanups, "cleanups");
        cleanups.lock();
        defer cleanups.unlock();
        try cleanups.abandoned.append(self.alloc, thread);
    }

    /// Frees the abandoned threads, after every heap that could hold their objects let go of them. Their objects are
    /// freed without their `@deinit`, as at a panic (`freeHeapPages`).
    fn freeAbandonedThreads(self: *VM, reset: bool) void {
        // The main thread is the last that could hold their objects, and from here on it frees nothing of theirs.
        self.main_thread.send_memo.abandoned.clearRetainingCapacity();
        self.main_thread.send_memo.abandoned_threads.clearRetainingCapacity();
        self.main_thread.updateSending();
        const cleanups = self.getData(*Cleanups, "cleanups");
        for (cleanups.abandoned.items) |thread| {
            _ = cy.thread.freeHeapPages(thread) catch {};
            self.runThreadCleanups(thread);
            thread.deinit(false);
            self.alloc.destroy(thread);
        }
        if (reset) cleanups.abandoned.clearRetainingCapacity() else cleanups.abandoned.deinit(self.alloc);
    }

    pub fn runThreadCleanups(self: *VM, owner: *cy.Thread) void {
        const is_main = owner == self.main_thread;
        // A thread freed after the VM let go of its cleanups (its deinit) has none left: they ran before.
        const cleanups: *Cleanups = @ptrCast(@alignCast(self.data.get("cleanups") orelse return));
        while (true) {
            cleanups.lock();
            var found: ?Cleanups.Cleanup = null;
            var i = cleanups.list.items.len;
            while (i > 0) {
                i -= 1;
                const c_owner = cleanups.list.items[i].owner;
                if (c_owner == owner or (is_main and c_owner == null)) {
                    found = cleanups.list.orderedRemove(i);
                    break;
                }
            }
            cleanups.unlock();
            const c = found orelse break;
            if (c.func) |func| func(c.ctx);
        }
    }

    /// Hands the cleanups that `owner` registered over to the VM (no owner), because `owner` is freed.
    pub fn disownThreadCleanups(self: *VM, owner: *cy.Thread) void {
        // A thread freed after the VM let go of its cleanups (its deinit) has none left: they ran before.
        const cleanups: *Cleanups = @ptrCast(@alignCast(self.data.get("cleanups") orelse return));
        cleanups.lock();
        defer cleanups.unlock();
        for (cleanups.list.items) |*c| {
            if (c.owner == owner) c.owner = null;
        }
    }

    /// Asks every spawned thread to stop at its next checkpoint and waits until the worker pool is idle.
    /// A thread blocked inside a host function is waited for.
    pub fn stopSpawnedThreads(self: *VM) void {
        if (comptime !build_config.threads) return;
        const set = @cmpxchgStrong(u8, self.main_thread.c.interrupt, 0, 2, .acq_rel, .monotonic) == null;
        self.worker_pool.wait_idle();
        if (set) {
            @atomicStore(u8, self.main_thread.c.interrupt, 0, .release);
        }
    }

    /// Copies the main locals tracked during the last eval off the stack so the next eval can restore them.
    fn copyMainLocalSaves(self: *VM) !void {
        const stack = self.main_thread.c.stack();
        for (self.env_local_saves.items) |*save| {
            if (save.owned) continue;
            save.value = try self.alloc.dupe(cy.Value, stack[save.stack_off..save.stack_off + save.reg_size]);
            save.owned = true;
        }
    }

    /// Destructs and frees the previous REPL result. `destruct` is false after a panic freed the heap.
    pub fn dropMainResult(self: *VM, destruct: bool) void {
        const res = self.compiler.main_res orelse return;
        if (res.value.len > 0) {
            if (destruct and !res.borrowed) self.main_thread.heap.destructValueAt(res.val_t, @ptrCast(res.value.ptr));
            self.alloc.free(res.value);
        }
        self.compiler.main_res = null;
    }

    /// Frees the bookkeeping of the tracked main locals after a panic. The values themselves are gone: the panic
    /// unwound the main frame and freed the thread's heap.
    fn dropMainLocalSaves(self: *VM) void {
        for (self.env_local_saves.items) |save| {
            save.deinit(self.alloc);
        }
        self.env_local_saves.clearRetainingCapacity();
        self.env_local_saves_map.clearRetainingCapacity();
        // The values are gone, the moved ones with them.
        self.compiler.clearMovedMainLocals();
    }

    /// The tail of an eval whose program ran to its end: carries the main locals over and returns the result.
    fn finishExec(self: *VM, val: *Value) !C.EvalResult {
        self.markChunksInited();
        try self.checkCycles();
        if (self.config.persist_main) {
            self.copyMainLocalSaves() catch |err| {
                // The program ran, but its main locals cannot be carried over. The next eval starts over.
                self.compiler.alloc_failed = true;
                return err;
            };
        }
        if (self.compiler.main_res) |*main_res| {
            // Copied now, before another eval reuses the stack. The VM owns the copy until the next eval.
            const stack = self.main_thread.c.stack();
            main_res.value = self.alloc.dupe(cy.Value, stack[main_res.stack_off..main_res.stack_off + main_res.reg_size]) catch |err| {
                self.compiler.main_res = null;
                return err;
            };
            return .{
                .res = @ptrCast(main_res.value.ptr),
                .res_t = main_res.val_t.id(),
            };
        }
        if (self.compiler.main_func) |main_func| {
            const ret_t = main_func.sig.ret;
            const reg_size = ret_t.reg_size();
            if (reg_size > 0) {
                // What `main` returned is not released by the main block (`_main_res` is not a live local).
                // The VM owns it like a REPL result: until the next eval, `cl_vm_release_result` or the deinit.
                const stack = self.main_thread.c.stack();
                const stack_off = (@intFromPtr(val) - @intFromPtr(stack.ptr)) / @sizeOf(Value);
                const copy = try self.alloc.dupe(cy.Value, stack[stack_off..stack_off + reg_size]);
                self.compiler.main_res = .{
                    .val_t = ret_t,
                    .stack_off = stack_off,
                    .reg_size = reg_size,
                    .borrowed = false,
                    .value = copy,
                };
                return .{
                    .res = @ptrCast(copy.ptr),
                    .res_t = ret_t.id(),
                };
            }
        }
        return .{
            .res = @ptrCast(val),
            .res_t = if (self.compiler.main_func) |main_func| main_func.sig.ret.id() else bt.Void,
        };
    }

    /// Panics the eval when objects outlived the program: a `^T` cycle keeps them alive (`Thread.check_memory`).
    /// Like at any panic, the heap is swept without the objects' `@deinit`.
    /// The check needs a main block that released its locals and the globals, and objects that only a cycle can keep
    /// alive. So it is skipped:
    /// - With `persist_main` or `single_run`.
    /// - When `main` returns a value that owns heap objects, which the VM keeps for the host.
    /// - When the heap was not empty at the start (main locals of an earlier `persist_main` eval, values that the host
    ///   owns).
    /// - When the host kept a reference during the eval (`cl_thread_retain`).
    fn checkCycles(self: *VM) !void {
        if (self.config.persist_main or self.config.single_run) return;
        if (self.main_thread.objects_at_eval_start > 0 or self.env_local_saves.items.len > 0) return;
        if (self.main_thread.host_retained) return;
        if (self.compiler.main_func) |main_func| {
            if (main_func.sig.ret.isManaged()) return;
        }
        const t = self.main_thread;
        const check = try t.check_memory();
        if (check.num_cyc_objects == 0) return;

        // A thread whose future was not awaited can still run. As in `Thread.handleInterrupt`, it stops before the
        // cleanups free the `Process` or `Watcher` that it uses (N-124).
        self.stopSpawnedThreads();

        if (t.allocCycleMsg(t.alloc, "after the program ended")) |msg| {
            t.setPanicMsg(msg);
        } else |_| {
            const msg: []const u8 = "OutOfMemory";
            t.setPanicStaticMsg(msg);
        }
        // The program ended, so the panic has no frames.
        t.stack_trace.deinit(t.alloc);
        t.stack_trace.frames = &.{};
        t.compact_trace.clearAndFree(t.alloc);

        _ = try cy.thread.freeHeapPages(t);
        if (comptime build_config.threads) self.worker_pool.dropUnclaimedResults();
        // The values that the host cleanups stand in for are gone without their `@deinit`.
        self.runThreadCleanups(t);
        t.heap.releaseFreePages();
        self.dropMainResult(false);
        self.endGlobals();
        t.resetStack();
        return error.Panic;
    }

    /// The tail of an eval whose program stopped with `err`.
    fn failExec(self: *VM, err: anyerror) void {
        if (err == error.Await) {
            // Suspended at an `await`. The stack, the main locals and the bytecode are kept for `resumeEval`.
            return;
        }
        self.compiler.await_future = null;
        self.compiler.await_any = &.{};
        self.compiler.await_timer = false;
        self.markChunksInited();
        if (self.config.persist_main) self.dropMainLocalSaves();
        self.dropMainResult(false);
        // The main thread unwound and freed its heap. Its stack goes back to the initial size as well.
        if (err == error.Panic or err == error.Interrupted) {
            self.endGlobals();
            self.main_thread.resetStack();
        }
    }

    /// Marks the globals whose values are gone because the heap of the main thread was swept. A later eval that uses
    /// such a global panics (`zCheckGlobal`).
    fn endGlobals(self: *VM) void {
        for (self.globals.items) |global| {
            if (global.sym.type != .userVar) continue;
            const user_var = global.sym.cast(.userVar);
            if (user_var.ended != .no or !user_var.type.isManaged()) continue;
            user_var.ended = .swept;
            self.main_thread.c.check_globals = 1;
        }
    }

    /// Whether an eval is suspended at an `await` (`CL_AWAIT`).
    pub fn isSuspended(self: *const VM) bool {
        return self.compiler.await_future != null;
    }

    /// Continues the eval that is suspended at an `await`. The result follows the rules of `eval`.
    /// An interrupt request that came during the suspension is cleared, as at the start of an eval: the host has
    /// control during that time, and it drops a suspended eval with `abandonEval`. The fuel is not refilled.
    pub fn resumeEval(self: *VM) anyerror!C.EvalResult {
        if (!self.isSuspended()) {
            return error.NotSuspended;
        }
        self.compiler.await_future = null;
        self.compiler.await_any = &.{};
        self.compiler.await_timer = false;
        @atomicStore(u8, self.main_thread.c.interrupt, 0, .release);
        cy.Thread.exec_auto(self.main_thread, true) catch |err| {
            self.failExec(err);
            return err;
        };
        // NOTE: Same slot as `exec_bytecode`.
        return self.finishExec(&self.main_thread.c.stack_ptr[1]);
    }

    /// Drops the eval that is suspended at an `await`. The outcome is that of an interrupt: the main frame
    /// unwinds, the main locals are gone, the declarations stay and the VM takes the next eval.
    /// The panic summary of the main thread names the `await` that was abandoned.
    pub fn abandonEval(self: *VM) void {
        if (!self.isSuspended()) {
            return;
        }
        const t = self.main_thread;
        _ = t.ret_panic("The evaluation was abandoned while it awaited a future.");
        t.handleInterrupt() catch {};
        self.failExec(error.Interrupted);
    }

    pub fn eval(self: *VM, src_uri: []const u8, src: ?[]const u8, config: C.EvalConfig) !C.EvalResult {
        var tt = cy.debug.timer();

        if (self.isSuspended()) {
            return error.Suspended;
        }

        if (self.compiler.first_compile_failed or self.compiler.alloc_failed) {
            // Start over instead of compiling on top of the half-built first compile (F-04). Nothing from a failed
            // first compile is worth keeping, and the host's settings (fuel, stack limit, printer, user data) survive.
            // The same goes for a compile that ran out of memory at an arbitrary point (`Compiler.alloc_failed`).
            try self.resetVM();
        }

        self.config = config;
        self.dropMainResult(true);
        try self.compiler.reinitPerRun();

        var compile_c = C.defaultCompileConfig();
        compile_c.single_run = config.single_run;
        compile_c.gen_all_debug_syms = cy.Trace;
        compile_c.backend = config.backend;
        compile_c.persist_main = config.persist_main;
        compile_c.deny_raw_ptrs = config.deny_raw_ptrs;
        compile_c.deny_spawn = config.deny_spawn;
        compile_c.deny_ffi = config.deny_ffi;
        const res = try self.compiler.compile(src_uri, src, compile_c);
        tt.endPrintVerbose("compile");

        if (C.verbose()) {
            try debug.dumpBytecode(self, .{});
        }

        if (cy.Trace) {
            var i: u32 = 0;
            while (i < self.main_thread.c.trace.opCounts.len) : (i += 1) {
                self.main_thread.c.trace.opCounts[i] = .{
                    .code = i,
                    .count = 0,
                };
            }
            self.main_thread.c.trace.totalOpCounts = 0;
            self.main_thread.heap.c.numReleases = 0;
            self.main_thread.heap.c.numRetains = 0;
        }

        tt = cy.debug.timer();
        defer tt.endPrintVerbose("eval");

        const val = self.exec_bytecode(res.vm) catch |err| {
            self.failExec(err);
            return err;
        };
        return self.finishExec(val);
    }

    pub fn getData(self: *cy.VM, comptime T: type, key: []const u8) T {
        return @ptrCast(@alignCast(self.data.get(key).?));
    }

    pub fn popStackFrameCold(self: *VM, comptime numRetVals: u2) void {
        _ = self;
        @setRuntimeSafety(debug);
        switch (numRetVals) {
            2 => {
                logger.err("unsupported", .{});
            },
            3 => {
                // unreachable;
            },
            else => @compileError("Unsupported num return values."),
        }
    }

    fn popStackFrameLocal(self: *VM, pc: *usize, retLocal: u8, comptime numRetVals: u2) bool {
        @setRuntimeSafety(debug);
        _ = retLocal;
        _ = self;
        _ = pc;

        // If there are fewer return values than required from the function call,
        // fill the missing slots with the none value.
        switch (numRetVals) {
            0 => @compileError("Not supported."),
            1 => @compileError("Not supported."),
            else => @compileError("Unsupported num return values."),
        }
    }

    pub fn prepCtEval(self: *VM, buf: *cy.ByteCodeBuffer) !void {
        try self.prepEval(buf);
    }

    pub fn prepEval(self: *VM, buf: *cy.ByteCodeBuffer) !void {
        self.main_thread.free_panic();
        // A panic in a `@send` of a spawn result leaves its transfer open.
        self.main_thread.send_memo.clear(self.main_thread);
        self.main_thread.c.panic_type = vmc.PANIC_NONE;
        self.main_thread.objects_at_eval_start = self.main_thread.heap.count_objects();
        self.main_thread.host_retained = false;
        self.debug_tables = self.compiler.debug_tables.items;
    
        self.main_thread.c.pc = @ptrCast(&buf.ops.items[buf.main_pc]);

        self.main_thread.exitFibers();
        self.main_thread.c.host_depth = 0;
        self.main_thread.c.no_suspend = 0;
        try self.main_thread.stackEnsureTotalCapacity(buf.mainStackSize);
        self.main_thread.c.fp = @ptrCast(self.main_thread.c.stack_ptr);
    }

    pub fn exec_bytecode(self: *VM, buf: *cy.ByteCodeBuffer) !*Value {
        if (buf.ops.items.len == 0) {
            return error.NoEndOp;
        }

        try self.prepEval(buf);
        defer {
            self.num_cont_evals += 1;
            self.num_evals += 1;
        }

        self.main_thread.resetStop();
        try @call(.never_inline, cy.Thread.exec_auto, .{self.main_thread, true});
        logger.tracev("main stack size: {}", .{buf.mainStackSize});

        // NOTE: %1 happens to be reserved for _main_res which might not be true if the program bootstrap changes.
        return &self.main_thread.c.stack_ptr[1];
    }

    pub fn addFunc(self: *VM, sema_func: ?*cy.Func, name: []const u8, sig: *cy.sema.FuncSig, func: FuncSymbol) !u32 {
        const id = self.funcSyms.items.len;
        try self.funcSyms.append(self.alloc, func);

        try self.funcSymDetails.append(self.alloc, .{
            .func = sema_func,
            .ret_size = @intCast(sig.ret.reg_size()),
            .name_ptr = name.ptr, .name_len = @intCast(name.len), .sig = sig.id,
        });
        return @intCast(id);
    }

    pub fn getType(self: *const VM, id: cy.TypeId) vmc.TypeInfo {
        return self.c.types_ptr[id];
    }

    /// Sets the API error to a copy of `str`. Without memory for the copy, the error is reported with an empty message.
    pub fn setApiError(self: *const VM, str: []const u8) void {
        self.compiler.hasApiError = true;
        const msg = self.alloc.dupe(u8, str) catch "";
        self.alloc.free(self.compiler.apiError);
        self.compiler.apiError = msg;
    }

    pub fn getTempString(vm: *VM) []const u8 {
        return vm.u8Buf.items;
    }

    pub fn expandTypeTemplate(vm: *cy.VM, template: *cy.sym.Template, arg_types: []const *cy.Type, args: []const cy.Value) !*cy.Type {
        // A host's call between compiles starts its own count of the limits instead of going on from the last compile.
        if (!vm.compiler.compiling) vm.compiler.resetCtLimits();
        const chunk = vm.compiler.chunks.items[template.head.declNode().src()];
        const sym = try cy.template.expand_template(chunk, template, arg_types, args);
        return sym.getStaticType().?;
    }

    pub fn findType(vm: *cy.VM, spec: []const u8) !?*cy.Type {
        if (vm.compiler.chunks.items.len == 0) {
            return null;
        }
        // A host's call between compiles starts its own count of the limits instead of going on from the last compile.
        if (!vm.compiler.compiling) vm.compiler.resetCtLimits();

        // First check the cache.
        if (vm.compiler.find_type_cache.get(spec)) |type_| {
            return type_;
        }

        // Look in main first.
        const main_mod = vm.compiler.main_chunk.sym.getMod();
        if (main_mod.getSym(spec)) |sym| {
            if (sym.getStaticType()) |type_| {
                try vm.cacheFoundType(spec, type_);
                return type_;
            }
        }

        // Look in builtins.
        const b_mod = vm.compiler.builtins_chunk.sym.getMod();
        if (b_mod.getSym(spec)) |sym| {
            if (sym.getStaticType()) |type_| {
                try vm.cacheFoundType(spec, type_);
                return type_;
            }
        }

        // Evaluate compile-time value.
        // Assumes that there is no dependency on api_chunk's source for subsequent use.
        const c = vm.compiler.api_chunk;
        const src = try vm.alloc.dupe(u8, spec);
        vm.alloc.free(c.src);
        c.src = src;
        try parseTypeExpr(vm.compiler, c);

        try cy.sema_resolve.pushChunkResolveContext(c, null);
        defer cy.sema_resolve.popResolveContext(c);

        const expr_stmt = c.ast.root.?.stmts.ptr[0].cast(.exprStmt);
        // A spec that does not name a type is "not found" (null). A failed allocation is returned as an error, because
        // a caller that knows that the type exists would unwrap the null.
        const ct_expr = cy.cte.evalExprInfer(c, expr_stmt.child) catch |err| {
            if (err == error.OutOfMemory) return err;
            return null;
        };
        const res = cy.cte.deriveCtExprType2(c, ct_expr) catch |err| {
            if (err == error.OutOfMemory) return err;
            return null;
        };
        try vm.cacheFoundType(spec, res);
        return res;
    }

    fn cacheFoundType(vm: *cy.VM, spec: []const u8, type_: *cy.Type) !void {
        const spec_dup = try vm.alloc.dupe(u8, spec);
        errdefer vm.alloc.free(spec_dup);
        try vm.compiler.find_type_cache.put(vm.alloc, spec_dup, type_);
    }

    pub fn parseTypeExpr(self: *cy.Compiler, chunk: *cy.Chunk) !void {
        _ = self;
        var tt = cy.debug.timer();

        const S = struct {
            fn parserReport(p: *cy.Parser, format: []const u8, args: []const cy.fmt.FmtValue, pos: u32) anyerror {
                const c: *cy.Chunk = @ptrCast(@alignCast(p.ctx));
                _ = try c.compiler.addReportFmt(.parse_err, format, args, c.id, pos);
                return error.ParseError;
            }

            fn tokenizerReport(ctx: *anyopaque, format: []const u8, args: []const cy.fmt.FmtValue, pos: u32) anyerror!void {
                const c: *cy.Chunk = @ptrCast(@alignCast(ctx));
                _ = try c.compiler.addReportFmt(.token_err, format, args, c.id, pos);
                return error.TokenError;
            }
        };

        chunk.parser.reportFn = S.parserReport;
        chunk.parser.tokenizerReportFn = S.tokenizerReport;
        chunk.parser.ctx = chunk;

        const res = try chunk.parser.parse(chunk.src, chunk.id, .{ .parse_func_types = true });
        tt.endPrintVerbose("parse");
        // Update buffer pointers so success/error paths can access them.
        chunk.updateAstView(res.ast);
        if (res.has_error) {
            return error.CompileError;
        }
    }

    pub fn log(self: *cy.VM, msg: []const u8) void {
        self.log_fn.?(@ptrCast(self), C.to_bytes(msg));
    }

    pub fn log_tracev(self: *cy.VM, comptime format: []const u8, args: anytype) void {
        if (cy.Trace and C.verbose()) {
            const msg = self.alloc.print(format, args) catch @panic("error");
            defer self.alloc.free(msg);
            self.log(msg);
        }
    }
};

// `vm.h` mirrors this offset with padding measured per build mode. Check it in every build mode and target,
// not only in tests, so a mismatch fails the build instead of corrupting `VM.c` at runtime.
comptime {
    if (@offsetOf(VM, "c") != @offsetOf(vmc.ZVM, "c")) {
        @compileError(std.fmt.comptimePrint("ZVM padding: Zig VM.c is at {}, C ZVM.c is at {}", .{ @offsetOf(VM, "c"), @offsetOf(vmc.ZVM, "c") }));
    }
}

test "vm internals." {
    try zt.eq(8, @alignOf(VM));

    // Check Zig/C structs.
    inline for (@typeInfo(vmc.VM).@"struct".field_names) |field_name| {
        try zt.eq(@offsetOf(vmc.VM, field_name), @offsetOf(VMC, field_name));
    }
    // inline for (std.meta.fields(vmc.GlobalSym)) |field| {
    //     try zt.eq(@offsetOf(vmc.GlobalSym, field.name), @offsetOf(GlobalSym, field.name));
    // }
    inline for (@typeInfo(vmc.TypeInfo).@"struct".field_names) |field_name| {
        try zt.eq(@offsetOf(vmc.TypeInfo, field_name), @offsetOf(TypeInfo, field_name));
    }

    try zt.eq(@offsetOf(VM, "c"), @offsetOf(vmc.ZVM, "c"));

    if (cy.is32Bit) {
        try zt.eq(8, @sizeOf(FuncSymbol));
    } else {
        try zt.eq(16, @sizeOf(FuncSymbol));
    }
    try zt.eq(@offsetOf(FuncSymbol, "type"), @offsetOf(vmc.FuncSymbol, "type"));
    try zt.eq(@offsetOf(FuncSymbol, "data"), @offsetOf(vmc.FuncSymbol, "data"));
}

pub const SymbolId = u64;

const Root = @This();

/// Generate assembly labels to find sections easier.
const GenLabels = builtin.mode != .debug and !builtin.target.cpu.arch.isWasm() and false;

const DebugTraceStopAtNumOps: ?u32 = null;

fn panicCastAbstractError(vm: *cy.VM, val: Value, expTypeSymId: cy.sema.SymbolId) !void {
    const sym = vm.compiler.sema.getSymbol(expTypeSymId);
    const name = cy.sema.getName(&vm.compiler, sym.key.resolvedSymKey.nameId);
    return vm.panicFmt("Cannot cast `{}` to `{}`.", &.{
         v(vm.c.types_ptr.buf[val.getBoxType()].name), v(name), 
    });
}

fn panicCastError(vm: *cy.VM, val: Value, expTypeId: cy.TypeId) !void {
    return vm.panicFmt("Cannot cast `{}` to `{}`.", &.{
         v(vm.c.types_ptr.buf[val.getBoxType()].name), v(vm.c.types_ptr.buf[expTypeId].name), 
    });
}

fn allocValueTypes(vm: *cy.VM, vals: []const Value) ![]const *cy.Type {
    const typeIds = try vm.alloc.alloc(*cy.Type, vals.len);
    for (vals, 0..) |val, i| {
        typeIds[i] = vm.sema.getType(val.getRefeeType());
    }
    return typeIds;
}

fn allocValueTypeIds(vm: *cy.VM, vals: []const Value) ![]const cy.TypeId {
    const typeIds = try vm.alloc.alloc(cy.TypeId, vals.len);
    for (vals, 0..) |val, i| {
        typeIds[i] = val.getBoxType();
    }
    return typeIds;
}

fn z_write_ptr(buf: C.Bytes, ptr: ?*anyopaque) callconv(.c) usize {
    const res = std.mem.print(C.from_bytes(buf), "{*}", .{ptr}) catch @panic("error");
    return res.len;
}

fn z_write_u64(buf: C.Bytes, x: u64) callconv(.c) usize {
    const res = std.mem.print(C.from_bytes(buf), "{}", .{x}) catch @panic("error");
    return res.len;
}

fn zFatal() callconv(.c) void {
    cy.fatal();
}

fn zOpCodeName(code: vmc.OpCode) callconv(.c) [*:0]const u8 {
    const ecode: cy.OpCode = @fromBackingInt(@intCast(code));
    return @tagName(ecode);
}

fn zCallTrait(t: *cy.Thread, pc: [*]cy.Inst, fp: [*]Value, vtable_idx: u16, base: u16) callconv(.c) vmc.PcFpResult {
    // Get func from vtable.
    const trait_vtable: usize = @intCast(fp[base+3].val);
    const vtable = t.c.vm.vtables.items[trait_vtable];
    const ptr_info = vtable.ptr[vtable_idx];
    const ptr: *anyopaque = @ptrFromInt(@as(usize, @intCast(ptr_info & ~(@as(u64, 1) << 63))));
    const host_func = (ptr_info >> 63) != 0;

    const res = @call(.always_inline, cy.Thread.callTraitSymInst, .{t, pc, fp, ptr, host_func, base}) catch |err| {
        if (err == error.Panic) {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_PANIC,
            };
        } else if (err == error.StackOverflow) {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_STACK_OVERFLOW,
            };
        } else {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_UNKNOWN,
            };
        }
    };
    return .{
        .pc = @ptrCast(res.pc),
        .fp = @ptrCast(res.fp),
        .code = vmc.RES_SUCCESS,
    };
}

fn z_dump_thread_inst(t: *cy.Thread, pc: [*]const cy.Inst) callconv(.c) void {
    try cy.thread.print_thread_inst(t, pc);
}

pub fn zDestroyObject(t: *cy.Thread, obj: *HeapObject) callconv(.c) void {
    t.heap.destroyObject(obj, false);
} 

pub fn zFreePoolObject(t: *cy.Thread, obj: *HeapObject) callconv(.c) void {
    t.heap.freePoolObject(obj);
} 

pub fn zFreeBigObject(t: *cy.Thread, obj: *HeapObject, size: usize) callconv(.c) void {
    t.heap.freeBigObject(obj, size);
} 

pub fn zPrintTraceAtPc(t: *cy.Thread, debug_pc: ?*anyopaque, title: C.Bytes, msg: C.Bytes) callconv(.c) void {
    var w = std.Io.Writer.Allocating.init(t.alloc);
    defer w.deinit();
    cy.debug.write_trace_at_pc(t.c.vm, &w.writer, debug_pc, C.from_bytes(title), C.from_bytes(msg)) catch cy.fatal();
    t.c.vm.log(w.written());
}

pub fn z_dump_stack_trace(t: *cy.Thread) callconv(.c) void {
    std.debug.assert(cy.Trace);
    const trace = t.alloc_stack_trace() catch @panic("error");
    defer t.alloc.free(trace);
    t.c.vm.log(trace);
}

pub fn zGetExternFunc(vm: *cy.VM, func_id: u32) callconv(.c) *const anyopaque {
    vm.c.rw_lock.read_lock();
    defer vm.c.rw_lock.read_unlock();

    const res = vm.funcSyms.items.ptr[func_id].data.host_func;
    return @ptrCast(res);
}

pub fn zDumpObjectTrace(t: *cy.Thread, obj: *HeapObject) callconv(.c) void {
    var w = std.Io.Writer.Allocating.init(t.alloc);
    defer w.deinit();
    cy.debug.write_object_trace(t, &w.writer, obj) catch cy.fatal();
    t.c.vm.log(w.written());
}

/// The result code for an allocation of the interpreter that failed. Out of memory becomes the panic that a host
/// function reports for the same error (`panic: OutOfMemory`), so the memory limit ends the same way wherever it is
/// hit.
fn allocFailed(t: *cy.Thread, err: anyerror) vmc.ResultCode {
    if (err != error.OutOfMemory) return vmc.RES_UNKNOWN;
    _ = t.ret_panic("OutOfMemory");
    return vmc.RES_PANIC;
}

// `Value` crosses the C ABI as `uint64_t` (vm.h). The Zig union would be passed
// indirectly on wasm32, so these entry points take the raw bits.
fn zHostCallResult(t: *cy.Thread, res: C.Ret) callconv(.c) C.Ret {
    return t.hostCallResult(res);
}

fn zAllocFuncUnion(t: *cy.Thread, type_id: cy.TypeId, func_ptr_bits: u64) callconv(.c) vmc.ValueResult {
    const func_ptr: Value = .{ .val = func_ptr_bits };
    const func_union = t.heap.allocFunc(type_id, func_ptr) catch |err| {
        return .{
            .val = undefined,
            .code = allocFailed(t, err),
        };
    };
    return .{
        .val = func_union.val,
        .code = vmc.RES_SUCCESS,
    };
}

fn zAllocClosure(t: *cy.Thread, fp: [*]cy.Value, func_pc: [*]cy.Inst, union_t: cy.TypeId, captures: [*]cy.Inst, ncaptures: u16, pinned_closure: bool) callconv(.c) vmc.ValueResult {
    const func_union = t.heap.allocClosure(fp, func_pc, union_t, captures, ncaptures, pinned_closure) catch |err| {
        return .{
            .val = undefined,
            .code = allocFailed(t, err),
        };
    };
    return .{
        .val = func_union.val,
        .code = vmc.RES_SUCCESS,
    };
}

fn z_ret_generator(t: *cy.Thread, type_id: cy.TypeId, ret_size: u16, fp: [*]Value, reg_end: usize, resume_pc: ?*cy.Inst, deinit_pc: ?*cy.Inst) callconv(.c) vmc.ResultCode {
    cy.thread.ret_generator(&t.heap, type_id, ret_size, fp[0..reg_end], resume_pc, deinit_pc) catch |err| {
        return allocFailed(t, err);
    };
    return vmc.RES_SUCCESS;
}

/// Whether a wait of `t` can leave the VM with `CL_AWAIT`, without the panic of `canSuspendEval`.
pub fn evalCanLeave(t: *const cy.Thread) bool {
    return t == t.c.vm.main_thread and t.c.host_depth == 0;
}

/// Whether the eval can leave the VM at an await of a future that only the host can complete.
/// Sets the panic otherwise.
pub fn canSuspendEval(t: *cy.Thread) bool {
    if (t != t.c.vm.main_thread) {
        _ = t.ret_panic("Cannot wait in a spawned thread for a future that the host or another context completes.");
        return false;
    }
    if (t.c.host_depth != 0) {
        // A host function called back into the VM. Its C frame cannot be suspended.
        _ = t.ret_panic("Cannot await across a host call.");
        return false;
    }
    return true;
}

/// Whether an `await` of `future` no longer waits: the future is completed, or its spawned thread ended (the `await`
/// reports how).
pub fn futureDone(future: *const cy.heap.FutureValue) bool {
    if (future.shared_state) |shared_state| {
        return @atomicLoad(u8, &shared_state.state, .acquire) >= 2;
    }
    return future.completed;
}

fn zFiberSetOwner(fiber: *vmc.Fiber, owner: ?*vmc.Fiber) callconv(.c) void {
    cy.thread.setFiberOwner(fiber, owner);
}

/// Registers the wait of a fiber that is suspended at an `await` or in `Future.wait_any`, so that completing one of its
/// futures wakes it.
fn zFiberRegisterWait(t: *cy.Thread, fiber: *vmc.Fiber) callconv(.c) vmc.ResultCode {
    cy.fiber_wait.register(t, fiber) catch |err| return allocFailed(t, err);
    return vmc.RES_SUCCESS;
}

/// Fires the timers that are due at a `Fiber.resume` of a fiber that waits, so that a loop that resumes fibers without
/// `Fiber.wait_ready` sees them.
fn zFireTimers(t: *cy.Thread) callconv(.c) void {
    cy.fiber_wait.fireTimers(t);
}

fn zFiberUnregisterWait(t: *cy.Thread, fiber: *vmc.Fiber) callconv(.c) void {
    cy.fiber_wait.unregister(t, fiber);
}

/// Whether an `await` inside a fiber can go on. The fiber is suspended otherwise.
/// It does not run its task when that is still queued, as the blocking wait does (`zAwait`): the task would run to its
/// end inside this fiber while the other fibers stand still. The workers take it.
fn zFiberAwaitReady(_: *cy.Thread, fut_value_bits: u64) callconv(.c) bool {
    const fut_value_ptr: Value = .{ .val = fut_value_bits };
    return futureDone(fut_value_ptr.asPtr(*cy.heap.FutureValue));
}

/// Whether an `await` of a cancelled scope thread (state 7) waits for the cancel of the awaiting fiber instead of
/// panicking. True when the fiber belongs to a scope thread that is being cancelled too. A scope above both threads
/// cancelled them, and the awaiting fiber can see the cancelled future before its own cancel (a fiber that an earlier
/// result woke goes on to the next `await`).
fn zAwaitWaitsForCancel(t: *cy.Thread, fut_value_bits: u64) callconv(.c) bool {
    const fut_value_ptr: Value = .{ .val = fut_value_bits };
    return awaitWaitsForCancel(t, fut_value_ptr.asPtr(*cy.heap.FutureValue));
}

/// `zAwaitWaitsForCancel`, also for `Future.outcome`.
pub fn awaitWaitsForCancel(t: *cy.Thread, future: *cy.heap.FutureValue) bool {
    const shared_state = future.shared_state orelse return false;
    if (@atomicLoad(u8, &shared_state.state, .acquire) != 7) return false;
    // Only a fiber of a scope waits, because the scope cancels it at this inst. Any other fiber (`fiber f()`) panics as
    // before: its resumer would run it again and again.
    const fiber = t.c.cur_fiber orelse return false;
    if (fiber.cancelled) return false;
    const q = cy.fiber_wait.ScopeQueue.of(fiber) orelse return false;
    const src = q.cancel_src orelse return false;
    return cy.fiber_wait.cancelChainRequested(src);
}

fn zAwait(t: *cy.Thread, fut_value_bits: u64) callconv(.c) vmc.ResultCode {
    const fut_value_ptr: Value = .{ .val = fut_value_bits };
    const future = fut_value_ptr.asPtr(*cy.heap.FutureValue);
    if (future.shared_state) |shared_state| {
        // Block until the future is done. Stops for an interrupt, and when the spawned thread failed
        // (it panicked, was interrupted or ran out of fuel).
        // A spawned thread awaits the same way. The task it waits for is run here when it is still in the queue.
        // Other queued tasks are left to the workers (`Pool.beginWait`), because such a task can wait for what this
        // thread does after the `await` (N-178). Meanwhile the thread's place for the CPU goes to a worker, so awaiting
        // inside spawned threads cannot exhaust the worker pool.
        const pool = &t.c.vm.worker_pool;
        while (true) {
            const epoch = pool.progressEpoch();
            const state = @atomicLoad(u8, &shared_state.state, .acquire);
            // 2: done, `await` copies the result out next. 5: already received.
            if (state == 2 or state == 5) {
                return vmc.RES_SUCCESS;
            }
            if (state == 3) {
                if (shared_state.panic_msg()) |msg| {
                    _ = t.ret_panic_fmt("Spawned thread panicked: {}", &.{cy.fmt.v(msg)});
                } else {
                    _ = t.ret_panic("Spawned thread did not finish.");
                }
                return vmc.RES_PANIC;
            }
            if (state == 4) {
                return vmc.RES_INTERRUPT;
            }
            if (state == 7) {
                // A thread of a `Scope` that the scope cancelled: it ended without a result.
                _ = t.ret_panic("The spawned thread was cancelled.");
                return vmc.RES_PANIC;
            }
            if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
                return vmc.RES_INTERRUPT;
            }
            if (pool.runTaskOf(shared_state)) continue;
            if (!pool.beginWait(true)) {
                _ = pool.run_queued_task();
                continue;
            }
            pool.waitProgress(epoch);
            pool.endWait();
        }
    } else {
        while (!future.completed) {
            // Completes every timer that is due, also when it is not the timer of this future, so that the host
            // that resumes at `cl_vm_next_timer` does not see it again.
            cy.fiber_wait.fireTimers(t);
            if (future.completed) break;
            if (cy.fiber_wait.isTimer(t, future)) {
                // `time.after(d).await()`: the thread sleeps until the timer fires.
                if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
                    return vmc.RES_INTERRUPT;
                }
                cy.fiber_wait.waitTimer(t, t.c.vm.worker_pool.progressEpoch());
                continue;
            }
            // Nothing in this thread can complete the future while it waits. Only the host can, so the eval
            // leaves the VM with `CL_AWAIT` and `cl_vm_resume` runs this `AWAIT` inst again.
            if (!canSuspendEval(t)) return vmc.RES_PANIC;
            t.c.vm.compiler.await_future = future;
            return vmc.RES_AWAIT;
        }
        // Continue if completed Future.
        return vmc.RES_SUCCESS;
    }
}

pub fn appendCont(vm: *cy.VM, fut: *cy.heap.Future, node_id: usize) void {
    if (fut.inner.cont_head == cy.NullId) {
        fut.inner.cont_head = node_id;
        fut.inner.cont_tail = node_id;
        return;
    }
    vm.task_nodes.items[@intCast(fut.inner.cont_tail)].next = node_id;
    fut.inner.cont_tail = node_id;
}

fn zCallPtr(t: *cy.Thread, pc: [*]cy.Inst, framePtr: [*]Value, base: u16) callconv(.c) vmc.PcFpResult {
    const res = t.callPtrInst(pc, framePtr, base) catch |err| {
        if (err == error.Panic) {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_PANIC,
            };
        } else if (err == error.StackOverflow) {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_STACK_OVERFLOW,
            };
        } else {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_UNKNOWN,
            };
        }
    };
    return .{
        .pc = @ptrCast(res.pc),
        .fp = @ptrCast(res.fp),
        .code = vmc.RES_SUCCESS,
    };
}

fn zCallUnion(t: *cy.Thread, pc: [*]cy.Inst, framePtr: [*]Value, base: u16) callconv(.c) vmc.PcFpResult {
    const res = t.callUnionInst(pc, framePtr, base) catch |err| {
        if (err == error.Panic) {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_PANIC,
            };
        } else if (err == error.StackOverflow) {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_STACK_OVERFLOW,
            };
        } else {
            return .{
                .pc = undefined,
                .fp = undefined,
                .code = vmc.RES_UNKNOWN,
            };
        }
    };
    return .{
        .pc = @ptrCast(res.pc),
        .fp = @ptrCast(res.fp),
        .code = vmc.RES_SUCCESS,
    };
}

fn zAllocPoolObject(t: *cy.Thread, type_id: cy.TypeId) callconv(.c) vmc.HeapObjectResult {
    const obj = t.heap.allocPoolObject(type_id) catch |err| {
        return .{
            .obj = undefined,
            .code = allocFailed(t, err),
        };
    };
    if (cy.Trace) {
        if (t.heap.objectTraceMap.get(obj).?.alloc_event == t.heap.c.trace_track_object_event) {
            t.c.vm.log("track object: allocation rc=1");
            const trace = t.alloc_stack_trace() catch @panic("error");
            defer t.alloc.free(trace);
            t.c.vm.log(trace);
        }
    }
    return .{
        .obj = @ptrCast(obj),
        .code = vmc.RES_SUCCESS,
    };
}

fn zAllocBigObject(t: *cy.Thread, type_id: cy.TypeId, size: usize) callconv(.c) vmc.HeapObjectResult {
    const obj = t.heap.allocBigObject(type_id, size) catch |err| {
        return .{
            .obj = undefined,
            .code = allocFailed(t, err),
        };
    };
    if (cy.Trace) {
        if (t.heap.objectTraceMap.get(obj).?.alloc_event == t.heap.c.trace_track_object_event) {
            t.c.vm.log("track object: allocation rc=1");
            const trace = t.alloc_stack_trace() catch @panic("error");
            defer t.alloc.free(trace);
            t.c.vm.log(trace);
        }
    }
    return .{
        .obj = @ptrCast(obj),
        .code = vmc.RES_SUCCESS,
    };
}

fn zAlloc(vm: *VM, n: usize) callconv(.c) vmc.BufferResult {
    const buf = vm.alloc.alloc(u8, n) catch {
        return .{
            .buf = undefined,
            .len = undefined,
            .code = vmc.RES_UNKNOWN,
        };
    };
    return .{
        .buf = @ptrCast(buf.ptr),
        .len = buf.len,
        .code = vmc.RES_SUCCESS,
    };
}

pub fn z_log(t: *cy.Thread, msg: [*]const u8, len: usize) callconv(.c) void {
    t.c.vm.log(msg[0..len]);
}

fn zCheckDoubleFree(t: *cy.Thread, obj: *cy.HeapObject) callconv(.c) bool {
    if (cy.Trace) {
        return t.heap.checkDoubleFree(obj);
    } else {
        return false;
    }
}

/// The thread whose heap counts `obj` in a build with traces (`Heap.traceOwner`).
fn zTraceOwner(t: *cy.Thread, obj: *cy.HeapObject) callconv(.c) *cy.Thread {
    const h = t.heap.traceOwner(obj);
    return @ptrCast(@alignCast(h.c.thread));
}

fn zCheckRetainDanglingPointer(t: *cy.Thread, obj: *cy.HeapObject) callconv(.c) bool {
    if (cy.Trace) {
        return t.heap.checkRetainDanglingPointer(obj);
    } else {
        return false;
    }
}

fn zBorrowMark(t: *cy.Thread, addr: u64, size: u64, flags: u16, what: [*]const u8, what_len: usize) callconv(.c) i64 {
    return borrowMark(t, @truncate(addr), @truncate(size), @bitCast(flags), what[0..what_len]);
}

fn zDynSize(t: *cy.Thread, obj: *cy.HeapObject) callconv(.c) usize {
    return core.dynSize(t, obj);
}

fn zBorrowMarkDyn(t: *cy.Thread, obj: *cy.HeapObject, what: [*]const u8, what_len: usize) callconv(.c) i64 {
    const size = core.dynSize(t, obj);
    return borrowMark(t, @intFromPtr(obj), size, .{ .ex = false, .local = false, .entry = false }, what[0..what_len]);
}

inline fn borrowMark(t: *cy.Thread, addr: usize, size: usize, flags: cy.mir.MarkFlags, what: []const u8) i64 {
    const id = core.borrowMark(t, addr, size, flags, what) catch |err| {
        _ = core.prepPanicZError(t, err, null);
        return 0;
    };
    return id orelse 0;
}

fn zBorrowEnd(t: *cy.Thread, id: i64) callconv(.c) void {
    core.borrowEnd(t, id);
}

fn zBorrowCheck(t: *cy.Thread, addr: u64, size: u64, what: [*]const u8, what_len: usize) callconv(.c) bool {
    return core.borrowCheck(t, @truncate(addr), @truncate(size), what[0..what_len]) == C.RetOk;
}

fn z_panic_unexpected_choice(t: *cy.Thread, exp: i64, act: i64) callconv(.c) void {
    const msg = t.alloc.print("Expected a value with the choice tag `{}`, found `{}`.", .{exp, act}) catch |err| {
        if (err == error.OutOfMemory) {
            // No memory for the message. A static one takes its place, as in `Thread.ret_panic_fmt`.
            const oom: []const u8 = "OutOfMemory";
            t.setPanicStaticMsg(oom);
            return;
        } else {
            cy.panic("unexpected");
        }
    };        
    t.setPanicMsg(msg);
    t.log_tracev("{s}", .{msg});
}

/// Whether the thread can use the global `sym_bits` (`global_addr`). When it cannot, the thread panics:
/// - A spawned thread cannot use a global (`docs/decisions/project_spawn_globals.md`).
/// - No thread can use a global that `@program_deinit` deinitialized already
///   (`docs/decisions/project_program_deinit_order.md`).
/// - A later eval cannot use a global whose value was freed when an earlier eval panicked or was interrupted (`swept`).
fn zCheckGlobal(t: *cy.Thread, sym_bits: u64) callconv(.c) bool {
    @branchHint(.cold);
    const sym: *cy.Sym = @ptrFromInt(@as(usize, @intCast(sym_bits)));
    if (t.c.id != 0) {
        _ = t.ret_panic_fmt("A spawned thread cannot use the global `{}`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.", &.{cy.fmt.v(sym.name())});
        return false;
    }
    if (sym.type != .userVar) return true;
    switch (sym.cast(.userVar).ended) {
        .no => return true,
        .deinit => _ = t.ret_panic_fmt("Cannot use the global `{}`, which is already deinitialized. At the end of the program the globals of a module are deinitialized in the reverse order of their declarations, and a module before the modules that it uses. Declare `{}` before the global whose `@deinit` uses it.", &.{cy.fmt.v(sym.name()), cy.fmt.v(sym.name())}),
        .swept => _ = t.ret_panic_fmt("Cannot use the global `{}`: an earlier panic freed its value. Declare it again, together with the functions that use it.", &.{cy.fmt.v(sym.name())}),
    }
    return false;
}

/// `chk_err_set`: whether the error `err` that a `#[bind]` function returned is a name of the error set of its return
/// type. `func_bits` is the `*cy.Func`, or with `mode` bit 2 the return `*cy.Type` of a call through a value.
/// When the error is not in the set, the call panics: the compiler trusts the declaration (`switch` without `else`), so
/// a name from outside the set would match no case.
fn zCheckErrSet(t: *cy.Thread, func_bits: u64, err: u64, mode: u16) callconv(.c) bool {
    const dyn = (mode & 2) != 0;
    const func: ?*cy.Func = if (dyn) null else @ptrFromInt(@as(usize, @intCast(func_bits)));
    const ret_t = if (func) |f| f.sig.ret else @as(*cy.Type, @ptrFromInt(@as(usize, @intCast(func_bits))));
    const err_t = if (ret_t.kind() == .result) ret_t.cast(.result).err_t else ret_t;
    const set = cy.types.errSetOf(err_t).?;
    if (err <= std.math.maxInt(u32) and set.has(@intCast(err))) return true;
    panicNativeErrSet(t, func, err, err_t);
    return false;
}

fn panicNativeErrSet(t: *cy.Thread, func: ?*cy.Func, err: u64, err_t: *cy.Type) void {
    @branchHint(.cold);
    const s = t.c.vm.sema;
    var buf = std.Io.Writer.Allocating.init(t.alloc);
    defer buf.deinit();
    writeNativeErrSetPanic(s, &buf.writer, func, err, err_t) catch {
        // No memory for the message: `ret_panic` falls back to a static one.
        _ = t.ret_panic("OutOfMemory");
        return;
    };
    _ = t.ret_panic(buf.written());
}

fn writeNativeErrSetPanic(s: *cy.Sema, w: *std.Io.Writer, func_opt: ?*cy.Func, err: u64, err_t: *cy.Type) !void {
    const func = func_opt orelse {
        // A call through a function value or a trait: only a `#[bind]` function can break the set.
        try w.writeAll("A native function called through a function value or a trait");
        if (err < s.symbols.items.len) {
            try w.print(" returned `error.{s}`, which is not in `", .{symbolNameOf(s, err)});
        } else {
            try w.print(" returned the unknown symbol {}, which is not in `", .{err});
        }
        try cy.types.writeTypeName(s, w, err_t, null);
        try w.writeAll("`.");
        return;
    };
    try w.writeAll("Native function `");
    // A function of another module is written with its module name (`os.read_file`), as an error set is
    // (`sym.errSetModuleName`). A core function is global.
    var parent: *cy.Sym = func.parent;
    while (parent.type != .chunk) parent = parent.parent orelse break;
    if (parent.type == .chunk and parent != s.result_tmpl.head.parent.? and
        cy.sym.isForeignChunk(s, parent.cast(.chunk).chunk))
    {
        try w.print("{s}.", .{parent.name()});
    }
    try cy.sym.writeFuncName(s, w, func, .{});
    if (err < s.symbols.items.len) {
        try w.print("` returned `error.{s}`, which is not in `", .{symbolNameOf(s, err)});
    } else {
        try w.print("` returned the unknown symbol {}, which is not in `", .{err});
    }
    try cy.types.writeTypeName(s, w, err_t, null);
    try w.writeAll("`.");
}

comptime {
    @export(&zCheckErrSet, .{ .name = "zCheckErrSet", .linkage = .strong });
    @export(&zCheckGlobal, .{ .name = "zCheckGlobal", .linkage = .strong });
    @export(&zAwait, .{ .name = "zAwait", .linkage = .strong });
    @export(&zFiberAwaitReady, .{ .name = "zFiberAwaitReady", .linkage = .strong });
    @export(&zAwaitWaitsForCancel, .{ .name = "zAwaitWaitsForCancel", .linkage = .strong });
    @export(&zFiberSetOwner, .{ .name = "zFiberSetOwner", .linkage = .strong });
    @export(&zFiberRegisterWait, .{ .name = "zFiberRegisterWait", .linkage = .strong });
    @export(&zFiberUnregisterWait, .{ .name = "zFiberUnregisterWait", .linkage = .strong });
    @export(&zFireTimers, .{ .name = "zFireTimers", .linkage = .strong });
    @export(&z_panic_unexpected_choice, .{ .name = "z_panic_unexpected_choice", .linkage = .strong });
    @export(&zAllocBigObject, .{ .name = "zAllocBigObject", .linkage = .strong });
    @export(&zBorrowMark, .{ .name = "zBorrowMark", .linkage = .strong });
    @export(&zBorrowMarkDyn, .{ .name = "zBorrowMarkDyn", .linkage = .strong });
    @export(&zDynSize, .{ .name = "zDynSize", .linkage = .strong });
    @export(&zBorrowEnd, .{ .name = "zBorrowEnd", .linkage = .strong });
    @export(&zBorrowCheck, .{ .name = "zBorrowCheck", .linkage = .strong });
    @export(&zAllocPoolObject, .{ .name = "zAllocPoolObject", .linkage = .strong });
    @export(&z_ret_generator, .{ .name = "z_ret_generator", .linkage = .strong });
    @export(&zAllocClosure, .{ .name = "zAllocClosure", .linkage = .strong });
    @export(&zAllocFuncUnion, .{ .name = "zAllocFuncUnion", .linkage = .strong });
    @export(&zHostCallResult, .{ .name = "zHostCallResult", .linkage = .strong });
    @export(&zAlloc, .{ .name = "zAlloc", .linkage = .strong });
    @export(&zCallPtr, .{ .name = "zCallPtr", .linkage = .strong });
    @export(&zCallUnion, .{ .name = "zCallUnion", .linkage = .strong });
    @export(&zCallTrait, .{ .name = "zCallTrait", .linkage = .strong });
    @export(&zOpCodeName, .{ .name = "zOpCodeName", .linkage = .strong });
    @export(&z_log, .{ .name = "z_log", .linkage = .strong });
    @export(&zGetTypeName, .{ .name = "zGetTypeName", .linkage = .strong });
    @export(&zFree, .{ .name = "zFree", .linkage = .strong });
    @export(&zDestroyObject, .{ .name = "zDestroyObject", .linkage = .strong });
    @export(&zFreePoolObject, .{ .name = "zFreePoolObject", .linkage = .strong });
    @export(&zFreeBigObject, .{ .name = "zFreeBigObject", .linkage = .strong });
    @export(&z_dump_thread_inst, .{ .name = "z_dump_thread_inst", .linkage = .strong });
    @export(&zCheckDoubleFree, .{ .name = "zCheckDoubleFree", .linkage = .strong });
    @export(&zCheckRetainDanglingPointer, .{ .name = "zCheckRetainDanglingPointer", .linkage = .strong });
    @export(&zTraceOwner, .{ .name = "zTraceOwner", .linkage = .strong });
    @export(&zFatal, .{ .name = "zFatal", .linkage = .strong });
    @export(&zEnsureListCap, .{ .name = "zEnsureListCap", .linkage = .strong });
    @export(&zDumpObjectTrace, .{ .name = "zDumpObjectTrace", .linkage = .strong });
    @export(&zPrintTraceAtPc, .{ .name = "zPrintTraceAtPc", .linkage = .strong });
    @export(&z_dump_stack_trace, .{ .name = "z_dump_stack_trace", .linkage = .strong });
    @export(&zGetExternFunc, .{ .name = "zGetExternFunc", .linkage = .strong });
    @export(&z_write_ptr, .{ .name = "z_write_ptr", .linkage = .strong });
    @export(&z_write_u64, .{ .name = "z_write_u64", .linkage = .strong });
}

pub fn default_print(_: ?*C.Thread, _: C.Bytes) callconv(.c) void {
    // Nop.
}

pub fn default_print_err(_: ?*C.Thread, _: C.Bytes) callconv(.c) void {
    // Nop.
}

pub fn default_log(_: ?*C.VM, _: C.Bytes) callconv(.c) void {
    // Nop.
}

fn zFree(t: *cy.Thread, bytes: vmc.Bytes) callconv(.c) void {
    t.alloc.free(bytes.ptr[0..bytes.len]);
}

pub fn zGetTypeName(vm: *VM, id: cy.TypeId) callconv(.c) vmc.Bytes {
    // Only builds rt type names in trace mode.
    std.debug.assert(cy.Trace);

    vm.c.rw_lock.read_lock();
    defer vm.c.rw_lock.read_unlock();

    const info = vm.c.types_ptr[id];
    const res = info.name_ptr[0..info.name_len];
    const name = C.to_bytes(res);

    return vmc.Bytes{
        .ptr = name.ptr,
        .len = name.len,
    };
}

fn zEnsureListCap(vm: *VM, list: *std.ArrayList(Value), cap: usize) callconv(.c) vmc.ResultCode {
    list.ensureTotalCapacity(vm.alloc, cap) catch {
        return vmc.RES_UNKNOWN;
    };
    return vmc.RES_SUCCESS;
}

/// pc -> number of retains.
pub var traceObjRetains: std.AutoHashMapUnmanaged(u32, u32) = .empty;

/// The value of a REPL eval's last top level expression. See `Compiler.main_res`.
pub const MainResult = struct {
    val_t: *cy.Type,
    /// Register offset from the main thread's stack start.
    stack_off: usize,
    reg_size: usize,
    /// The result is an existing (persisted) local that keeps owning the value, so the copy is only freed.
    borrowed: bool,
    /// A copy owned by the VM, made when the eval ends. Empty until then.
    value: []cy.Value = &.{},
};

/// A main local kept for the next `persist_main` eval (REPL).
pub const LocalSave = struct {
    name: []const u8,
    val_t: *cy.Type,
    /// Register offset from the main thread's stack start. An offset, not a pointer, since the stack can be
    /// reallocated when it grows.
    stack_off: usize,
    reg_size: usize,
    /// A copy owned by the VM, made when the eval that declared the local ends. Empty until then.
    value: []const cy.Value = &.{},
    owned: bool = false,

    pub fn deinit(self: *const LocalSave, alloc: std.mem.Allocator) void {
        alloc.free(self.name);
        if (self.owned) {
            alloc.free(self.value);
        }
    }
};

pub const FuncId = u32;

pub const FuncSymbolType = enum(u8) {
    func,
    host_func,
    null,
};

pub const FuncSymDetail = struct {
    func: ?*cy.Func,
    ret_size: u16, // Reg size.

    // Some functions don't map to a sema func, so the details are provided.
    name_ptr: [*]const u8,
    name_len: u32,
    sig: sema.FuncSigId,

    pub fn name(self: FuncSymDetail) []const u8 {
        return self.name_ptr[0..self.name_len];
    }
};

pub const FuncSymbol = extern struct {
    type: FuncSymbolType,

    data: extern union {
        host_func: vmc.HostFn,
        func: extern struct {
            pc: [*]cy.Inst,
        },
    },

    pub fn to_vm_ptr(self: *FuncSymbol) cy.Value {
        if (self.type == .host_func) {
            return Value.initRaw(@intFromPtr(self.data.host_func) | (@as(u64, 1) << 63));
        } else {
            return Value.initPtr(self.data.func.pc);
        }
    }

    pub fn initNull() FuncSymbol {
        return .{
            .type = .null,
            .data = undefined,
        };
    }

    pub fn initHostFunc(func: vmc.HostFn) FuncSymbol {
        return .{
            .type = .host_func,
            .data = .{
                .host_func = func,
            },
        };
    }

    pub fn initFunc(pc: [*]cy.Inst) FuncSymbol {
        return .{
            .type = .func,
            .data = .{
                .func = .{
                    .pc = pc,
                },
            },
        };
    }
};

pub const TypeInfo = extern struct {
    name_ptr: [*]const u8,
    name_len: usize,

    pub fn deinit(self: *TypeInfo, alloc: std.mem.Allocator) void {
        alloc.free(self.name_ptr[0..self.name_len]);
    }
};

pub const GlobalSym = struct {
    value: []align(8) u8,
    sym: *cy.Sym,
    extern_: bool,

    pub fn init(value: []align(8) u8, sym: *cy.Sym) GlobalSym {
        return .{
            .value = value,
            .sym = sym,
            .extern_ = sym.type == .extern_var,
        };
    }

    pub fn deinit(self: *GlobalSym, alloc: std.mem.Allocator) void {
        if (!self.extern_) {
            alloc.free(self.value);
        }
    }
};

pub fn writeStderr(s: []const u8) void {
    @branchHint(.cold);
    var w = cy.fmt.lockStderrWriter();
    defer cy.fmt.unlockPrint();
    w.interface.writeAll(s) catch |e| {
        logger.tracev("{}", .{e});
        cy.fatal();
    };
}

/// The name of the symbol `id`, or a placeholder for bits that name no symbol.
fn symbolNameOf(s: *const cy.Sema, id: anytype) []const u8 {
    const idx: u64 = @intCast(id);
    if (idx >= s.symbols.items.len) return "<invalid symbol>";
    return s.symbols.items[@intCast(idx)];
}
