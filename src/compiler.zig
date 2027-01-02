const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const stdx = @import("stdx");
const t = stdx.testing;
const cy = @import("cyber.zig");
const C = @import("capi.zig");
const mir_bc = @import("mir_bc.zig");
const rt = cy.rt;
const ir = cy.ir;
const fmt = @import("fmt.zig");
const v = fmt.v;
const vmc = @import("vmc");
const sema = cy.sema;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_local = cy.sema_local;
const sema_resolve = cy.sema_resolve;
const sema_type = cy.sema_type;
const bt = cy.types.BuiltinTypes;
const core_mod = @import("builtins/core.zig");
const meta_mod = @import("builtins/meta.zig");
const cy_mod = @import("builtins/cy.zig");
const math_mod = @import("std/math.zig");
const c_mod = @import("builtins/c.zig");
const io_mod = @import("std/io.zig");
const test_mod = @import("std/test.zig");
const json_mod = @import("std/json.zig");
const peg_mod = @import("std/peg.zig");
const regex_mod = @import("std/regex.zig");
const toon_mod = @import("std/toon.zig");
const encoding_mod = @import("std/encoding.zig");
const hash_mod = @import("std/hash.zig");
const url_mod = @import("std/url.zig");
const term_mod = @import("std/term.zig");
const diff_mod = @import("std/diff.zig");
const log_mod = @import("std/log.zig");
const crypto_mod = @import("std/crypto.zig");
const glob_mod = @import("std/glob.zig");
const csv_mod = @import("std/csv.zig");
const binary_mod = @import("std/binary.zig");
const cbor_mod = @import("std/cbor.zig");
const numeric_mod = @import("std/numeric.zig");
const compress_mod = @import("std/compress.zig");
const tls_mod = @import("std/tls.zig");
const toml_mod = @import("std/toml.zig");
const xml_mod = @import("std/xml.zig");
const path_mod = @import("std/path.zig");
const random_mod = @import("std/random.zig");
const retry_mod = @import("std/retry.zig");
const time_mod = @import("std/time.zig");
const codegen = @import("codegen.zig");
const bc_emit = @import("bc_emit.zig");
const bindings = cy.bindings;
const module = cy.module;
const ast = cy.ast;

const log = cy.log.scoped(.compiler);

const f64NegOne = cy.Value.initF64(-1);
const f64One = cy.Value.initF64(1);

pub const dumpCompileErrorStackTrace = builtin.mode == .debug and !cy.isWasm and true;

const Root = @This();

pub var debug = false;

pub const PendingBufferArg = struct {
    inst_t: *cy.Type,
    arg_t: *cy.Type,
};

