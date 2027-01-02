const std = @import("std");
const stdx = @import("stdx");
const t = stdx.testing;
const builtin = @import("builtin");
const cy = @import("cyber.zig");
const C = @import("capi.zig");
const fmt = cy.fmt;
const v = fmt.v;
const sema = cy.sema;
const sema_borrow = cy.sema_borrow;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_init = cy.sema_init;
const sema_lit = cy.sema_lit;
const sema_move = cy.sema_move;
const sema_resolve = cy.sema_resolve;
const types = cy.types;
const log = cy.log.scoped(.chunk);
const bc = @import("bc_emit.zig");
const ast = cy.ast;
const bt = cy.types.BuiltinTypes;

pub const ChunkId = u32;
pub const SymId = u32;
pub const FuncId = u32;

const VarAccessPath = struct {
    // Maybe redundant with recParentLocal()
    var_id: sema.LocalId = undefined,

    struct_field_offset: usize = 0,
    /// Number of field states the accessed member occupies. See `sema_type.fieldStateLen`.
    state_len: usize = 1,
};

/// A compilation unit.
/// It contains data to compile from source into a module with exported symbols.
pub const Chunk = struct {
    id: ChunkId,
    alloc: std.mem.Allocator,
    compiler: *cy.Compiler,
    sema: *cy.Sema,
    vm: *cy.VM,

    /// Heap for compile-time values.
    heap: *cy.Heap,

    /// Source code.
    src: []const u8,
    manage_src: bool,

    /// Whether this is a builtin module (`core`, `meta`, `cy`, `c`, `math`, `io`, `test`). Set by the module's bind
    /// function. Only these modules declare `@` functions other than the hooks and use the attributes reserved for
    /// the compiler.
    is_builtin: bool = false,
    /// The compiler looks up a symbol that the program cannot name (`module.getCompilerSym`).
    compiler_lookup: bool = false,

    /// Whether the bodies of the functions declared in this source are checked only once the program reaches them
    /// (`Func.info.reached`, `compiler.semaReachedFuncs`). Set for the standard modules (`cl_mod_lazy_bodies`).
    lazy_bodies: bool = false,

    /// A callee that the compiler put into this chunk's AST (`fiber f()` is a call of `@new_fiber`). It names an
    /// intrinsic that the script could not call itself.
    internal_callee: ?*ast.Node = null,
    /// The overload that `spawn f(..)` or `fiber f(..)` chose for an overloaded `f`, and the node made to stand
    /// for it while the call is analyzed (`sema_call.pickEntryOverload`).
    entry_pick_node: ?*ast.Node = null,
    entry_pick_func: ?*cy.Func = null,

    /// Whether `src` needs to be loaded from `srcUri`.
    pending_load_src: bool,
    loaded: bool,

    importer: ?*ast.Node,

    /// The chunks that this chunk imports with `use`. Their globals are initialized first (`global_init.zig`).
    imports: std.ArrayListUnmanaged(*cy.Chunk),

    /// Read-only view of the AST.
    ast: cy.ast.AstView,

    /// Owned, absolute path to source.
    srcUri: []const u8,

    parser: cy.Parser,

    /// Used for temp string building.
    tempBufU8: std.ArrayList(u8),
    u16_stack: std.ArrayList(u16),

    /// Since nodes are currently processed recursively,
    /// set the current node so that error reporting has a better
    /// location context for helper methods that simply return no context errors.
    curNode: ?*ast.Node,

    /// While sema checks a struct field's default value (`sema_init.semaFieldDefault`), the number of procs that
    /// belong to the code that writes the struct literal. Their locals are not visible to the default value.
    hide_locals_below: ?usize = null,

    /// The local at the root of the operand of `*x` that sema is resolving (`x` of `*x`, `*x.a`, `*x[i]`,
    /// `*meta.access(x, f)`). In a builtin module a local declared with `undef` counts as given a value there, since
    /// the code writes it in place (`sema.Local.undef_init`).
    ptr_of_root: ?*ast.Node = null,

    /// The left side of a plain `x = y` that sema is resolving. An undeclared name there gets a `:=` hint.
    assign_left: ?*ast.Node = null,

    /// The variable and the right side of the assignment `x = right`. Set while sema analyzes the right side, for the
    /// error of `xs = xs.append(v)` (`sema_call.checkSliceInPlaceAssign`).
    assign_target: ?*ast.Node = null,
    assign_right: ?*ast.Node = null,

    /// The assignments to a local whose right side is being checked, innermost first (`sema_assign.AssignRevive`).
    assign_revive: ?*const cy.sema_assign.AssignRevive = null,

    /// The last method call of a `Slice` that returned nothing (`sema_call.semaCallFuncSymRec`).
    slice_void_call: ?*ast.Node = null,
    /// The last lambda that became a closure, and the name of the local that made it one (`sema_local.popLambdaProc`).
    /// For a pinned closure that local is the first borrow it captures, otherwise its first capture. The error of a
    /// function value that does not fit its target names the local (`sema_hint.funcValueHint`).
    last_closure: ?*ast.Node = null,
    last_closure_capture: []const u8 = "",
    /// Whether the capture that pins `last_closure` is an `OpaqueFunc`, not a borrow.
    last_closure_pin_func: bool = false,
    /// The type spec of the parameter whose argument infers template parameters (`sema_func.inferCtArgs`). An error
    /// hint uses it to show the spec of the parameter and not the body of an alias (`f MapFn[T, %U]`).
    infer_param_spec: ?*ast.Node = null,
    /// The statement being checked (`sema_stmt.semaStmts`).
    stmt_ctx: cy.sema.StmtCtx = .{},

    /// The receiver node and the argument nodes of the method call that sema is matching (`semaCallFuncSymRec`). An
    /// exclusive borrow of a global for this receiver takes the global's value out for the call (`takeGlobal`).
    global_take_rec: ?*ast.Node = null,
    global_take_args: []const *ast.Node = &.{},
    /// The global that the current method call took, to be put back after the call (`restoreGlobal`).
    global_take: ?sema_move.GlobalTake = null,

    /// The current expr that has a continuation body, otherwise null.
    cur_cont_expr: ?*ast.LambdaContExpr,

    ///
    /// Sema pass.
    ///
    semaProcs: std.ArrayList(sema.Proc),
    semaBlocks: std.ArrayList(sema.Block),

    /// Generic stacks.
    listDataStack: std.ArrayList(ListData),

    /// Stack for building func signatures. (e.g. for nested func calls)
    typeStack: std.ArrayList(*types.Type),

    valueStack: std.ArrayList(cy.Value),
    func_template_param_stack: std.ArrayList(cy.sym.FuncTemplateParam),

    expr_stack: std.ArrayList(sema.ExprResult),

    func_param_stack: std.ArrayList(sema.FuncParam),

    ir: cy.ir.Buffer,

    /// Local vars.
    varStack: std.ArrayList(sema.Local),
    varShadowStack: std.ArrayList(cy.sema.VarShadow),

    /// Operands of the expression being analyzed that are done but not consumed yet, in evaluation order.
    /// See `sema_move.seqFlush`.
    seq_pending: std.ArrayList(cy.sema_move.SeqEntry) = .empty,

    /// Parts of the left side of `x op= y` that were evaluated once into hidden locals. Sema of such a node reads
    /// its local. See `sema_assign.stabilizeOpAssignLeft`.
    place_subst: std.ArrayList(cy.sema_assign.PlaceSubst) = .empty,

    /// Owners that the borrow values of the current statement borrow from (`sema_borrow.noteBorrowOwner`). A local that is
    /// bound in the statement takes the owners other than its `parent_local` as loans.
    borrow_pending: std.ArrayList(cy.sema.BorrowOwner) = .empty,
    borrow_pending_start: u32 = 0,

    /// The values of the literals that are being analyzed, to check the borrows of one literal against each other
    /// (`sema_borrow.addLiteralPart`).
    literal_parts: std.ArrayList(cy.sema_borrow.LiteralPart) = .empty,
    /// The borrows of a local besides the one from its `parent_local`. A borrow container can borrow from more than one
    /// local (`Pair{a: &&x, b: &&y}`, `h.r = &&f`).
    borrow_loans: std.ArrayList(cy.sema.BorrowLoan) = .empty,
    /// The locals that the borrows of places held by a local point into (`Local.borrow_places`).
    borrow_place_targets: std.ArrayList(cy.sema.BorrowPlace) = .empty,
    /// The argument node of a `&&T` parameter that `sema_func.matchFuncSig` is matching. Through an exclusive borrow
    /// made by that node the callee can store only its `scope` argument, which `ArgBorrows.lendScopeArg` records.
    ex_borrow_arg: ?*cy.ast.Node = null,
    /// Where a local of the current procs was moved (`move x`, or an implicit move of a `NoCopy` value), for the
    /// error of a later use. Cleared when the id is given to a new local.
    moved_sites: std.AutoHashMapUnmanaged(u32, *cy.ast.Node) = .empty,
    /// The outer locals that the branches of a statement or expression (`if`, `switch`, `!else`, `try`) moved, until
    /// its branches are joined. `Block.moves_start` is where the moves of a block begin.
    branch_moves: std.ArrayList(u32) = .empty,
    /// The options of the `?.` chains that are being checked, innermost last (`sema_expr.semaOptChain`). An
    /// `opt_chain_ref` reads the payload of the last one.
    opt_chains: std.ArrayList(OptChainFrame) = .empty,
    /// The outer locals that the `break` statements of a loop moved, from `Block.break_moves_start` of the wrap block
    /// of the loop (`sema_stmt.semaBreak`).
    break_moves: std.ArrayList(u32) = .empty,
    /// The `break` statements that left a loop after they moved outer locals, from `Block.moved_breaks_start` of the
    /// wrap block of the loop.
    moved_breaks: std.ArrayList(sema.MovedBreak) = .empty,
    /// The failing `!`s of the body of a `try` or `scope` statement, each with the range of `try_moves` that has the
    /// outer locals that the body moved before it (`sema_stmt.semaTryExit`). Kept until the body ends.
    try_exits: std.ArrayList(sema.MovedBreak) = .empty,
    /// The hidden locals that hold the results of the `!else` statements being analyzed
    /// (`sema_stmt.semaElseBlockStmt`), innermost last.
    else_stmt_results: std.ArrayList(sema.LocalId) = .empty,
    /// The outer locals of the entries of `try_exits`.
    try_moves: std.ArrayList(u32) = .empty,
    /// The moves made while an overload candidate is matched, so that a candidate that does not match leaves the
    /// locals as they were (`sema_move.undoMoves`). Recorded only while `move_undo_depth` is not 0.
    move_undo: std.ArrayList(cy.sema_move.MoveUndo) = .empty,
    /// The IR slots that `sema_move.seqPushPlaceKeys` rewrote in a receiver, which the next candidate analyzes again.
    slot_undo: std.ArrayList(cy.sema_move.SlotUndo) = .empty,
    /// The function whose arguments the next `sema_func.matchFuncSig` matches, for the runtime exclusivity check
    /// (`sema_alias.markCallArgs`). Null for a function value.
    match_callee: ?*cy.Func = null,
    /// Whether the path on the left of `op=` is being analyzed only to see what it is (`sema_assign.holdPath`,
    /// `sema_call.semaOpAssignMethodOn`). The calls of the path are in hidden locals already, and the IR can be
    /// dropped, so the analysis adds no statement for the keys of the path.
    place_trial: bool = false,
    /// Whether the marks being made hold only while a map looks for an entry (`sema_alias.markMapEntry`).
    mark_map_entry: bool = false,
    /// The marks written now are not checked against the marks that are there (`sema_alias.checkArgBorrows`).
    mark_unchecked: bool = false,
    /// The hidden locals of the marks of the call that is being analyzed (`sema_alias.endCallMarks`).
    call_marks: std.ArrayList(cy.sema_alias.CallMark) = .empty,
    /// The marks of the `scope` calls of the statement that returned a borrow. They hold until the statement ends
    /// (`sema_alias.endCallMarks`), and a write through such a borrow passes them (`sema_alias.checkWriteAfter`).
    /// The marks that the runtime checks of the write that is being analyzed pass (`sema_alias.OwnMarks`). Each check
    /// passes them only while it runs (`sema_alias.pushCheck`).
    /// The consumer of the write whose checks are being analyzed (`@set_index` with its operands). The calls that
    /// the checks copy run before it, so the operands that it holds are alive in their cancel pads
    /// (`sema_call.semaPlacePadsBefore`, N-247).
    alias_pad_consumer: ?*cy.ir.Expr = null,
    alias_own: []const cy.sema.LocalId = &.{},
    alias_scope_marks: std.ArrayList(cy.sema_alias.CallMark) = .empty,
    /// The length of `alias_scope_marks` when the statement that is being analyzed started.
    alias_stmt_scope_marks: usize = 0,
    /// The marks of places behind a reference that a local keeps a borrow of (`r := &a.*[0]`). A mark lasts until no
    /// local borrows its owner (`sema_alias.endFreeHolds`).
    alias_holds: std.ArrayList(cy.sema_alias.AliasHold) = .empty,
    /// The borrows that the statement being analyzed keeps in a local, marked when it ends (`sema_alias.endStmtHolds`).
    /// The type behind the borrow argument that a `scope` argument is lent to while `sema_func.ArgBorrows.lendScopeArg`
    /// records it (`sema_alias.AliasPending.lend_t`).
    alias_lend_t: ?*cy.Type = null,
    alias_pending: std.ArrayList(cy.sema_alias.AliasPending) = .empty,
    /// The locals that hold the borrows that `alias_holds` mark.
    alias_holders: std.ArrayList(cy.sema_alias.AliasHolder) = .empty,
    /// The `_hold` locals of the locals that a later block can give a borrow into the elements of a managed slice
    /// (`sema_alias.HoldSlot`).
    alias_hold_slots: std.ArrayList(cy.sema_alias.HoldSlot) = .empty,
    /// The locals of the statement being analyzed that get a `_hold` local when it ends.
    alias_slot_requests: std.ArrayList(cy.sema.LocalId) = .empty,
    /// The marks of borrows into the elements of managed slices, with the local that keeps each borrow
    /// (`sema_alias.SliceMarks`).
    alias_slice_marks: std.ArrayList(cy.sema_alias.SliceMarks) = .empty,
    /// The borrows of places behind a reference, and of places in the elements of a managed slice
    /// (`sema_alias.CreatedBorrow.slice`), that the statement being analyzed wrote (`&p`).
    alias_created: std.ArrayList(cy.sema_alias.CreatedBorrow) = .empty,
    /// Where the entries of `alias_created` of the innermost statement being analyzed start. The entries before that
    /// belong to the statements around it (the head of an `if` whose body is being analyzed).
    alias_stmt_created: usize = 0,
    /// The length of `Compiler.scope_keeps` at the start of the innermost statement being analyzed.
    alias_stmt_keeps: usize = 0,
    /// Where the entries of `alias_global_created` of the innermost statement being analyzed start.
    alias_stmt_global_created: usize = 0,
    alias_stmt_local_writes: usize = 0,
    /// The length of `ir.Buffer.borrow_roots` at the start of the innermost statement being analyzed.
    alias_stmt_borrow_roots: usize = 0,
    /// Where the entries of `alias_pending` of the innermost statement being analyzed start.
    alias_stmt_pending: usize = 0,
    /// The length of `semaBlocks` in the innermost statement being analyzed.
    alias_stmt_block: usize = 0,
    /// The temporaries that a statement releases after it marked the borrows that it keeps (`sema_alias.keepTemps`).
    alias_kept_temps: std.ArrayList(cy.sema_alias.KeptTemps) = .empty,
    /// Set while the value of a `return` is looked at (`sema_alias.holdReturn`).
    alias_return: cy.sema_alias.ReturnHold = .none,
    /// Set while the places that a local or a loop keeps are collected, so that the `scope` calls in them are recorded
    /// (`Compiler.scope_keeps`).
    alias_note_keeps: bool = false,
    /// Whether the value of that `return` borrows the object of a trait method call (`sema_alias.collectUnheld`).
    alias_return_trait: bool = false,
    /// The locals that the branches of the `if` and `switch` expressions and `?else` · `!else` of the statement being
    /// analyzed take their value from (`out = if (c) r else r`). They are recorded here because the value of such an
    /// expression is read out of a hidden local.
    alias_branch_srcs: std.ArrayList(cy.sema.LocalId) = .empty,
    /// Where the entries of `alias_branch_srcs` of the innermost statement being analyzed start.
    alias_stmt_branch_srcs: usize = 0,
    /// The hidden locals of the branch expressions of the statement (`sema_alias.noteBranchResult`), by their IR id.
    alias_branch_locals: std.ArrayList(cy.sema_alias.BranchLocal) = .empty,
    /// The branch values of the statement that no branch expression has taken yet (`sema_alias.noteBranchValue`).
    alias_branch_vals: std.ArrayList(cy.sema_alias.BranchVal) = .empty,
    /// The lists that the branches of a branch expression borrow themselves (`&ys[0]`, `BranchLocal.lists`).
    alias_branch_lists: std.ArrayList(cy.sema_alias.BranchList) = .empty,
    /// The borrows of places that are not lists that branch values are (`&c` of `if (k == 0) &c else &e`,
    /// `sema_alias.BranchLocal.borrows`).
    alias_branch_borrows: std.ArrayList(cy.sema_alias.BranchList) = .empty,
    /// The hidden `_branch` locals whose fields the branches of a branch expression set (`sema_alias.BranchCond`).
    alias_branch_tags: std.ArrayList(cy.sema_alias.BranchTagLocal) = .empty,
    /// `sema_alias.collectSlicePlaces` adds the places of a branch expression that a `scope` call is lent, for a local
    /// that keeps its result (`holdSliceBuffers`).
    alias_branch_places: bool = false,
    /// The places are collected for a local that keeps a borrow after the statement (`sema_alias.holdSliceBuffers`),
    /// not for marks that end with a call, a loop or a block, which are taken while they run.
    alias_keep_places: bool = false,
    /// The `scope` calls of a program function that branch values are (`sema_alias.BranchLocal.calls`).
    alias_branch_calls: std.ArrayList(*cy.ir.Expr) = .empty,
    /// The branch values that hold a borrow, also those of an inner branch expression (`sema_alias.BranchLocal.values`).
    alias_branch_values: std.ArrayList(*cy.ir.Expr) = .empty,
    /// The branch values of the `if` and `switch` expressions and `?else` · `!else` of the statement being analyzed that
    /// borrow into a list or a map that a global holds (`if (c) &G.xs[0] else ...`, `sema_borrow.borrowsIntoGlobalBuffer`).
    /// The branch expression, which reads its value out of a hidden local, takes these entries
    /// (`sema_alias.noteBranchResult`) and adds that local to `global_take_res`. `created` is the length of
    /// `alias_created` when the value was noted.
    alias_global_branch: std.ArrayList(cy.sema_alias.GlobalBranch) = .empty,
    /// The branch values of the statement being analyzed that borrow a place of a global itself (`if (c) &G else &G`,
    /// `sema_alias.noteBranchValue`). They are not borrows behind a reference (`alias_created`). A local or a loop that
    /// keeps the value through the hidden local of the branch expression still marks them (`sema_alias.keptPlaces`,
    /// `markLoopBranches`, N-53).
    alias_global_created: std.ArrayList(cy.sema_alias.GlobalCreated) = .empty,
    /// Set while the marks of a `switch` control are collected instead of made (`sema_alias.collectCaptureMarks`).
    alias_mark_sink: ?*std.ArrayListUnmanaged(cy.sema_alias.CaptureMark) = null,
    /// The managed slices whose elements a `for xs |&&x|` loop around the statement marks (`sema_alias.markExLoopSlice`).
    alias_loop_slices: std.ArrayList(cy.sema_alias.LoopSlice) = .empty,
    /// The pointers that `sema_alias.holdPointer` moved into hidden locals in the statement being analyzed.
    alias_ptr_subst: std.ArrayList(cy.sema_alias.PtrSubst) = .empty,
    /// The hidden locals of the statement being analyzed that hold the result of a `scope` call so that it can be a
    /// receiver (`d.items()` of `&d.items()[0]`, `sema_move.semaManage`). `local` holds the result of the call `orig`
    /// (N-43).
    alias_temp_src: std.ArrayList(cy.sema_alias.PtrSubst) = .empty,
    /// The declarations of the hidden locals that hold a borrow that a call on a taken global returns
    /// (`G.get_or_put(k, v)`, `sema_move.restoreGlobal`). Such a borrow points into the memory of the global.
    global_take_res: std.ArrayList(*cy.ir.Stmt) = .empty,
    /// The declarations of the hidden locals of branch expressions whose value borrows a place of a global itself
    /// (`if (c) &G.xs else &G.ys`, `sema_alias.noteBranchResult`). An element read through such a value (`[0]`) is in
    /// the memory that the global manages (N-50).
    global_place_res: std.ArrayList(*cy.ir.Stmt) = .empty,
    /// The declarations of the hidden locals of branch expressions with a branch that borrows into a global list or
    /// map through a hidden local of its own (`M.get_or_put(k, v)`). No mark can name the global for them (N-49).
    global_unmarked_res: std.ArrayList(*cy.ir.Stmt) = .empty,
    move_undo_depth: u32 = 0,
    /// The locals that the borrow arguments of the calls being matched borrow (`sema_func.ArgBorrows.hold`). A
    /// later argument of the same call cannot move them (`two(&m, move m)`), since the borrow is alive in the call.
    call_arg_borrows: std.ArrayList(cy.sema_borrow.HeldBorrow) = .empty,
    /// Where the borrows of the call whose arguments are being matched start in `call_arg_borrows`. The borrows before
    /// that are held by outer calls.
    call_arg_borrows_call: usize = 0,
    /// The receiver node of the index assignment being matched (`xs` of `xs[0] = v`). The receiver is looked up after
    /// the right side, so a later argument may change it (`sema_borrow.checkOuterHeld`).
    set_index_rec: ?*ast.Node = null,
    /// The index expression whose range indexes are matched as `Range` values (`m[0..2, j]` of a user type). A range
    /// among its indexes can leave out its start (`0`) or its end (`int.max`): `m[.., j]`.
    range_index_expr: ?*ast.IndexExpr = null,
    /// The copies of `branch_moves` from when the candidates that are being matched began (`sema_move.beginUndo`).
    move_undo_branch_moves: std.ArrayList(u32) = .empty,
    /// The call that `sema_call.reuseSliceBuffer` turned into an in-place method, for the error of a mismatch
    /// (`sema_func.reportCallFuncMismatch2` names the method that the script wrote).
    reuse_call: ?cy.sema_call.ReuseCall = null,
    /// The arguments of an overloaded call that may not be lent as a span yet (`sema_func.spanArg`). Overload
    /// resolution tries a `[]T`, `Array[T]` or `[N]T` for a `[&]T` parameter only after the candidates that match
    /// without lending. The arguments of a call nested in one of these arguments are not included.
    no_span_args: ?cy.sema_func.CallArgs = null,
    /// Overloaded calls that `sema_func.checkAmbiguousCall` found unambiguous. The key is the call, the function whose
    /// body has it and `ct_block_gen`. A parent call analyzes its arguments again for each candidate, and checking
    /// the nested calls again each time would grow with the power of the nesting depth. The entries are kept only
    /// while an overloaded call is matched (`overload_match_depth`), since elsewhere the same node can be analyzed
    /// with other types (a field default of a template type).
    ambiguity_checked: std.AutoHashMapUnmanaged(cy.sema_func.AmbiguityKey, void) = .empty,
    /// The overload that a nested overloaded call picked (`sema_func.matchFuncSym`), kept like `ambiguity_checked`.
    /// The parent analyzes its arguments again for each candidate. The nested call then tries only the overload that
    /// it picked before. Trying every candidate again grew with the power of the nesting depth (findings N-31).
    overload_picked: std.AutoHashMapUnmanaged(cy.sema_func.OverloadPickKey, cy.sema_func.OverloadPick) = .empty,
    overload_match_depth: u32 = 0,
    /// Set while the exact pass of an overloaded compile-time call is matched (`sema_func.matchFuncSymAll`).
    ct_exact_pass: bool = false,
    /// The argument whose value is not wrapped in an option to fit its parameter (`cte.evalFitTarget`). With it the
    /// exact pass picks `fn f(a str)` over `fn f(a ?str)` for `f('x')` in either declaration order, as at run time.
    ct_exact_arg: ?*ast.Node = null,
    /// Counts the compile-time blocks that were expanded (`ct_inline.pushCtBlock`).
    ct_block_gen: u32 = 0,
    /// The overload that came closest, while it is matched again to report its error (`sema_func.matchFuncSym`). As
    /// when overloads are matched, a lambda argument is not given the form of the parameter
    /// (`sema_func.inferRetForm`). Calls of other functions inside the lambda are not affected.
    rematch_template: ?*cy.sym.FuncTemplate = null,
    /// The contexts of the lambdas inside a lambda (`sema_local.lambdaCtx`), and the result types that
    /// `sema_expr.semaLambdaMultiInferRet` and `semaLambdaInferRetBody` inferred in them. A lambda whose result type
    /// is inferred is checked twice, and the lambdas inside it are checked again in each check. Without the memo the
    /// checks would grow with the power of the nesting depth (findings O-19).
    lambda_ctxs: std.AutoHashMapUnmanaged(cy.sema_local.LambdaCtxKey, u32) = .empty,
    lambda_ctx_next: u32 = 0,
    infer_ret_memo: std.AutoHashMapUnmanaged(u32, *cy.Type) = .empty,
    /// Whether a parameter type is being evaluated with `Infer` for its infer parameters that are not bound yet
    /// (`sema_func.evalParamTypeHint`). Only then is `Infer` taken as the error type of a result: `%E!%T`.
    infer_hint: bool = false,
    /// The constants declared in the blocks being analyzed (`const Words = ...` in a function body), innermost last.
    /// Each is a hidden constant of the module, seen by its name only in its block (`sema_local.lookupLocalConst`).
    local_consts: std.ArrayList(cy.sema_local.LocalConst) = .empty,
    /// The hidden constant of each local `const` declaration. It is made once, even when a template body is analyzed
    /// again.
    local_const_syms: std.AutoHashMapUnmanaged(*ast.Node, *cy.Sym) = .empty,
    /// For the hidden constant of a local `const`, the range (`start` to `end`) of the constants of `local_consts` that
    /// its value sees. These are the constants declared before it (`const Twice = Words * 2`).
    local_const_scope: std.AutoHashMapUnmanaged(*cy.Sym, [2]u32) = .empty,
    seq_flushing: bool = false,

    /// The `s.start(func, {args})` call of a `scope` block that is being analyzed, and its argument literal.
    /// `semaTupleInit` records the borrows of that literal in `scope_start_borrows`. See `sema_stmt.semaScopeStart`.
    scope_start_call: ?*cy.ast.Node = null,
    scope_start_lit: ?*cy.ast.Node = null,
    /// The IR of the literal `scope_start_lit` once it is analyzed (`sema_alias.keepFiberBorrows`).
    scope_start_lit_ir: ?*cy.ir.Expr = null,
    scope_start_borrows: std.ArrayList(cy.sema_stmt.ScopeBorrow) = .empty,
    /// The `scope` blocks whose body is being analyzed, outermost first. `return`, `break` and `continue`
    /// join the blocks they leave (`sema_stmt.semaScopeExitJoin`).
    scope_blocks: std.ArrayList(cy.sema_stmt.OpenScopeBlock) = .empty,
    /// The borrows that the fibers of the open `scope` blocks hold. They end with their block.
    scope_borrows: std.ArrayList(cy.sema_stmt.ScopeBorrow) = .empty,

    /// Cancel pads by the address of the IR node they belong to: a call expr, a `suspend_` stmt or an
    /// `await_` stmt. A pad is a statement list that destructs the locals that are alive at the node and
    /// returns. A fiber that is cancelled while one of its frames is at the node continues there.
    /// See `sema_call.semaCancelPad` and `mir_lower` (its pads).
    cancel_pads: std.AutoHashMapUnmanaged(usize, cy.sema_call.CancelPad) = .empty,
    /// An operand that stayed where it is while a statement was added before it (`SeqEntry.passed`) has got its
    /// consumer. The pads of the calls in the operand are older than the locals of that statement, so the next call
    /// that is built builds the pads of its operands again (`sema_call.semaOperandPads`).
    cancel_pads_passed: bool = false,
    /// The member moves (`move w.a`) by the IR of the moved member. A pad that is built again before the consumer of the
    /// member runs destructs the member (`sema_call.semaPlacePadsBefore`, N-250).
    member_moves: std.AutoHashMapUnmanaged(usize, cy.sema_move.MemberMove) = .empty,
    /// Whether a pad is being analyzed. Its own calls (destructors) get no pad.
    cancel_pad_building: bool = false,
    /// The index of the local that is destructed now, and the proc depth it belongs to. Set while the locals of a
    /// block are destructed from the youngest down (`sema_local.semaDestructBlock2`). The locals from this index up
    /// are destructed or being destructed, so the pad of the destructor call only destructs the older ones.
    cancel_pad_var_end: ?usize = null,
    cancel_pad_var_proc: usize = 0,
    /// The hidden local that holds the value of a `return` while the locals are destructed (`_ret`,
    /// `sema_stmt.semaReturnExpr2`). A pad of such a destructor destructs it too, though it is above the destructed
    /// local (N-65).
    cancel_pad_ret: ?usize = null,
    cancel_pad_ret_proc: usize = 0,
    /// The one local that is destructed now outside of that order (a temporary at the end of a statement, the old
    /// value of an assignment), with its proc depth. The pad of the destructor call leaves it out.
    cancel_pad_skip: ?usize = null,
    cancel_pad_skip_proc: usize = 0,

    /// Main sema block id.
    mainSemaProcId: sema.ProcId,

    /// Builtins is always a fallback module for symbol lookups.
    fallback_modules: std.ArrayList(*cy.Sym),

    /// Syms owned by this chunk. Does not include field syms.
    syms: std.ArrayList(*cy.Sym),

    /// Functions owned by this chunk.
    /// Includes lambdas which are not linked from a named sym.
    funcs: std.ArrayList(*cy.Func),

    /// Lambdas that were checked as the argument of an overload that did not take them
    /// (`sema_local.dropLambdaProc`). They have no body and are not in `funcs`: nothing is generated or looked
    /// up for them. Owned by this chunk like `funcs`, since what was checked with them can still point to them.
    dropped_funcs: std.ArrayList(*cy.Func) = .empty,

    /// Template instances that a carried type of a failed compile expanded and that do not resolve
    /// (`compiler.dropFailedExpansions`). Owned by this chunk like `syms`, and not resolved or generated.
    dropped_syms: std.ArrayList(*cy.Sym) = .empty,

    host_funcs: std.StringHashMapUnmanaged(C.BindFunc),
    fallback_bind_func: ?C.BindFunc = null,
    host_types: std.StringHashMapUnmanaged(C.BindType),
    host_globals: std.StringHashMapUnmanaged(C.BindGlobal),

    /// Run before chunk is destroyed.
    on_destroy: C.ModuleOnDestroyFn = null,

    /// Run after declarations have been loaded.
    on_load: C.ModuleOnLoadFn = null,

    /// Reference the current resolve context.
    resolve_stack: std.ArrayList(sema_resolve.ResolveContext),

    /// The number of contexts of `resolve_stack` that are calls of a compile-time evaluation (`const x = fib(20)`).
    /// They do not count toward the depth limit of template expansions.
    inline_eval_calls: u32 = 0,
    /// The frame address of the outermost of those calls. The stack that the calls use is measured from it.
    inline_eval_stack_base: usize = 0,
    /// Emptied maps and lists of returned calls, reused by the next call. Each call used to allocate its own,
    /// and a debug build records a stack trace for every allocation: `fib(25)` took a minute.
    inline_eval_pool: std.ArrayList(sema_resolve.CtStorage) = .empty,

    has_pending_ct_stmts: bool,
    resolving_ct_stmts: bool,

    ///
    /// Codegen pass
    ///
    proc_stack: std.ArrayList(bc.Proc), // TODO: This isn't needed anymore. `cur_proc` should be enough.
    funcs_debug: std.ArrayList(FuncDebugInfo),
    blocks: std.ArrayList(bc.Block),

    /// Maps ir local to bc reg.
    bc_local_map: std.ArrayList(bc.LocalSlot),

    /// The frame of the debug symbols of a statement of an inlined callee body. Set while the MIR generator emits such
    /// a statement (`mir_bc.Gen.enterSite`).
    mir_inline: ?MirInlineFrame = null,

    relocations: std.ArrayList(bc.Relocation),
    rt_relocations: std.ArrayList(bc.Relocation),

    cur_proc: *bc.Proc,

    // TODO: inline the active `Proc`.
    cur_sema_proc: *sema.Proc,

    temp_access_path: VarAccessPath,

    buf: cy.ByteCodeBuffer,

    /// This chunk's sym.
    sym: *cy.sym.Chunk,

    has_bind_lib: bool,
    bind_lib: ?[]const u8,
    has_extern_func: bool,
    /// Whether `@initBindLib` gave the extern variables of this chunk their addresses. A chunk whose extern functions
    /// are all left for a later call (`waitsForReach` in `builtins/c.zig`) still has its variables bound.
    extern_vars_bound: bool = false,

    has_static_init: bool,

    /// Whether bytecode was generated for this chunk (`codegen.genAll` finished with it in `newChunks`).
    rt_ready: bool,
    /// Whether a program that ran called this chunk's `@init` and bound its extern functions. For a chunk compiled by
    /// `VM.validate` (never run) it stays false, and the next executed program initializes the chunk (F-05).
    rt_inited: bool,

    /// Whether this is a module that a failed compile loaded first. It left the module cache, so the next `use` loads
    /// the module again (`Compiler.carryFailedCompile`).
    evicted: bool = false,

    /// Whether this is the main chunk of a `persist_main` eval or validate. The main chunks of a session are one
    /// module, also when they are compiled under different uris (`cl_vm_validate` compiles as `main`). So a `-` symbol
    /// of an earlier eval is visible, and a type of an earlier eval takes a method (`module.sameModule`).
    session_main: bool = false,

    encoder: cy.ast.Encoder,

    indent: u32,

    /// Fallback for name resolving. Set for the chunk of `cl_find_type` (`Compiler.api_chunk`).
    resolve_name_fn: ?*const fn(c: *Chunk, name: []const u8) ?sema_resolve.NameResult = null,

    reserved_syms: bool = false,

    /// With recovery, `compiler.loadChunk` failed for this chunk: it is parsed or reserved in part. It is not loaded
    /// a second time, which would parse again over the nodes that its symbols and reports point to.
    load_failed: bool = false,

    
    user_data: ?*anyopaque,

    trace_eval_expr_depth: usize = 0,

    pub fn init(self: *Chunk, c: *cy.Compiler, id: ChunkId, srcUri: []const u8, src: ?[]const u8) !void {
        self.* = .{
            .id = id,
            .alloc = c.alloc,
            .compiler = c,
            .heap = &c.heap,
            .sema = &c.sema,
            .cur_sema_proc = undefined,
            .vm = c.vm,
            .src = src orelse "",
            .manage_src = true,
            .ast = undefined,
            .srcUri = srcUri,
            .sym = undefined,
            .parser = undefined,
            .semaProcs = .empty,
            .semaBlocks = .empty,
            .proc_stack = .empty,
            .funcs_debug = .empty,
            .blocks = .empty,
            .varShadowStack = .empty,
            .varStack = .empty,
            .typeStack = .empty,
            .valueStack = .empty,
            .expr_stack = .empty,
            .func_param_stack = .empty,
            .temp_access_path = .{},
            .func_template_param_stack = .empty,
            .ir = undefined,
            .listDataStack = .empty,
            .cur_proc = undefined,
            .buf = cy.ByteCodeBuffer.init(c.alloc, c.vm),
            .curNode = null,
            .cur_cont_expr = null,
            .tempBufU8 = .empty,
            .u16_stack = .empty,
            .mainSemaProcId = cy.NullId,
            .fallback_modules = .empty,
            .has_static_init = false,
            .rt_ready = false,
            .rt_inited = false,
            .encoder = undefined,
            .indent = 0,
            .syms = .empty,
            .funcs = .empty,
            .host_funcs = .empty,
            .host_types = .empty,
            .host_globals = .empty,
            .resolve_stack = .empty,
            .user_data = null,
            .has_bind_lib = false,
            .bind_lib = null,
            .has_pending_ct_stmts = false,
            .resolving_ct_stmts = false,
            .pending_load_src = src == null,
            .loaded = false,
            .importer = null,
            .imports = .empty,
            .has_extern_func = false,
            .bc_local_map = .empty,
            .relocations = .empty,
            .rt_relocations = .empty,
        };
        self.encoder.c = c;
        self.ir.init(c.alloc);
        self.ir.reached_funcs = &c.reached_funcs;
        self.ir.compiler = c;
        self.ir.reached_alloc = c.alloc;
        try self.parser.init(c.alloc);
    }

    // Compile-time values are destructed first since they depend on type syms.
    pub fn deinitCtValues(self: *Chunk) void {
        for (self.syms.items) |sym| {
            cy.sym.deinit_sym_ct_values(self.heap, sym);
        }
        for (self.dropped_syms.items) |sym| {
            cy.sym.deinit_sym_ct_values(self.heap, sym);
        }
        for (self.funcs.items) |func| {
            cy.sym.deinit_func_ct_values(self.heap, func);
        }
        for (self.dropped_funcs.items) |func| {
            cy.sym.deinit_func_ct_values(self.heap, func);
        }
    }

    /// Frees the memory of the work stacks that are empty. Otherwise a chunk whose code is done would keep that memory
    /// until the VM ends (a session keeps the chunk of every eval). Such a chunk is not compiled again except for a
    /// template instance, which allocates again.
    pub fn freeEmptyStacks(self: *Chunk) void {
        inline for (.{
            &self.semaProcs,        &self.semaBlocks,       &self.listDataStack,  &self.typeStack,
            &self.valueStack,       &self.expr_stack,       &self.func_param_stack,
            &self.varStack,         &self.varShadowStack,   &self.resolve_stack,  &self.proc_stack,
            &self.blocks,           &self.bc_local_map,   &self.ir.stmtBlockStack,
            &self.buf.ptr_layout_builder, &self.buf.ptr_entry_builder,
        }) |list| {
            if (list.items.len == 0) list.clearAndFree(self.alloc);
        }
        for (self.inline_eval_pool.items) |*storage| {
            storage.deinit(self.alloc);
        }
        self.inline_eval_pool.clearAndFree(self.alloc);
    }

    pub fn deinit(self: *Chunk) void {
        self.tempBufU8.deinit(self.alloc);
        self.u16_stack.deinit(self.alloc);

        self.semaBlocks.deinit(self.alloc);
        self.local_consts.deinit(self.alloc);
        self.local_const_syms.deinit(self.alloc);
        self.local_const_scope.deinit(self.alloc);

        for (self.semaProcs.items) |*sproc| {
            sproc.deinit(self.alloc);
        }
        self.semaProcs.deinit(self.alloc);

        self.proc_stack.deinit(self.alloc);
        self.funcs_debug.deinit(self.alloc);
        self.blocks.deinit(self.alloc); 

        self.varShadowStack.deinit(self.alloc);
        self.seq_pending.deinit(self.alloc);
        self.place_subst.deinit(self.alloc);
        self.borrow_pending.deinit(self.alloc);
        self.literal_parts.deinit(self.alloc);
        self.borrow_loans.deinit(self.alloc);
        self.borrow_place_targets.deinit(self.alloc);
        self.moved_sites.deinit(self.alloc);
        self.branch_moves.deinit(self.alloc);
        self.opt_chains.deinit(self.alloc);
        self.break_moves.deinit(self.alloc);
        self.moved_breaks.deinit(self.alloc);
        self.try_exits.deinit(self.alloc);
        self.else_stmt_results.deinit(self.alloc);
        self.try_moves.deinit(self.alloc);
        self.move_undo.deinit(self.alloc);
        self.ambiguity_checked.deinit(self.alloc);
        self.overload_picked.deinit(self.alloc);
        self.lambda_ctxs.deinit(self.alloc);
        self.infer_ret_memo.deinit(self.alloc);
        self.call_arg_borrows.deinit(self.alloc);
        self.slot_undo.deinit(self.alloc);
        self.call_marks.deinit(self.alloc);
        self.alias_scope_marks.deinit(self.alloc);
        self.alias_holds.deinit(self.alloc);
        self.alias_pending.deinit(self.alloc);
        self.alias_kept_temps.deinit(self.alloc);
        self.alias_holders.deinit(self.alloc);
        self.alias_hold_slots.deinit(self.alloc);
        self.alias_slot_requests.deinit(self.alloc);
        self.alias_slice_marks.deinit(self.alloc);
        self.alias_created.deinit(self.alloc);
        self.alias_ptr_subst.deinit(self.alloc);
        self.alias_temp_src.deinit(self.alloc);
        self.alias_branch_srcs.deinit(self.alloc);
        self.alias_branch_locals.deinit(self.alloc);
        self.alias_branch_vals.deinit(self.alloc);
        self.alias_branch_lists.deinit(self.alloc);
        self.alias_branch_borrows.deinit(self.alloc);
        self.alias_branch_tags.deinit(self.alloc);
        self.alias_branch_calls.deinit(self.alloc);
        self.alias_branch_values.deinit(self.alloc);
        self.alias_global_branch.deinit(self.alloc);
        self.alias_global_created.deinit(self.alloc);
        self.alias_loop_slices.deinit(self.alloc);
        self.global_take_res.deinit(self.alloc);
        self.global_place_res.deinit(self.alloc);
        self.global_unmarked_res.deinit(self.alloc);
        self.move_undo_branch_moves.deinit(self.alloc);
        self.scope_start_borrows.deinit(self.alloc);
        self.scope_borrows.deinit(self.alloc);
        self.scope_blocks.deinit(self.alloc);
        self.cancel_pads.deinit(self.alloc);
        self.member_moves.deinit(self.alloc);
        self.varStack.deinit(self.alloc);

        self.typeStack.deinit(self.alloc);
        self.valueStack.deinit(self.alloc);
        self.expr_stack.deinit(self.alloc);
        self.func_param_stack.deinit(self.alloc);
        self.func_template_param_stack.deinit(self.alloc);
        self.ir.deinit(self.alloc);
        self.listDataStack.deinit(self.alloc);
        self.resolve_stack.deinit(self.alloc);
        for (self.inline_eval_pool.items) |*storage| {
            storage.deinit(self.alloc);
        }
        self.inline_eval_pool.deinit(self.alloc);

        self.fallback_modules.deinit(self.alloc);
        self.imports.deinit(self.alloc);

        for (self.funcs.items) |func| {
            func.destroy(self.alloc);
        }
        self.funcs.deinit(self.alloc);
        for (self.dropped_funcs.items) |func| {
            func.destroy(self.alloc);
        }
        self.dropped_funcs.deinit(self.alloc);

        self.host_funcs.deinit(self.alloc);
        self.host_types.deinit(self.alloc);
        self.host_globals.deinit(self.alloc);

        // Deinit chunk syms. Any retained values must already be freed in case they need to reference syms.
        for (self.syms.items) |sym| {
            sym.destroy(self.heap, self.alloc);
        }
        self.syms.deinit(self.alloc);
        for (self.dropped_syms.items) |sym| {
            sym.destroy(self.heap, self.alloc);
        }
        self.dropped_syms.deinit(self.alloc);

        self.buf.deinit();

        if (self.bind_lib) |dl_bind| {
            self.alloc.free(dl_bind);
            self.bind_lib = null;
        }

        self.bc_local_map.deinit(self.alloc);
        self.relocations.deinit(self.alloc);
        self.rt_relocations.deinit(self.alloc);

        self.alloc.free(self.srcUri);
        self.parser.deinit();
    }

    pub fn updateAstView(self: *cy.Chunk, view: cy.ast.AstView) void {
        self.ast = view;
    }

    pub fn genBlock(self: *cy.Chunk) *bc.Block {
        return &self.blocks.items[self.blocks.items.len-1];
    }

    pub fn loopBlock(self: *cy.Chunk, start: usize) ?usize {
        var i: usize = self.semaBlocks.items.len;
        while (i > start) {
            i -= 1;
            if (self.semaBlocks.items[i].loop) {
                return i;
            }
        }
        return null;
    }

    pub fn block(self: *cy.Chunk) *sema.Block {
        return &self.semaBlocks.items[self.semaBlocks.items.len-1];
    }

    pub fn proc(self: *cy.Chunk) *sema.Proc {
        return &self.semaProcs.items[self.semaProcs.items.len-1];
    }

    pub fn procBlock(self: *cy.Chunk) *sema.Block {
        return &self.semaBlocks.items[self.proc().block_start];
    }

    pub fn getProcParams(c: *const cy.Chunk, p: *sema.Proc) []const sema.Local {
        return c.varStack.items[p.varStart..p.varStart+p.numParams];
    }

    /// Includes aliases.
    pub fn getProcVars(c: *const cy.Chunk, p: *sema.Proc) []const sema.Local {
        return c.varStack.items[p.varStart+p.numParams..];
    }

    pub inline fn semaBlockDepth(self: *Chunk) u32 {
        return @intCast(self.semaProcs.items.len);
    }

    pub fn get_chunk_by_uri(self: *Chunk, uri: []const u8) !?*cy.Chunk {
        var buf: [1024]u8 = undefined;
        const ruri = try cy.compiler.resolveModuleUriFrom(self, &buf, uri, null);
        return self.compiler.chunk_map.get(ruri);
    }

    /// Returns a builtin module (`c`, `meta`) that the compiler itself needs. A loaded module is found by its name
    /// without calling the host resolver, so the resolver sees only the `use` declarations of the source. Otherwise a
    /// host that allows `math` but not `use c` from its scripts would see this lookup as `main` importing `c`.
    pub fn get_builtin_chunk(self: *Chunk, name: []const u8) !?*cy.Chunk {
        if (self.compiler.chunk_map.get(name)) |chunk| return chunk;
        return self.get_chunk_by_uri(name);
    }

    /// The longest distance of a jump. A jump operand is one `Inst` slot. `jump` · `release` · `release_opt` read it as
    /// i16, `jump_f` · `jump_t` as u16. A body that needs a longer jump is reported as a compile error. Without that
    /// check the distance would trip `@intCast`, or a forward `jump` between 32768 and 65535 would jump backward at
    /// runtime (F-09).
    pub const max_jump: u32 = std.math.maxInt(i16);
    pub const max_cond_jump: u32 = std.math.maxInt(u16);

    pub fn checkJump(self: *Chunk, dist: usize, max: u32, node: ?*ast.Node) !u16 {
        if (dist > max) {
            return self.reportErrorFmt("The function body is too large. A jump can span at most {} bytecode slots. Move part of the body into another function.", &.{v(max)}, node);
        }
        return @intCast(dist);
    }

    pub fn backJump(self: *Chunk, dist: usize, node: ?*ast.Node) !u16 {
        const d = try self.checkJump(dist, max_jump, node);
        return @bitCast(-@as(i16, @intCast(d)));
    }

    pub fn pushEmptyJumpNotCond(self: *Chunk, reg: bc.Reg, node: *ast.Node) !u32 {
        const start: u32 = @intCast(self.buf.ops.items.len);
        try self.pushCode(.jump_f, &.{reg, 0}, node);
        return start;
    }

    /// `jump_t` with the same operand layout as `jump_f`, so `patchJumpNotCondToCurPc` patches both.
    pub fn pushEmptyJumpCond(self: *Chunk, reg: bc.Reg, node: *ast.Node) !u32 {
        const start: u32 = @intCast(self.buf.ops.items.len);
        try self.pushCode(.jump_t, &.{reg, 0}, node);
        return start;
    }

    // A backward `jump` is a checkpoint that can stop the eval (`cl_vm_interrupt`, fuel), so jumps carry a
    // debug sym like other failable insts. `pushEmptyJump` can be patched backward by `continue`.
    pub fn pushJumpBackTo(self: *Chunk, toPc: usize, node: *ast.Node) !void {
        const pc = self.buf.ops.items.len;
        try self.pushFCode(.jump, &.{try self.backJump(pc - toPc, node)}, node);
    }

    pub fn pushEmptyJump(self: *Chunk, node: *ast.Node) !u32 {
        const start: u32 = @intCast(self.buf.ops.items.len);
        try self.pushFCode(.jump, &.{0}, node);
        return start;
    }

    pub fn patchJumpNotCondToCurPc(self: *Chunk, jumpPc: u32, node: ?*ast.Node) !void {
        self.buf.ops.items[jumpPc + 2].val = try self.checkJump(self.buf.ops.items.len - jumpPc, max_cond_jump, node);
    }

    pub fn getMaxUsedRegisters(self: *Chunk) bc.Reg {
        return self.cur_proc.max_regs;
    }

    pub fn unescapeString(self: *Chunk, literal: []const u8) ![]const u8 {
        try self.tempBufU8.resize(self.alloc, literal.len);
        return cy.sema_lit.unescapeString(self.tempBufU8.items, literal, false);
    }

    pub fn appendContextTrace(self: *Chunk, report: *cy.compiler.Report, msg: []const u8, ctx_n: *ast.Node) !*cy.compiler.Report {
        const trace = try self.alloc.create(cy.compiler.Report);
        trace.* = .{
            .type = .context,
            .msg = try self.alloc.dupe(u8, msg),
            .chunk = ctx_n.src(),
            .loc = @intFromPtr(ctx_n),
        };
        report.next = trace;
        return trace;
    }

    pub fn appendErrorTrace(self: *Chunk, report: *cy.compiler.Report) !void {
        var last = report;
        if (self.resolve_stack.items.len > 0) {
            var i: usize = self.resolve_stack.items.len;
            while (i > 0) {
                i -= 1;
                const ctx = self.resolve_stack.items[i];
                const caller = ctx.caller orelse continue;
                // An error that is reported at the caller itself does not repeat it.
                if (traceHas(report, caller)) continue;
                const trace = try self.alloc.create(cy.compiler.Report);
                trace.* = .{
                    .type = .compile_err,
                    .msg = "",
                    .chunk = caller.src(),
                    .loc = @intFromPtr(caller),
                };
                last.next = trace;
                last = trace;
            }
        }
        try self.appendInstanceTrace(report, last);
    }

    fn traceHas(report: *cy.compiler.Report, node: *ast.Node) bool {
        var cur: ?*cy.compiler.Report = report;
        while (cur) |r| : (cur = r.next) {
            if (r.loc == @intFromPtr(node)) return true;
        }
        return false;
    }

    /// Extends the trace of an error in the body of a template instance. It names the instance and where it was asked
    /// for, then the instances that asked for that one. The trace ends at a site that is not in the running compile, as
    /// for instances asked for by the template's own source (core types used by core).
    fn appendInstanceTrace(self: *Chunk, report: *cy.compiler.Report, tail: *cy.compiler.Report) error{OutOfMemory}!void {
        var last = tail;
        var opt_inst = sema_borrow.bodyInstance(self);
        var depth: u32 = 0;
        while (opt_inst) |inst| : (opt_inst = inst.site_parent) {
            const site = inst.siteIn(self.compiler) orelse return;
            // The resolve contexts may already point there (a template expanded as part of a declaration).
            if (traceHas(report, site)) continue;
            depth += 1;
            if (depth > 8) return;
            var buf: std.Io.Writer.Allocating = .init(self.alloc);
            defer buf.deinit();
            const w = &buf.writer;
            // The trace is a hint: a name that fails to print ends it.
            w.writeAll("While specializing `") catch return;
            switch (inst.type) {
                .func => cy.sym.writeFuncName(self.sema, w, inst.data.func.func, .{ .from = self }) catch return,
                .sym => cy.sym.writeSymName(self.sema, w, inst.data.sym.sym, .{ .from = self }) catch return,
            }
            w.writeAll("` here:") catch return;
            last = try self.appendContextTrace(last, buf.written(), site);
        }
    }

    pub fn reportError(self: *Chunk, msg: []const u8, opt_node: ?*ast.Node) error{OutOfMemory, CompileError} {
        const id = try self.addReport(msg, opt_node);
        try self.appendErrorTrace(&self.compiler.reports.items[id]);
        return error.CompileError;
    }

    pub fn addReport(self: *Chunk, msg: []const u8, opt_node: ?*ast.Node) !usize {
        var chunk_id: u32 = undefined;
        if (opt_node) |node| {
            chunk_id = node.src();
        } else {
            // Reports from module loading arrive before any resolve context exists.
            if (self.resolve_stack.items.len > 0) {
                const ctx = sema_resolve.getResolveContext(self);
                chunk_id = ctx.chunk.id;
            } else {
                chunk_id = self.id;
            }
        }
        return self.compiler.addReport(.compile_err, msg, chunk_id, @intFromPtr(opt_node));
    }

    /// The source text of `node`, read from the chunk that the node belongs to. The body of a template from another
    /// module is checked with the chunk of the caller, so `self.ast` is not always the source of the node.
    pub fn nodeString(self: *Chunk, node: *ast.Node) []const u8 {
        return self.compiler.chunks.items[node.src()].ast.nodeString(node);
    }

    pub fn reportErrorFmt(self: *Chunk, format: []const u8, args: []const fmt.FmtValue, opt_node: ?*ast.Node) error{CompileError, OutOfMemory, FormatError, WriteFailed} {
        const id = try self.addReportFmt(format, args, opt_node);
        try self.appendErrorTrace(&self.compiler.reports.items[id]);
        return error.CompileError;
    }

    /// `reportErrorFmt` with the edit that fixes the error. `fix.text` is copied. A fix is dropped when it has no
    /// position, when its range is reversed or when the range ends after the source. An empty range inserts `fix.text`.
    pub fn reportErrorFix(self: *Chunk, format: []const u8, args: []const fmt.FmtValue, node: *ast.Node, fix: cy.compiler.ReportFix) error{CompileError, OutOfMemory, FormatError, WriteFailed} {
        const id = try self.addReportFmt(format, args, node);
        const src_len = self.compiler.chunks.items[node.src()].src.len;
        if (fix.pos != cy.NullId and fix.pos <= fix.end_pos and fix.end_pos <= src_len) {
            self.compiler.reports.items[id].fix = .{
                .pos = fix.pos,
                .end_pos = fix.end_pos,
                .text = try self.alloc.dupe(u8, fix.text),
                .title = try self.alloc.dupe(u8, fix.title),
            };
        }
        try self.appendErrorTrace(&self.compiler.reports.items[id]);
        return error.CompileError;
    }

    pub fn addReportFmt(self: *Chunk, format: []const u8, args: []const fmt.FmtValue, opt_node: ?*ast.Node) !usize {
        var chunk_id: u32 = undefined;
        if (opt_node) |node| {
            chunk_id = node.src();
        } else {
            if (self.resolve_stack.items.len > 0) {
                const ctx = sema_resolve.getResolveContext(self);
                chunk_id = ctx.chunk.id;
            } else {
                chunk_id = self.id;
            }
        }
        return self.compiler.addReportFmt(.compile_err, format, args, chunk_id, @intFromPtr(opt_node));
    }

    /// An optional debug sym is only included in Trace builds.
    pub fn pushOptionalDebugSym(c: *Chunk, node: *ast.Node) !void {
        if (cy.Trace or c.compiler.vm.config.gen_all_debug_syms) {
            try c.pushFailableDebugSym(node);
        }
    }

    pub fn pushFailableDebugSym(self: *Chunk, node: *ast.Node) !void {
        var loc = node.pos();
        var frame = self.cur_proc.id;
        if (self.mir_inline) |f| {
            // The trace expands an inline site into a callee and a caller frame. Generated code without a callee
            // source pos is shown like a hidden function.
            frame = f.frame_id;
            if (node.src() != f.src_chunk) loc = cy.NullId;
        }
        try self.buf.pushFailableDebugSym(
            self.buf.ops.items.len, self.cur_proc.chunk_id, loc, frame,
        );
    }

    pub fn fmtExtraDesc(self: *Chunk, comptime format: []const u8, vals: anytype) !u32 {
        // Behind a comptime flag since it's doing allocation.
        if (cy.Trace) {
            const idx = self.buf.instDescExtras.items.len;
            const text = try self.alloc.print(format, vals);
            try self.buf.instDescExtras.append(self.alloc, .{
                .text = text,
            });
            return @intCast(idx);
        } else {
            return cy.NullId;
        }
    }

    /// An instruction that can fail (can throw or panic).
    pub fn pushFCode(c: *Chunk, code: cy.OpCode, args: []const u16, node: *ast.Node) !void {
        log.tracev("pushFCode: {s} {}", .{@tagName(code), c.buf.ops.items.len});
        try c.pushFailableDebugSym(node);
        try c.buf.pushOpSlice(code, args);
        if (cy.Trace) {
            const exp = cy.bytecode.getInstLenAt(c.buf.ops.items.ptr + c.buf.ops.items.len - 1 - args.len) - 1;
            if (args.len != exp) {
                std.debug.panic("Expected {} operands for {}, found {}.", .{exp, code, args.len});
            }
        }
    }

    pub fn pushCode(c: *Chunk, code: cy.OpCode, args: []const u16, node: *ast.Node) !void {
        log.tracev("pushCode: {s} {}", .{@tagName(code), c.buf.ops.items.len});
        try c.pushOptionalDebugSym(node);
        try c.buf.pushOpSlice(code, args);
        if (cy.Trace) {
            const exp = cy.bytecode.getInstLenAt(c.buf.ops.items.ptr + c.buf.ops.items.len - 1 - args.len) - 1;
            if (args.len != exp) {
                std.debug.panic("Expected {} operands for {}, found {}.", .{exp, code, args.len});
            }
        }
    }

    pub fn pushCodeExt(c: *Chunk, code: cy.OpCode, args: []const u16, operands: usize, node: *ast.Node) !void {
        return c.pushCodeExt2(code, false, args, operands, node);
    }

    /// `pushCodeExt` for an instruction that can fail.
    pub fn pushFCodeExt(c: *Chunk, code: cy.OpCode, args: []const u16, operands: usize, node: *ast.Node) !void {
        return c.pushCodeExt2(code, true, args, operands, node);
    }

    fn pushCodeExt2(c: *Chunk, code: cy.OpCode, failable: bool, args: []const u16, operands: usize, node: *ast.Node) !void {
        log.tracev("pushCode: {s} {}", .{@tagName(code), c.buf.ops.items.len});
        if (failable) {
            try c.pushFailableDebugSym(node);
        } else {
            try c.pushOptionalDebugSym(node);
        }
        try c.buf.pushOpSlice(code, args);
        _ = try c.buf.reserveData(operands);
        if (cy.Trace) {
            const exp = cy.bytecode.getInstLenAt(c.buf.ops.items.ptr + c.buf.ops.items.len - 1 - args.len - operands) - 1;
            if (args.len + operands != exp) {
                std.debug.panic("Expected {} operands for {}, found {}.", .{exp, code, args.len + operands});
            }
        }
    }

    pub fn pushCodeBytes(c: *Chunk, bytes: []const u8) !void {
        try c.buf.pushOperands(bytes);
    }

    pub fn findResolvedType(c: *cy.Chunk, spec: []const u8, node: *ast.Node) !?*cy.Type {
        const type_ = (try c.vm.findType(spec)) orelse {
            return null;
        };
        try cy.sema_type.ensure_resolved_type(c, type_, node);
        return type_;
    }

    pub const createTypeSym = cy.sym.createTypeSym;
    pub const createTypeAlias = cy.sym.createTypeAlias;
    pub const createTypeConst = cy.sym.createTypeConst;
    pub const createFuncSym = cy.sym.createFuncSym;
    pub const createFunc = cy.sym.createFunc;
    pub const createConst = cy.sym.createConst;
    pub const createField = cy.sym.createField;
    pub const createHostVar = cy.sym.createHostVar;
    pub const createUserVar = cy.sym.createUserVar;
    pub const createEnumCase = cy.sym.createEnumCase;
    pub const createChoiceCase = cy.sym.createChoiceCase;
    pub const createUnionCase = cy.sym.createUnionCase;
    pub const createFuncTemplate = cy.sym.createFuncTemplate;
    pub const createChunkSym = cy.sym.createChunkSym;
    pub const createUseAlias = cy.sym.createUseAlias;
    pub const createTemplate = cy.sym.createTemplate;
    pub const createVariantMember = cy.sym.createVariantMember;
    pub const createVariantFunc = cy.sym.createVariantFunc;
    pub const createExternVar = cy.sym.createExternVar;
    pub const getSymValueType = cy.sym.getSymValueType;

    pub const declareEnumCase = cy.module.declareEnumCase;
    pub const declareChoiceCase = cy.module.declareChoiceCase;
    pub const declareUnionCase = cy.module.declareUnionCase;
    pub const declareField = cy.module.declareField;
    pub const accessResolvedSym = cy.module.accessResolvedSym;
    pub const accessResolvedSymOrFail = cy.module.accessResolvedSymOrFail;
    pub const appendFunc = cy.module.appendFunc;
    pub const addUserLambda = cy.module.addUserLambda;
    pub const reserveTypeSym = cy.module.reserveTypeSym;
    pub const reserveTypeAlias = cy.module.reserveTypeAlias;
    pub const reserve_type_const = cy.module.reserve_type_const;
    pub const reserveFunc = cy.module.reserveFunc;
    pub const reserveUserFunc = cy.module.reserveUserFunc;
    pub const reserveTemplate = cy.module.reserveTemplate;
    pub const reserveTraitFunc = cy.module.reserveTraitFunc;
    pub const reserveConst = cy.module.reserveConst;
    pub const reserveFuncTemplateSym = cy.module.reserveFuncTemplateSym;
    pub const reserveUseAlias = cy.module.reserveUseAlias;
    pub const reserveVariantMember = cy.module.reserveVariantMember;
    pub const reserveVariantFunc = cy.module.reserveVariantFunc;
    pub const reserveUserVar = cy.module.reserveUserVar;
    pub const reserveHostVar = cy.module.reserveHostVar;
    pub const reserveExternVar = cy.module.reserveExternVar;
    pub const resolveFunc = cy.module.resolveFunc;
    pub const resolveHostFunc = cy.module.resolveHostFunc;
    pub const resolveUserFunc = cy.module.resolveUserFunc;
    pub const resolveUserLambda = cy.module.resolveUserLambda;
    pub const resolveFuncInfo = cy.module.resolveFuncInfo;
    pub const resolveHostConstEvalFunc = cy.module.resolveHostConstEvalFunc;
    pub const resolveHostBuiltinFunc = cy.module.resolveHostBuiltinFunc;
    pub const resolveHostVar = cy.module.resolveHostVar;
    pub const resolveUserVarType = cy.module.resolveUserVarType;
    pub const checkResolvedSymIsDistinct = cy.module.checkResolvedSymIsDistinct;
    pub const getResolvedSym = cy.module.getResolvedSym;
    pub const getResolvedSymOrFail = cy.module.getResolvedSymOrFail;

    pub const semaInitExpr = sema_init.semaInitExpr;
    pub const semaObjectInit2 = sema_init.semaObjectInit2;
    pub const semaInitStruct = sema_init.semaInitStruct;
    pub const semaInitFixedArray = sema_init.semaInitVector;
    pub const semaTupleInit = sema_init.semaTupleInit;
    pub const semaPtrOrType = sema_expr.semaPtrOrType;
    pub const semaRefOrType = sema_expr.semaRefOrType;
    pub const semaBorrowOrType = sema_expr.semaBorrowOrType;
    pub const semaBinExpr = sema_expr.semaBinExpr;
    pub const semaUnExpr = sema_expr.semaUnExpr;
    pub const semaIsError = sema_expr.semaIsError;
    pub const semaIsNone = sema_expr.semaIsNone;
    pub const semaIsZero = sema_expr.semaIsZero;
    pub const semaConst = sema_lit.semaConst;
    pub const semaConst8 = sema_lit.semaConst8;
    pub const semaConst16 = sema_lit.semaConst16;
    pub const semaConst32 = sema_lit.semaConst32;
    pub const semaNone = sema_expr.semaNone;
    pub const semaFalse = sema_lit.semaFalse;
    pub const semaString = sema_lit.semaString;
    pub const semaStringTarget = sema_lit.semaStringTarget;
    pub const semaRawString = sema_lit.semaRawString;
    pub const semaRawStringAs = sema_lit.semaRawStringAs;
    pub const semaStringAs = sema_lit.semaStringAs;
    pub const semaTrue = sema_lit.semaTrue;
    pub const semaVoid = sema_lit.semaVoid;
    pub const semaExprOrOpAssignBinExpr = sema_expr.semaExprOrOpAssignBinExpr;
    pub const semaExprSkipSym = sema_expr.semaExprSkipSym;
    pub const semaExpr = sema_expr.semaExpr;
    pub const semaExprHint = sema_expr.semaExprHint;
    pub const semaExprCstr = sema_expr.semaExprCstr;
    pub const semaExprNoCheck = sema_expr.semaExprNoCheck;
    pub const semaExprTarget = sema_expr.semaExprTarget;
    pub const semaCallExpr = sema_call.semaCallExpr;
    pub const semaCallValue = sema_call.semaCallValue;
    pub const semaCallUnion = sema_call.semaCallUnion;
    pub const semaCallPtr = sema_call.semaCallPtr;
    pub const semaCallFunc = sema_call.semaCallFunc;
    pub const semaCallFunc2 = sema_call.semaCallFunc2;
    pub const semaCallFuncResult = sema_call.semaCallFuncResult;
    pub const semaCallFuncSym = sema_call.semaCallFuncSym;
    pub const semaCallFuncSym1 = sema_call.semaCallFuncSym1;
    pub const semaCallFuncSym2 = sema_call.semaCallFuncSym2;
    pub const semaCallFuncSymRec = sema_call.semaCallFuncSymRec;
    pub const semaCallFuncSymRec2 = sema_call.semaCallFuncSymRec2;
    // pub const semaCallGenericFunc = sema.semaCallGenericFunc;
    // pub const semaCallGenericFuncRec = sema.semaCallGenericFuncRec;

    pub const sema_expr_cstr_template = sema_expr.sema_expr_cstr_template;
};

const FuncDebugInfo = struct {
    func: ?*cy.Func,

    name: []const u8,
    src_chunk: u32,
};

test "chunk internals." {
}


pub const TypeDepNode = struct {
    visited: bool,
    hasCircularDep: bool,
    hasUnsupported: bool,
};

pub const ListData = union {
    pc: u32,
    node: ?*ast.Node,
    constIdx: u16,
    jumpToEndPc: u32,
};

/// The option of a `?.` chain. A hidden local holds the option (`is_ptr` false), or its address when the option is read
/// in place (`is_ptr` true). `owner` is the local that the payload belongs to. `opt` is the source of the option.
pub const OptChainFrame = struct {
    opt: *cy.ast.Node,
    id: u32,
    is_ptr: bool,
    owner: ?u32,
};

/// The frame of an inlined callee body that the MIR generator emits (`Chunk.mir_inline`).
pub const MirInlineFrame = struct {
    /// Index in `Chunk.funcs_debug`.
    frame_id: u32,
    /// The callee's source chunk.
    src_chunk: u32,
};