pub const Compiler = struct {
    alloc: std.mem.Allocator,
    vm: *cy.VM,

    // For BC codegen.
    debug_tables: std.ArrayList(cy.DebugTableEntry),

    // Compile-time heap.
    heap: cy.Heap,
    /// Counts what `heap` holds and has allocated, for the limits of compile-time evaluation (`Heap.reserve`).
    /// Wraps the VM's allocator, so the VM's memory account still sees it all.
    eval_account: cy.MemAccount,

    /// The value of a REPL eval's last top level expression (`sema_local.semaMainResultStmt`), copied after the run.
    /// Kept here rather than in `VM`, whose field layout `vm.h` mirrors with measured padding.
    main_res: ?cy.vm.MainResult = null,

    /// The future that a suspended eval waits for (`CL_AWAIT`), or null when no eval is suspended.
    /// The main stack and the bytecode stay as they are until `VM.resumeEval` or `VM.abandonEval`.
    await_future: ?*cy.heap.FutureValue = null,

    /// The futures of a suspended `Future.wait_any`. Empty when the eval waits for one future.
    /// Points into the list that the script passed, which stays in place while the eval is suspended.
    await_any: []const *cy.heap.FutureValue = &.{},
    /// The suspended `Future.wait_any` waits for timers too, which are not in `await_any` (`cl_vm_next_timer`).
    await_timer: bool = false,
    /// Storage of `await_any` when the list is collected from the fibers (`Fiber.wait_ready`).
    await_buf: std.ArrayListUnmanaged(*cy.heap.FutureValue) = .empty,
    /// The MIR body and working lists that the generation of one function keeps for the next. Freed when
    /// the generation ends.
    mir_cache: mir_bc.Cache = .{},
    /// Temporary receivers of compile-time `scope` method calls (`P{x: 5}.me().x`). The result borrows them, so they
    /// live to the end of the statement that is evaluated (`cte.evalStmts`) or of the compile (N-36). Each is allocated
    /// on its own, so that a borrow of a value that is not boxed (`&3`) points into a slot that does not move (N-40).
    ct_temps: std.ArrayListUnmanaged(*cy.TypeValue) = .empty,

    reports: std.ArrayList(Report),

    /// Whether a compile error summary marks the reported source range with ANSI escape codes
    /// (`cl_vm_set_error_color`). Off by default: a host that logs or parses the summary gets plain text.
    report_color: bool = false,

    /// Whether to go on after a compile error where that is safe, to report more than one
    /// (`cl_vm_set_error_recovery`).
    /// - A body (the main block, a function, a method) that fails is checked again without the statement that
    ///   failed (`BodyRecover`). Then the next body is checked.
    /// - A declaration that fails (a signature, the fields of a type, the type of a global) is marked in
    ///   `failed_decls` and the next one is resolved. When a type, a type alias or a global failed, no body is
    ///   checked (`blocking_decl_failed`): a body cannot be checked against a type that is half set. A function or
    ///   a const that failed is taken out of its module (`dropFailedDecls`), so the bodies are checked as if it was
    ///   not declared, and the report that its name is not found is dropped (`dropReportsOfDropped`). A
    ///   `use` that names a symbol stays, and fails where it is named without another report.
    /// - Syntax errors and the other errors outside of a body end the compile.
    ///
    /// The compile still fails, with every report in `reports`. Kept across `cl_vm_reset` like `report_color`.
    recover: bool = false,
    /// Checks every function of a template instance of a module with `Chunk.lazy_bodies` as soon as it is made, as
    /// compiles did before 2026-12-27 (`needsBody`). A method of a type instance is made when it is looked up, with
    /// the other overloads of its name, and a method that implements a trait when the type is resolved; the methods
    /// that nothing looks up are not made, so neither checked. For tests: "Every body of the standard modules
    /// compiles." makes the usual instances and checks what they make, which no program has to reach.
    check_all_instances: bool = false,
    /// The statements that the body being checked with recovery skips: each failed in an earlier pass.
    recover_skip: std.AutoHashMapUnmanaged(*ast.Node, void) = .empty,
    /// The chunk of that body. Null outside of one.
    recover_chunk: ?*cy.Chunk = null,
    /// The depth of the resolve stack at the statements of the body. A statement that is checked at a greater depth
    /// belongs to a template or a compile-time call that the body expands, not to the body.
    recover_stmt_depth: ?usize = null,
    /// The innermost statement of the body that failed in this pass.
    recover_failed_stmt: ?*ast.Node = null,
    /// The lengths of the lists of `refListNames` when that statement started.
    recover_failed_lens: [refListNames.len]usize = @splat(0),
    /// With recovery, the declarations (`*cy.Sym`, `*cy.Func` or `*cy.Type`) that failed to resolve in this
    /// compile. A later use of such a declaration fails without another report (`sema_resolve.declFailed`).
    failed_decls: std.AutoHashMapUnmanaged(*const anyopaque, void) = .empty,
    /// With recovery, a declaration failed to resolve in this compile that leaves something half set which a body
    /// could reach: a type or a type alias (`sema_resolve.markTypeFailed`), a global, a function that cannot be taken
    /// out of its module, or any declaration of a module with an `on_load` callback. No body is checked.
    blocking_decl_failed: bool = false,
    /// With recovery, the functions and the consts that failed to resolve in this compile.
    failed_funcs: std.ArrayList(*cy.Func) = .empty,
    failed_consts: std.ArrayList(*cy.Sym) = .empty,
    /// The names of the declarations that `dropFailedDecls` took out of their modules, and the number of reports
    /// then. A later report that a name of them is not found is dropped (`dropReportsOfDropped`).
    dropped_names: std.StringHashMapUnmanaged(void) = .empty,
    reports_at_drop: usize = 0,
    /// Template instances that keep a type argument in a buffer and were resolved before that argument was
    /// (`type Tree: kids []Tree`). Checked when the argument turns out to be a borrow type
    /// (`sema_type.resolveStructFields`). Of this compile only.
    pending_buffer_args: std.ArrayListUnmanaged(PendingBufferArg) = .empty,
    /// `Slice` instances that were resolved before their element type was. Checked when the element type turns
    /// out to be `NoCopy` (`sema_type.resolveStructFields`). Of this compile only.
    pending_slice_args: std.ArrayListUnmanaged(PendingBufferArg) = .empty,

    /// Record what the names of the main source refer to (`cl_vm_set_symbol_info`, `refs.zig`).
    /// Kept across `cl_vm_reset` like `report_color`. The references are those of the last compile.
    record_refs: bool = false,

    /// How deeply sema's recursion over expressions and statements is nested now, across chunks: a body that is
    /// checked in the middle of an expression (a template instance) adds to the native stack it sits on.
    sema_nest: u32 = 0,
    /// The loop iterations and calls that compile-time evaluation took in this compile (`sema_resolve.countInlineEvalStep`).
    ct_eval_steps: u32 = 0,
    /// Every step of compile-time evaluation taken in this compile. Unlike `ct_eval_steps`, it keeps the steps of an
    /// analysis that overload matching discards. It never goes down, so repeated probes stay bounded.
    ct_eval_work: u32 = 0,
    /// The steps that evaluating the call arguments of overloaded compile-time calls took (`sema_func.CtOnceSlot`).
    /// The value is kept when the candidate that evaluated it is discarded, so its steps are kept too.
    ct_once_steps: u32 = 0,
    /// The template instances (types and functions) that this compile created (`sema_resolve.countTemplateInstance`).
    template_instances: u32 = 0,
    /// A compile-time limit was reported in this compile: the recovery stops (`canGoOn`), since every later
    /// evaluation would report it again.
    ct_limit_reached: bool = false,
    /// The last report of a compile-time evaluation that failed because the expression cannot be evaluated at compile
    /// time: it names a local, a global variable or a function without a compile-time body, or it is a lambda or a value
    /// that cannot be made at compile time (`cte.reportUnevaluable`). An overloaded call then tries the next
    /// candidate (`sema_func.evalCtArg`, N-186).
    ct_unevaluable: ?CtUnevaluable = null,
    refs: std.ArrayList(cy.refs.Ref) = .empty,
    /// The text that the last `refs.find` returned.
    ref_detail: []const u8 = "",
    /// The main chunk that `refs` belongs to. Null before a compile reached its main chunk and after a reset:
    /// `main_chunk` is undefined or freed then, and a query has nothing to answer from.
    refs_main: ?*cy.Chunk = null,
    /// The number of failed allocations of the allocator when the compile started. Recovery stops when the number
    /// has changed.
    failed_allocs_at_start: usize = 0,
    /// The ranges that the last `refs.findAll` returned.
    ref_ranges: std.ArrayList(cy.refs.Range) = .empty,
    /// The result of the last `refs.findImpls`.
    ref_locs: std.ArrayList(cy.refs.Location) = .empty,
    /// The tokens that the last `refs.tokens` returned.
    ref_tokens: std.ArrayList(cy.refs.Token) = .empty,
    /// Owns the items that the last `refs.members` or `refs.scope` returned.
    ref_arena: ?std.heap.ArenaAllocator = null,
    /// The locals of the main source that were declared with `x := ...` or `var x T = ...` (`refs.hints`).
    ref_locals: std.ArrayList(cy.refs.LocalDecl) = .empty,
    /// The `return`, `break` and `continue` statements of the main source that wait for the fibers of a
    /// `scope` block before they leave it (`refs.hints`).
    ref_scope_exits: std.ArrayList([2]u32) = .empty,
    /// The `else`s of `switch`es on a value of an error set that take names of the set (`refs.hints`), and the
    /// text of their names.
    ref_switch_elses: std.ArrayList(cy.refs.SwitchElse) = .empty,
    ref_switch_else_text: std.ArrayList(u8) = .empty,
    /// The calls of the main source and the functions they call (`refs.hints`).
    ref_calls: std.ArrayList(cy.refs.Call) = .empty,
    /// The hints that the last `refs.hints` returned, and the text they point into.
    ref_hints: std.ArrayList(cy.refs.Hint) = .empty,
    ref_hint_text: std.ArrayList(u8) = .empty,
    /// Whether `ref_hints` holds the hints of the last compile, and the `complete` they were made with. `refs.hints`
    /// is asked more than once per compile (diagnostics, every inlay hint request).
    ref_hints_done: ?bool = null,
    
    /// Sema model resulting from the sema pass.
    sema: sema.Sema,

    /// Determines how modules are loaded.
    loader: C.ModuleLoaderFn,

    /// Determines how module uris are resolved.
    resolver: C.ResolverFn,

    dl_resolver: C.DlResolverFn,

    /// Compilation units for iteration.
    chunks: std.ArrayList(*cy.Chunk),

    /// Unowned reference to the builtins chunk.
    builtins_chunk: *cy.Chunk,

    /// Resolved URI to chunk.
    chunk_map: std.StringHashMapUnmanaged(*cy.Chunk),

    /// Key is either a *Sym, *Func, or *cy.types.FuncPtr (for extern func ptrs).
    genSymMap: std.AutoHashMapUnmanaged(*anyopaque, bc_emit.Sym),

    /// The names of the main locals of a session that an eval moved (`core.untrackMainLocal`), until a later eval
    /// declares the name again. A later use of the name says that it was moved instead of 'Undeclared variable'.
    /// Owns the keys.
    moved_main_locals: std.StringHashMapUnmanaged(void) = .empty,

    /// Key to VM.vtables index.
    gen_vtables: std.AutoHashMapUnmanaged(bc_emit.VtableKey, u32),

    config: C.CompileConfig,

    /// Tracks whether an error was set from the API.
    hasApiError: bool,
    apiError: []const u8, // Duped so Cyber owns the msg.

    /// Whether core should be imported.
    importCore: bool = true,

    main_chunk: *cy.Chunk,
    main_func: ?*cy.Func,

    program_ir: *ir.Stmt,

    /// A chunk is reserved for the libcyber API.
    api_chunk: *cy.Chunk,

    find_type_cache: std.StringHashMapUnmanaged(*cy.Type),

    /// Whether this is a subsequent compilation reusing the same state. Set after the first successful compile.
    cont: bool,

    /// The first compile of this VM (or since a reset) failed. The next `VM.eval` resets the VM before compiling.
    first_compile_failed: bool,

    /// A compile ended on an allocation that failed. What it left behind (chunks, symbols, types, bytecode) can be
    /// half built in ways that a compile error never causes. The next `VM.eval` or `VM.validate` therefore resets
    /// the VM first, like after a failed first compile. Persisted locals and declarations of earlier evals are lost.
    alloc_failed: bool = false,

    /// Set by a host callback that cannot return an error: a C API function that binds into a module
    /// (`cl_mod_add_func`) or a builtin type creator. The compile that called it fails with this error.
    host_error: ?anyerror = null,

    /// The previous compile failed. Its main chunk's own declarations are not carried over by `persist_main`.
    last_compile_failed: bool,

    /// The previous compile was a `VM.validate`: its main chunk was never run. Like a failed compile, its own
    /// declarations are not carried over by `persist_main` (F-05).
    main_discarded: bool,

    chunk_start: u32,
    type_start: u32,

    /// What a failed compile made that later compiles can still reach: instances of templates declared in
    /// surviving chunks, with arguments from surviving chunks, and the functions and types that belong to them.
    /// They sit in the template caches (`sort[str]`) and in fields of surviving types (`copy_ctor`), but the
    /// chunks that hold them are not compiled again, so their bodies were never checked or generated.
    /// The next compile checks and generates them in its main chunk. The chunks that own them still destroy them.
    carry_funcs: std.ArrayListUnmanaged(*cy.Func) = .empty,
    /// Whether `semaCarriedFuncs` is running. An error found there is not this source's (`sema_call.checkCallee`).
    checking_carried: bool = false,
    /// The functions with a failed body that this compile calls and checks again (`sema_call.checkCallee`).
    /// They do not join `Chunk.funcs`, since that list owns its functions. `semaChunkFuncs` checks them from
    /// `recheck_next` on.
    recheck_funcs: std.ArrayListUnmanaged(*cy.Func) = .empty,
    recheck_next: u32 = 0,
    /// A `scope` function that returns what another `scope` call returns (`Func.scope.inner`), and the places where a
    /// local or a loop keeps what a `scope` call returns. `sema_alias.checkScopeKeeps` checks them once every body
    /// is checked (N-325).
    scope_edges: std.ArrayListUnmanaged(cy.sema_alias.ScopeEdge) = .empty,
    scope_keeps: std.ArrayListUnmanaged(cy.sema_alias.ScopeKeep) = .empty,
    /// The chains of `scope` calls that `scope_edges` and `scope_keeps` name (`sema_alias.ChainItem`).
    scope_chain: std.ArrayListUnmanaged(cy.sema_alias.ChainItem) = .empty,
    /// The functions that this compile's IR first refers to, in order (`FuncInfo.reached`). `semaReachedFuncs`
    /// checks the bodies that `Chunk.lazy_bodies` left. A failed compile takes the mark back from those it did
    /// not check (`unreachFailed`), so that the next compile does not check a body that only the failed source
    /// reached.
    reached_funcs: std.ArrayListUnmanaged(*cy.Func) = .empty,
    reached_next: u32 = 0,
    /// This compile made the `send_obj` of every `Type.dyn_obj` (`semaReachedFuncs`).
    dyn_sent: bool = false,
    /// The bodies declared in earlier chunks that this compile checked with its main chunk (`semaReachedFuncs`),
    /// template instance methods among them. Their code is lost with a failed compile, so they are made unchecked
    /// again (`unreachFailed`).
    late_old_funcs: std.ArrayListUnmanaged(*cy.Func) = .empty,
    carry_syms: std.ArrayListUnmanaged(*cy.Sym) = .empty,

    /// The types and templates of earlier evals of the session that this compile declares a method or a member
    /// for (`sema_resolve.lateDeclParent`, F-199). The declarations join the modules of surviving chunks, so
    /// a compile that fails or is discarded takes them out again (`dropLateDecls`).
    late_parents: std.ArrayListUnmanaged(*cy.Sym) = .empty,
    /// The template methods of earlier evals that this compile declares an overload for. The instances that
    /// expanded such a method get the overload after the symbols of the source are resolved (`expandLateVariants`).
    late_variants: std.ArrayListUnmanaged(*cy.sym.VariantFunc) = .empty,
    /// Whether an eval declared an overload for a template method of an earlier eval. From then on a lookup of a
    /// method of an instance compares what the instance expanded with the template (`module.expandLateOverloads`).
    late_overloads: bool = false,
    /// Which body refers to which function, by a call or as a value (`sema_call.checkCallee`). Recorded only while
    /// this compile has `late_parents`. `discardLateDecls` uses it to find the bodies that reach a declaration
    /// that it takes out.
    late_refs: std.ArrayListUnmanaged(LateRef) = .empty,

    c_includes: std.ArrayList([]const u8),
    c_flags: std.ArrayList([]const u8),

    build_flags: std.StringHashMapUnmanaged(void),
    build_options: std.StringHashMapUnmanaged([]const u8),

    /// Useful for custom panic handler to indicate whether it failed at compile-time or runtime.
    compiling: bool,

    /// Counts the compiles of this compiler. The pass over what earlier compiles left behind counts as a compile of
    /// its own. `Instance.site` is valid only in the compile that set it.
    compile_seq: u32 = 0,

    /// Leaves nothing allocated when it fails.
    pub fn init(self: *Compiler, vm: *cy.VM) !void {
        var sema_ = try sema.Sema.init(vm.alloc, self);
        errdefer sema_.deinit(vm.alloc, false);
        self.* = .{
            .alloc = vm.alloc,
            .vm = vm,
            .heap = undefined,
            .eval_account = .{ .child = vm.alloc },
            .reports = .empty,
            .sema = sema_,
            .loader = default_loader,
            .resolver = default_resolver,
            .dl_resolver = default_dl_resolver,
            .chunks = .empty,
            .builtins_chunk = undefined,
            .chunk_map = .empty,
            .genSymMap = .empty,
            .gen_vtables = .empty,
            .config = C.defaultCompileConfig(), 
            .hasApiError = false,
            .apiError = "",
            .main_func = null,
            .main_chunk = undefined,
            .program_ir = undefined,
            .api_chunk = undefined,
            .cont = false,
            .first_compile_failed = false,
            .last_compile_failed = false,
            .main_discarded = false,
            .chunk_start = 0,
            .type_start = 0,
            .find_type_cache = .empty,
            .c_includes = .empty,
            .c_flags = .empty,
            .compiling = false,
            .debug_tables = .empty,
            .build_flags = .empty,
            .build_options = .empty,
        };
        self.heap = try cy.Heap.init(vm, null, self.eval_account.allocator(), &self.sema);
        self.heap.table_alloc = vm.alloc;
        errdefer self.heap.deinit(false);

        self.api_chunk = try createModuleUnmanaged(self, "api", "");
        self.api_chunk.resolve_name_fn = sema_resolve.apiResolveName;

        try self.reinitPerRun();    
    }

    /// The lengths of the lists of the symbol info that a body adds to (`refListNames`).
    pub fn refLens(self: *Compiler) [refListNames.len]usize {
        var lens: [refListNames.len]usize = undefined;
        inline for (refListNames, 0..) |name, i| lens[i] = @field(self, name).items.len;
        return lens;
    }

    /// Drops what was added to the lists of `refListNames` since `refLens` returned `lens`.
    pub fn truncateRefs(self: *Compiler, lens: [refListNames.len]usize) void {
        inline for (refListNames, 0..) |name, i| {
            const list = &@field(self, name);
            if (list.items.len > lens[i]) list.items.len = lens[i];
        }
    }

    pub fn clearMovedMainLocals(self: *Compiler) void {
        var iter = self.moved_main_locals.keyIterator();
        while (iter.next()) |key| self.alloc.free(key.*);
        self.moved_main_locals.clearRetainingCapacity();
    }

    /// Records that the main local `name` was moved (`moved_main_locals`).
    pub fn noteMovedMainLocal(self: *Compiler, name: []const u8) !void {
        if (self.moved_main_locals.contains(name)) return;
        const dup = try self.alloc.dupe(u8, name);
        errdefer self.alloc.free(dup);
        try self.moved_main_locals.put(self.alloc, dup, {});
    }

    /// Forgets that the main local `name` was moved, because it is declared again.
    pub fn forgetMovedMainLocal(self: *Compiler, name: []const u8) void {
        const removed = self.moved_main_locals.fetchRemove(name) orelse return;
        self.alloc.free(removed.key);
    }

    pub fn deinit(self: *Compiler, comptime reset: bool) void {
        // The chunks own what the lists point to.
        if (reset) {
            self.reached_funcs.clearRetainingCapacity();
            self.late_old_funcs.clearRetainingCapacity();
            self.carry_funcs.clearRetainingCapacity();
            self.carry_syms.clearRetainingCapacity();
            self.late_parents.clearRetainingCapacity();
            self.late_variants.clearRetainingCapacity();
            self.late_refs.clearRetainingCapacity();
            self.late_overloads = false;
        } else {
            self.reached_funcs.deinit(self.alloc);
            self.late_old_funcs.deinit(self.alloc);
            self.carry_funcs.deinit(self.alloc);
            self.carry_syms.deinit(self.alloc);
            self.late_parents.deinit(self.alloc);
            self.late_variants.deinit(self.alloc);
            self.late_refs.deinit(self.alloc);
        }
        self.await_buf.clearAndFree(self.alloc);
        self.dropCtTemps(0);
        self.ct_temps.clearAndFree(self.alloc);
        self.await_any = &.{};
        self.await_timer = false;
        self.vm.log_tracev("Deinit compiler reset={}", .{reset});
        self.clearReports();
        if (!reset) {
            self.refs.deinit(self.alloc);
            self.ref_ranges.deinit(self.alloc);
            self.ref_locs.deinit(self.alloc);
            self.ref_tokens.deinit(self.alloc);
            self.ref_locals.deinit(self.alloc);
            self.ref_scope_exits.deinit(self.alloc);
            self.ref_switch_elses.deinit(self.alloc);
            self.ref_switch_else_text.deinit(self.alloc);
            self.ref_calls.deinit(self.alloc);
            self.recover_skip.deinit(self.alloc);
            self.failed_decls.deinit(self.alloc);
            self.failed_funcs.deinit(self.alloc);
            self.failed_consts.deinit(self.alloc);
            self.dropped_names.deinit(self.alloc);
            self.recheck_funcs.deinit(self.alloc);
            self.scope_edges.deinit(self.alloc);
            self.scope_keeps.deinit(self.alloc);
            self.scope_chain.deinit(self.alloc);
            self.pending_buffer_args.deinit(self.alloc);
            self.pending_slice_args.deinit(self.alloc);
            self.ref_hints.deinit(self.alloc);
            self.ref_hint_text.deinit(self.alloc);
            self.reports.deinit(self.alloc);
        }

        if (reset) {
            self.debug_tables.clearRetainingCapacity();
        } else {
            self.debug_tables.deinit(self.alloc);
        }

        for (self.chunks.items) |chunk| {
            chunk.deinitCtValues();
        }
        if (self.alloc_failed or reset or self.heap.eval_abandoned) {
            self.heap.eval_abandoned = false;
            // A compile that ran out of memory (or out of the memory of compile-time evaluation) can abandon a
            // compile-time value half built: a string or a buffer whose owner was never created. Every value that a
            // sym owns is released by now, and the types that give each object's size are still alive.
            // A reset sweeps as well. A compile leaves a few compile-time objects that nothing owns, and the
            // heap keeps its pages across a reset. Without the sweep a host that compiles again and again with one
            // VM (the language server) would keep all these objects and grow by a page whenever they filled one
            // (F-114).
            self.heap.sweep();
        }
        for (self.chunks.items) |chunk| {
            log.tracev("Deinit chunk `{s}`", .{chunk.srcUri});
            if (chunk.on_destroy) |on_destroy| {
                on_destroy(@ptrCast(self.vm), @ptrCast(chunk.sym));
            }
            chunk.deinit();
        }
        if (!reset) {
            self.api_chunk.deinit();
            self.alloc.free(self.api_chunk.src);
            self.alloc.destroy(self.api_chunk);
        } else {
            self.api_chunk.fallback_modules.clearRetainingCapacity();
        }

        // Free chunk sources afterwards since syms may depend on them for debugging (type names).
        for (self.chunks.items) |chunk| {
            if (chunk.manage_src) {
                chunk.alloc.free(chunk.src);
            }
            self.alloc.destroy(chunk);
        }

        {
            var iter = self.find_type_cache.keyIterator();
            while (iter.next()) |spec| {
                self.alloc.free(spec.*);
            }
        }
        for (self.c_includes.items) |import| {
            self.alloc.free(import);
        }
        for (self.c_flags.items) |flag| {
            self.alloc.free(flag);
        }
        {
            var iter = self.build_flags.keyIterator();
            while (iter.next()) |key| {
                self.alloc.free(key.*);
            }
        }
        {
            var iter = self.build_options.iterator();
            while (iter.next()) |entry| {
                self.alloc.free(entry.key_ptr.*);
                self.alloc.free(entry.value_ptr.*);
            }
        }
        self.clearMovedMainLocals();
        if (!reset) self.moved_main_locals.deinit(self.alloc);
        if (reset) {
            self.chunks.clearRetainingCapacity();
            self.chunk_map.clearRetainingCapacity();
            self.genSymMap.clearRetainingCapacity();
            self.gen_vtables.clearRetainingCapacity();
            self.find_type_cache.clearRetainingCapacity();
            self.c_includes.clearRetainingCapacity();
            self.c_flags.clearRetainingCapacity();
            self.build_options.clearRetainingCapacity();
        } else {
            self.chunks.deinit(self.alloc);
            self.chunk_map.deinit(self.alloc);
            self.genSymMap.deinit(self.alloc);
            self.gen_vtables.deinit(self.alloc);
            self.find_type_cache.deinit(self.alloc);
            self.c_includes.deinit(self.alloc);
            self.c_flags.deinit(self.alloc);
            self.build_flags.clearRetainingCapacity();
            self.build_options.clearRetainingCapacity();
        }

        // Chunks depends on modules.
        self.sema.deinit(self.alloc, reset);

        if (reset) {
            // Every slot is free after the sweep. The pages that the last compile grew go back to the allocator.
            self.heap.releaseFreePages();
        }
        self.heap.deinit(reset);

        self.alloc.free(self.apiError);
        self.apiError = "";
    }

    pub fn reinitPerRun(self: *Compiler) !void {
        self.clearReports();
    }

    /// Drops the reports that repeat an earlier one. With recovery a function template reports the error of its body
    /// once per instance, at the same place and with the same message. The first report is kept, with the calls
    /// that expanded its instance.
    /// With recovery: takes the functions and the consts that failed to resolve out of their modules. What a body
    /// then finds is the program without them, which is a state that the compiler knows. A function that is not a
    /// plain declaration of a module or of a type (a method of a trait, a default method, an instance of a template,
    /// a hook) may be held somewhere else: then no body is checked (`blocking_decl_failed`).
    fn dropFailedDecls(self: *Compiler) !void {
        for (self.failed_funcs.items) |func| {
            const plain = func.instance == null and func.default_trait == null and func.type != .trait and
                func.parent.type == .func;
            const name = func.name();
            if (!plain or name.len == 0 or name[0] == '@') {
                self.blocking_decl_failed = true;
                return;
            }
            // In its module under its name. Checked for every function before one is taken out.
            const parent = func.parent.parent orelse {
                self.blocking_decl_failed = true;
                return;
            };
            const mod = parent.getMod() orelse {
                self.blocking_decl_failed = true;
                return;
            };
            if (mod.getSym(name) != func.parent) {
                self.blocking_decl_failed = true;
                return;
            }
        }
        self.reports_at_drop = self.reports.items.len;
        // Every function of a name that failed is taken out when the first one is.
        var done: std.AutoHashMapUnmanaged(*cy.sym.FuncSym, void) = .empty;
        defer done.deinit(self.alloc);
        // The symbols that nothing is left of.
        var gone: std.AutoHashMapUnmanaged(*cy.Sym, void) = .empty;
        defer gone.deinit(self.alloc);
        for (self.failed_funcs.items) |func| {
            const sym = func.parent.cast(.func);
            if ((try done.getOrPut(self.alloc, sym)).found_existing) continue;
            const mod = (sym.head.parent orelse {
                self.blocking_decl_failed = true;
                return;
            }).getMod() orelse {
                self.blocking_decl_failed = true;
                return;
            };
            try self.dropped_names.put(self.alloc, func.name(), {});
            if (!cy.module.dropFailedFuncs(self.alloc, mod, sym, &self.failed_decls)) {
                self.blocking_decl_failed = true;
                return;
            }
            if (sym.numFuncs == 0) try gone.put(self.alloc, @ptrCast(sym), {});
        }
        for (self.failed_consts.items) |sym| {
            const mod = (sym.parent orelse continue).getMod() orelse continue;
            try self.dropped_names.put(self.alloc, sym.name(), {});
            _ = cy.module.dropSym(mod, sym);
            try gone.put(self.alloc, sym, {});
        }
        // A `use` that resolved to a symbol that is gone (`use { f } from 'm'`, `use g = m.f`, `use * 'm'`) still
        // points to it. It becomes an alias that failed: what names it fails without a report.
        if (gone.count() == 0) return;
        for (self.chunks.items) |chunk| {
            for (chunk.syms.items) |sym| {
                if (sym.type != .use_alias) continue;
                const alias = sym.cast(.use_alias);
                if (!alias.resolved or !gone.contains(alias.sym)) continue;
                try self.failed_decls.put(self.alloc, alias, {});
                try self.dropped_names.put(self.alloc, sym.name(), {});
                alias.resolved = false;
                alias.sym = sym.parent orelse alias.sym;
            }
        }
    }

    /// Drops the reports after `dropFailedDecls` whose message names, in backquotes, a declaration that was taken
    /// out: 'Undeclared variable `f`.', 'Cannot find the symbol `+` for `V`.'. The declaration has the report. The
    /// statement was skipped at that error, so its other errors show once the declaration is fixed.
    fn dropReportsOfDropped(self: *Compiler) void {
        if (self.dropped_names.count() == 0) return;
        var kept: usize = @min(self.reports_at_drop, self.reports.items.len);
        for (self.reports.items[kept..]) |*report| {
            var names = false;
            var iter = self.dropped_names.keyIterator();
            while (iter.next()) |name| {
                var from: usize = 0;
                while (std.mem.findPos(u8, report.msg, from, name.*)) |at| {
                    from = at + 1;
                    if (at == 0 or report.msg[at - 1] != '`') continue;
                    const after = at + name.len;
                    if (after < report.msg.len and (report.msg[after] == '`' or report.msg[after] == '(')) {
                        names = true;
                        break;
                    }
                }
                if (names) break;
            }
            if (names) {
                report.deinit(self.alloc);
                continue;
            }
            self.reports.items[kept] = report.*;
            kept += 1;
        }
        self.reports.items.len = kept;
    }

    fn dropRepeatedReports(self: *Compiler) void {
        var kept: usize = 0;
        for (self.reports.items, 0..) |*report, i| {
            const repeated = for (self.reports.items[0..kept]) |prev| {
                if (prev.chunk == report.chunk and prev.loc == report.loc and prev.type == report.type and
                    std.mem.eql(u8, prev.msg, report.msg)) break true;
            } else false;
            if (repeated) {
                report.deinit(self.alloc);
                continue;
            }
            self.reports.items[kept] = self.reports.items[i];
            kept += 1;
        }
        self.reports.items.len = kept;
    }

    pub fn clearReports(self: *Compiler) void {
        for (self.reports.items) |*report| {
            report.deinit(self.alloc);
        }
        self.reports.clearRetainingCapacity();
        // The references point into the symbols and sources of the compile that the reports are from.
        self.refs.clearRetainingCapacity();
        self.refs_main = null;
        self.ref_ranges.clearRetainingCapacity();
        self.ref_locs.clearRetainingCapacity();
        self.ref_tokens.clearRetainingCapacity();
        self.ref_locals.clearRetainingCapacity();
        self.ref_scope_exits.clearRetainingCapacity();
        self.ref_switch_elses.clearRetainingCapacity();
        self.ref_switch_else_text.clearRetainingCapacity();
        self.ref_calls.clearRetainingCapacity();
        self.ref_hints.clearRetainingCapacity();
        self.ref_hint_text.clearRetainingCapacity();
        self.ref_hints_done = null;
        if (self.ref_arena) |*arena| arena.deinit();
        self.ref_arena = null;
        self.alloc.free(self.ref_detail);
        self.ref_detail = "";
    }

    pub fn newTypes(self: *Compiler) []*cy.Type {
        return self.sema.types.items[self.type_start..];
    }

    pub fn newChunks(self: *Compiler) []*cy.Chunk {
        return self.chunks.items[self.chunk_start..];
    }

    /// Frees the compile-time temporaries above `mark`, the latest first.
    pub fn dropCtTemps(self: *Compiler, mark: usize) void {
        while (self.ct_temps.items.len > mark) {
            const tv = self.ct_temps.pop().?;
            self.heap.destructValue(tv.*);
            self.alloc.destroy(tv);
        }
    }

    /// Starts the counts for the limits of compile-time work again (`sema_resolve.countInlineEvalStep`).
    /// Drops the reports from `start` on, of an analysis whose errors are not kept (an overload candidate that is
    /// probed). A note in `ct_unevaluable` of a dropped report goes with it.
    pub fn dropReportsFrom(self: *Compiler, start: usize) void {
        for (self.reports.items[start..]) |*report| {
            report.deinit(self.alloc);
        }
        self.reports.items.len = start;
        if (self.ct_unevaluable) |marked| {
            if (marked.report >= start) self.ct_unevaluable = null;
        }
    }

    pub const CtUnevaluable = struct {
        /// The index of the report in `reports`.
        report: usize,
        node: *ast.Node,
    };

    pub fn resetCtLimits(self: *Compiler) void {
        self.ct_eval_steps = 0;
        self.ct_eval_work = 0;
        self.ct_once_steps = 0;
        self.template_instances = 0;
        self.ct_limit_reached = false;
        self.heap.eval_used_start = self.eval_account.used.load(.monotonic);
        self.heap.eval_allocated_start = self.eval_account.allocated.load(.monotonic);
        self.heap.eval_limit_hit = .none;
    }

    pub fn compile(self: *Compiler, uri: []const u8, src: ?[]const u8, config: C.CompileConfig) !CompileResult {
        self.compiling = true;
        defer self.compiling = false;
        self.compile_seq +%= 1;
        
        // The copy-and-patch JIT and the LLVM backend were removed. See docs/decisions/project_direction.md.
        if (config.backend != C.BackendVM) {
            const name = if (config.backend == C.BackendJIT) "JIT" else if (config.backend == C.BackendLLVM) "LLVM" else "requested";
            _ = try self.addReportFmt(.compile_err, "The {} backend is not supported. Use the bytecode VM (default).", &.{v(name)}, null, 0);
            return error.CompileError;
        }

        const first_compile = !self.cont;
        // `VM.validate` sets this again after the compile.
        defer self.main_discarded = false;
        const acct = cy.MemAccount.of(self.alloc);
        const failed_allocs = if (acct) |a| a.failed.load(.monotonic) else 0;
        self.failed_allocs_at_start = failed_allocs;
        self.host_error = null;
        self.chunk_start = @intCast(self.chunks.items.len);
        self.type_start = @intCast(self.sema.types.items.len);
        // Kept by the last compile, or taken out by `dropLateDecls`.
        self.late_parents.clearRetainingCapacity();
        self.late_variants.clearRetainingCapacity();
        self.late_refs.clearRetainingCapacity();
        self.resetCtLimits();
        const res = self.compileInner2(uri, src, config) catch |err_| {
            // A callback that could not return its error ended the compile with a bare `CompileError` or null.
            var err = self.host_error orelse err_;
            self.dropReportsOfDropped();
            // The memory limit of compile-time evaluation refused an allocation that no evaluated expression
            // reported (`cte.reportEvalMemory`). The allocator refused nothing, so the compile ends in a compile
            // error and the VM is not reset.
            if (err == error.OutOfMemory and self.heap.eval_limit_hit != .none and self.chunks.items.len > 0 and
                (acct == null or acct.?.failed.load(.monotonic) == failed_allocs))
            {
                err = cy.cte.reportEvalMemory(self.main_chunk, err, null);
            }
            self.last_compile_failed = true;
            self.unreachFailed();
            // Done before `carryFailedCompile`, which collects what survives.
            self.dropLateDecls();
            // A refused allocation can surface as any error, including a compile error reported by a comptime
            // function (`error.OutOfMemory`), so the allocator is asked rather than the error. Another error
            // that is not a compile error (an internal error of the compiler) unwinds like a compile error
            // does and keeps the session.
            if (err == error.OutOfMemory or err == error.WriteFailed or (acct != null and acct.?.failed.load(.monotonic) != failed_allocs)) {
                self.alloc_failed = true;
            }
            // A failed first compile leaves core types, the core chunk and a main chunk half built while `cont`
            // stays false. Compiling again on top of that loaded core twice (SIGSEGV after a syntax error,
            // `@program_init has already been declared` after a sema error, F-04). `VM.eval` resets the VM first.
            if (first_compile) {
                self.first_compile_failed = true;
            } else if (!self.alloc_failed) {
                // The session goes on. What the failed compile left in caches is completed by the next compile.
                self.carryFailedCompile() catch {
                    self.alloc_failed = true;
                };
                // What is carried is checked and generated again by the next compile.
                for (self.carry_funcs.items) |func| self.forgetCode(func);
            }
            if (dumpCompileErrorStackTrace and !C.silent()) {
                std.debug.dumpErrorReturnTrace(@errorReturnTrace().?);
            }
            if (err == error.CompileError) {
                return err;
            }
            // Without memory for the report the compile still ends in a compile error. Its summary is empty.
            if (self.chunks.items.len > 0) {
                // Report other errors using the main chunk.
                _ = self.main_chunk.addReportFmt("Error: {}", &.{v(err)}, null) catch 0;
                return error.CompileError;
            } else {
                _ = self.addReportFmt(.compile_err, "Error: {}", &.{v(err)}, null, 0) catch 0;
                return error.CompileError;
            }
        };

        // Successful.
        self.cont = true;
        self.last_compile_failed = false;
        if (!config.skip_codegen) {
            // Checked and generated by this compile.
            self.carry_funcs.clearRetainingCapacity();
            self.carry_syms.clearRetainingCapacity();
        }
        return res;
    }

    pub fn noteLateDeclParent(self: *Compiler, parent: *cy.Sym) !void {
        for (self.late_parents.items) |it| {
            if (it == parent) return;
        }
        try self.late_parents.append(self.alloc, parent);
    }

    pub fn noteLateVariant(self: *Compiler, variant: *cy.sym.VariantFunc) !void {
        self.late_overloads = true;
        for (self.late_variants.items) |it| {
            if (it == variant) return;
        }
        try self.late_variants.append(self.alloc, variant);
    }

    /// Gives the overloads that this source declares for template methods of earlier evals to the instances
    /// that expanded those methods. Without it an overload with the signature of an earlier one would be
    /// accepted here and reported by every later use of the method.
    fn expandLateVariants(self: *Compiler, main: *cy.Chunk) !void {
        for (self.late_variants.items) |variant| {
            const template = variant.head.parent.?.cast(.template);
            const rest = variant.rest().items;
            const node: *ast.Node = @ptrCast(rest[rest.len - 1].decl);
            try cy.module.expandLateOverloadsOf(main, template, variant, node);
        }
    }

    /// Takes the declarations that this compile made for types of earlier evals out of their modules: the
    /// compile failed, or `VM.validate` discards it. A member of a template that an instance expanded from such
    /// a declaration leaves the module of the instance too.
    pub fn dropLateDecls(self: *Compiler) void {
        for (self.late_parents.items) |parent| {
            cy.module.dropDeclsFrom(self.alloc, parent.getMod().?, self.chunk_start);
            if (parent.type != .template) continue;
            for (parent.cast(.template).instances.items) |inst| {
                // A failed expansion can end before the instance has its symbol.
                if (inst.failed or inst.type != .sym) continue;
                const mod = inst.data.sym.sym.getMod() orelse continue;
                cy.module.dropDeclsFrom(self.alloc, mod, self.chunk_start);
                cy.module.clampVariantDecls(mod, parent.getMod().?);
            }
        }
        self.late_parents.clearRetainingCapacity();
        self.late_variants.clearRetainingCapacity();
        self.late_refs.clearRetainingCapacity();
    }

    /// Records in `late_refs` that the code that `c` analyzes refers to `func`. The reference is recorded for every
    /// function on the stack of bodies, since a lambda belongs to the body that holds it.
    pub fn noteLateRef(self: *Compiler, c: *cy.Chunk, func: *cy.Func) !void {
        if (self.late_parents.items.len == 0) return;
        for (c.semaProcs.items) |proc| {
            const from = proc.func orelse continue;
            if (from == func) continue;
            try self.late_refs.append(self.alloc, .{ .from = from, .to = func });
        }
    }

    /// Takes the methods that a compile declared for types of earlier evals out of those types again
    /// (`dropLateDecls`), and forgets the bodies that reach them. Called when `VM.validate` discards a compile that
    /// just succeeded.
    ///
    /// What the compile expanded from surviving templates can call such a method. An example is
    /// `fn dbl(x %T): x.twice()` as `dbl[V]`, with a `twice` that only the discarded source declares. That code was
    /// generated, so it cannot be checked again like the bodies of a failed compile (`carry_funcs`), and it would
    /// stay in the caches with a call to the method. The bodies that reach a declaration of the discarded source
    /// (`late_refs`) are therefore forgotten. The next source that asks for such a body expands it again and gets
    /// the error, or the method that it declares itself.
    ///
    /// A destructor or a copy function of an earlier type does not reach such a declaration (`late_decl_hooks`), so
    /// the ones that a type keeps stay valid.
    pub fn discardLateDecls(self: *Compiler) void {
        if (self.late_parents.items.len == 0) return;
        const start = self.chunk_start;
        const type_start = self.type_start;
        const refs = self.late_refs.items;
        for (refs) |ref| {
            ref.from.info.late_taint = false;
            ref.to.info.late_taint = false;
        }
        var changed = true;
        while (changed) {
            changed = false;
            for (refs) |ref| {
                if (ref.from.info.late_taint) continue;
                const dropped = if (ref.to.decl) |decl| decl.src() >= start else false;
                if (dropped or ref.to.info.late_taint) {
                    ref.from.info.late_taint = true;
                    changed = true;
                }
            }
        }
        for (refs) |ref| {
            const func = ref.from;
            if (!func.info.late_taint) continue;
            func.info.late_taint = false;
            if (carryFunc(func, start, type_start)) forgetExpansion(func);
        }
        for (refs) |ref| {
            ref.to.info.late_taint = false;
        }
        self.dropLateDecls();
    }

    /// Makes the next use of `func` expand it again. `func` is a body that a discarded compile generated and that a
    /// later compile can reach.
    fn forgetExpansion(func: *cy.Func) void {
        if (func.instance) |inst| {
            // An instance of a function template leaves the cache (`template.failedEarlier`).
            inst.failed = true;
            return;
        }
        // A method that an instance of a type template expanded. The next lookup expands it again
        // (`module.getResolvedSym`).
        if (func.parent.type != .func) return;
        const owner = func.parent.parent orelse return;
        if (owner.instance() == null) return;
        const mod = owner.getMod() orelse return;
        const name = func.parent.name();
        if (mod.getSym(name) == func.parent) {
            _ = mod.symMap.remove(name);
        }
    }

    /// Collects what a failed compile added to surviving chunks, for the next compile to complete (`carry_funcs`,
    /// `carry_syms`). Called when the session goes on: not after the first compile or a refused allocation.
    ///
    /// The chunks of the failed compile are not compiled again. Its main chunk is replaced by the next one, and a
    /// module that it loaded first leaves the module cache, so the next `use` loads it again. What it added to
    /// surviving chunks stays reachable, though. A template declared in a surviving chunk keeps the instances it
    /// expanded (`sort[str]`), and a surviving type keeps the functions derived for it (`copy_ctor`). Their bodies
    /// were checked in a chunk that is gone, or not at all, and no code was generated for them.
    fn carryFailedCompile(self: *Compiler) !void {
        const start = self.chunk_start;
        const type_start = self.type_start;
        // An error set that the failed compile declared or combined is not one of the next compile's sets: a
        // union with the same names must not be resolved to it.
        {
            var iter = self.sema.err_set_map.iterator();
            var stale: std.ArrayListUnmanaged([]const u32) = .empty;
            defer stale.deinit(self.alloc);
            while (iter.next()) |e| {
                if (e.value_ptr.*.id() >= type_start) try stale.append(self.alloc, e.key_ptr.*);
            }
            for (stale.items) |key| _ = self.sema.err_set_map.remove(key);
            // An alias that the failed compile declared no longer names a union of an earlier compile.
            for (self.sema.types.items[0..type_start]) |type_| {
                const set = cy.types.errSetOf(type_) orelse continue;
                const alias = set.alias orelse continue;
                const parent = alias.parent orelse continue;
                if (parent.type != .chunk) continue;
                if (std.mem.indexOfScalar(*cy.Chunk, self.newChunks(), parent.cast(.chunk).chunk) != null) {
                    set.alias = null;
                }
            }
        }
        var funcs: std.ArrayListUnmanaged(*cy.Func) = .empty;
        errdefer funcs.deinit(self.alloc);
        var syms: std.ArrayListUnmanaged(*cy.Sym) = .empty;
        errdefer syms.deinit(self.alloc);

        // Carried by an earlier failed compile and not completed since.
        for (self.carry_funcs.items) |func| {
            if (carryFunc(func, start, type_start)) try funcs.append(self.alloc, func);
        }
        for (self.carry_syms.items) |sym| {
            if (survives(sym, start, type_start, 0)) try syms.append(self.alloc, sym);
        }
        // Checked again by the failed compile, in a chunk that is gone. No chunk has them in `Chunk.funcs`.
        for (self.recheck_funcs.items) |func| {
            if (carryFunc(func, start, type_start)) try funcs.append(self.alloc, func);
        }
        for (self.newChunks()) |chunk| {
            if (chunk != self.main_chunk and !chunk.evicted) {
                if (self.chunk_map.get(chunk.srcUri)) |cached| {
                    if (cached == chunk) _ = self.chunk_map.remove(chunk.srcUri);
                }
                chunk.evicted = true;
            }
            for (chunk.funcs.items) |func| {
                if (carryFunc(func, start, type_start)) try funcs.append(self.alloc, func);
            }
            for (chunk.syms.items) |sym| {
                // A type that the failed compile left unresolved is carried too (`resolveCarriedTypes`).
                if (sym.type == .type and survives(sym, start, type_start, 0)) try syms.append(self.alloc, sym);
            }
        }
        self.carry_funcs.deinit(self.alloc);
        self.carry_funcs = funcs;
        self.carry_syms.deinit(self.alloc);
        self.carry_syms = syms;
    }

    /// Removes from the carried functions and types those that belong to an instance that has failed since they
    /// were carried (`semaCarriedFuncs`).
    fn dropFailedCarries(self: *Compiler) void {
        var keep: usize = 0;
        for (self.carry_funcs.items) |func| {
            if (carryFunc(func, self.chunk_start, self.type_start)) {
                self.carry_funcs.items[keep] = func;
                keep += 1;
            }
        }
        self.carry_funcs.items.len = keep;
        keep = 0;
        for (self.carry_syms.items) |sym| {
            if (survives(sym, self.chunk_start, self.type_start, 0)) {
                self.carry_syms.items[keep] = sym;
                keep += 1;
            }
        }
        self.carry_syms.items.len = keep;
    }

    /// Whether `res`, the result of resolving a carried declaration, is a success. After a compile error the reports
    /// from `report_start` on are dropped.
    fn carriedResolves(self: *Compiler, res: anyerror!void, report_start: usize) !bool {
        if (res) |_| return true else |err| {
            if (err != error.CompileError or !canGoOn(self)) return err;
        }
        for (self.reports.items[report_start..]) |*report| {
            report.deinit(self.alloc);
        }
        self.reports.items.len = report_start;
        return false;
    }

    /// Empties the slot of the generated code of `func`. A failed compile can have generated the body before it stopped
    /// (a later chunk failed to generate). That code went with the failed main chunk. The next compile generates the
    /// body again and expects an empty slot.
    fn forgetCode(self: *Compiler, func: *cy.Func) void {
        const entry = self.genSymMap.getPtr(func) orelse return;
        const id = switch (func.type) {
            .userFunc => id: {
                // The code went with the failed main chunk: a relocation to the function or a lookup by the type
                // must not find it (`bc_emit.finishAll`, `getTypeDtor`).
                entry.func.static_pc = null;
                break :id entry.func.id;
            },
            .extern_ => if (func.data.extern_.has_impl) entry.extern_func.vm_id else return,
            else => return,
        };
        self.vm.funcSyms.items[id] = cy.vm.FuncSymbol.initNull();
    }

    /// Takes the reached mark back from the bodies that only the failed compile reached (`reached_funcs`). A body of an
    /// earlier chunk that the failed compile checked with its main chunk has no code either, so it is made unchecked
    /// again and is not carried.
    fn unreachFailed(self: *Compiler) void {
        for (self.late_old_funcs.items) |func| {
            func.info.emitted = false;
            func.info.bc_inline = 0;
            func.info.reached = false;
            self.forgetCode(func);
        }
        if (self.late_old_funcs.items.len > 0) {
            var keep: usize = 0;
            for (self.carry_funcs.items) |func| {
                if (std.mem.indexOfScalar(*cy.Func, self.late_old_funcs.items, func) != null) continue;
                self.carry_funcs.items[keep] = func;
                keep += 1;
            }
            self.carry_funcs.items.len = keep;
        }
        self.late_old_funcs.clearRetainingCapacity();
        for (self.reached_funcs.items) |func| {
            if (!func.info.emitted) func.info.reached = false;
        }
        self.reached_funcs.clearRetainingCapacity();
        self.reached_next = 0;
    }

    fn compileInner2(self: *Compiler, uri: []const u8, src_opt: ?[]const u8, config: C.CompileConfig) !CompileResult {
        const res = try self.compileInner(uri, src_opt, config);
        // A callback failed without a way to say so and the compile went on. Nothing was run yet.
        if (self.host_error) |err| {
            return err;
        }
        return res;
    }

    /// Wrap compile so all errors can be handled in one place.
    fn compileInner(self: *Compiler, uri: []const u8, src_opt: ?[]const u8, config: C.CompileConfig) !CompileResult {
        defer self.dropCtTemps(0);
        self.config = config;
        self.failed_decls.clearRetainingCapacity();
        self.blocking_decl_failed = false;
        self.failed_funcs.clearRetainingCapacity();
        self.failed_consts.clearRetainingCapacity();
        self.dropped_names.clearRetainingCapacity();
        self.reports_at_drop = 0;
        self.recheck_funcs.clearRetainingCapacity();
        self.recheck_next = 0;
        self.scope_edges.clearRetainingCapacity();
        self.scope_keeps.clearRetainingCapacity();
        self.scope_chain.clearRetainingCapacity();
        self.reached_funcs.clearRetainingCapacity();
        self.reached_next = 0;
        self.dyn_sent = false;
        self.late_old_funcs.clearRetainingCapacity();
        self.pending_buffer_args.clearRetainingCapacity();
        self.pending_slice_args.clearRetainingCapacity();

        if (!self.cont) {
            try reserveCoreTypes(self);
        }

        // TODO: Types and symbols should be loaded recursively for single-threaded.
        //       Separate into two passes one for types and function signatures, and
        //       another for function bodies.

        const prev_main = self.main_chunk;
        if (self.cont) {
            // Evict the main chunk from cache so a new one can be created.
            _ = self.chunk_map.remove(prev_main.srcUri);
        }

        var mainChunk: *cy.Chunk = undefined;
        var buf: [4096]u8 = undefined;
        const r_uri = try resolveModuleUri(self, &buf, uri);
        if (src_opt) |src_temp| {
            const src_dup = try self.alloc.dupe(u8, src_temp);
            errdefer self.alloc.free(src_dup);
            mainChunk = try ensureModule2(self, r_uri, src_dup);
        } else {
            mainChunk = try ensureModule(self, r_uri);
        }
        self.main_chunk = mainChunk;
        mainChunk.session_main = config.persist_main;
        // Queries are answered only for a compile that recorded references. Without them a partial answer (the names
        // in declarations, but no locals) would look like a complete one.
        self.refs_main = if (self.record_refs) mainChunk else null;

        // Load core module. Added as fallback module for each user module.
        if (self.importCore) {
            if (!self.cont) {
                const core_uri = try cy.compiler.resolveModuleUriFrom(mainChunk, &buf, "core", null);
                self.builtins_chunk = try ensureModule(self, core_uri);
            }
            try self.api_chunk.fallback_modules.append(self.alloc, self.builtins_chunk.sym.sym());
        }

        if (self.cont) {
            if (config.persist_main) {
                // Use all *resolved* top level syms from previous main.
                // If a symbol wasn't resolved, it either failed during compilation or didn't end up getting used.
                var iter = prev_main.sym.getMod().symMap.iterator();
                while (iter.next()) |e| {
                    const name = e.key_ptr.*;
                    var sym = e.value_ptr.*;

                    // A failed eval contributes nothing of its own: its functions have no bytecode, its types may be
                    // half resolved and its `use` aliases may not point anywhere yet. Neither does a validated
                    // source, which never ran (F-05). In both cases the aliases inherited from earlier evals, the
                    // ones without a declaration, are still carried over (N-289), also when a `use` of the failed
                    // eval took the place of one.
                    if (self.last_compile_failed or self.main_discarded) {
                        if (sym.type != .use_alias) {
                            continue;
                        }
                        if (sym.cast(.use_alias).decl != null) {
                            sym = @ptrCast(sym.cast(.use_alias).replaced orelse continue);
                        }
                    }
                    // A module that a failed compile loaded first is loaded again by the next `use`.
                    if (sym.type == .use_alias and aliasesEvicted(sym.cast(.use_alias))) {
                        continue;
                    }

                    const resolved = switch (sym.type) {
                        .type => b: {
                            const type_sym = sym.cast(.type);
                            break :b type_sym.type.isResolved();
                        },
                        .func => b: {
                            // Hidden funcs are reserved again for the new main chunk.
                            if (std.mem.eql(u8, sym.name(), "@program_init")) {
                                continue;
                            }
                            if (std.mem.eql(u8, sym.name(), "@program_deinit")) {
                                continue;
                            }
                            break :b sym.cast(.func).isResolved();
                        },
                        else => true,
                    };
                    if (!resolved) {
                        continue;
                    }

                    const alias = try mainChunk.reserveUseAlias(@ptrCast(mainChunk.sym), name, null);
                    if (sym.type == .use_alias) {
                        alias.sym = sym.cast(.use_alias).sym;
                    } else {
                        alias.sym = sym;
                    }
                    alias.resolved = true;
                }
            }
        }

        // Resolve core first.
        if (!self.cont) {
            try loadBuiltinChunk(self.builtins_chunk);
            try resolveChunkSyms(self.builtins_chunk);
        }

        // Before this compile resolves anything of its own, so that none of it takes an instance that is dropped.
        try resolveCarriedTypes(self, mainChunk);
        try semaCarriedFuncs(self, mainChunk);
        // What failed so far is not this source's error. A source that asks for such an instance expands it again
        // (`template.failedEarlier`) and gets the error itself.
        self.compile_seq +%= 1;

        var id: u32 = self.chunk_start;
        while (id < self.chunks.items.len) : (id += 1) {
            const chunk = self.chunks.items[id];
            if (chunk == self.builtins_chunk) {
                continue;
            }
            try loadChunk(chunk);
            try resolveChunkSyms(chunk);
        }
        try self.expandLateVariants(mainChunk);

        // With recovery the declarations that failed were skipped. A body could reach a type that is half resolved.
        // The functions and the consts that failed are taken out, so that no body reaches them.
        if (self.recover and self.reports.items.len > 0 and !self.blocking_decl_failed) {
            try self.dropFailedDecls();
        }
        if (self.reports.items.len > 0 and (!self.recover or self.blocking_decl_failed)) {
            self.dropRepeatedReports();
            return error.CompileError;
        }

        // Clear the previous eval's `main`, otherwise a later eval without one is rejected.
        self.main_func = null;
        if (self.main_chunk.sym.getMod().getSym("main")) |main_func| skip: {
            // The `main` of an earlier input of the session is carried over as an alias without a declaration. It is a
            // function that this input can call, not the program of this input.
            if (main_func.type == .use_alias and main_func.cast(.use_alias).decl == null) break :skip;
            if (main_func.type != .func) {
                return self.main_chunk.reportError("Expected `main` to be a function.", null);
            }
            const sym = main_func.cast(.func);
            if (sym.numFuncs > 1) {
                return self.main_chunk.reportError("A program can have only one `main` function.", sym.first.decl);
            }
            if (sym.first.sig.params().len > 0) {
                return self.main_chunk.reportError("The `main` function takes no parameters.", sym.first.decl);
            }
            self.main_func = sym.first;
        }

        const program_init = try reserve_hidden_func(mainChunk, "@program_init");
        const program_deinit = try reserve_hidden_func(mainChunk, "@program_deinit");

        log.tracev("emit @program_init.", .{});
        try emit_program_init_func(mainChunk, program_init);
        log.tracev("emit @program_deinit.", .{});
        try emit_program_deinit_func(mainChunk, program_deinit);

        // Generate main first to expand any templates.
        log.tracev("emit program.", .{});
        if (self.recover) {
            var marks = try RecoverMarks.take(self);
            defer marks.deinit(self);
            var body = BodyRecover.begin(self, mainChunk);
            defer body.end(self);
            while (true) {
                body.pass(self);
                if (sema.sema_program(mainChunk, self.main_func)) |program_ir| {
                    self.program_ir = program_ir;
                    break;
                } else |err| {
                    if (!try body.retry(self, mainChunk, &marks, err)) break;
                }
            }
        } else {
            self.program_ir = try sema.sema_program(mainChunk, self.main_func);
        }

        // Perform sema on all chunks.
        log.tracev("Perform sema.", .{});
        for (self.newChunks()) |chunk| {
            performChunkSema(chunk) catch |err| {
                if (err == error.CompileError) {
                    return err;
                } else {
                    // Wrap all other errors as a CompileError.
                    _ = try chunk.addReportFmt("error.{}", &.{v(err)}, chunk.curNode);
                    return error.CompileError;
                }
                return err;
            };
        }

        // With recovery the bodies that failed were skipped. What follows needs all of them.
        if (self.reports.items.len > 0) {
            self.dropRepeatedReports();
            return error.CompileError;
        }

        // Pass through type syms.
        const impl_types_end = self.sema.types.items.len;
        for (self.newTypes()) |type_| {
            try resolveImplFuncs(self, type_);
        }
        for (self.carry_syms.items) |sym| {
            try resolveImplFuncs(self, sym.cast(.type).type);
        }

        // The bodies that the checked ones reached after their chunk's pass (`Chunk.lazy_bodies`).
        try semaReachedFuncs(self, mainChunk, impl_types_end);

        // A local or a loop that keeps what a `scope` call returns from a list that the call does not mark (N-325).
        try cy.sema_alias.checkScopeKeeps(self);

        // A global initializer must not reach a global that is not initialized yet (F-88).
        try cy.global_init.check(self);

        if (!config.skip_codegen) {
            log.tracev("Perform codegen.", .{});

            // `compile` rejected every other backend.
            try codegen.genAll(self);
            return .{
                .vm = &self.main_chunk.buf,
            };
        }

        return CompileResult{ .vm = undefined };
    }

    pub fn addReportFmt(self: *Compiler, report_t: ReportType, format: []const u8, args: []const fmt.FmtValue, chunk: ?cy.ChunkId, loc: u64) !usize {
        const msg = try fmt.allocFormat(self.alloc, format, args);
        return self.addReportConsume(report_t, msg, chunk, loc);
    }

    /// Assumes `msg` is heap allocated. It is freed when the report cannot be added.
    pub fn addReportConsume(self: *Compiler, report_t: ReportType, msg: []const u8, chunk: ?cy.ChunkId, loc: u64) !usize {
        errdefer self.alloc.free(msg);
        const id = self.reports.items.len;
        try self.reports.append(self.alloc, .{
            .type = report_t,
            .chunk = chunk orelse cy.NullId,
            .loc = loc,
            .msg = msg,
        });
        return id;
    }

    pub fn addReport(self: *Compiler, report_t: ReportType, msg: []const u8, chunk: ?cy.ChunkId, loc: u64) !usize {
        const dupe = try self.alloc.dupe(u8, msg);
        return self.addReportConsume(report_t, dupe, chunk, loc);
    }

    pub fn getSymChunk(self: *Compiler, sym: *cy.Sym) *cy.Chunk {
        return self.chunks.items[sym.declNode().src()];
    }
};

const LateRef = struct {
    from: *cy.Func,
    to: *cy.Func,
};

const ReportType = enum(u8) {
    token_err,
    parse_err,
    compile_err,

    /// Additional context trace.
    context,
};

pub const Report = struct {
    type: ReportType,
    msg: []const u8,

    /// If NullId, then the report comes from an aggregate step.
    chunk: cy.ChunkId,

    /// srcPos if token_err or parse_err
    /// *ast.Node if compile_err
    /// If NullId, then the report does not have a location.
    loc: u64,

    /// Backtrace.
    next: ?*Report = null,

    /// The edit of the source that fixes the error, when the compiler knows one.
    fix: ?ReportFix = null,

    pub fn deinit(self: *Report, alloc: std.mem.Allocator) void {
        if (self.next) |next| {
            next.deinit(alloc);
            alloc.destroy(next);
        }
        if (self.fix) |fix| {
            alloc.free(fix.text);
            alloc.free(fix.title);
        }
        alloc.free(self.msg);
    }
};

/// Replaces the bytes `pos..end_pos` of the source of the report's chunk with `text`.
/// In a `Report`, `text` is owned by the report.
pub const ReportFix = struct {
    pos: u32,
    end_pos: u32,
    text: []const u8,

    /// What the edit does, for an editor: "Add the missing cases". Empty for an edit that writes a name over the
    /// range, which an editor shows as "Change to `text`". In a `Report`, owned by the report.
    title: []const u8 = "",
};

/// Tokenize and parse.
/// Parser pass collects static declaration info.
pub fn performChunkParse(self: *Compiler, chunk: *cy.Chunk) !void {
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

    // With recovery every syntax error of the chunk is reported. A chunk with one is still not checked further.
    // A builtin module checks a body only when the program reaches it (`Chunk.lazy_bodies`), so the body is parsed only
    // then too (`ensureFuncBody`). Recovery checks all of them.
    const res = try chunk.parser.parse(chunk.src, chunk.id, .{
        .recover = chunk.compiler.recover,
        .defer_bodies = chunk.is_builtin and chunk.lazy_bodies,
    });
    tt.endPrintVerbose("parse");
    // Update buffer pointers so success/error paths can access them.
    chunk.updateAstView(res.ast);
    if (res.has_error) {
        return error.CompileError;
    }
}

/// Parses the body of `decl` if the parse of its module skipped it (`ParseOptions.defer_bodies`). A syntax error in it is
/// reported for its module.
pub fn ensureFuncBody(compiler: *Compiler, decl: *ast.Node) !void {
    const func_decl = decl.cast(.funcDecl);
    if (!func_decl.body_deferred) return;
    const chunk = compiler.chunks.items[decl.src()];
    chunk.parser.parseDeferredBody(func_decl) catch |err| switch (err) {
        error.ParseError, error.TokenError => return error.CompileError,
        else => return err,
    };
}

/// Sema pass.
/// Symbol resolving, type checking, and builds the model for codegen.
fn performChunkSema(c: *cy.Chunk) !void {
    // try sema_resolve.pushChunkResolveContext(chunk, null);
    // defer sema_resolve.popResolveContext(chunk);

    if (c.has_static_init) {
        const init = c.sym.getMod().getSym("@init").?.cast(.func).first;
        try emit_chunk_init_func(c, init);

        const deinit = c.sym.getMod().getSym("@deinit").?.cast(.func).first;
        try emit_chunk_deinit_func(c, deinit);
    }

    try semaChunkFuncs(c);
}

/// The maximum number of passes over the carried bodies (`semaCarriedFuncs`). Each pass after the first drops one more
/// body. After the last pass every carried body of a template instance is dropped.
const max_carry_passes = 8;

/// Reports after which recovery stops. A compile that is this wrong gains nothing from more of them.
const max_recover_reports = 100;

/// The stacks of every chunk before a body is checked. The body belongs to one chunk, but a template that it
/// expands is resolved in the chunk that declares it.
const RecoverMarks = struct {
    marks: []sema.StackMark,

    fn take(self: *Compiler) !RecoverMarks {
        const marks = try self.alloc.alloc(sema.StackMark, self.chunks.items.len);
        for (self.chunks.items, 0..) |chunk, i| {
            marks[i] = sema.StackMark.take(chunk);
        }
        return .{ .marks = marks };
    }

    fn deinit(self: *RecoverMarks, compiler: *Compiler) void {
        compiler.alloc.free(self.marks);
    }
};

/// Makes sure that the error `err` of a failed body is reported, and drops what the body left on the stacks. The
/// caller then goes on with the next body. Returns the error if the compile has to end.
fn recoverBody(self: *Compiler, c: *cy.Chunk, marks: *const RecoverMarks, err: anyerror) !void {
    // Without memory the compile cannot go on: the next body cannot be checked against what an allocation failure
    // left half built. A refused allocation can arrive as any error, a compile error included, so the allocator is
    // asked like `compile` does.
    if (err == error.OutOfMemory or !canGoOn(self)) {
        return err;
    }
    if (err != error.CompileError) {
        // Wrap all other errors as a CompileError.
        _ = try c.addReportFmt("error.{}", &.{v(err)}, c.curNode);
    }
    if (self.reports.items.len == 0 or self.reports.items.len >= max_recover_reports) {
        return error.CompileError;
    }
    for (marks.marks, 0..) |mark, i| {
        mark.restore(self.chunks.items[i]);
    }
}

/// Whether the next body can be checked after one failed. It cannot after a refused allocation or a failed host
/// callback, which can leave something half built, or after a compile-time limit, which every later evaluation would
/// report again (`ct_limit_reached`). A refused allocation can arrive as any error, a compile error included.
fn canGoOn(self: *Compiler) bool {
    if (self.alloc_failed or self.host_error != null or self.ct_limit_reached) return false;
    if (cy.MemAccount.of(self.alloc)) |acct| {
        if (acct.failed.load(.monotonic) != self.failed_allocs_at_start) return false;
    }
    return true;
}

fn semaChunkFuncs(c: *cy.Chunk) !void {
    if (c.compiler.recover) {
        return semaChunkFuncsRecover(c);
    }
    const self = c.compiler;
    // Iterate funcs with explicit index since lambdas could be appended.
    var i: u32 = 0;
    while (true) {
        var func: *cy.Func = undefined;
        if (i < c.funcs.items.len) {
            func = c.funcs.items[i];
            i += 1;
            // Dropped by `semaCarriedFuncs`. Checked again when this source calls it.
            if (func.info.body_failed) continue;
        } else if (self.recheck_next < self.recheck_funcs.items.len) {
            // A body that failed in an earlier compile and that this one calls. What it expands joins `c.funcs`.
            func = self.recheck_funcs.items[self.recheck_next];
            self.recheck_next += 1;
        } else break;
        switch (func.type) {
            .userFunc => {
                // Skip strictly const eval functions.
                if (func.info.const_eval_only) {
                    continue;
                }

                // Skip already emitted functions such as `@init`.
                if (func.info.emitted) {
                    continue;
                }
                // Checked once the program reaches it (`semaReachedFuncs`).
                if (!needsBody(self, func)) {
                    continue;
                }
                log.tracev("sema func: {s}", .{func.name()});
                // A body of a template instance that does not compile is not carried to the next compile.
                errdefer if (ownerInstance(func) != null) {
                    func.info.body_failed = true;
                };
                if (func.isMethod()) {
                    try sema_local.semaMethodBody(c, func);
                } else {
                    try sema_local.semaFuncBody(c, func);
                }
            },
            .extern_ => {
                if (!func.data.extern_.has_impl) {
                    continue;
                }
                if (func.info.emitted) {
                    continue;
                }
                try sema_local.semaFuncBody(c, func);
            },
            else => {},
        }
    }
}

/// Whether the body of `func` is checked now. A function declared in a source with `Chunk.lazy_bodies` waits until
/// IR refers to it (`FuncInfo.reached`). Its body is then checked by `semaReachedFuncs`. Measured with
/// `use os` and `print(1)`: 696 bodies were checked and about 120 reached (`docs/decisions/project_startup_compile_cost.md`).
///
/// Every function waits, also a hook (`Scope.@deinit`, reached by the IR that the compiler makes for a feature,
/// `sema_call_ir`), a method that implements a trait (reached when IR makes a trait object, `Impl.as_object`) and an
/// instance of a template. The runtime finds `@deinitObject[T]` and `@destruct[T]` by the type, so
/// `sema.getDeinitObjFunc` and `getDtorFunc` reach them (`docs/decisions/project_lazy_hook_bodies.md`,
/// `project_lazy_instance_bodies.md`).
fn needsBody(self: *Compiler, func: *cy.Func) bool {
    if (func.info.reached) return true;
    const decl = func.decl orelse return true;
    const src = decl.src();
    if (src >= self.chunks.items.len or !self.chunks.items[src].lazy_bodies) return true;
    // Error recovery (`cyber check`, the language server) checks every body of the module to report its errors, but
    // not an instance of its templates: the instance waits as it does in a run, so both report the same errors. A
    // method of `Map[K, V]` that does not compile for some `K` is an error only where it is called.
    if (ownerInstance(func) != null) return self.check_all_instances;
    return self.recover;
}

/// Checks the bodies that were reached after the pass over their chunk, and the bodies that those reach in turn,
/// until none is left. A new chunk also gets the template instances that a body checked here expands; they are
/// checked here once reached. A body declared in a chunk of an earlier compile of the session is checked with
/// `main`, and its code is generated with `main` (`carry_funcs`), like a body that a failed compile left without code.
/// So is an instance that a new chunk holds when its template is declared in an earlier chunk and it is reached after
/// the first loop went by. A reached body that failed in an earlier compile is checked again (`recheck_funcs`).
/// `types_start` is the first type whose trait methods are not resolved yet (`resolveImplFuncs`).
fn semaReachedFuncs(self: *Compiler, main: *cy.Chunk, types_start: usize) !void {
    var type_idx = types_start;
    while (true) {
        var progress = false;
        for (self.newChunks()) |chunk| {
            var i: usize = 0;
            while (i < chunk.funcs.items.len) : (i += 1) {
                const func = chunk.funcs.items[i];
                if (func.type != .userFunc or func.info.const_eval_only or func.info.emitted) continue;
                if (func.info.body_failed or !func.isResolved() or !needsBody(self, func)) continue;
                try semaLateBody(chunk, func);
                progress = true;
            }
        }
        while (self.reached_next < self.reached_funcs.items.len) {
            const func = self.reached_funcs.items[self.reached_next];
            self.reached_next += 1;
            if (func.type != .userFunc or func.info.const_eval_only or func.info.emitted) continue;
            if (!func.isResolved()) continue;
            // A body that did not compile in an earlier compile, reached here other than by a call (a trait object,
            // a destructor that the runtime finds by the type): checked again like a call to it
            // (`sema_call.checkCallee`), so that its error is reported. Without code the program would stop where it
            // runs it.
            if (func.info.body_failed) {
                if (std.mem.indexOfScalar(*cy.Func, self.recheck_funcs.items, func) == null) {
                    func.info.bc_inline = 0;
                    try self.recheck_funcs.append(self.alloc, func);
                }
                progress = true;
                continue;
            }
            // A new chunk's functions are checked above.
            const decl = func.decl orelse continue;
            const src = decl.src();
            if (src >= self.chunk_start) continue;
            // What survives does not reach a chunk that a failed compile loaded and that left the module cache.
            const owner = self.chunks.items[src];
            if (owner.evicted or !owner.rt_ready) {
                return self.main_chunk.reportErrorFmt("Internal error: `{}` is reached in a module that is not loaded.", &.{v(func.name())}, null);
            }
            try self.late_old_funcs.append(self.alloc, func);
            try semaLateBody(main, func);
            try self.carry_funcs.append(self.alloc, func);
            progress = true;
        }
        // A body that failed in an earlier compile and that a body checked here calls (`sema_call.checkCallee`).
        while (self.recheck_next < self.recheck_funcs.items.len) {
            const func = self.recheck_funcs.items[self.recheck_next];
            self.recheck_next += 1;
            if (func.info.emitted) continue;
            try semaLateBody(main, func);
            progress = true;
        }
        // The program can send a trait object or a closure: the runtime finds the `@sendObject` of each type behind
        // one and of each captured value (`sema.noteDynObj`). A type that a later body puts there gets it there.
        if (!self.dyn_sent and cy.sema.canSendObjects(&self.sema)) {
            self.dyn_sent = true;
            progress = true;
            // By index: a hook can make new types, which `noteDynObj` handles from now on.
            const n = self.sema.types.items.len;
            for (0..n) |i| {
                const type_ = self.sema.types.items[i];
                if (type_.dyn_obj) _ = try cy.sema.getSendObjFunc(main, type_, null);
            }
        }
        // The bodies can have made new types, whose trait methods are reached through vtables.
        if (type_idx < self.sema.types.items.len) {
            progress = true;
            while (type_idx < self.sema.types.items.len) : (type_idx += 1) {
                try resolveImplFuncs(self, self.sema.types.items[type_idx]);
            }
        }
        if (!progress) break;
    }
}

fn semaLateBody(c: *cy.Chunk, func: *cy.Func) !void {
    // A body of a template instance that does not compile is not carried to the next compile. A later compile that
    // reaches it checks it again (`semaReachedFuncs`, `sema_call.checkCallee`) and reports its error.
    errdefer if (ownerInstance(func) != null) {
        func.info.body_failed = true;
    };
    if (func.type == .userFunc and func.isMethod()) {
        try sema_local.semaMethodBody(c, func);
    } else {
        try sema_local.semaFuncBody(c, func);
    }
}

/// `semaChunkFuncs` with error recovery: a function that fails is skipped and the next one is checked.
fn semaChunkFuncsRecover(c: *cy.Chunk) !void {
    const self = c.compiler;
    var i: u32 = 0;
    while (i < c.funcs.items.len) : (i += 1) {
        const func = c.funcs.items[i];
        const has_body = switch (func.type) {
            .userFunc => !func.info.const_eval_only,
            .extern_ => func.data.extern_.has_impl,
            else => false,
        };
        if (!has_body or func.info.emitted) {
            continue;
        }
        // An instance of a template of a module with `Chunk.lazy_bodies`, which waits until it is reached.
        if (!needsBody(self, func)) {
            continue;
        }
        // An instance of a function template whose signature failed to resolve. The error is reported already.
        if (!func.isResolved()) {
            continue;
        }
        // A method of a type that failed to resolve (`[]Array[int]`: a slice of a `NoCopy` type). The type is
        // half set, and so are the types that only its methods ask for. `Slice.span` once read the number of
        // fields of a `[&]T` that was never resolved.
        if (ownerTypeFailed(c, func)) {
            continue;
        }
        var marks = try RecoverMarks.take(self);
        defer marks.deinit(self);
        var body = BodyRecover.begin(self, c);
        defer body.end(self);
        while (true) {
            body.pass(self);
            const res = if (func.type == .userFunc and func.isMethod())
                sema_local.semaMethodBody(c, func)
            else
                sema_local.semaFuncBody(c, func);
            res catch |err| {
                // The body is not checked again when something else refers to the function.
                func.info.emitted = true;
                if (try body.retry(self, c, &marks, err)) {
                    func.info.emitted = false;
                    continue;
                }
            };
            break;
        }
    }
}

/// Whether `func` belongs to a type whose declaration failed to resolve (`sema_resolve.declFailed`).
fn ownerTypeFailed(c: *cy.Chunk, func: *cy.Func) bool {
    var cur: ?*cy.Sym = func.parent.parent;
    while (cur) |s| : (cur = s.parent) {
        if (s.type == .type and sema_resolve.declFailed(c, s.cast(.type).type)) return true;
    }
    return false;
}

/// The lists of the symbol info that a body adds to (`refs.zig`). Each pass of `BodyRecover` adds to them.
pub const refListNames = [_][]const u8{ "refs", "ref_locals", "ref_scope_exits", "ref_switch_elses", "ref_calls" };

/// The checks of one body with error recovery, which report more than the first error of the body. A pass that
/// fails at a statement of the body is followed by another pass without that statement. This ends when a pass gets
/// through the body, or fails where no statement of the body can be blamed.
///
/// A skipped `x := ...` ends its block, since the rest would only report `x` as undeclared. After any skipped
/// statement the block is taken as not reaching its end (`Block.endReachable`), so a skipped `return` does not leave
/// a function without one. Nothing is generated from a compile with a report, so the body that a pass got through
/// with skipped statements is not used.
const BodyRecover = struct {
    passes: u32 = 0,
    /// The lengths of the lists of `refListNames` that the next pass starts from.
    lens: [refListNames.len]usize,

    /// Each pass checks the whole body again.
    const max_passes = 10;

    fn begin(self: *Compiler, c: *cy.Chunk) BodyRecover {
        self.recover_skip.clearRetainingCapacity();
        self.recover_chunk = c;
        return .{ .lens = self.refLens() };
    }


    fn pass(_: *BodyRecover, self: *Compiler) void {
        self.recover_failed_stmt = null;
        self.recover_stmt_depth = null;
    }

    /// Reports the error `err` of a failed pass and drops what the pass left on the stacks (`recoverBody`). Returns
    /// whether to check the body again without the statement that failed.
    fn retry(body: *BodyRecover, self: *Compiler, c: *cy.Chunk, marks: *const RecoverMarks, err: anyerror) !bool {
        try recoverBody(self, c, marks, err);
        if (err != error.CompileError) return false;
        const stmt = self.recover_failed_stmt orelse return false;
        if (body.passes + 1 >= max_passes or self.recover_skip.contains(stmt)) return false;
        try self.recover_skip.put(self.alloc, stmt, {});
        body.passes += 1;
        // What was recorded before the statement is dropped, since the next pass records it again. What the statement
        // recorded before its error (the names that resolved) is kept, since the next pass skips the statement.
        inline for (refListNames, 0..) |name, i| {
            const list = &@field(self, name);
            const start = @min(body.lens[i], list.items.len);
            const stmt_start = @min(@max(self.recover_failed_lens[i], start), list.items.len);
            const kept = list.items.len - stmt_start;
            std.mem.copyForwards(@TypeOf(list.items[0]), list.items[start..][0..kept], list.items[stmt_start..]);
            list.items.len = start + kept;
            body.lens[i] = start + kept;
        }
        return true;
    }

    fn end(_: *BodyRecover, self: *Compiler) void {
        self.recover_skip.clearRetainingCapacity();
        self.recover_chunk = null;
        self.recover_stmt_depth = null;
        self.recover_failed_stmt = null;
    }
};

fn emit_chunk_init_func(c: *cy.Chunk, init: *cy.Func) !void {
    log.tracev("emit @init.", .{});

    try sema_resolve.pushChunkResolveContext(c, null);
    defer sema_resolve.popResolveContext(c);

    _ = try sema_local.pushFuncProc(c, init);

    // Emit in correct dependency order.
    for (0..c.syms.items.len) |i| {
        const sym = c.syms.items[i];
        switch (sym.type) {
            .hostVar => {
                try sema_expr.semaTraceNopFmt(c, "init {s}", .{sym.name()}, init.decl.?);
            },
            .userVar => {
                try sema_expr.semaTraceNopFmt(c, "init {s}", .{sym.name()}, init.decl.?);
                const user_var = sym.cast(.userVar);
                try sema_resolve.semaUserVarInit(c, user_var, null);
            },
            else => {},
        }
    }

    try sema_local.procPrologue(c);
    try sema_local.popFuncBlock(c);
}

/// Invoke any chunk init functions.
/// Invoke @initBindLib if necessary.
fn emit_program_init_func(c: *cy.Chunk, start: *cy.Func) !void {
    try sema_resolve.pushChunkResolveContext(c, null);
    defer sema_resolve.popResolveContext(c);

    _ = try sema_local.pushFuncProc(c, start);

    // A chunk is initialized after the chunks that it imports (`global_init.initOrder`).
    var order: std.ArrayListUnmanaged(*cy.Chunk) = .empty;
    defer order.deinit(c.alloc);
    try cy.global_init.initOrder(c.compiler, &order);

    var has_extern_func = false;
    for (order.items) |chunk| {
        // Besides the chunks of this compile, a chunk compiled earlier by `VM.validate` is initialized here
        // if no program has run since (F-05). Its `@init` already exists and has bytecode.
        const pending = chunk.id < c.compiler.chunk_start;
        if (chunk.has_extern_func) {
            has_extern_func = true;
        }
        if (!chunk.has_static_init) {
            continue;
        }

        const init = if (pending)
            chunk.sym.getMod().getSym("@init").?.cast(.func).first
        else
            try reserve_hidden_func(chunk, "@init");

        const call = try sema_call.sema_call_ir(c, init, &.{}, c.ast.null_node);
        try sema_local.sema_discard(c, call, c.ast.null_node);
    }

    if (!has_extern_func) {
        // A later eval of a session (`persist_main`) can call an extern function that an earlier eval declared.
        // `@initBindLib` gives the addresses to the call sites of this compile too. It compiles nothing when
        // every extern function is bound. Without it such a call jumped to a null address.
        for (c.compiler.chunks.items[0..c.compiler.chunk_start]) |chunk| {
            if (chunk.has_extern_func and chunk.rt_ready) {
                has_extern_func = true;
                break;
            }
        }
    }
    if (has_extern_func) {
        const c_chunk = (try c.get_builtin_chunk("c")) orelse {
            return c.reportError("An `#[extern]` function needs the `c` module. Add `use c`.", null);
        };
        const init_bind_lib = c_chunk.sym.getMod().getSym("@initBindLib").?.cast(.func).first;
        const expr = try sema_call.sema_call_ir(c, init_bind_lib, &.{}, c.ast.null_node);
        try sema_local.sema_discard(c, expr, c.ast.null_node);
    }

    try sema_local.procPrologue(c);
    try sema_local.popFuncBlock(c);
}

fn reserve_hidden_func(c: *cy.Chunk, name: []const u8) !*cy.Func {
    const name_n = try c.parser.ast.genIdentNode(c.alloc, name);
    const decl = try c.parser.ast.newNode(.funcDecl, .{
        .name = @ptrCast(name_n),
        .parent = null,
        .attrs = .{ .ptr = undefined, .len = 0 },
        .with = null,
        .params = .{ .ptr = undefined, .len = 0 },
        .ret = null,
        .stmts = .{ .ptr = undefined, .len = 0 },
        .pos = cy.NullId,
        .sig_t = .func,
        .hidden = true,
        .generator = false,
        .scope_ret = false,
    });
    c.updateAstView(c.parser.ast.view());

    const config = cy.sym.FuncConfig{
        .is_method = false,
        .extern_ = false,
    };
    const func = try c.reserveUserFunc(@ptrCast(c.sym), name, config, decl);

    const sig_id = try c.sema.ensureFuncSig(&.{}, c.sema.void_t);
    try c.resolveUserFunc(func, sig_id);

    // Mark as emitted so `performChunkSema` doesn't try to emit the body.
    func.info.emitted = true;
    
    return func;
}

// Chunk destructor. The globals are deinitialized in the reverse order of their initialization, so the `@deinit` of a
// value can use the globals that are declared before the one that holds it.
fn emit_chunk_deinit_func(c: *cy.Chunk, deinit_fn: *cy.Func) !void {
    try sema_resolve.pushChunkResolveContext(c, null);
    defer sema_resolve.popResolveContext(c);

    _ = try sema_local.pushFuncProc(c, deinit_fn);

    var i = c.syms.items.len;
    while (i > 0) {
        i -= 1;
        const sym = c.syms.items[i];
        switch (sym.type) {
            .hostVar => {
                // Binded globals are managed by the host. No destruction needed.
                const host_var = sym.cast(.hostVar);
                const node: *ast.Node = @ptrCast(host_var.decl.?);
                try sema_expr.semaTraceNopFmt(c, "deinit global {s} -- skip", .{host_var.head.name()}, node);
            },
            .userVar => {
                const user_var = sym.cast(.userVar);
                if (!user_var.type.isManaged()) {
                    continue;
                }

                const node: *ast.Node = @ptrCast(user_var.decl.?);
                try sema_expr.semaNopFmt(c, "deinit global {s}", .{user_var.head.name()}, node);
                const static = try sema_expr.symbol(c, sym, false, node);
                const ptr_t = try sema.getPtrType(c, user_var.type);
                const addr = try sema_expr.semaAddressOf(c, static, ptr_t, node);
                const move_ir = try c.ir.newExpr(.deref, user_var.type, node, .{
                    .expr = addr.ir,
                });
                const move = sema.ExprResult.init2(move_ir);
                const temp_local = try sema_local.declareHiddenLocal(c, "_temp", user_var.type, move, node);
                // A `@deinit` that still reaches the global panics (`vm.zCheckGlobal`).
                const end_args = try c.ir.allocArray(*cy.ir.Expr, 1);
                end_args[0] = (try c.semaConst(@intFromPtr(sym), c.sema.i64_t, node)).ir;
                const end = try sema_call.sema_call_ir(c, c.sema.global_end_fn, end_args, node);
                _ = try c.ir.pushStmt(.discard, node, .{ .expr = end.ir });
                const temp = &c.varStack.items[temp_local.id];
                try sema_local.semaDestructLocal(c, temp, node);
                c.varStack.items[temp_local.id].type = .dead;
            },
            else => {},
        }
    }

    try sema_local.procPrologue(c);
    try sema_local.popFuncBlock(c);
}

fn emit_program_deinit_func(c: *cy.Chunk, end_fn: *cy.Func) !void {
    try sema_resolve.pushChunkResolveContext(c, null);
    defer sema_resolve.popResolveContext(c);

    _ = try sema_local.pushFuncProc(c, end_fn);
    // Same chunks as `emit_program_init_func`, in the reverse order: a chunk is deinitialized before the
    // chunks that it imports.
    var order: std.ArrayListUnmanaged(*cy.Chunk) = .empty;
    defer order.deinit(c.alloc);
    try cy.global_init.initOrder(c.compiler, &order);

    var i = order.items.len;
    while (i > 0) {
        i -= 1;
        const chunk = order.items[i];
        const pending = chunk.id < c.compiler.chunk_start;
        if (!chunk.has_static_init) {
            continue;
        }

        const deinit = if (pending)
            chunk.sym.getMod().getSym("@deinit").?.cast(.func).first
        else
            try reserve_hidden_func(chunk, "@deinit");

        // Invoke chunk destructor.
        const call = try sema_call.sema_call_ir(c, deinit, &.{}, c.ast.null_node);
        try sema_local.sema_discard(c, call, c.ast.null_node);
    }
    
    try sema_local.procPrologue(c);
    try sema_local.popFuncBlock(c);
}

fn resolveTypeSym(c: *cy.Chunk, mod: *cy.Module, name: []const u8) !*cy.Type {
    const sym = mod.getSym(name).?;
    try resolveSym(c, sym);
    return sym.cast(.type).type;
}

fn resolveFirstFunc(c: *cy.Chunk, mod: *cy.Module, name: []const u8) !*cy.Func {
    var sym = mod.getSym(name).?;
    if (sym.type == .use_alias) {
        const alias = sym.cast(.use_alias);
        if (!alias.resolved) {
            try sema_resolve.resolveUseAlias(c, alias);
        }
        sym = alias.sym;
    }
    const func = sym.cast(.func).first;
    try sema_resolve.ensure_resolved_func(c, func, false, null);
    return func;
}

fn loadBuiltinChunk(c: *cy.Chunk) !void {
    const core_sym = c.sym;

    try loadChunk(c);

    // Extract special syms. Assumes chunks[0] is the builtins chunk.
    const core = c.sym.getMod();
    c.sema.generator_tmpl = core.getSym("Generator").?.cast(.template);
    c.sema.future_tmpl = core.getSym("Future").?.cast(.template);
    c.sema.va_list_tmpl = core.getSym("VaList").?.cast(.template);
    c.sema.option_tmpl = core.getSym("Option").?.cast(.template);
    c.sema.enum_fns_tmpl = core.getSym("EnumFns").?.cast(.template);
    c.sema.int_tmpl = core.getSym("Int").?.cast(.template);
    c.sema.float_tmpl = core.getSym("Float").?.cast(.template);
    c.sema.fn_tuple_tmpl = core.getSym("FnTuple").?.cast(.template);
    c.sema.result_tmpl = core.getSym("Result").?.cast(.template);
    c.sema.vector_tmpl = core.getSym("Vector").?.cast(.template);
    c.sema.generic_vector_tmpl = core.getSym("GenericVector").?.cast(.template);
    c.sema.partial_vector_tmpl = core.getSym("PartialVector").?.cast(.template);
    c.sema.ptr_tmpl = core.getSym("Ptr").?.cast(.template);
    c.sema.ref_tmpl = core.getSym("Ref").?.cast(.template);
    c.sema.borrow_tmpl = core.getSym("Borrow").?.cast(.template);
    c.sema.ops_sym = core.getSym("Ops").?;
    c.sema.ex_borrow_tmpl = core.getSym("ExBorrow").?.cast(.template);
    c.sema.slice_tmpl = core.getSym("Slice").?.cast(.template);
    c.sema.span_tmpl = core.getSym("Span").?.cast(.template);
    c.sema.const_span_tmpl = core.getSym("ConstSpan").?.cast(.template);
    c.sema.as_span_tmpl = core.getSym("AsSpan").?.cast(.template);
    c.sema.array_tmpl = core.getSym("Array").?.cast(.template);
    c.sema.map_tmpl = core.getSym("Map").?.cast(.template);
    c.sema.hash_map_tmpl = core.getSym("HashMap").?.cast(.template);
    c.sema.ptr_span_tmpl = core.getSym("PtrSpan").?.cast(.template);
    c.sema.ref_child_tmpl = core.getSym("RefChild").?.cast(.template);
    c.sema.func_sym_tmpl = core.getSym("funcsym_t").?.cast(.template);
    c.sema.func_ptr_tmpl = core.getSym("funcptr_t").?.cast(.template);
    c.sema.func_tmpl = core.getSym("Func").?.cast(.template);
    c.sema.opaque_func_tmpl = core.getSym("OpaqueFunc").?.cast(.template);
    c.sema.raw_buffer_tmpl = core.getSym("RawBuffer").?.cast(.template);
    c.sema.buffer_tmpl = core.getSym("Buffer").?.cast(.template);
    c.sema.eval_buffer_tmpl = core.getSym("EvalBuffer").?.cast(.template);
    c.sema.panic_fn = core.getSym("panic").?.cast(.func).first;
    c.sema.panic_unwrap_error_fn = core.getSym("panic_unwrap_error").?.cast(.func).first;
    c.sema.range_step_sym = core.getSym("@range_step").?.cast(.func);
    c.sema.scope_new_fn = core.getSym("@scope_new").?.cast(.func).first;
    c.sema.scope_abort_fn = core.getSym("@scope_abort").?.cast(.func).first;
    c.sema.scope_join_fn = core.getSym("@scope_join").?.cast(.func).first;
    c.sema.scope_start_sym = core.getSym("Scope").?.getMod().?.getSym("start").?.cast(.func);
    c.sema.scope_active_sym = core.getSym("Scope").?.getMod().?.getSym("active").?.cast(.func);
    c.sema.scope_spawn_sym = core.getSym("Scope").?.getMod().?.getSym("spawn").?.cast(.func);
    c.sema.scope_timeout_sym = core.getSym("Scope").?.getMod().?.getSym("timeout").?.cast(.func);
    c.sema.scope_cancel_after_sym = core.getSym("Scope").?.getMod().?.getSym("cancel_after").?.cast(.func);
    c.sema.timeout_error_t = core.getSym("TimeoutError").?.getStaticType().?;
    c.sema.spawn_sym = core.getSym("@spawn").?.cast(.func);
    c.sema.print_syms = .{
        core.getSym("print").?.cast(.func),
        core.getSym("prints").?.cast(.func),
        core.getSym("eprint").?.cast(.func),
        core.getSym("eprints").?.cast(.func),
        core.getSym("log").?.cast(.func),
        core.getSym("to_print_string").?.cast(.func),
    };
    c.sema.track_main_local_fn = core.getSym("@trackMainLocal").?.cast(.func).first;
    c.sema.untrack_main_local_fn = core.getSym("@untrackMainLocal").?.cast(.func).first;
    c.sema.main_result_fn = core.getSym("@mainResult").?.cast(.func).first;

    const float_tmpl = c.sema.float_tmpl;
    const raw_tmpl = core.getSym("Raw").?.cast(.template);

    // Resolve core builtin types first, since they are needed by sema.
    const mod = core_sym.getMod();
    var sym = core.getSym("type").?;
    try resolveSym(c, sym);
    c.sema.type_t = sym.cast(.type_alias).sym.type;
    sym = core.getSym("PartialStructLayout").?;
    try resolveSym(c, sym);
    c.sema.partial_struct_layout_t = sym.cast(.type_alias).sym.type;
    sym = core.getSym("Code").?;
    try resolveSym(c, sym);
    c.sema.code_t = sym.cast(.type_alias).sym.type;
    _ = try resolveTypeSym(c, mod, "NoCopy");
    c.sema.any_t = try resolveTypeSym(c, mod, "Any");
    c.sema.dependent_t = try resolveTypeSym(c, mod, "dependent");
    c.sema.infer_t = try resolveTypeSym(c, mod, "Infer");
    c.sema.eval_int_t = try resolveTypeSym(c, mod, "EvalInt");
    c.sema.eval_str_t = try resolveTypeSym(c, mod, "EvalStr");
    c.sema.str_t = try resolveTypeSym(c, mod, "str");
    c.sema.str_buffer_t = try resolveTypeSym(c, mod, "StrBuffer");
    c.sema.mut_str_t = try resolveTypeSym(c, mod, "Str");
    c.sema.error_t = try resolveTypeSym(c, mod, "error");
    c.sema.object_t = try resolveTypeSym(c, mod, "Object");
    c.sema.table_t = try resolveTypeSym(c, mod, "Table");
    c.sema.range_t = try resolveTypeSym(c, mod, "Range");
    try resolveSym(c, mod.getSym("bool").?);
    c.sema.symbol_t = try resolveTypeSym(c, mod, "symbol");
    try resolveSym(c, mod.getSym("StrBuffer").?);
    // try resolveSym(c, mod.getSym("placeholder1").?);
    try resolveSym(c, mod.getSym("Table").?);
    try resolveSym(c, mod.getSym("Any").?);
    try resolveSym(c, mod.getSym("Code").?);
    c.sema.funcsig_t = try resolveTypeSym(c, mod, "FuncSig");
    // try resolveSym(c, mod.getSym("Table").?);
    try resolveSym(c, @ptrCast(c.sema.option_tmpl));
    try resolveSym(c, @ptrCast(c.sema.ptr_tmpl));
    try resolveSym(c, @ptrCast(c.sema.ptr_span_tmpl));

    c.sema.copy_fn = try resolveFirstFunc(c, mod, "@copy");
    c.sema.dtor_fn = try resolveFirstFunc(c, mod, "@destruct");
    c.sema.members_dtor_fn = try resolveFirstFunc(c, mod, "@destruct_members");
    c.sema.partial_dtor_fn = try resolveFirstFunc(c, mod, "@partial_destruct");
    c.sema.deinit_obj_tmpl = core.getSym("@deinitObject").?.cast(.func_template);
    c.sema.send_obj_tmpl = core.getSym("@sendObject").?.cast(.func_template);
    c.sema.send_dyn_fn = try resolveFirstFunc(c, mod, "@send_dyn");
    c.sema.send_func_fn = try resolveFirstFunc(c, mod, "@send_func");
    c.sema.destruct_box_fn = try resolveFirstFunc(c, mod, "@destructBox");
    c.sema.borrow_mark_fn = try resolveFirstFunc(c, mod, "@borrow_mark");
    c.sema.borrow_mark_dyn_fn = try resolveFirstFunc(c, mod, "@borrow_mark_dyn");
    c.sema.borrow_check_fn = try resolveFirstFunc(c, mod, "@borrow_check");
    c.sema.borrow_push_fn = try resolveFirstFunc(c, mod, "@borrow_push");
    c.sema.borrow_pop_fn = try resolveFirstFunc(c, mod, "@borrow_pop");
    c.sema.borrow_next_fn = try resolveFirstFunc(c, mod, "@borrow_next");
    c.sema.borrow_group_fn = try resolveFirstFunc(c, mod, "@borrow_group");
    c.sema.borrow_dup_fn = try resolveFirstFunc(c, mod, "@borrow_dup");
    c.sema.borrow_own_fn = try resolveFirstFunc(c, mod, "@borrow_own");
    c.sema.no_suspend_fn = try resolveFirstFunc(c, mod, "@no_suspend");
    c.sema.borrow_overlap_fn = try resolveFirstFunc(c, mod, "@borrow_overlap");
    c.sema.borrow_mark_fn.info.gen_intrinsic = @backingInt(bc_emit.Intrinsic.borrow_mark);
    c.sema.borrow_mark_dyn_fn.info.gen_intrinsic = @backingInt(bc_emit.Intrinsic.borrow_mark_dyn);
    c.sema.borrow_check_fn.info.gen_intrinsic = @backingInt(bc_emit.Intrinsic.borrow_check);
    for ([_]struct { []const u8, bc_emit.Intrinsic }{
        .{ "@retain", .retain },
        .{ "@releaseOnly", .release_only },
        .{ "@freeObject", .free_object },
        .{ "@borrow_pop", .borrow_end },
    }) |x| {
        (try resolveFirstFunc(c, mod, x[0])).info.gen_intrinsic = @backingInt(x[1]);
    }
    // The `str` functions that are one instruction each. Their `#[bind]` hosts stay for function values.
    (try resolveFirstFunc(c, mod, "str_order")).info.gen_intrinsic = @backingInt(bc_emit.Intrinsic.str_order);
    const str_mod = mod.getSym("str").?.getMod().?;
    for ([_]struct { []const u8, bc_emit.Intrinsic }{
        .{ "len", .str_len },
        .{ "@index", .str_byte },
    }) |x| {
        const func = str_mod.getSym(x[0]).?.cast(.func).first;
        try sema_resolve.ensure_resolved_func(c, func, false, null);
        func.info.gen_intrinsic = @backingInt(x[1]);
    }
    c.sema.taken_check_fn = try resolveFirstFunc(c, mod, "@taken_check");
    c.sema.global_end_fn = try resolveFirstFunc(c, mod, "@global_end");
    c.sema.to_print_string_fn = try resolveFirstFunc(c, mod, "to_print_string");
    c.sema.eq_fn = try resolveFirstFunc(c, mod, "@eq");

    const meta_c = (try c.get_builtin_chunk("meta")).?;
    try reserveChunkSyms(meta_c);
    const meta_mod2 = meta_c.sym.getMod();
    c.sema.access_fn = try resolveFirstFunc(c, meta_mod2, "access");

    // int, i32, i16, i8
    var bits = cy.Value.init_eval_int(64);
    const int_tmpl = c.sema.int_tmpl;
    c.sema.i64_t = try c.vm.expandTypeTemplate(int_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    bits = cy.Value.init_eval_int(32);
    c.sema.i32_t = try c.vm.expandTypeTemplate(int_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    bits = cy.Value.init_eval_int(16);
    c.sema.i16_t = try c.vm.expandTypeTemplate(int_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    bits = cy.Value.init_eval_int(8);
    c.sema.i8_t = try c.vm.expandTypeTemplate(int_tmpl, &.{c.sema.eval_int_t}, &.{ bits });

    // r8, r16, r32, r64, rsize
    bits = cy.Value.init_eval_int(8);
    c.sema.r8_t = try c.vm.expandTypeTemplate(raw_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    bits = cy.Value.init_eval_int(16);
    c.sema.r16_t = try c.vm.expandTypeTemplate(raw_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    bits = cy.Value.init_eval_int(32);
    c.sema.r32_t = try c.vm.expandTypeTemplate(raw_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    bits = cy.Value.init_eval_int(64);
    c.sema.r64_t = try c.vm.expandTypeTemplate(raw_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    sym = core.getSym("rsize").?;
    try resolveSym(c, sym);
    c.sema.rsize_t = sym.cast(.type_alias).sym.type;

    // float, f32
    bits = cy.Value.init_eval_int(64);
    c.sema.f64_t = try c.vm.expandTypeTemplate(float_tmpl, &.{c.sema.eval_int_t}, &.{ bits });
    bits = cy.Value.init_eval_int(32);
    c.sema.f32_t = try c.vm.expandTypeTemplate(float_tmpl, &.{c.sema.eval_int_t}, &.{ bits });

    const int_t = cy.Value.initType(c.sema.i64_t);
    c.sema.option_int_t = try c.vm.expandTypeTemplate(c.sema.option_tmpl, &.{c.sema.type_t}, &.{ int_t });
    c.sema.ptr_int_t = try c.vm.expandTypeTemplate(c.sema.ptr_tmpl, &.{c.sema.type_t}, &.{ int_t });

    const r8_t = cy.Value.initType(c.sema.r8_t);
    c.sema.ptr_span_byte_t = try c.vm.expandTypeTemplate(c.sema.ptr_span_tmpl, &.{c.sema.type_t}, &.{ r8_t });

    const void_t = cy.Value.initType(c.sema.void_t);
    c.sema.ptr_void_t = (try c.vm.expandTypeTemplate(c.sema.ptr_tmpl, &.{c.sema.type_t}, &.{ void_t }));

    c.sema.raw_buffer_byte_t = (try c.vm.expandTypeTemplate(c.sema.raw_buffer_tmpl, &.{c.sema.type_t}, &.{r8_t}));

    // // Verify all builtin types have loaded.
    for (1..cy.types.BuiltinEnd) |i| {
        if (c.sema.types.items[i].kind() == .null) {
            std.debug.panic("Builtin type {} was not initialized.", .{i});
        }
    }

    // Verify builtin types were binded to the state.
    std.debug.assert(c.sema.object_t.id() == bt.Object);
    // std.debug.assert(self.sema.table_t.id() == bt.Table);
    std.debug.assert(c.sema.bool_t.id() == bt.Bool);
    std.debug.assert(c.sema.i8_t.id() == bt.I8);
    std.debug.assert(c.sema.i16_t.id() == bt.I16);
    std.debug.assert(c.sema.i32_t.id() == bt.I32);
    std.debug.assert(c.sema.i64_t.id() == bt.I64);
    std.debug.assert(c.sema.r8_t.id() == bt.R8);
    std.debug.assert(c.sema.r16_t.id() == bt.R16);
    std.debug.assert(c.sema.r32_t.id() == bt.R32);
    std.debug.assert(c.sema.r64_t.id() == bt.R64);
    std.debug.assert(c.sema.f64_t.id() == bt.F64);
    std.debug.assert(c.sema.f32_t.id() == bt.F32);
    std.debug.assert(c.sema.str_t.id() == bt.Str);
    std.debug.assert(c.sema.eval_str_t.id() == bt.EvalStr);
    std.debug.assert(c.sema.str_buffer_t.id() == bt.StrBuffer);
    std.debug.assert(c.sema.void_t.id() == bt.Void);
    std.debug.assert(c.sema.never_t.id() == bt.Never);
    std.debug.assert(c.sema.type_t.id() == bt.Type);
    std.debug.assert(c.sema.error_t.id() == bt.Error);
    std.debug.assert(c.sema.symbol_t.id() == bt.Symbol);
    std.debug.assert(c.sema.range_t.id() == bt.Range);
    std.debug.assert(c.sema.funcsig_t.id() == bt.FuncSig);
    std.debug.assert(c.sema.dependent_t.id() == bt.Dependent);
    std.debug.assert(c.sema.infer_t.id() == bt.Infer);
    std.debug.assert(c.sema.any_t.id() == bt.Any);
    std.debug.assert(c.sema.code_t.id() == bt.Code);
    std.debug.assert(c.sema.mut_str_t.id() == bt.MutStr);
}

pub fn loadChunk(c: *cy.Chunk) !void {
    if (c.loaded) {
        return;
    }
    // With recovery an alias that fails is given up and the next one is resolved (`recoverableDecl`). When the
    // failure was the load of its module, the next alias of that module fails without another report, and so does
    // the load of the chunk itself, which ends the compile.
    if (c.compiler.recover) {
        if (c.load_failed) return error.CompileError;
    }
    errdefer c.load_failed = true;
    if (c.pending_load_src) {
        // Initialize defaults.
        c.compiler.hasApiError = false;
        log.tracev("Invoke module loader: {s}", .{c.srcUri});

        var res = C.LoaderResult{
            .src = C.to_bytes(""),
            .manage_src = false,
        };
        if (!c.compiler.loader.?(@ptrCast(c.vm), @ptrCast(c.sym), C.to_bytes(c.srcUri), &res)) {
            if (c.importer) |node| {
                const from = c.compiler.chunks.items[node.src()];
                if (c.compiler.hasApiError) {
                    return from.reportErrorFmt(c.compiler.apiError, &.{}, node);
                } else {
                    return from.reportErrorFmt("Failed to load the module `{}`.", &.{v(c.srcUri)}, node);
                }
            } else {
                if (c.compiler.hasApiError) {
                    return c.reportError(c.compiler.apiError, null);
                } else {
                    return c.reportErrorFmt("Failed to load the module `{}`.", &.{v(c.srcUri)}, null);
                }
            }
        }
        c.src = C.from_bytes(res.src);
        c.manage_src = res.manage_src;
        c.pending_load_src = false;
        // A binding the loader could not add (`cl_mod_add_*`).
        if (c.compiler.host_error) |err| return err;
    }

    log.tracev("chunk parse: {}", .{c.id});
    try performChunkParse(c.compiler, c);
    c.has_pending_ct_stmts = c.parser.has_top_ct_stmt;

    try reserveChunkSyms(c);

    if (c.compiler.importCore) {
        // Add builtins as fallback search module.
        const core_sym = c.compiler.builtins_chunk.sym;
        try c.fallback_modules.append(c.alloc, core_sym.sym());
    }
    c.loaded = true;
}

fn createModuleUnmanaged(self: *Compiler, r_uri: []const u8, src: []const u8) !*cy.Chunk {
    const src_dupe = try self.alloc.dupe(u8, src);
    errdefer self.alloc.free(src_dupe);
    const r_uri_dupe = try self.alloc.dupe(u8, r_uri);
    // The chunk owns the uri once it is initialized.
    var uri_owned = false;
    errdefer if (!uri_owned) self.alloc.free(r_uri_dupe);

    const chunk = try self.alloc.create(cy.Chunk);
    errdefer self.alloc.destroy(chunk);
    try chunk.init(self, cy.NullId, r_uri_dupe, src_dupe);
    uri_owned = true;
    errdefer chunk.deinit();
    chunk.sym = try chunk.createChunkSym(r_uri_dupe);
    return chunk;
}

pub fn ensureModule(self: *Compiler, r_uri: []const u8) !*cy.Chunk {
    return ensureModule2(self, r_uri, null);
}

pub fn ensureModule2(self: *Compiler, r_uri: []const u8, src: ?[]const u8) !*cy.Chunk {
    // Check cache first.
    const cache = try self.chunk_map.getOrPut(self.alloc, r_uri);
    if (cache.found_existing) {
        return cache.value_ptr.*;
    }

    // The new entry's key is still the caller's buffer. It leaves the map again unless the chunk is registered.
    errdefer self.chunk_map.removeByPtr(cache.key_ptr);
    try self.chunks.ensureUnusedCapacity(self.alloc, 1);

    const r_uri_dupe = try self.alloc.dupe(u8, r_uri);
    const chunk_id: u32 = @intCast(self.chunks.items.len);
    const chunk = self.alloc.create(cy.Chunk) catch |err| {
        self.alloc.free(r_uri_dupe);
        return err;
    };
    errdefer self.alloc.destroy(chunk);
    chunk.init(self, chunk_id, r_uri_dupe, src) catch |err| {
        self.alloc.free(r_uri_dupe);
        return err;
    };
    // Frees `r_uri_dupe` as the chunk's uri. `src` stays with the caller.
    errdefer chunk.deinit();

    var name = std.Io.Dir.path.basename(r_uri_dupe);
    if (std.mem.findScalarLast(u8, name, '.')) |idx| {
        name = name[0..idx];
    }

    chunk.sym = try chunk.createChunkSym(name);
    self.chunks.appendAssumeCapacity(chunk);
    cache.key_ptr.* = r_uri_dupe;
    cache.value_ptr.* = chunk;
    return chunk;
}

// /// `src` is consumed.
// pub fn createModule(self: *Compiler, r_uri: []const u8, src: ?[]const u8) !*cy.Chunk {
//     const chunk_id: u32 = @intCast(self.chunks.items.len);
//     const chunk = try self.alloc.create(cy.Chunk);
//     try chunk.init(self, chunk_id, r_uri_dupe, src);
//     chunk.sym = try chunk.createChunkSym(r_uri_dupe);
//     try self.chunks.append(self.alloc, chunk);
//     return chunk;
// }

fn reserveChunkSyms(c: *cy.Chunk) anyerror!void {
    if (c.reserved_syms) {
        return;
    }

    try sema_resolve.pushChunkResolveContext(c, null);
    defer sema_resolve.popResolveContext(c);

    // Process static declarations.
    for (c.ast.root.?.stmts.slice()) |stmt| {
        switch (stmt.type()) {
            .import_stmt => {
                try sema_resolve.declareUseImport(c, stmt.cast(.import_stmt));
            },
            .type_alias_decl => {
                _ = try sema_type.reserve_type_alias(c, stmt.cast(.type_alias_decl));
            },
            .type_const_decl => {
                _ = try sema_type.reserve_type_const(c, stmt.cast(.type_const_decl));
            },
            .use_alias => {
                _ = try sema_resolve.reserveUseAlias(c, stmt.cast(.use_alias));
            },
            .cstruct_decl => {
                const decl = stmt.cast(.cstruct_decl);
                _ = try sema_type.reserveStruct(c, decl, true);
            },
            .cunion_decl => {
                const decl = stmt.cast(.cunion_decl);
                _ = try sema_type.reserveCUnion(c, decl);
            },
            .struct_decl => {
                const decl = stmt.cast(.struct_decl);
                _ = try sema_type.reserveStruct(c, decl, false);
            },
            .trait_decl => {
                const decl = stmt.cast(.trait_decl);
                _ = try sema_type.reserve_trait_type(c, decl);
            },
            .enumDecl => {
                const decl = stmt.cast(.enumDecl);
                if (decl.is_error_set) {
                    _ = try sema_type.reserve_error_set(c, decl);
                } else if (decl.isChoiceType) {
                    _ = try sema_type.reserve_choice(c, stmt.cast(.enumDecl));
                } else {
                    _ = try sema_type.reserve_enum(c, stmt.cast(.enumDecl));
                }
            },
            .custom_type_decl => {
                const decl = stmt.cast(.custom_type_decl);
                const sym = try sema_type.resolve_custom_type(c, decl, null);
                sym.getMetadata().private = decl.hidden;
                _ = try cy.module.addUniqueSym(c, sym.parent.?.getMod().?, sym.name(), sym, @ptrCast(decl));
            },
            .template => {
                const decl = stmt.cast(.template);
                if (decl.child_decl.type() == .funcDecl) {
                    const func_decl = decl.child_decl.cast(.funcDecl);
                    const decl_path = try sema_resolve.ensureDeclNamePath(c, @ptrCast(c.sym), func_decl.parent, func_decl.name);
                    _ = try sema_resolve.reserveFuncTemplateSym(c, decl_path.parent, decl_path.name.name, decl);
                } else {
                    _ = try sema_resolve.reserveTemplate(c, decl);
                }
            },
            .const_decl => {
                const decl = stmt.cast(.const_decl);
                const decl_path = try sema_resolve.ensureDeclNamePath(c, @ptrCast(c.sym), decl.parent, decl.name);
                if (decl_path.variant) {
                    _ = try c.reserveVariantMember(decl_path.parent, decl_path.name.name, @ptrCast(decl));
                    continue;
                }

                _ = try sema_resolve.reserveConst(c, decl_path.parent, decl_path.name.name, stmt.cast(.const_decl));
            },
            .global_decl => {
                _ = try sema_resolve.reserveGlobal(c, stmt.cast(.global_decl));
                c.has_static_init = true;
            },
            .funcDecl => {
                const decl = stmt.cast(.funcDecl);
                var parent = decl.parent;
                if (parent == null and decl.sig_t == .method) {
                    parent = decl.params.ptr[0].type;
                }
                const decl_path = try sema_resolve.ensureDeclNamePath(c, @ptrCast(c.sym), parent, decl.name);
                if (decl_path.variant) {
                    _ = try c.reserveVariantFunc(decl_path.parent, decl_path.name.name, decl);
                    continue;
                } else {
                    _ = try c.reserveFunc(decl_path.parent, decl_path.name.name, decl);
                }
            },
            .ct_stmt => {},
            else => {
                if (c != c.compiler.main_chunk) {
                    return c.reportError("A module that is imported cannot have statements at the top level.", @ptrCast(stmt));
                }
            },
        }
    }

    c.reserved_syms = true;
}

/// Since core types are declared in the same builtins.cy,
/// Reserve them upfront so that other types do not occupy them first.
fn reserveCoreTypes(self: *Compiler) !void {
    self.vm.log_tracev("Reserve core types", .{});

    const type_ids = &[_]cy.TypeId{
        bt.Void,
        bt.Bool,
        bt.I8,
        bt.I16,
        bt.I32,
        bt.I64,
        bt.EvalInt,
        bt.R8,
        bt.R16,
        bt.R32,
        bt.R64,
        bt.F32,
        bt.F64,
        bt.Error,
        bt.Symbol,
        bt.Object,
        bt.Any,
        bt.Type,
        bt.Thread,
        bt.Code,
        bt.FuncSig,
        bt.PartialStructLayout,
        bt.Str,
        bt.StrBuffer,
        bt.EvalStr,
        bt.Never,
        bt.Infer,
        bt.Dependent,
        bt.TccState,
        bt.Range,
        bt.Table,
        bt.NoCopy,
        bt.MutStr,
    };

    for (type_ids) |type_id| {
        const id = try self.sema.reserveType();
        std.debug.assert(id == type_id);
    }

    std.debug.assert(self.sema.types.items.len == cy.types.BuiltinEnd);
}

fn resolveSym(c: *cy.Chunk, sym: *cy.Sym) !void {
    log.tracev("resolve: {s} {}", .{sym.name(), sym.type});
    switch (sym.type) {
        .extern_var => {
            try sema_resolve.resolveExternVar(c, sym.cast(.extern_var));
        },
        .hostVar => {
            try sema_resolve.resolveHostVar(c, sym.cast(.hostVar));
        },
        .userVar => {
            try sema_resolve.resolveUserVar(c, sym.cast(.userVar));
        },
        .const_ => {
            try sema_resolve.resolveConst(c, sym.cast(.const_));
        },
        .func => {},
        .type => {
            const type_sym = sym.cast(.type);
            try sema_type.ensure_resolved_type(c, type_sym.type, type_sym.decl.?);
        },
        .use_alias => {
            try sema_resolve.resolveUseAlias(c, @ptrCast(sym));
        },
        .type_alias => {
            try sema_type.resolve_type_alias(c, @ptrCast(sym));
        },
        .type_const => {
            try sema_type.resolve_type_const(c, @ptrCast(sym));
        },
        .template => {
            try sema_resolve.ensureResolvedTemplate(c, @ptrCast(sym));
        },
        .func_template => {
            try sema_resolve.ensureResolvedFuncTemplate(c, @ptrCast(sym));
        },
        else => {},
    }
}

/// Whether recovery can give up the declaration `sym` when it fails to resolve, and go on with the next one. Such a
/// declaration is marked failed (`sema_resolve.markDeclFailed`), so a later declaration that refers to it fails
/// quietly. The other declarations run compile-time code or host callbacks that can leave a module half loaded, so
/// their failure ends the compile.
fn recoverableDecl(sym: *cy.Sym) bool {
    return switch (sym.type) {
        .userVar, .const_, .func, .type => true,
        .type_alias => if (sym.cast(.type_alias).decl) |decl| decl.target.type() != .void_lit else false,
        // `use q = os.nope` and an item of `use { a } from 'm'`: a name is looked up. An alias of a module loads it.
        .use_alias => useAliasNamesSym(sym.cast(.use_alias)),
        else => false,
    };
}

fn useAliasNamesSym(alias: *cy.sym.UseAlias) bool {
    return alias.decl != null and (alias.member or !alias.resolve_with_sym);
}

// Resolves symbol signatures:
// - Variable types are resolved.
// - Function signatures are resolved.
// - Type fields are resolved.
fn resolveChunkSyms(c: *cy.Chunk) !void {
    log.tracev("resolve chunk syms: {s}", .{c.srcUri});

    // Evaluate any top level ct stmts.
    try sema_resolve.semaChunkTopCtStmts(c, null);

    // With recovery a declaration that fails is reported and the next one is resolved (`recoverableDecl`).
    const recover = c.compiler.recover and c != c.compiler.builtins_chunk;
    var marks: ?RecoverMarks = if (recover) try RecoverMarks.take(c.compiler) else null;
    defer if (marks) |*m| m.deinit(c.compiler);
    var failed = false;

    var cur_sym: usize = 0;
    var cur_func: usize = 0;
    while (true) {
        // _ = try sema_local.pushProc(chunk, null);

        // Iterate with explicit index since unnamed types could be appended.
        while (cur_sym < c.syms.items.len) : (cur_sym += 1) {
            const sym = c.syms.items[cur_sym];
            resolveSym(c, sym) catch |err| {
                if (marks == null or !recoverableDecl(sym)) return err;
                try recoverBody(c.compiler, c, &marks.?, err);
                switch (sym.type) {
                    // A failed alias leaves the module complete.
                    .use_alias => {},
                    // Taken out of the module before the bodies are checked (`dropFailedDecls`).
                    .const_ => failed = true,
                    // A global is also read by the function that initializes the globals of its module.
                    else => {
                        failed = true;
                        c.compiler.blocking_decl_failed = true;
                    },
                }
            };
        }

        // _ = try sema_local.popProc(chunk);

        while (cur_func < c.funcs.items.len) : (cur_func += 1) {
            const func = c.funcs.items[cur_func];
            log.tracev("resolve: {s}", .{func.name()});
            sema_resolve.ensure_resolved_func(c, func, false, null) catch |err| {
                if (marks == null) return err;
                try recoverBody(c.compiler, c, &marks.?, err);
                failed = true;
            };
        }

        if (cur_sym == c.syms.items.len) {
            break;
        }
    }

    // The module is not complete. Its callback would read what the declarations did not set, and the bodies need
    // what the callback sets.
    if (failed) {
        if (c.on_load != null) c.compiler.blocking_decl_failed = true;
        return;
    }

    if (c.on_load) |onLoad| {
        onLoad(@ptrCast(c.vm), @ptrCast(c.sym));
        // The callback cannot return an error. A failed one leaves the module half loaded, and the rest of the
        // compile would read what it did not set.
        if (c.compiler.host_error) |err| return err;
    }
}

/// Makes the compile fail with `err` and returns null. For a builtin type creator (`C.CreateTypeFn`), which cannot
/// return an error.
pub fn failCreateType(c: *cy.Chunk, err: anyerror) ?*C.Type {
    c.compiler.host_error = err;
    return null;
}

pub const CompileResult = union {
    vm: *cy.ByteCodeBuffer,
};

const VarInfo = struct {
    hasStaticType: bool,
};

const Load = struct {
    pc: u32,
    tempOffset: u8,
};

const unexpected = cy.fatal;

pub fn default_dl_resolver(vm: ?*C.VM, uri: C.Bytes, out: [*c]C.Bytes) callconv(.c) bool {
    const final_uri = C.vm_allocb(vm.?, uri.len);
    @memcpy(final_uri, C.from_bytes(uri));
    out[0] = C.to_bytes(final_uri);
    return true;
}

/// Copies `params.uri` to `params.buf`. A URI that does not fit in the buffer is not resolved (N-191).
pub fn default_resolver(_: ?*C.VM, params: C.ResolverParams, res_uri_len: ?*usize) callconv(.c) bool {
    if (params.uri.len > params.bufLen) return false;
    @memcpy(params.buf[0..params.uri.len], params.uri.ptr[0..params.uri.len]);
    res_uri_len.?.* = params.uri.len;
    return true;
}

const ModuleEntry = struct {
    bind: *const fn(*C.VM, *C.Sym) callconv(.c) C.Bytes,
};

const mods = std.StaticStringMap(ModuleEntry).initComptime(.{
    .{"core", ModuleEntry{.bind = &core_mod.bind}},
    .{"meta", ModuleEntry{.bind = &meta_mod.bind}},
    .{"math", ModuleEntry{.bind = &math_mod.bind}},
    .{"cy",   ModuleEntry{.bind = &cy_mod.bind}},
    .{"c",    ModuleEntry{.bind = &c_mod.bind}},
    .{"io",   ModuleEntry{.bind = &io_mod.bind}},
    .{"test", ModuleEntry{.bind = &test_mod.bind}},
    .{"time", ModuleEntry{.bind = &time_mod.bind}},
    .{"json", ModuleEntry{.bind = &json_mod.bind}},
    .{"peg", ModuleEntry{.bind = &peg_mod.bind}},
    .{"regex", ModuleEntry{.bind = &regex_mod.bind}},
    .{"toon", ModuleEntry{.bind = &toon_mod.bind}},
    .{"path", ModuleEntry{.bind = &path_mod.bind}},
    .{"random", ModuleEntry{.bind = &random_mod.bind}},
    .{"retry", ModuleEntry{.bind = &retry_mod.bind}},
    .{"encoding", ModuleEntry{.bind = &encoding_mod.bind}},
    .{"hash", ModuleEntry{.bind = &hash_mod.bind}},
    .{"url", ModuleEntry{.bind = &url_mod.bind}},
    .{"term", ModuleEntry{.bind = &term_mod.bind}},
    .{"diff", ModuleEntry{.bind = &diff_mod.bind}},
    .{"log", ModuleEntry{.bind = &log_mod.bind}},
    .{"crypto", ModuleEntry{.bind = &crypto_mod.bind}},
    .{"glob", ModuleEntry{.bind = &glob_mod.bind}},
    .{"csv", ModuleEntry{.bind = &csv_mod.bind}},
    .{"binary", ModuleEntry{.bind = &binary_mod.bind}},
    .{"cbor", ModuleEntry{.bind = &cbor_mod.bind}},
    .{"numeric", ModuleEntry{.bind = &numeric_mod.bind}},
    .{"compress", ModuleEntry{.bind = &compress_mod.bind}},
    .{"tls", ModuleEntry{.bind = &tls_mod.bind}},
    .{"toml", ModuleEntry{.bind = &toml_mod.bind}},
    .{"xml", ModuleEntry{.bind = &xml_mod.bind}},
});

/// The names of the standard modules of the default loader.
pub fn std_module_names() []const []const u8 {
    return mods.keys();
}

/// Whether `uri` names a standard module (`core`, `meta`, ...). `deny_raw_ptrs` exempts these chunks: the core
/// library implements `Span`, `Map` and friends with raw pointers.
pub fn is_std_module_uri(uri: []const u8) bool {
    return mods.has(uri);
}

pub fn default_loader(vm_: ?*C.VM, mod_: ?*C.Sym, spec: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
    const name = C.from_bytes(spec);
    if (mods.get(name)) |entry| {
        C.mod_lazy_bodies(mod_.?);
        res[0] = .{
            .src = entry.bind(vm_.?, mod_.?),
            .manage_src = false,
        };
        return true;
    } else {
        return false;
    }
}

pub fn resolveModuleUriFrom(self: *cy.Chunk, buf: []u8, uri: []const u8, node: ?*ast.Node) ![]const u8 {
    self.compiler.hasApiError = false;

    const params: C.ResolverParams = .{
        .chunkId = self.id,
        .curUri = C.to_bytes(self.srcUri),
        .uri = C.to_bytes(uri),
        .buf = buf.ptr,
        .bufLen = buf.len,
    };
    var res_uri_len: usize = undefined;
    if (!self.compiler.resolver.?(@ptrCast(self.compiler.vm), params, &res_uri_len)) {
        if (self.compiler.hasApiError) {
            return self.reportErrorFmt(self.compiler.apiError, &.{}, node);
        } else {
            return self.reportErrorFmt("Failed to resolve the module `{}`.", &.{v(uri)}, node);
        }
    }
    // A resolver of the host can return a length past the buffer.
    if (res_uri_len > buf.len) {
        return self.reportErrorFmt("The resolved URI of the module `{}` does not fit in the buffer of the resolver.", &.{v(uri)}, node);
    }
    return buf[0..res_uri_len];
}

pub fn resolveModuleUri(self: *cy.Compiler, buf: []u8, uri: []const u8) ![]const u8 {
    self.hasApiError = false;

    const params: C.ResolverParams = .{
        .chunkId = cy.NullId,
        .curUri = C.NullStr,
        .uri = C.to_bytes(uri),
        .buf = buf.ptr,
        .bufLen = buf.len,
    };
    var res_uri_len: usize = undefined;
    if (!self.resolver.?(@ptrCast(self.vm), params, &res_uri_len)) {
        if (self.hasApiError) {
            _ = try self.addReport(.compile_err, self.apiError, null, 0);
            return error.CompileError;
        } else {
            const msg = try std.fmt.allocPrint(self.alloc, "Failed to resolve the module `{s}`.", .{uri});
            _ = try self.addReportConsume(.compile_err, msg, null, 0);
            return error.CompileError;
        }
    }
    // A resolver of the host can return a length past the buffer.
    if (res_uri_len > buf.len) {
        const msg = try std.fmt.allocPrint(self.alloc, "The resolved URI of the module `{s}` does not fit in the buffer of the resolver.", .{uri});
        _ = try self.addReportConsume(.compile_err, msg, null, 0);
        return error.CompileError;
    }
    return params.buf[0..res_uri_len];
}

test "vm compiler internals." {
}
/// Whether a later compile can reach `func`, which a compile that failed (`Compiler.carryFailedCompile`) or that
/// `VM.validate` discards (`Compiler.discardLateDecls`) made. `start` and `type_start` are the first chunk and the
/// first type of the current compile, which can be a later one (`Compiler.dropFailedCarries`).
fn carryFunc(func: *cy.Func, start: u32, type_start: u32) bool {
    switch (func.type) {
        .userFunc, .extern_, .hostFunc => {},
        // A lambda is made again with the body that holds it.
        else => return false,
    }
    if (func.info.body_failed) return false;
    if (func.instance) |inst| {
        if (!instanceSurvives(inst, start, type_start, 0)) return false;
    }
    if (func.decl) |decl| {
        if (decl.src() >= start) return false;
    }
    return survives(func.parent, start, type_start, 0);
}

/// Whether `sym` and the symbols that it belongs to were declared in chunks from before the compile that
/// started at chunk `start`, and every template instance among them has arguments that survive as well.
fn survives(sym: *cy.Sym, start: u32, type_start: u32, depth: u32) bool {
    if (depth > 32) return false;
    var cur: ?*cy.Sym = sym;
    while (cur) |s| : (cur = s.parent) {
        if (s.type == .chunk) {
            return s.cast(.chunk).chunk.id < start;
        }
        if (s.instance()) |inst| {
            if (!instanceSurvives(inst, start, type_start, depth + 1)) return false;
        }
        if (s.declNodeOrNull()) |decl| {
            if (decl.src() >= start) return false;
        }
    }
    return true;
}

fn instanceSurvives(inst: *cy.Instance, start: u32, type_start: u32, depth: u32) bool {
    if (inst.failed) return false;
    for (inst.param_types, inst.params) |param_t, param| {
        if (param_t.id() == bt.Type) {
            if (!typeSurvives(param.asPtr(*cy.Type), start, type_start, depth + 1)) return false;
        }
    }
    return true;
}

fn typeSurvives(type_: *cy.Type, start: u32, type_start: u32, depth: u32) bool {
    if (type_.id() < type_start) return true;
    if (depth > 32) return false;
    switch (type_.kind()) {
        .null => return true,
        .func_ptr, .func, .func_sym => {
            const sig = switch (type_.kind()) {
                .func_ptr => type_.cast(.func_ptr).sig,
                .func => type_.cast(.func).sig,
                else => type_.cast(.func_sym).sig,
            };
            for (sig.params()) |param| {
                if (!typeSurvives(param.get_type(), start, type_start, depth + 1)) return false;
            }
            return typeSurvives(sig.ret, start, type_start, depth + 1);
        },
        else => return survives(@ptrCast(type_.sym()), start, type_start, depth + 1),
    }
}

/// The trait expression of the `j`th `with` of a struct, enum or choice declaration.
fn implTraitNode(decl: *ast.Node, j: usize) *ast.Node {
    return switch (decl.type()) {
        .enumDecl => @ptrCast(decl.cast(.enumDecl).impls.ptr[j].trait),
        else => @ptrCast(decl.cast(.struct_decl).impls.ptr[j].trait),
    };
}

/// Sets the functions of `type_` that implement each of its traits. Reports a trait method that the type does not
/// implement or that a trait cannot call.
fn resolveImplFuncs(self: *Compiler, type_: *cy.Type) !void {
    switch (type_.kind()) {
        .struct_t, .enum_t, .choice => {},
        else => return,
    }
    const impls = type_.impls();
    if (impls.len == 0) return;
    // Not generated (`dropFailedExpansions`).
    if (ofFailedInstance(&type_.sym().head, null)) return;
    const chunk = self.getSymChunk(&type_.sym().head);
    const sym = type_.sym();

    try sema_resolve.pushSymResolveContext(chunk, &sym.head, sym.decl.?);
    defer sema_resolve.popResolveContext(chunk);

    for (impls, 0..) |*impl, j| {
        const trait_members = impl.trait.members();
        const funcs = try self.alloc.alloc(*cy.Func, trait_members.len);
        errdefer self.alloc.free(funcs);

        for (trait_members, 0..) |member, i| {
            const func = type_.get_trait_method_impl(member) orelse {
                const sig_str = try self.sema.allocFuncSigStr(member.func.sig, true, chunk);
                defer self.alloc.free(sig_str);
                const type_name = try self.sema.allocTypeName(type_);
                defer self.alloc.free(type_name);
                return chunk.reportErrorFmt("`{}` does not implement `fn {}{}` from `{}`.", &.{
                    v(type_name), v(member.func.name()), v(sig_str), 
                    v(impl.trait.base.name()) }, implTraitNode(sym.decl.?, j));
            };
            // A trait method is called through a shared view (`^Dyn[Trait]`, `&Dyn[Trait]`, `self` of a default
            // method) while other borrows of the value can be alive. A method that needs exclusive access cannot
            // be reached that way.
            const receiver_t = func.sig.params()[0].get_type();
            if (receiver_t.kind() == .ex_borrow) {
                const sig_str = try self.sema.allocFuncSigStr(member.func.sig, true, chunk);
                defer self.alloc.free(sig_str);
                const type_name = try self.sema.allocTypeName(type_);
                defer self.alloc.free(type_name);
                const name = member.func.name();
                return chunk.reportErrorFmt("`{}` does not implement `fn {}{}` from `{}`. The method `{}` takes an exclusive borrow `&&{}`, but a trait method takes a shared borrow `&{}`. Keep what `{}` changes behind a reference `^T`, or call `{}` on `{}` without the trait.", &.{
                    v(type_name), v(name), v(sig_str), v(impl.trait.base.name()),
                    v(name), v(type_name), v(type_name), v(name), v(name), v(type_name),
                }, implTraitNode(sym.decl.?, j));
            }
            // A default method from another trait of the type views `self` as that trait.
            if (func.default_trait) |other| {
                if (other != impl.trait) {
                    const type_name = try self.sema.allocTypeName(type_);
                    defer self.alloc.free(type_name);
                    const other_name = try self.sema.allocTypeName(&other.base);
                    defer self.alloc.free(other_name);
                    const trait_name = try self.sema.allocTypeName(&impl.trait.base);
                    defer self.alloc.free(trait_name);
                    return chunk.reportErrorFmt("`{}` has the method `{}` only as a default method of `{}`. Declare `{}` for `{}` to implement `{}`.", &.{
                        v(type_name), v(member.func.name()), v(other_name), v(member.func.name()), v(type_name), v(trait_name),
                    }, implTraitNode(sym.decl.?, j));
                }
            }
            // Called through a vtable, which IR does not name: reached when IR made a trait object of the type
            // (`ir.Buffer.reachImpl`). The vtable entry of a method without code panics (`bc_emit.fillVtables`).
            if (impl.as_object and !func.info.reached) {
                func.info.reached = true;
                try self.reached_funcs.append(self.alloc, func);
            }
            funcs[i] = func;
        }

        // A carried type can already have these functions from the compile that failed.
        self.alloc.free(impl.funcs);
        impl.funcs = funcs;
    }
}

/// Resolves the types that a failed compile left unresolved (`Compiler.carry_syms`). An error in resolving a template
/// instance ends the compile before the instances that it asked for on the way are resolved
/// (`template.expand_template2`), and these stay in the cache of their template. After `[]Array[int]` was refused,
/// `[]int{1, 2}` took a `Span[int]` without fields (SIGSEGV in sema, 2026-11-22).
///
/// A type that does not resolve is not this source's error. Its instance is marked failed, so it is neither handed
/// out nor carried, and the next source that asks for it expands it again (`template.failedEarlier`).
fn resolveCarriedTypes(self: *Compiler, main: *cy.Chunk) !void {
    var dropped = false;
    var keep: usize = 0;
    // What resolving expands joins `main.syms`, not `carry_syms`.
    for (self.carry_syms.items) |sym| {
        const type_ = sym.cast(.type).type;
        if (!type_.isResolved()) {
            const inst = sym.instance();
            const decl = sym.declNodeOrNull();
            const ok = if (decl == null or (inst != null and inst.?.failed)) false else b: {
                const report_start = self.reports.items.len;
                const node: *ast.Node = decl.?;
                const sym_start = main.syms.items.len;
                const func_start = main.funcs.items.len;
                const res = sema_type.resolve_type_sym(main, sym, node);
                const res2 = if (res) |_| b2: {
                    if (main.syms.items.len > sym_start) {
                        break :b2 sema_type.resolve_all_types_after(main, sym_start, node);
                    }
                    break :b2 {};
                } else |err| err;
                if (res2) |_| {
                    break :b type_.isResolved();
                } else |err| {
                    if (err != error.CompileError or inst == null or !canGoOn(self)) return err;
                    for (self.reports.items[report_start..]) |*report| {
                        report.deinit(self.alloc);
                    }
                    self.reports.items.len = report_start;
                    // First, so that the methods that joined the main chunk with it are dropped too.
                    inst.?.failed = true;
                    try dropFailedExpansions(self, main, sym_start, func_start);
                    break :b false;
                }
            };
            if (!ok) {
                if (inst) |i| i.failed = true;
                dropped = true;
                continue;
            }
        }
        self.carry_syms.items[keep] = sym;
        keep += 1;
    }
    self.carry_syms.items.len = keep;
    if (dropped) self.dropFailedCarries();
}

/// Removes from the main chunk the symbols (from `sym_start` on) and the functions (from `func_start` on) that do not
/// resolve. A carried type that did not resolve can have expanded others on the way (`Map[Any, bool]` of `Set[Any]`),
/// which joined the main chunk. An error in one of them is not this source's error either, but the pass over the main
/// chunk would report it (N-131). What does not resolve therefore leaves `Chunk.syms` and `Chunk.funcs`, and its
/// instance is marked failed.
fn dropFailedExpansions(self: *Compiler, main: *cy.Chunk, sym_start: usize, func_start: usize) !void {
    const report_start = self.reports.items.len;
    var i = sym_start;
    // Resolving can append more.
    while (i < main.syms.items.len) {
        const sym = main.syms.items[i];
        if (!ofFailedInstance(sym, null) and try self.carriedResolves(resolveSym(main, sym), report_start)) {
            i += 1;
            continue;
        }
        if (sym.instance()) |inst| inst.failed = true;
        try main.dropped_syms.append(self.alloc, sym);
        _ = main.syms.orderedRemove(i);
    }
    i = func_start;
    while (i < main.funcs.items.len) {
        const func = main.funcs.items[i];
        if (!ofFailedInstance(func.parent, func.instance) and
            try self.carriedResolves(sema_resolve.ensure_resolved_func(main, func, false, null), report_start))
        {
            i += 1;
            continue;
        }
        if (func.instance) |inst| inst.failed = true;
        try main.dropped_funcs.append(self.alloc, func);
        _ = main.funcs.orderedRemove(i);
    }
}

/// Whether `inst`, `sym` or a sym that it is declared in is a template instance that failed.
fn ofFailedInstance(sym: *cy.Sym, inst: ?*cy.Instance) bool {
    if (inst != null and inst.?.failed) return true;
    var cur: ?*cy.Sym = sym;
    while (cur) |cur_sym| : (cur = cur_sym.parent) {
        const cur_inst = cur_sym.instance() orelse continue;
        if (cur_inst.failed) return true;
    }
    return false;
}

/// Checks the bodies that a failed compile left unchecked or without code (`Compiler.carry_funcs`) in the
/// main chunk of this compile, so that their code is generated with it. What these bodies expand is appended to
/// the main chunk and checked with it.
///
/// The body of a template instance that a failed compile left behind may not compile (`Map[[]int, int]` after an
/// error ahead of it). That error is not this source's. The body is marked failed (`FuncInfo.body_failed`), so it is
/// no longer carried, and what the pass checked is dropped (`StackMark` takes back the function blocks). The next
/// pass checks the rest again, since a body that was checked may call the dropped one. `sema_call.checkCallee` then
/// fails the caller in turn. A source that calls a dropped body checks it again and gets its error.
///
/// Before 2026-11-20 the whole source was compiled again instead, which called the module loader and the resolvers
/// again. Before 2026-11-22 the whole instance was marked failed: after `[]Array[int]` failed in a body of
/// `PtrSpan[Array[int]]`, `Array[Array[int]]` could not be used for the rest of the session.
fn semaCarriedFuncs(self: *Compiler, main: *cy.Chunk) !void {
    self.checking_carried = true;
    defer self.checking_carried = false;
    // The functions that the carried bodies expand join `main.funcs`, from `funcs_start` on. They are checked here,
    // with the carried bodies. If they were checked with the source, a call from one of them to a dropped body would
    // count as the source's and report the error of that body.
    const funcs_start = main.funcs.items.len;
    // The instance bodies of earlier chunks that the carried bodies reach are checked here too (`old_checked`), and
    // what fails is dropped like a carried body. Checked with the source, an error of such a body (made by an
    // earlier compile, not checked, since an instance waits until it is reached) would count as the source's.
    const reach_start = self.reached_funcs.items.len;
    var old_checked: std.ArrayListUnmanaged(*cy.Func) = .empty;
    defer old_checked.deinit(self.alloc);
    // Left on an error, they are not carried, and so not unchecked again by `unreachFailed`.
    errdefer for (old_checked.items) |func| {
        func.info.emitted = false;
        func.info.bc_inline = 0;
    };
    var passes: u32 = 0;
    pass: while (true) {
        // What a pass that was taken back reached is not reached (its IR is gone).
        for (self.reached_funcs.items[reach_start..]) |func| func.info.reached = false;
        self.reached_funcs.items.len = reach_start;
        for (old_checked.items) |func| {
            func.info.emitted = false;
            func.info.bc_inline = 0;
        }
        old_checked.clearRetainingCapacity();
        for (self.carry_funcs.items) |func| {
            func.info.emitted = false;
            func.info.bc_inline = 0;
        }
        for (main.funcs.items[funcs_start..]) |func| {
            if (func.type != .userFunc and func.type != .extern_) continue;
            func.info.emitted = false;
            func.info.bc_inline = 0;
        }
        var marks = try RecoverMarks.take(self);
        defer marks.deinit(self);
        const report_start = self.reports.items.len;
        const num_carried = self.carry_funcs.items.len;
        var reach_next = reach_start;
        var i: usize = 0;
        var next_func: usize = funcs_start;
        while (true) {
            var func: *cy.Func = undefined;
            if (i < num_carried) {
                func = self.carry_funcs.items[i];
                i += 1;
            } else if (next_func < main.funcs.items.len) {
                func = main.funcs.items[next_func];
                next_func += 1;
            } else if (nextOldInstanceBody(self, &reach_next)) |old| {
                func = old;
                try old_checked.append(self.alloc, func);
            } else break;
            const has_body = switch (func.type) {
                .userFunc => !func.info.const_eval_only,
                .extern_ => func.data.extern_.has_impl,
                else => false,
            };
            if (!has_body or func.info.emitted or func.info.body_failed or !func.isResolved()) {
                continue;
            }
            const body_reach = self.reached_funcs.items.len;
            const body_res = if (func.type == .userFunc and func.isMethod())
                sema_local.semaMethodBody(main, func)
            else
                sema_local.semaFuncBody(main, func);
            // A body that reaches a dropped one other than by a call (a trait object, a destructor that the runtime
            // finds by the type) fails like one that calls it (`sema_call.checkCallee`): the dropped body has no code.
            // Whatever reaches it first in a pass reaches it here, since a pass that fails starts over unreached.
            const res: anyerror!void = if (body_res) |_|
                (if (ownerInstance(func) != null and reachesDropped(self, body_reach)) error.CompileError else {})
            else |err| err;
            res catch |err| {
                // A function that belongs to no instance cannot be dropped. Its error is reported.
                if (ownerInstance(func) == null) return err;
                func.info.body_failed = true;
                if (err != error.CompileError or !canGoOn(self)) return err;
                passes += 1;
                if (passes >= max_carry_passes) {
                    // The chain of bodies that call a dropped one is too long. The rest is dropped without a check,
                    // since a call checks a dropped body again.
                    for (self.carry_funcs.items) |carried| {
                        if (ownerInstance(carried) != null) carried.info.body_failed = true;
                    }
                    for (main.funcs.items[funcs_start..]) |expanded| {
                        if (ownerInstance(expanded) != null) expanded.info.body_failed = true;
                    }
                }
                for (self.reports.items[report_start..]) |*report| {
                    report.deinit(self.alloc);
                }
                self.reports.items.len = report_start;
                for (marks.marks, 0..) |mark, j| {
                    mark.restore(self.chunks.items[j]);
                }
                self.dropFailedCarries();
                continue :pass;
            };
        }
        // A carried type with a dropped body behind one of its traits has no complete vtable, so the type is
        // dropped. What calls into it fails in the next pass, and a source that asks for it expands it again.
        var dropped = false;
        for (self.carry_syms.items) |sym| {
            if (!hasFailedImpl(sym.cast(.type).type)) continue;
            const inst = sym.instance() orelse return error.CompileError;
            inst.failed = true;
            dropped = true;
        }
        if (dropped) {
            passes += 1;
            for (marks.marks, 0..) |mark, j| {
                mark.restore(self.chunks.items[j]);
            }
            self.dropFailedCarries();
            continue :pass;
        }
        // The instance bodies of earlier chunks that were checked here get their code with `main`, and lose it with a
        // failed compile (`unreachFailed`).
        for (old_checked.items) |func| {
            try self.late_old_funcs.append(self.alloc, func);
            try self.carry_funcs.append(self.alloc, func);
        }
        // A dropped body that the carried bodies reached is no use of this source: the reached mark is taken back, so
        // that `semaReachedFuncs` checks it again (and reports its error) only when this source reaches it.
        var keep = reach_start;
        for (self.reached_funcs.items[reach_start..]) |func| {
            if (func.info.body_failed) {
                func.info.reached = false;
                continue;
            }
            self.reached_funcs.items[keep] = func;
            keep += 1;
        }
        self.reached_funcs.items.len = keep;
        return;
    }
}

/// Whether a function from `reached_funcs[start..]` has a body that did not compile (`FuncInfo.body_failed`).
fn reachesDropped(self: *Compiler, start: usize) bool {
    for (self.reached_funcs.items[start..]) |func| {
        if (func.info.body_failed) return true;
    }
    return false;
}

/// The next function from `reached_funcs[next.*..]` that is an instance body of an earlier chunk and not checked yet
/// (`semaCarriedFuncs`).
fn nextOldInstanceBody(self: *Compiler, next: *usize) ?*cy.Func {
    while (next.* < self.reached_funcs.items.len) {
        const func = self.reached_funcs.items[next.*];
        next.* += 1;
        if (func.type != .userFunc or func.info.const_eval_only or func.info.emitted) continue;
        if (func.info.body_failed or !func.isResolved() or ownerInstance(func) == null) continue;
        const decl = func.decl orelse continue;
        const src = decl.src();
        if (src >= self.chunk_start) continue;
        const owner = self.chunks.items[src];
        // `semaReachedFuncs` reports it.
        if (owner.evicted or !owner.rt_ready) continue;
        return func;
    }
    return null;
}

/// Whether a function of `type_` that implements a trait has a failed body (`FuncInfo.body_failed`).
fn hasFailedImpl(type_: *cy.Type) bool {
    if (!type_.isResolved()) return false;
    for (type_.impls()) |*impl| {
        for (impl.trait.members()) |member| {
            const func = type_.get_trait_method_impl(member) orelse continue;
            if (func.info.body_failed) return true;
        }
    }
    return false;
}

pub fn ownerInstance(func: *cy.Func) ?*cy.Instance {
    if (func.instance) |inst| return inst;
    var cur: ?*cy.Sym = func.parent;
    while (cur) |s| : (cur = s.parent) {
        if (s.instance()) |inst| return inst;
    }
    return null;
}

/// Whether `alias` is a `use` alias of a module that a failed compile loaded first and that left the module cache.
fn aliasesEvicted(alias: *cy.sym.UseAlias) bool {
    var cur: ?*cy.Sym = alias.sym;
    while (cur) |s| : (cur = s.parent) {
        if (s.type == .chunk) return s.cast(.chunk).chunk.evicted;
    }
    return false;
}
