const std = @import("std");
const stdx = @import("stdx");
const t = stdx.testing;
const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;
const sema = @This();
const sema_func = cy.sema_func;

/// TODO: Move use sites to sema_func.
const Argument = cy.sema_func.Argument;

const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;

const TypeId = cy.types.TypeId;
const Sym = cy.Sym;
const Value = cy.Value;
const TypeValue = cy.TypeValue;

const log = cy.log.scoped(.sema);

const sema_stmt = cy.sema_stmt;
const sema_local = cy.sema_local;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_access = cy.sema_access;
const sema_resolve = cy.sema_resolve;
const sema_move = cy.sema_move;
const sema_borrow = cy.sema_borrow;
const sema_type = cy.sema_type;

pub const LocalId = u32;

pub const LocalVarType = enum(u8) {
    /// Local var or param.
    local, 

    /// Marked dead.
    dead,
};

const LocalVarS = struct {
    /// Id emitted in IR code. Starts from 0 after params in the current block.
    /// Aliases do not have an id.
    id: u8,

    isParam: bool,

    /// For a parameter, whether the body assigns it or takes `&&p` (`sema_alias.keptParam`), once it is asked.
    rebound: enum(u2) { unknown, no, yes } = .unknown,

    /// If declaration has an initializer.
    hasInit: bool,

    /// If var is hidden, user code cannot reference it.
    hidden: bool,

    /// A parameter that the caller lends (`sema_local.lendParams`). The function does not destruct it and copies it
    /// where it keeps it. A `move` of it moves a copy (`sema_move.semaMove`).
    lent: bool = false,

    /// For persisted REPL locals.
    allow_redeclare: bool = false,

    /// For locals this points to a ir.DeclareLocal.
    /// This is NullId for params.
    declIrStart: *ir.Stmt,

    /// The initializer of a `x := expr` declaration. Error hints use it to tell where a value came from.
    init_node: ?*ast.Node = null,

    /// For a hidden local that holds the value of an `if` or `switch` expression or of `?else` · `!else`: the borrows
    /// that its branches wrote, as a range of `Chunk.alias_created` (`sema_alias.noteBranchResult`). Any other local has
    /// an empty range.
    branch_created: [2]u32 = .{ 0, 0 },
};

const LifetimeKind = enum(u2) {
    block,

    /// A temporary: a hidden local that holds a value, such as the result of a call. A borrow of it cannot be kept in a
    /// local that the source declares.
    temp,

    /// Continues to live beyond after function returns.
    inout,
};

/// The limit on the depth of sema's recursion over expressions and statements (findings N-21). Sema recurses into
/// every operand, argument and body. One level of a call takes about 85 KiB of native stack in a Debug build and about
/// 25 KiB in a ReleaseSafe build. Without the limit a deeply nested or long chained expression would overflow the
/// stack and crash the host with no output. The limit is the same in every build mode, so a script that compiles
/// in one mode compiles in another. `build.zig` gives the executables a 64 MiB main stack so that this depth fits in
/// Debug.
pub const max_nest = 256;

/// Counts one level of sema's recursion (`Compiler.sema_nest`). After this succeeds, the caller undoes it with
/// `defer c.compiler.sema_nest -= 1`.
pub fn enterNest(c: *cy.Chunk, node: *ast.Node) !void {
    if (c.compiler.sema_nest >= max_nest) {
        return c.reportErrorFmt("The code nests too deeply. Expressions and statements can nest at most {} levels. Move inner parts into local variables or functions.", &.{v(@as(u32, max_nest))}, node);
    }
    c.compiler.sema_nest += 1;
}

/// Packed into two bytes to keep `Local` small (`sema internals.` test). The nesting limit (`max_nest`) bounds the
/// block depth. An `if` expression opens two blocks a level, so the depth stays under about 512.
pub const Lifetime = packed struct(u16) {
    kind: LifetimeKind,

    /// Relevant when `kind == .block`.
    block_depth: u14 = 0,

    pub fn initTemp() Lifetime {
        return .{
            .kind = .temp,
        };
    }

    pub fn initBlock(depth: u14) Lifetime {
        return .{
            .kind = .block,
            .block_depth = depth,
        };
    }
};

pub const BorrowOwner = struct {
    owner: LocalId,
    ex: bool,
    /// The part of the value can point into `owner` itself, not only into the owner at its root. `owner` is then a
    /// local that holds borrows (`&w.x` of `w := W{q: &z}`). See `sema_borrow.valuePlaceFree`.
    place: bool = false,
    /// With `place`, the part is a copy of a value read from or through `owner` (`h`, `h.b`). It points where the
    /// borrows of `owner` point, not into `owner`.
    place_copy: bool = false,
    /// In a `scope` function, the reference other than the `scope` parameter that the part borrows through
    /// (`sema_alias.valueDeep`). The function cannot return a borrow of a place behind this reference.
    deep: ?*ir.Expr = null,
};

/// `target` is a local that the borrows of places held by `local` can point into (`Local.borrow_places`). When `target`
/// is `cy.NullId`, they can point into any local (`&&h` was taken).
pub const BorrowPlace = struct {
    local: LocalId,
    target: LocalId,
};

pub const BorrowLoan = struct {
    local: LocalId,
    owner: LocalId,
    ex: bool,
};

pub const borrow_field_unknown: u16 = 0xffff;
pub const borrow_field_whole: u16 = 0xfffe;

/// Represents a variable or alias in a block.
/// Local variables are given reserved registers on the stack frame.
/// Captured variables have box values at runtime.
/// TODO: This should be SemaVar since it includes all vars not just locals.
pub const Local = struct {
    type: LocalVarType,

    decl_t: *cy.Type,

    lifetime: Lifetime,

    /// If this is an owning local, track the borrows stored in other locals for the exclusivity check.
    /// Only borrows that live in a local count. A borrow passed as an argument ends with its statement.
    /// See `docs/decisions/project_borrow_model.md`.
    active_borrows: u8,
    active_ex_borrows: u8,

    /// Local register offset assigned to this var.
    /// Locals are relative to the stack frame's start position.
    local: u8 = undefined,

    /// Contains active fields in `proc.var_active_struct_fields`.
    has_inactive_struct_fields: bool = false,

    /// The local was declared `var x T = undef` with a type that needs cleanup and has been given no value since. It is
    /// dead, because it holds no value to destruct. The first assignment gives it a value. Taking its address (`*x`, an
    /// in-place write) counts as giving it a value (N-120).
    undef_init: bool = false,

    /// The capture of `for xs |x|` that copies an element of a list. Assigning a field of the capture is an error,
    /// because the element would not change. `|&&x|` changes the element in place (N-123).
    elem_copy: bool = false,

    /// If this local holds a borrow, the owning local it borrows from (`cy.NullId` otherwise).
    /// Set by `bindBorrowLocal`, released by `popLocals2` and on reassignment.
    parent_local: LocalId,
    /// Whether the borrow held by this local is exclusive (`&&T`).
    ex_borrow: bool = false,
    /// The borrow container that the borrow of this local was read through (`p := &&h` of `h := Holder{r: &&f}`), or
    /// `cy.NullId`. The local cannot outlive that container (`checkViaOutlives`).
    borrow_via: LocalId = cy.NullId,
    /// Whether the value of this local can hold a borrow that points into a local that holds borrows itself
    /// (`h := H{b: &w.x}`, `h.b = &w.x`). That can be this local (`h.b = &h.x`). It is also true when this is unknown
    /// (`&&h` was taken). Only then a copy of a borrow that is read out of the local (`h.b`) has to stay inside the
    /// local (`sema_borrow.copyOutOf`). `Chunk.borrow_place_targets` has the locals that those borrows point into.
    borrow_places: bool = false,
    /// The first local of the copies of one borrow (`r2 := r`), or `cy.NullId` for a borrow that is not a copy.
    borrow_alias: LocalId = cy.NullId,
    /// The field of the owner that the borrow of this local points into, `borrow_field_whole` or
    /// `borrow_field_unknown`. An exclusive use of one field does not conflict with a borrow into another field.
    borrow_field: u16 = borrow_field_unknown,
    /// Whether the borrow of this local points to the place of the owner or of one of its fields (`&x`, `&x.a.b`),
    /// not into a buffer that the owner manages (`&x.xs[0]`). The place stays when its value is replaced.
    borrow_inline: bool = false,
    /// The name of a `scope |s|:` block. Only `s.start` on this name takes borrows (`semaScopeStart`).
    scope_block: bool = false,
    /// The borrow of this local ended after the last statement of its block that names it (`endBorrowsAfter`).
    /// The local is not used again.
    borrow_ended: bool = false,
    /// In a `scope` function, the borrow of this local goes through a reference other than the `scope` parameter
    /// (`sema_alias.valueDeep`). The function cannot return this borrow, or a value read from or through it.
    borrow_deep: bool = false,
    /// Set on a hidden local that holds the result of a branch expression, once a read has moved the value out of it
    /// (`sema_expr.takeHiddenResult`). While that read is pending, `sema_move.seqHold` can keep the value in this local
    /// instead of a second one.
    branch_result: bool = false,
    /// Set on a hidden local that holds a managed operand until its consumer takes the value (`sema_move.seqHold`): a
    /// `_seq` that owns the value, or a branch result that is kept in its local. The local is dead once the consumer is
    /// built, but it holds the value until the consumer runs (`sema_call.semaPlacePads`).
    seq_owned: bool = false,

    stack_idx: u32,

    inner: union {
        local: LocalVarS,
        unDefined: void,
    } = .{ .unDefined = {} },

    nameLen: u16,
    namePtr: [*]const u8,

    pub fn name(self: Local) []const u8 {
        return self.namePtr[0..self.nameLen];
    }

    pub inline fn isCapturable(self: Local) bool {
        return self.type == .local;
    }
};

const VarCacheEntryKind = enum {
    local,
    capture,
};

const VarCacheEntry = struct {
    type: VarCacheEntryKind,
    data: union {
        local: struct {
            varId: LocalId,
            blockId: BlockId,
        },
        // Index to Proc.captures.
        capture: u32,
    },
};

pub const VarShadow = extern struct {
    namePtr: [*]const u8,
    nameLen: u32,
    varId: LocalId,
    blockId: BlockId,
};

pub const NameVar = extern struct {
    namePtr: [*]const u8,
    nameLen: u32,
    varId: LocalId,
};

pub const VarAndType = struct {
    id: LocalId,
    vtype: TypeId,
};

pub const BlockId = u32;

pub const Block = struct {
    /// Start of local vars in this sub-block in `varStack`.
    varStart: u32,

    /// Start of shadowed vars from the previous sub-block in `varShadowStack`.
    varShadowStart: u32,

    /// Node that began the sub-block.
    node: *ast.Node,

    /// Whether execution can reach the end.
    /// If a return statement was generated, this would be set to false.
    endReachable: bool = true,

    /// Whether this is a loop block.
    loop: bool,

    pre_continue_block: u32 = cy.NullId,

    /// The `else |err|:` block of `for`. The iterator failed, so `continue` cannot ask it again.
    for_else: bool = false,

    /// Whether the body of the loop has a `break` statement. A `break` after a move of an outer local is not counted
    /// here but noted in `Chunk.moved_breaks`.
    loop_has_break: bool,

    /// The borrow capture of a `switch` case, until its statements are analyzed (`sema_stmt.addCaptureEnd`).
    end_capture: LocalId = cy.NullId,

    /// Whether a local of an outer block can be moved here (`canMoveAcross`).
    move_branch: MoveBranch = .none,

    /// The block of the expression of `type.of`, which is checked and never runs.
    type_of: bool = false,

    /// The length of `Chunk.branch_moves` where the block began. The later entries are moves of outer locals that are
    /// made in this block, or that come from a statement of the block that joined its branches.
    moves_start: u32 = 0,

    /// For a loop block: the block that wraps the loop statement (`pushLoopWrap`).
    loop_wrap: u32 = cy.NullId,

    /// For the wrap block of a loop. `moved_breaks_start` is where the `break` statements that left the loop after the
    /// body moved outer locals start in `Chunk.moved_breaks`. `break_moves_start` is where those locals start in
    /// `Chunk.break_moves`.
    moved_breaks_start: u32 = 0,
    break_moves_start: u32 = 0,

    pub fn init(node: *ast.Node, varStart: usize, varShadowStart: usize) Block {
        return .{
            .node = node,
            .varStart = @intCast(varStart),
            .varShadowStart = @intCast(varShadowStart),
            .loop = false,
            .loop_has_break = false,
        };
    }
};

pub const ProcId = u32;

/// A jump out of a block, with the outer locals that the block moved before it: a `break` that left a loop
/// (`semaMovedBreak`), or a failing `!` that left the body of a `try` or `scope` statement (`semaTryExit`).
pub const MovedBreak = struct {
    /// An empty block before the jump. It is filled with the destructors of the locals that the other such jumps out
    /// of the block moved and this one did not (`popLoopWrap`, `sema_try_stmt`, `sema_scope_stmt`).
    slot: *ir.Stmt,
    /// The locals that were moved before this jump: a range of `Chunk.break_moves` for a `break`, and of
    /// `Chunk.try_moves` for a failing `!`.
    start: u32,
    end: u32,
};

pub const MoveBranch = enum(u8) {
    none,
    /// The body of a branch of an `if` statement, or its outer block while the `else` statements are checked.
    branch,
    /// The outer block of an `if` statement, between its branches and the block of the local.
    if_outer,
    /// The outer block of an `if` statement while its first condition is checked. The condition always runs, so a move
    /// in it is a move in the block of the statement (`moveBlock`).
    if_cond,
    /// The outer block of an `if` statement while the condition of an `else` branch is checked. The condition runs
    /// only when the branches before it did not. No outer local can move in it, not even in a branch of an `if`
    /// expression in the condition.
    else_cond,
    /// A block whose statements run in order: a `begin:` block, or a block of a loop statement. A move of an outer
    /// local in such a block counts as a move of the surrounding block. A loop checks where the move can go
    /// (`checkLoopMoves`).
    plain,
};

/// Lowering target of a `try` block. See `sema_try_stmt`.
pub const TryCtx = struct {
    /// Sema block of the `try` body. `!` breaks out of it on failure.
    body_block: BlockId,
    /// Hidden `error` local that carries the failure to the `else` block.
    err_local: LocalId,
    /// The union of the error types of the `!`s in the body. This is the type of the capture of `else |err|`. It is
    /// `null` before the first `!`, and `error` once one of them is an open result.
    err_t: ?*cy.Type = null,
    /// The return type of the function, for the body of a `scope` block whose error leaves a function that returns
    /// `E!T`. A failing `!` is checked against it at the `!` itself, not at the end of the block.
    check_ret: ?*cy.Type = null,
};

pub const CaptureInfo = struct {
    parent_var_idx: u32,
    /// The type of the capture slot. This is the type of the local, or `^T` for a copy.
    val_t: *cy.Type,
    /// The lambda keeps a copy of a local that is not a reference. The slot holds a new `^T` of the value that is made
    /// when the lambda is created (`popLambdaProc`). A use in the lambda reads through that `^T` (`semaCaptured`).
    copy: bool = false,
    /// The borrow counts that the captured local had before the lambda. The borrows of the copy in the lambda are
    /// counted on the captured local (`semaCaptured`), so the counts of the local itself are set aside here until the
    /// lambda ends.
    outer_borrows: u8 = 0,
    outer_ex_borrows: u8 = 0,
    borrows_set_aside: bool = false,
};

/// Container for main, fiber, function, and lambda blocks.
pub const Proc = struct {
    /// `varStack[varStart]` is the start of params.
    numParams: u8,

    /// The last cancel pad of this proc and the hash of the locals it destructs (`semaCancelPad`).
    cancel_pad: ?*ir.Stmt = null,
    cancel_pad_sig: u64 = 0,

    /// Captured vars. 
    captures: std.ArrayList(CaptureInfo),

    /// The lengths of `ir.Buffer.local_writes` and `borrow_roots` when the proc started. Their entries name IR ids of
    /// this proc, so they end with it.
    local_writes_start: usize = 0,
    borrow_roots_start: usize = 0,

    /// `ir.Buffer.lent` and `lent_write` of the proc around this one, restored when it ends (`dropProcBorrows`).
    saved_lent: ir.LentSet = .empty,
    saved_lent_write: ?*ast.Node = null,

    /// Maps a name to a var.
    /// This is updated as blocks declare their own locals and restored
    /// when blocks end.
    /// This can be deinited after ending the sema block.
    /// TODO: Move to chunk level.
    var_cache_entries: std.StringHashMapUnmanaged(VarCacheEntry),

    /// Maps a var to its active fields.
    /// Intentionally separated from any future var field states so it can be hashed against PartialStructLayout.
    var_active_struct_fields: std.AutoHashMapUnmanaged(LocalId, []bool),

    /// Start of `semaBlocks` stack.
    block_start: BlockId,

    /// Current sub block depth.
    block_depth: u32,

    /// Main block if `NullId`.
    func: ?*cy.Func,

    /// Whether this block belongs to a static function.
    isStaticFuncBlock: bool,

    /// Whether this is a method block.
    isMethodBlock: bool = false,
    /// The local `self` of a method that a type got from a default method of a trait, which views the hidden receiver
    /// `$self` (`sema_local.pushDefaultMethodParamVars`). What it borrows is what the receiver borrows (N-335).
    default_self: LocalId = cy.NullId,

    /// All locals currently alive in this block.
    /// Every local above the current sub-block is included.
    varStart: u32,

    global_init: bool,

    /// The global whose initializer is being analyzed. Its calls are recorded for `global_init.check`.
    global_init_var: ?*cy.sym.UserVar = null,

    /// Innermost enclosing `try` block of this proc. `!` inside it jumps to the `else` block
    /// instead of returning or panicking. A lambda starts a new proc, so it does not inherit it.
    try_ctx: ?TryCtx = null,

    /// For a lambda that infers its return type from its body (`sema_expr.semaLambdaInferRetBody`). An early exit
    /// before the return type is settled is noted here instead of generated, and the body is checked again.
    /// `infer_ret_open` means that the lambda has a signature, but a `!` can still make its return type a `!T`.
    infer_ret_bang: bool = false,
    infer_ret_return: bool = false,
    infer_ret_open: bool = false,
    /// For a lambda with a block that infers its return type (`sema_expr.semaLambdaMultiInferRet`). The first check
    /// notes the type of each `return` value in `infer_ret_t` (`sema_stmt.noteInferRetValue`). `infer_ret_none` is set
    /// by a `return none`, and `infer_ret_untyped` by another value that has no type without a target (`{...}`,
    /// `.name`).
    infer_ret_block: bool = false,
    infer_ret_t: ?*cy.Type = null,
    infer_ret_none: bool = false,
    infer_ret_untyped: bool = false,

    /// Set for an inferred lambda that is the argument of an overload (`sema_expr.semaLambdaMulti`, `|x| expr`).
    /// A `return` whose expression does not fit the return type sets the flag to false instead of reporting the
    /// mismatch. So does a `!` that the return type cannot pass on (`sema_stmt.semaPropagateError`).
    soft_ret_fits: ?*bool = null,

    /// The context that a lambda is checked in (`sema_local.setLambdaCtx`), 0 for a proc that is not a lambda.
    /// `lambda_at` is where in the resolve contexts the lambda was pushed.
    lambda_ctx: u32 = 0,
    lambda_at: cy.sema_local.LambdaAt = .{},
    /// The signature and the form that `setLambdaCtx` was given. The body of the lambda is checked with them, also
    /// while a lambda that infers its result type has no signature yet (`sema_func.bodyId`).
    lambda_sig: ?*FuncSig = null,
    lambda_form: u8 = 0,

    ir: *ir.Stmt,

    node: *ast.Node,

    pub fn init(node: *ast.Node, func: ?*cy.Func, block_start: usize, isStaticFuncBlock: bool, varStart: u32) Proc {
        return .{
            .var_cache_entries = .empty,
            .var_active_struct_fields = .empty,
            .numParams = 0,
            .block_depth = 0,
            .func = func,
            .block_start = @intCast(block_start),
            .isStaticFuncBlock = isStaticFuncBlock,
            .node = node,
            .captures = .empty,
            .varStart = varStart,
            .global_init = false,
            .ir = undefined,
        };
    }

    pub fn deinit(self: *Proc, alloc: std.mem.Allocator) void {
        self.var_cache_entries.deinit(alloc);
        self.var_active_struct_fields.deinit(alloc);
        self.captures.deinit(alloc);
    }

    pub fn getReturnType(self: *const Proc, s: *Sema) *cy.Type {
        if (self.func) |func| {
            // The signature of a lambda that infers its return type is set after its body (`noteInferRetExit`).
            std.debug.assert(func.isResolved());
            return func.sig.ret;
        } else {
            return s.object_t;
        }
    }
};

pub const ModFuncSigKey = cy.hash.KeyU128;
const ObjectMemberKey = cy.hash.KeyU64;

/// The statement being checked and its block, for `reuseSliceBuffer`.
pub const StmtCtx = struct {
    stmts: []const *ast.Node = &.{},
    idx: usize = 0,
    block: usize = 0,
};

// NOTE: This should only be inserted once since the main block will be wrapped in a main function.
pub fn sema_program_deinit(c: *cy.Chunk) !void {
    // The next input of a session can use the globals of this one, like the main locals. `VM.deinit` sweeps both.
    if (c.vm.config.persist_main) return;
    try sema_expr.semaNop(c, "program end.", c.ast.null_node);
    // Run static deinit for main func.
    const func = c.sym.getMod().getSym("@program_deinit").?.cast(.func).first;
    const expr = try sema_call.sema_call_ir(c, func, &.{}, c.ast.null_node);
    try sema_local.sema_discard(c, expr, c.ast.null_node);
}

const ExprResultType = enum(u8) {
    value,
    value_local,
    value_field,
    sym,
    varSym,
    const_,
    func,
    capturedLocal,
    ct_value,
    infer_error,
    pinned_borrow,
};

const ExprResultData = union {
    value: struct {
        // Values have a temp lifetime.
        // Borrow references point to a parent lifetime.
        parent_local: ?LocalId,

        // Depends on an auxiliary local (for local declarations only).
        has_aux_local: bool = false,
    },
    sym: *Sym,
    varSym: *Sym,
    const_: *Sym,
    func: *cy.sym.Func,
    value_local: LocalId,
    value_field: struct {
        parent_local: ?LocalId,
    },
    ct_value: TypeValue,
    infer_error: anyerror,
};

pub const ExprResult = struct {
    resType: ExprResultType,
    type: *cy.Type,
    data: ExprResultData,

    /// Whether the expression is addressable. (locals, field access)
    addressable: bool = false,

    owned: bool = false,

    // Suggests that a subsequent struct field access should be checked against the active list.
    check_struct_field_access: bool = false,

    ir: *cy.ir.Expr,

    pub fn initVoid(void_t: *cy.Type) ExprResult {
        return .{
            .resType = .ct_value,
            .type = void_t,
            .data = .{ .ct_value = TypeValue.init(void_t, cy.Value.Void) },
            .ir = undefined,
        };
    }

    pub fn initOwned(expr: *ir.Expr) ExprResult {
        return .{
            .resType = .value,
            .type = expr.type,
            .data = .{
                .value = .{
                    .parent_local = null,
                },
            },
            .owned = true,
            .ir = expr,
        };
    }

    pub fn init2(expr: *ir.Expr) ExprResult {
        return .{
            .resType = .value,
            .type = expr.type,
            .data = .{
                .value = .{
                    .parent_local = null,
                },
            },
            .ir = expr,
        };
    }

    pub fn init(expr: *ir.Expr, expr_t: *cy.Type) ExprResult {
        return .{
            .resType = .value,
            .type = expr_t,
            .data = .{
                .value = .{
                    .parent_local = null,
                },
            },
            .ir = expr,
        };
    }

    pub fn initInferError(err: anyerror) ExprResult {
        return .{
            .resType = .infer_error,
            .type = &cy.types.NullType,
            .data = .{ .infer_error = err },
            .ir = undefined,
        };
    }

    pub fn initCtValue(value: TypeValue) ExprResult {
        return .{
            .resType = .ct_value,
            .type = value.type,
            .data = .{ .ct_value = value },
            .ir = undefined,
        };
    }

    pub fn initCtValue2(type_: *cy.Type, value: Value) ExprResult {
        return .{
            .resType = .ct_value,
            .type = type_,
            .data = .{ .ct_value = TypeValue.init(type_, value) },
            .ir = undefined,
        };
    }

    pub fn initField(expr: *ir.Expr, parent_local: ?LocalId) ExprResult {
        return .{
            .resType = .value_field,
            .type = expr.type,
            .data = .{
                .value_field = .{
                    .parent_local = parent_local,
                },
            },
            .ir = expr,
        };
    }

    pub fn initLocal(expr: *ir.Expr, local: LocalId) ExprResult {
        return .{
            .resType = .value_local,
            .type = expr.type,
            .data = .{
                .value_local = local,
            },
            .ir = expr,
        };
    }

    pub fn initCustom(expr: *ir.Expr, resType: ExprResultType, expr_t: *cy.Type, data: ExprResultData) ExprResult {
        return .{
            .resType = resType,
            .type = expr_t,
            .data = data,
            .ir = expr,
        };
    }

    pub fn recParentLocal(self: *const ExprResult) ?LocalId {
        switch (self.resType) {
            .value_local => {
                return self.data.value_local;
            },
            .value_field => {
                return self.data.value_field.parent_local;
            },
            .value => {
                return self.data.value.parent_local;
            },
            else => {
                return null;
            },
        }
    }

    pub fn recParentLocalOrError(self: *const ExprResult, c: *cy.Chunk, node: *ast.Node) !LocalId {
        return self.recParentLocal() orelse {
            return c.reportErrorFmt("Expected receiver parent local. `{}`", &.{v(self.resType)}, node);
        };
    }
};

pub const Cstr = struct {
    /// Whether to fail if incompatible with type cstr.
    reqTypeCstr: bool = false,

    /// Some expressions may want to have a target type but not try to fit it.
    /// In such cases, `target_t` serves as simply a type hint.
    /// e.g. When processing the first operand of a binary expression.
    fit_target: bool = false,

    use_as_borrow: bool = false,

    /// Suggests that the expression will be assigned to a local.
    assign_to_local: bool = false,

    /// This is set when targeting overloaded function parameters so that
    /// inferring literals don't return a CompileError.
    return_infer_error: bool = false,

    /// Set with `reqTypeCstr` by `sema_expr.semaExprCstrSoft`. An expression that passes `target_t` on to its branches
    /// (`if` and `switch` expressions) sets the flag to false for a branch that does not fit `target_t`, instead of
    /// reporting the branch. It is never set back to true.
    soft_fits: ?*bool = null,

    /// With `soft_fits`, for the exact pass of an overload match (`sema_func.matchArg`): a branch fits only as an
    /// argument does in that pass. A literal must be of the kind of `target_t` (`sema_func.literal_fits_exact`) and a
    /// value is not converted (`fit_target`), so `h(if (c) 1 else 2)` takes `fn h(a int)` over `fn h(a float)` like
    /// `h(1)` does (N-243). Only the first branch is exact: it gives the type of the expression without a target, so
    /// `h(if (c) 1.5 else 2)` is `h(1.5)`, and the other branches are converted to it.
    soft_exact: bool = false,

    allow_ct_sym: bool = false,

    /// For an `if` expression that is the `else` of another one (`sema_expr.semaElseJoin`). `target_t` is then the type
    /// of the outer first branch. A branch that has this type, or that converts to it (a payload, a literal), takes it.
    /// An error value or a result of another error set joins with it to the wider type.
    join_hint: bool = false,

    target_t: ?*cy.Type = null,

    pub fn initRequire(type_: *cy.Type) Cstr {
        return .{
            .target_t = type_,
            .reqTypeCstr = true,
            .fit_target = true,
            .return_infer_error = false,
        };
    }

    pub fn hasTargetType(self: Cstr) bool {
        return self.target_t != null;
    }
};

/// The depth of everything that sema stacks up in a chunk while it checks one body. With error recovery
/// (`Compiler.recover`) a body that fails is abandoned where the error was reported. `restore` then drops what
/// the body left behind, and the compiler goes on with the next body.
/// Nothing is generated from a compile that reported an error, so the IR of the abandoned body is only dropped
/// from the list of blocks. Its memory belongs to the arena of the chunk.
pub const StackMark = struct {
    procs: usize,
    blocks: usize,
    vars: usize,
    var_shadows: usize,
    types: usize,
    values: usize,
    exprs: usize,
    func_params: usize,
    func_template_params: usize,
    list_data: usize,
    seq_entries: usize,
    scope_start_borrows: usize,
    scope_blocks: usize,
    scope_borrows: usize,
    resolve_contexts: usize,
    ir_stmt_blocks: usize,
    ir_func_blocks: usize,
    ir_seq_pending: usize,
    cur_cont_expr: ?*ast.LambdaContExpr,
    scope_start_call: ?*ast.Node,
    scope_start_lit: ?*ast.Node,
    resolving_ct_stmts: bool,

    pub fn take(c: *cy.Chunk) StackMark {
        return .{
            .procs = c.semaProcs.items.len,
            .blocks = c.semaBlocks.items.len,
            .vars = c.varStack.items.len,
            .var_shadows = c.varShadowStack.items.len,
            .types = c.typeStack.items.len,
            .values = c.valueStack.items.len,
            .exprs = c.expr_stack.items.len,
            .func_params = c.func_param_stack.items.len,
            .func_template_params = c.func_template_param_stack.items.len,
            .list_data = c.listDataStack.items.len,
            .seq_entries = c.seq_pending.items.len,
            .scope_start_borrows = c.scope_start_borrows.items.len,
            .scope_blocks = c.scope_blocks.items.len,
            .scope_borrows = c.scope_borrows.items.len,
            .resolve_contexts = c.resolve_stack.items.len,
            .ir_stmt_blocks = c.ir.stmtBlockStack.items.len,
            .ir_func_blocks = c.ir.func_blocks.items.len,
            .ir_seq_pending = c.ir.seq_pending,
            .cur_cont_expr = c.cur_cont_expr,
            .scope_start_call = c.scope_start_call,
            .scope_start_lit = c.scope_start_lit,
            .resolving_ct_stmts = c.resolving_ct_stmts,
        };
    }

    /// Cuts every stack back to the depth of the mark. A stack that is not deeper than the mark is left alone. Nothing
    /// here can fail.
    pub fn restore(self: StackMark, c: *cy.Chunk) void {
        while (c.resolve_stack.items.len > self.resolve_contexts) {
            sema_resolve.popResolveContext(c);
        }
        // Drops the loans of the locals that are removed. A loan that stayed would be taken for the loan of the local
        // that gets the same id in the next pass over the body. It would then end a borrow that its owner never
        // counted.
        sema_borrow.truncateBorrowLoans(c, self.vars);
        while (c.semaProcs.items.len > self.procs) {
            // When the proc is a lambda that failed in its body, the local that it captured a copy of may stay, so the
            // counts of that local are restored.
            sema_local.restoreCaptureBorrows(c, &c.semaProcs.items[c.semaProcs.items.len - 1]);
            sema_local.dropProcBorrows(c, &c.semaProcs.items[c.semaProcs.items.len - 1]);
            c.semaProcs.items[c.semaProcs.items.len - 1].deinit(c.alloc);
            c.semaProcs.items.len -= 1;
        }
        if (c.semaProcs.items.len > 0) {
            c.cur_sema_proc = &c.semaProcs.items[c.semaProcs.items.len - 1];
        }
        truncate(&c.semaBlocks, self.blocks);
        truncate(&c.varStack, self.vars);
        truncate(&c.varShadowStack, self.var_shadows);
        truncate(&c.typeStack, self.types);
        truncate(&c.valueStack, self.values);
        truncate(&c.expr_stack, self.exprs);
        truncate(&c.func_param_stack, self.func_params);
        truncate(&c.func_template_param_stack, self.func_template_params);
        truncate(&c.listDataStack, self.list_data);
        truncate(&c.seq_pending, self.seq_entries);
        truncate(&c.scope_start_borrows, self.scope_start_borrows);
        truncate(&c.scope_blocks, self.scope_blocks);
        truncate(&c.scope_borrows, self.scope_borrows);
        truncate(&c.ir.stmtBlockStack, self.ir_stmt_blocks);
        truncate(&c.ir.func_blocks, self.ir_func_blocks);
        c.ir.seq_pending = @min(c.ir.seq_pending, self.ir_seq_pending);
        c.seq_flushing = false;
        c.cur_cont_expr = self.cur_cont_expr;
        c.scope_start_call = self.scope_start_call;
        c.scope_start_lit = self.scope_start_lit;
        c.resolving_ct_stmts = self.resolving_ct_stmts;
        // A cancel pad is built inside one body and never across two.
        c.cancel_pad_building = false;
        c.cancel_pad_var_end = null;
    }

    pub fn truncate(list: anytype, len: usize) void {
        if (list.items.len > len) list.items.len = len;
    }
};

pub fn sema_program(c: *cy.Chunk, opt_main_func: ?*cy.Func) !*ir.Stmt {
    try sema_resolve.pushChunkResolveContext(c, null);
    defer sema_resolve.popResolveContext(c);

    const program_block = try c.ir.newStmt(.mainBlock, @ptrCast(c.ast.root), undefined);
    try c.ir.func_blocks.append(c.alloc, program_block);

    const id = try sema_local.pushProc(c, null);
    c.mainSemaProcId = id;

    // Call `@program_init`.
    const func = c.sym.getMod().getSym("@program_init").?.cast(.func).first;
    const call = try sema_call.sema_call_ir(c, func, &.{}, c.ast.null_node);
    try sema_local.sema_discard(c, call, c.ast.null_node);

    // For REPL, restore variables from previous evaluation.
    if (c.vm.config.persist_main) {
        // `VM.eval` copied each saved local into a VM-owned buffer after the previous run.
        // The new local takes the value over bitwise (a move). When the restored local is tracked again, the buffer
        // is only freed, not destructed. The saves stay intact if this compile fails.
        for (c.vm.env_local_saves.items) |save| {
            std.debug.assert(save.owned);
            const ptr_t = try getPtrType(c, save.val_t);
            const addr = try c.semaConst(@intFromPtr(save.value.ptr), ptr_t, c.ast.null_node);
            const init = try sema_expr.semaDeref(c, addr, c.ast.null_node);
            const name_dup = try c.ir.alloc.dupe(u8, save.name);
            const local_res = try sema_local.declareLocalInit(c, name_dup, save.val_t, init, c.ast.null_node);
            const local = &c.varStack.items[local_res.id];
            local.inner.local.allow_redeclare = true;
            try sema_local.semaTrackMainLocal(c, local, c.ast.null_node);
        }
    }

    if (opt_main_func) |main_func| {
        for (c.ast.root.?.stmts.slice()) |stmt| {
            switch (stmt.type()) {
                .trait_decl,
                .struct_decl,
                .cstruct_decl,
                .cunion_decl,
                .passStmt,
                .const_decl,
                .global_decl,
                .custom_type_decl,
                .type_alias_decl,
                .template,
                .enumDecl,
                .use_alias,
                .import_stmt,
                .funcDecl,
                .ct_stmt => {},
                else => {
                    return c.reportError("A program with a `main` function cannot have statements or local variables at the top level. Move this into `main`.", stmt);
                },
            }
        }

        // Invoke main function.
        const call_main = try sema_call.sema_call_ir(c, main_func, &.{}, c.ast.null_node);
        const main_res = try sema_local.declareHiddenLocal(c, "_main_res", call_main.type, call_main, c.ast.null_node);

        // An error that `main` returns is not handled by anything. It panics, like `expr!` at the top level.
        if (call_main.type.kind() == .result) {
            const node: *ast.Node = @ptrCast(main_func.decl.?);
            const res = try sema_expr.semaLocal(c, main_res.id, node);
            const cond = try c.semaIsError(res, node);
            _ = try sema_local.pushBlock(c, node);
            {
                const err = try sema_access.semaUnwrapResultErrorNoCheck(c, res, node);
                const arg = Argument.initPreResolved(node, try cy.sema_err.toOpenError(c, err, node));
                const panic_call = try c.semaCallFunc2(c.sema.panic_unwrap_error_fn, &.{arg}, &.{}, node);
                _ = try sema_local.declareHiddenLocal(c, "_res", c.sema.void_t, panic_call, node);
            }
            const block = try sema_local.popBlock2(c, false);
            _ = try c.ir.pushStmt(.if_block, node, .{
                .cond_expr = cond.ir,
                .body_head = block.first,
            });
        } else if (cy.types.isErrorValueType(call_main.type)) {
            // `fn main() -> error` has no value case. What it returns is an error that nothing handles.
            const node: *ast.Node = @ptrCast(main_func.decl.?);
            const err = try sema_expr.semaLocal(c, main_res.id, node);
            const arg = Argument.initPreResolved(node, try cy.sema_err.toOpenError(c, err, node));
            const panic_call = try c.semaCallFunc2(c.sema.panic_unwrap_error_fn, &.{arg}, &.{}, node);
            _ = try sema_local.declareHiddenLocal(c, "_res", c.sema.void_t, panic_call, node);
        }

        // The locals of earlier inputs of a session come first on the stack, so the VM is told where the result is.
        if (c.vm.config.persist_main and call_main.type.reg_size() > 0) {
            try sema_local.semaMainResult(c, call_main.type, main_res.id, false, @ptrCast(main_func.decl.?));
        }

        // Skip deinit of main result.
        c.varStack.items[main_res.id].type = .dead;

        try sema_program_deinit(c);
    } else {
        const stmts = c.ast.root.?.stmts.slice();
        if (c.vm.config.persist_main and stmts.len > 0 and stmts[stmts.len - 1].type() == .exprStmt) {
            // REPL: the last expression's value is the eval result.
            try sema_stmt.semaStmts(c, stmts[0 .. stmts.len - 1]);
            try sema_local.semaMainResultStmt(c, stmts[stmts.len - 1]);
        } else {
            try sema_stmt.semaStmts(c, stmts);
        }
        if (c.vm.config.persist_main and c.block().endReachable) try sema_move.semaUntrackMovedMainLocals(c);

        var destruct_locals = true;
        if (c.block().endReachable) {
            // Main locals are destructed before `@program_deinit` releases the globals, in the same order
            // as `return` in main (`semaReturn`). A local's `@deinit` may still read the globals.
            if (sema_local.shouldGenMainScopeReleaseOps(c.compiler)) {
                try sema_local.semaDestructBlock(c);
                destruct_locals = false;
            }
            try sema_program_deinit(c);
        }
        const stmtBlock = try sema_local.popProc2(c, destruct_locals);
        program_block.cast(.mainBlock).* = .{
            .bodyHead = stmtBlock.first,
        };
        return program_block;
    }

    const stmtBlock = try sema_local.popProc(c);

    log.tracev("pop main block", .{});

    program_block.cast(.mainBlock).* = .{
        .bodyHead = stmtBlock.first,
    };
    return program_block;
}

pub const FuncSigId = u32;

pub const FuncParam = packed struct {
    type_ptr: u63,
    sink: bool,

    pub fn init(type_: *cy.Type) FuncParam {
        return .{ .type_ptr = @intCast(@intFromPtr(type_)), .sink = false };
    }

    pub fn init2(type_: *cy.Type, sink: bool) FuncParam {
        return .{ .type_ptr = @intCast(@intFromPtr(type_)), .sink = sink };
    }

    pub fn get_type(self: *const FuncParam) *cy.Type {
        const addr: usize = @intCast(self.type_ptr);
        return @ptrFromInt(addr);
    }
};

/// Turning this into to packed struct fails web-lib ReleaseFast strip=true,
/// however, it seems an inner packed struct `info` works.
pub const FuncSig = struct {
    /// Last elem is the return type sym.
    params_ptr: [*]const FuncParam,
    ret: *cy.Type,
    id: u32,
    params_len: u16,
    extern_: bool,
    scope_param_idx: u8,

    /// If a param or the return type is not the any type.
    // isTyped: bool,

    /// If a param is not the any type.
    // isParamsTyped: bool,

    pub inline fn params(self: FuncSig) []const FuncParam {
        return self.params_ptr[0..self.params_len];
    }

    pub inline fn numParams(self: FuncSig) u8 {
        return @intCast(self.params_len);
    }

    pub inline fn getRetType(self: FuncSig) *cy.Type {
        return self.ret;
    }

    pub fn deinit(self: *FuncSig, alloc: std.mem.Allocator) void {
        alloc.free(self.params());
    }
};

const FuncSigKey = struct {
    params_ptr: [*]const FuncParam,
    params_len: u32,
    ret: *cy.Type,
    extern_: bool,
    scope_param_idx: u8,
};

const BuiltinSymType = enum(u8) {
    bool_t,
    int_t,
    float_t,
};

const ExternVariantKey = struct {
    func: *cy.Func,
    sig: *cy.FuncSig,
};

pub const PartialStructLayout = struct {
    fields: []bool,

    pub fn deinit(self: *PartialStructLayout, alloc: std.mem.Allocator) void {
        alloc.free(self.fields);
    }
};

pub const Sema = struct {
    alloc: std.mem.Allocator,
    compiler: *cy.Compiler,

    /// This is used to perform a Type lookup by ID and to destroy the types.
    types: std.ArrayList(*cy.Type),

    /// Distinct partial layouts.
    partial_struct_layouts: std.HashMapUnmanaged([]bool, *PartialStructLayout, PartialStructLayoutContext, 80),

    /// Resolved signatures for functions.
    func_sigs: std.ArrayList(*FuncSig),
    func_sig_map: std.HashMapUnmanaged(FuncSigKey, FuncSigId, FuncSigKeyContext, 80),

    symbols: std.ArrayList([]const u8),
    symbols_map: std.StringHashMapUnmanaged(u64),

    /// Error set types by their sorted names (`unionErrorSets`). The keys are owned by the types.
    err_set_map: std.HashMapUnmanaged([]const u32, *cy.Type, ErrorSetNamesContext, 80) = .empty,

    object_t: *cy.Type = &cy.types.NullType,
    table_t: *cy.Type = &cy.types.NullType,
    bool_t: *cy.Type = &cy.types.NullType,
    eval_int_t: *cy.Type = &cy.types.NullType,
    eval_str_t: *cy.Type = &cy.types.NullType,
    i8_t: *cy.Type = &cy.types.NullType,
    i16_t: *cy.Type = &cy.types.NullType,
    i32_t: *cy.Type = &cy.types.NullType,
    i64_t: *cy.Type = &cy.types.NullType,
    r8_t: *cy.Type = &cy.types.NullType,
    r16_t: *cy.Type = &cy.types.NullType,
    r32_t: *cy.Type = &cy.types.NullType,
    r64_t: *cy.Type = &cy.types.NullType,
    rsize_t: *cy.Type = &cy.types.NullType,
    f64_t: *cy.Type = &cy.types.NullType,
    f32_t: *cy.Type = &cy.types.NullType,
    str_buffer_t: *cy.Type = &cy.types.NullType,
    str_t: *cy.Type = &cy.types.NullType,
    mut_str_t: *cy.Type = &cy.types.NullType,
    void_t: *cy.Type = &cy.types.NullType,
    never_t: *cy.Type = &cy.types.NullType,
    type_t: *cy.Type = &cy.types.NullType,
    partial_struct_layout_t: *cy.Type = &cy.types.NullType,
    code_t: *cy.Type = &cy.types.NullType,
    error_t: *cy.Type = &cy.types.NullType,
    symbol_t: *cy.Type = &cy.types.NullType,
    funcsig_t: *cy.Type = &cy.types.NullType,
    range_t: *cy.Type = &cy.types.NullType,
    any_t: *cy.Type = &cy.types.NullType,
    dependent_t: *cy.Type = &cy.types.NullType,
    infer_t: *cy.Type = &cy.types.NullType,

    // Consider removing the following after inlining stack values.
    option_int_t: *cy.Type = &cy.types.NullType,
    ptr_span_byte_t: *cy.Type = &cy.types.NullType,

    ptr_int_t: *cy.Type = &cy.types.NullType,
    ptr_void_t: *cy.Type = &cy.types.NullType,
    raw_buffer_byte_t: *cy.Type = &cy.types.NullType,
    generator_tmpl: *cy.sym.Template,
    int_tmpl: *cy.sym.Template,
    float_tmpl: *cy.sym.Template,
    fn_tuple_tmpl: *cy.sym.Template,
    future_tmpl: *cy.sym.Template,
    slice_tmpl: *cy.sym.Template,
    span_tmpl: *cy.sym.Template,
    /// `[&const]T`.
    const_span_tmpl: *cy.sym.Template,
    as_span_tmpl: *cy.sym.Template,
    array_tmpl: *cy.sym.Template,
    map_tmpl: *cy.sym.Template,
    hash_map_tmpl: *cy.sym.Template,
    ptr_span_tmpl: *cy.sym.Template,
    va_list_tmpl: *cy.sym.Template,
    option_tmpl: *cy.sym.Template,
    enum_fns_tmpl: *cy.sym.Template,
    ptr_tmpl: *cy.sym.Template,
    ref_tmpl: *cy.sym.Template,
    borrow_tmpl: *cy.sym.Template,
    /// The marker trait of `with Ops[...]` (`sema_type.resolveOpsImpl`).
    ops_sym: *cy.Sym,
    ex_borrow_tmpl: *cy.sym.Template,
    table_type: *cy.sym.TypeSym,
    generic_vector_tmpl: *cy.sym.Template,
    vector_tmpl: *cy.sym.Template,
    partial_vector_tmpl: *cy.sym.Template,
    func_ptr_tmpl: *cy.sym.Template,
    func_tmpl: *cy.sym.Template,
    opaque_func_tmpl: *cy.sym.Template,
    func_sym_tmpl: *cy.sym.Template,
    raw_buffer_tmpl: *cy.sym.Template,
    buffer_tmpl: *cy.sym.Template,
    eval_buffer_tmpl: *cy.sym.Template,
    ref_child_tmpl: *cy.sym.Template,
    result_tmpl: *cy.sym.Template,
    copy_fn: *cy.Func = undefined,
    partial_dtor_fn: *cy.Func = undefined,
    dtor_fn: *cy.Func = undefined,
    members_dtor_fn: *cy.Func = undefined,
    eq_fn: *cy.Func = undefined,
    deinit_obj_tmpl: *cy.sym.FuncTemplate = undefined,
    send_obj_tmpl: *cy.sym.FuncTemplate = undefined,
    /// `@send_dyn` and `@send_func`, which send a trait object and a function object. Once one is reached, every
    /// `Type.dyn_obj` gets its `send_obj` (`sema.canSendObjects`).
    send_dyn_fn: *cy.Func = undefined,
    send_func_fn: *cy.Func = undefined,
    destruct_box_fn: ?*cy.Func = null,
    /// `@borrow_mark` and `@borrow_check` of the runtime exclusivity check (`sema_alias.zig`).
    borrow_mark_fn: *cy.Func = undefined,
    borrow_mark_dyn_fn: *cy.Func = undefined,
    borrow_check_fn: *cy.Func = undefined,
    borrow_own_fn: *cy.Func = undefined,
    no_suspend_fn: *cy.Func = undefined,
    /// `@borrow_push` and `@borrow_pop`, for a group of marks that a `_hold` local keeps (`sema_alias.HoldSlot`).
    borrow_push_fn: *cy.Func = undefined,
    borrow_pop_fn: *cy.Func = undefined,
    borrow_next_fn: *cy.Func = undefined,
    borrow_group_fn: *cy.Func = undefined,
    borrow_dup_fn: *cy.Func = undefined,
    /// `@borrow_overlap` of two arguments of one call (`sema_alias.checkArgBorrows`).
    borrow_overlap_fn: *cy.Func = undefined,
    /// `@taken_check`, after a call that took the value of a place out (`sema_move.checkTakenEmpty`).
    taken_check_fn: *cy.Func = undefined,
    /// `@global_end`, called before a global is deinitialized at the end of the program.
    global_end_fn: *cy.Func = undefined,
    panic_fn: *cy.Func = undefined,
    panic_unwrap_error_fn: *cy.Func = undefined,
    /// `@range_step`, which checks the step of `for (a..b).step_by(k)`.
    range_step_sym: *cy.sym.FuncSym = undefined,
    track_main_local_fn: *cy.Func = undefined,
    untrack_main_local_fn: *cy.Func = undefined,
    main_result_fn: *cy.Func = undefined,
    scope_new_fn: *cy.Func = undefined,
    scope_abort_fn: *cy.Func = undefined,
    scope_join_fn: *cy.Func = undefined,
    /// `Scope.start`.
    scope_start_sym: *cy.sym.FuncSym = undefined,
    /// `Scope.active`.
    scope_active_sym: *cy.sym.FuncSym = undefined,
    scope_spawn_sym: *cy.sym.FuncSym = undefined,
    /// `Scope.timeout` adds `TimeoutError` to the error of a `scope` block, `Scope.cancel_after` adds nothing.
    scope_timeout_sym: *cy.sym.FuncSym = undefined,
    scope_cancel_after_sym: *cy.sym.FuncSym = undefined,
    timeout_error_t: *cy.Type = undefined,
    /// `spawn`, which `deny_spawn` rejects.
    spawn_sym: *cy.sym.FuncSym = undefined,
    /// `print` and the functions like it, which do not take a `!T` (`checkPrintCall`).
    print_syms: [6]*cy.sym.FuncSym = undefined,
    to_print_string_fn: *cy.Func = undefined,
    access_fn: *cy.Func = undefined,
    builtin_sig: *FuncSig = undefined,

    vm_c_variadic_funcs: std.AutoHashMapUnmanaged(ExternVariantKey, *cy.Func),

    pub fn init(alloc: std.mem.Allocator, compiler: *cy.Compiler) !Sema {
        var new = Sema{
            .alloc = alloc,
            .compiler = compiler,
            .generator_tmpl = undefined,
            .future_tmpl = undefined,
            .ptr_span_tmpl = undefined,
            .va_list_tmpl = undefined,
            .option_tmpl = undefined,
            .enum_fns_tmpl = undefined,
            .int_tmpl = undefined,
            .float_tmpl = undefined,
            .fn_tuple_tmpl = undefined,
            .ptr_tmpl = undefined,
            .ref_tmpl = undefined,
            .borrow_tmpl = undefined,
            .ops_sym = undefined,
            .ex_borrow_tmpl = undefined,
            .slice_tmpl = undefined,
            .span_tmpl = undefined,
            .const_span_tmpl = undefined,
            .as_span_tmpl = undefined,
            .array_tmpl = undefined,
            .map_tmpl = undefined,
            .hash_map_tmpl = undefined,
            .table_type = undefined,
            .vector_tmpl = undefined,
            .generic_vector_tmpl = undefined,
            .partial_vector_tmpl = undefined,
            .func_ptr_tmpl = undefined,
            .func_tmpl = undefined,
            .opaque_func_tmpl = undefined,
            .func_sym_tmpl = undefined,
            .raw_buffer_tmpl = undefined,
            .buffer_tmpl = undefined,
            .eval_buffer_tmpl = undefined,
            .result_tmpl = undefined,
            .ref_child_tmpl = undefined,
            .func_sigs = .empty,
            .func_sig_map = .empty,
            .types = .empty,
            .partial_struct_layouts = .empty,
            .symbols = .empty,
            .symbols_map = .empty,
            .vm_c_variadic_funcs = .empty,
        };

        // Reserve the null type.
        const id = try new.reserveType();
        std.debug.assert(id == 0);
        std.debug.assert(new.types.items[id].kind() == .null);

        return new;
    }

    pub fn deinit(self: *Sema, alloc: std.mem.Allocator, comptime reset: bool) void {
        for (self.func_sigs.items) |it| {
            it.deinit(alloc);
            alloc.destroy(it);
        }

        for (self.types.items[1..]) |type_| {
            type_.destroy(alloc);
        }

        var iter = self.partial_struct_layouts.iterator();
        while (iter.next()) |e| {
            e.value_ptr.*.deinit(alloc);
            alloc.destroy(e.value_ptr.*);
        }

        for (self.symbols.items) |name| {
            self.alloc.free(name);
        }
        if (reset) {
            self.types.items.len = 1;
            self.partial_struct_layouts.clearRetainingCapacity();
            self.func_sigs.clearRetainingCapacity();
            self.func_sig_map.clearRetainingCapacity();
            self.symbols.clearRetainingCapacity();
            self.symbols_map.clearRetainingCapacity();
            self.err_set_map.clearRetainingCapacity();
            self.vm_c_variadic_funcs.clearRetainingCapacity();
        } else {
            self.types.deinit(alloc);
            self.partial_struct_layouts.deinit(alloc);
            self.func_sigs.deinit(alloc);
            self.func_sig_map.deinit(alloc);
            self.symbols.deinit(alloc);
            self.symbols_map.deinit(alloc);
            self.err_set_map.deinit(alloc);
            self.vm_c_variadic_funcs.deinit(alloc);
        }
    }

    pub fn initSymbol(self: *Sema, name: []const u8) !Value {
        const id = try self.ensureSymbol(name);
        return Value.initInt(@intCast(id));
    }

    pub fn ensureSymbol(self: *Sema, name: []const u8) !u64 {
        const res = try self.symbols_map.getOrPut(self.alloc, name);
        if (!res.found_existing) {
            errdefer self.symbols_map.removeByPtr(res.key_ptr);
            const id: u64 = @intCast(self.symbols.items.len);
            try self.symbols.ensureUnusedCapacity(self.alloc, 1);
            const dupe = try self.alloc.dupe(u8, name);
            self.symbols.appendAssumeCapacity(dupe);
            res.value_ptr.* = id;
            res.key_ptr.* = dupe;
            return id;
        } else {
            return res.value_ptr.*;
        }
    }

    pub fn ensureFuncSig(s: *Sema, params: []const FuncParam, ret: *cy.Type) !*FuncSig {
        return s.ensureFuncSig2(params, ret, false, null);
    }

    pub fn ensureFuncSig2(s: *Sema, params: []const FuncParam, ret: *cy.Type, extern_: bool, scope_param_idx: ?u8) !*FuncSig {
        const res = try s.func_sig_map.getOrPut(s.alloc, .{
            .params_ptr = params.ptr,
            .params_len = @intCast(params.len),
            .ret = ret,
            .extern_ = extern_,
            .scope_param_idx = scope_param_idx orelse cy.NullU8,
        });
        if (res.found_existing) {
            return s.func_sigs.items[res.value_ptr.*];
        } else {
            // The new entry's key still points at the caller's `params`. It leaves the map unless the sig is created.
            errdefer s.func_sig_map.removeByPtr(res.key_ptr);
            try s.func_sigs.ensureUnusedCapacity(s.alloc, 1);
            const id: u32 = @intCast(s.func_sigs.items.len);
            const new = try s.alloc.dupe(FuncParam, params);
            errdefer s.alloc.free(new);
            const sig = try s.alloc.create(FuncSig);
            sig.* = .{
                .params_ptr = new.ptr,
                .params_len = @intCast(new.len),
                .id = id,
                .ret = ret,
                .extern_ = extern_,
                .scope_param_idx = scope_param_idx orelse cy.NullU8,
            };
            s.func_sigs.appendAssumeCapacity(sig);
            res.value_ptr.* = id;
            res.key_ptr.* = .{
                .params_ptr = new.ptr,
                .params_len = @intCast(new.len),
                .ret = ret,
                .extern_ = extern_,
                .scope_param_idx = scope_param_idx orelse cy.NullU8,
            };
            return sig;
        }
    }

    pub fn formatFuncSig(s: *Sema, sig: *FuncSig, buf: []u8, from: ?*cy.Chunk) ![]const u8 {
        var w = std.Io.Writer.fixed(buf);
        try s.writeFuncSigStr(&w, sig, from);
        return w.buffered();
    }

    /// Format: (Type, ...) RetType
    pub fn getFuncSigTempStr(s: *Sema, buf: *std.ArrayList(u8), funcSigId: FuncSigId) ![]const u8 {
        buf.clearRetainingCapacity();
        var w: std.Io.Writer.Allocating = .fromArrayList(s.alloc, buf);
        const res = s.writeFuncSigStr(&w.writer, s.getFuncSig(funcSigId), null);
        buf.* = w.toArrayList();
        try res;
        return buf.items;
    }

    pub fn allocFuncSigStr(s: *Sema, sig: *FuncSig, show_ret: bool, from: ?*cy.Chunk) ![]const u8 {
        var buf = std.Io.Writer.Allocating.init(s.alloc);
        defer buf.deinit();
        const w = &buf.writer;

        try w.writeAll("(");
        try writeFuncParams(s, w, sig.params(), sig.scope_param_idx, from);
        try w.writeAll(")");
        if (show_ret) {
            try w.writeAll(" -> ");
            if (sig.scope_param_idx != cy.NullU8) {
                try w.writeAll("scope ");
            }
            try s.writeTypeName(w, sig.ret, from);
        }
        return buf.toOwnedSlice();
    }

    pub fn writeFuncSigStr(s: *Sema, w: *std.Io.Writer, sig: *FuncSig, from: ?*cy.Chunk) !void {
        try w.writeAll("(");
        try writeFuncParams(s, w, sig.params(), sig.scope_param_idx, from);
        try w.writeAll(") -> ");
        if (sig.scope_param_idx != cy.NullU8) {
            try w.writeAll("scope ");
        }
        try s.writeTypeName(w, sig.ret, from);
    }

    pub fn writeFuncSigTypesStr(s: *Sema, w: anytype, params: []const FuncParam, ret: *cy.Type, from: ?*cy.Chunk) !void {
        try w.writeAll("(");
        try writeFuncParams(s, w, params, cy.NullU8, from);
        try w.writeAll(") -> ");
        try s.writeTypeName(w, ret, from);
    }

    pub fn writeFuncParams(s: *Sema, w: *std.Io.Writer, params: []const FuncParam, scope_param_idx: u8, from: ?*cy.Chunk) !void {
        if (params.len > 0) {
            if (scope_param_idx == 0) {
                try w.writeAll("scope ");
            } else if (params[0].sink) {
                try w.writeAll("sink ");
            }

            try s.writeTypeName(w, params[0].get_type(), from);

            for (params[1..], 1..) |param, i| {
                try w.writeAll(", ");
                if (scope_param_idx == i) {
                    try w.writeAll("scope ");
                } else if (param.sink) {
                    try w.writeAll("sink ");
                }
                try s.writeTypeName(w, param.get_type(), from);
            }
        }
    }

    pub inline fn getFuncSig(self: *Sema, id: FuncSigId) *FuncSig {
        return self.func_sigs.items[id];
    }

    pub const getType = cy.types.getType;
    pub const allocTypeName = cy.types.allocTypeName;
    pub const allocSymName = cy.types.allocSymName;
    pub const reserveType = cy.types.reserveType;
    pub const getRtCompareType = cy.types.getRtCompareType;
    pub const createTypeWithId = cy.types.createTypeWithId;
    pub const createType = cy.types.createType;
    pub const writeTypeName = cy.types.writeTypeName;

    pub const newFuncName = cy.sym.newFuncName;
};

pub const PartialStructLayoutContext = struct {
    pub fn hash(_: @This(), key: []bool) u64 {
        var c = std.hash.Wyhash.init(0);
        c.update(std.mem.sliceAsBytes(key));
        return c.final();
    }
    pub fn eql(_: @This(), a: []bool, b: []bool) bool {
        return std.mem.eql(bool, a, b);
    }
};

pub const FuncSigKeyContext = struct {
    pub fn hash(_: @This(), key: FuncSigKey) u64 {
        var c = std.hash.Wyhash.init(0);
        const bytes: [*]const u8 = @ptrCast(key.params_ptr);
        c.update(bytes[0..key.params_len*4]);
        c.update(std.mem.asBytes(&key.ret));
        c.update(std.mem.asBytes(&key.extern_));
        c.update(std.mem.asBytes(&key.scope_param_idx));
        return c.final();
    }
    pub fn eql(_: @This(), a: FuncSigKey, b: FuncSigKey) bool {
        if (!std.mem.eql(*cy.Type, @ptrCast(a.params_ptr[0..a.params_len]), @ptrCast(b.params_ptr[0..b.params_len]))) {
            return false;
        }
        if (a.ret != b.ret) {
            return false;
        }
        return a.extern_ == b.extern_ and a.scope_param_idx == b.scope_param_idx;
    }
};

test "sema internals." {
    // `Local` holds a bare union, which carries a hidden tag only with runtime safety.
    // The borrow tracking fields (`active_ex_borrows`, `ex_borrow`) added a word in 2026-11 (F-25).
    // `LocalVarS.init_node` (where a value came from, for error hints) added a pointer in 2026-11.
    // `borrow_via`, `borrow_alias`, `borrow_field` and `borrow_inline` (the use of an exclusive borrow, F-167) added
    // two `LocalId`, a `u16` and a `bool` in 2026-11.
    // `borrow_deep` (a borrow of a `scope` function behind another reference, N-42) added a word in 2026-12.
    // `LocalVarS.branch_created` (the borrows of the branches of an `if` expression, N-218) added two `u32` in 2026-12.
    // `seq_owned` (an operand held for its consumer, N-237) added a word on 32-bit in 2026-12. 64-bit had room for it.
    if (cy.is32Bit) {
        try t.eq(if (std.debug.runtime_safety) 76 else 72, @sizeOf(Local));
        try t.eq(16, @sizeOf(FuncSig));
    } else {
        try t.eq(if (std.debug.runtime_safety) 96 else 88, @sizeOf(Local));
        try t.eq(24, @sizeOf(FuncSig));
    }
}

/// TODO: Cache this by `elem_t`.
pub fn getPtrType(c: *cy.Chunk, child_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(child_t);
    const sym = try cy.template.expand_template(c, c.sema.ptr_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn get_ptr_span_type(c: *cy.Chunk, elem_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(elem_t);
    const sym = try cy.template.expand_template(c, c.sema.ptr_span_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn getRefType(c: *cy.Chunk, child_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(child_t);
    const sym = try cy.template.expand_template(c, c.sema.ref_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

/// The open result type `!T`.
pub fn getResultType(c: *cy.Chunk, child_t: *cy.Type) !*cy.Type {
    return getErrorResultType(c, child_t, c.sema.error_t);
}

/// `E!T`. `err_t` is `error` for the open `!T`, otherwise an error set type.
pub fn getErrorResultType(c: *cy.Chunk, child_t: *cy.Type, err_t: *cy.Type) !*cy.Type {
    const args = [_]cy.Value{ cy.Value.initType(child_t), cy.Value.initType(err_t) };
    const sym = try cy.template.expand_template(c, c.sema.result_tmpl, &.{ c.sema.type_t, c.sema.type_t }, &args);
    return sym.getStaticType().?;
}

/// The result type `res_t` with the error type `err_t` instead of its own.
pub fn withResultErrType(c: *cy.Chunk, res_t: *cy.Type, err_t: *cy.Type) !*cy.Type {
    const result_t = res_t.cast(.result);
    if (result_t.err_t == err_t) return res_t;
    return getErrorResultType(c, result_t.child_t, err_t);
}

/// Registers a named error set (`type E error:`) so that a union with the same names is that type.
pub fn registerErrorSet(s: *Sema, set_t: *cy.Type) !void {
    const set = cy.types.errSetOf(set_t).?;
    const res = try s.err_set_map.getOrPut(s.alloc, set.names);
    if (!res.found_existing) {
        res.value_ptr.* = set_t;
    }
}

/// Returns `a || b` of two error set types. Sets with the same names are the same type, so when the union has the names
/// of `a` or `b` (or of a named set declared before), that type is returned. Otherwise the union is a set without a
/// name of its own, and it is shown as the named sets that it is made of (`FsError || ParseError`).
pub fn unionErrorSets(c: *cy.Chunk, a: *cy.Type, b: *cy.Type, node: *ast.Node) !*cy.Type {
    const sa = cy.types.errSetOf(a).?;
    const sb = cy.types.errSetOf(b).?;

    var names: std.ArrayListUnmanaged(u32) = .empty;
    defer names.deinit(c.alloc);
    var i: usize = 0;
    var j: usize = 0;
    while (i < sa.names.len or j < sb.names.len) {
        if (j == sb.names.len or (i < sa.names.len and sa.names[i] < sb.names[j])) {
            try names.append(c.alloc, sa.names[i]);
            i += 1;
        } else if (i == sa.names.len or sb.names[j] < sa.names[i]) {
            try names.append(c.alloc, sb.names[j]);
            j += 1;
        } else {
            try names.append(c.alloc, sa.names[i]);
            i += 1;
            j += 1;
        }
    }
    if (std.mem.eql(u32, names.items, sa.names)) return a;
    if (std.mem.eql(u32, names.items, sb.names)) return b;
    if (c.sema.err_set_map.get(names.items)) |existing| return existing;

    // The named parts, sorted and unique.
    var parts: std.ArrayListUnmanaged([]const u8) = .empty;
    defer parts.deinit(c.alloc);
    var named_names: [2]?[]const u8 = .{ null, null };
    defer for (named_names) |name| if (name) |n| c.alloc.free(n);
    for ([_]*cy.Type{ a, b }, 0..) |operand, k| {
        const set = cy.types.errSetOf(operand).?;
        if (set.hasName()) {
            // The name has the module when the set is declared in another one (`json.Error`). It can also be the alias
            // of a union.
            named_names[k] = try c.sema.allocTypeName(operand);
            try parts.append(c.alloc, named_names[k].?);
        } else {
            try parts.appendSlice(c.alloc, set.parts);
        }
    }
    std.mem.sort([]const u8, parts.items, {}, lessThanStr);
    var w: std.Io.Writer.Allocating = .init(c.alloc);
    defer w.deinit();
    var owned_parts: std.ArrayListUnmanaged([]const u8) = .empty;
    errdefer {
        for (owned_parts.items) |part| c.alloc.free(part);
        owned_parts.deinit(c.alloc);
    }
    for (parts.items, 0..) |part, k| {
        if (k > 0 and std.mem.eql(u8, part, parts.items[k - 1])) continue;
        if (owned_parts.items.len > 0) try w.writer.writeAll(" || ");
        try w.writer.writeAll(part);
        try owned_parts.append(c.alloc, try c.alloc.dupe(u8, part));
    }

    const set = try c.alloc.create(cy.types.ErrorSet);
    // The type owns the set once it is created, and `Type.destroy` frees it.
    var owned_by_type = false;
    errdefer if (!owned_by_type) c.alloc.destroy(set);
    const owned_names = try c.alloc.dupe(u32, names.items);
    errdefer if (!owned_by_type) c.alloc.free(owned_names);
    const union_name = try w.toOwnedSlice();
    errdefer if (!owned_by_type) c.alloc.free(union_name);
    const parts_slice = try owned_parts.toOwnedSlice(c.alloc);
    errdefer if (!owned_by_type) {
        for (parts_slice) |part| c.alloc.free(part);
        c.alloc.free(parts_slice);
    };
    set.* = .{
        .names = owned_names,
        .named = false,
        .parts = parts_slice,
        .union_name = union_name,
    };
    const new_t = try c.sema.createType(.raw, .{ .bits = 64, .distinct = true, .err_set = set });
    owned_by_type = true;
    const parent: *cy.Sym = c.sema.result_tmpl.head.parent.?;
    _ = try c.createTypeSym(parent, union_name, new_t, node);
    try sema_type.ensure_resolved_type(c, new_t, node);
    try c.sema.err_set_map.put(c.alloc, owned_names, new_t);
    return new_t;
}

fn lessThanStr(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// Hash map context for the names of an error set.
pub const ErrorSetNamesContext = struct {
    pub fn hash(_: ErrorSetNamesContext, key: []const u32) u64 {
        return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(key));
    }
    pub fn eql(_: ErrorSetNamesContext, a: []const u32, b: []const u32) bool {
        return std.mem.eql(u32, a, b);
    }
};

pub fn getOptionType(c: *cy.Chunk, child_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(child_t);
    const sym = try cy.template.expand_template(c, c.sema.option_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn get_ex_borrow_type(c: *cy.Chunk, child_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(child_t);
    const sym = try cy.template.expand_template(c, c.sema.ex_borrow_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn getBorrowType(c: *cy.Chunk, child_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(child_t);
    const sym = try cy.template.expand_template(c, c.sema.borrow_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn getFuncPtrType(c: *cy.Chunk, sig: *FuncSig) !*cy.Type {
    const arg = cy.Value.initFuncSig(sig);
    const sym = try cy.template.expand_template(c, c.sema.func_ptr_tmpl, &.{c.sema.funcsig_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn getOpaqueFuncType(c: *cy.Chunk, funcptr_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(funcptr_t);
    const sym = try cy.template.expand_template(c, c.sema.opaque_func_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn getFuncType(c: *cy.Chunk, funcptr_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(funcptr_t);
    const sym = try cy.template.expand_template(c, c.sema.func_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn getFuncSymType(c: *cy.Chunk, sig: *FuncSig) !*cy.Type {
    const arg = cy.Value.initFuncSig(sig);
    const sym = try cy.template.expand_template(c, c.sema.func_sym_tmpl, &.{c.sema.funcsig_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn getGeneratorType(c: *cy.Chunk, arg_t: *cy.Type) !*cy.Type {
    const arg = cy.Value.initType(arg_t);
    const sym = try cy.template.expand_template(c, c.sema.generator_tmpl, &.{c.sema.type_t}, &.{ arg });
    return sym.getStaticType().?;
}

pub fn get_span_type(c: *cy.Chunk, elem_t: *cy.Type) !*cy.Type {
    const elem = cy.Value.initType(elem_t);
    const sym = try cy.template.expand_template(c, c.sema.span_tmpl, &.{c.sema.type_t}, &.{ elem });
    return sym.getStaticType().?;
}

pub fn get_const_span_type(c: *cy.Chunk, elem_t: *cy.Type) !*cy.Type {
    const elem = cy.Value.initType(elem_t);
    const sym = try cy.template.expand_template(c, c.sema.const_span_tmpl, &.{c.sema.type_t}, &.{ elem });
    return sym.getStaticType().?;
}

pub fn get_slice_type(c: *cy.Chunk, elem_t: *cy.Type) !*cy.Type {
    const elem = cy.Value.initType(elem_t);
    const sym = try cy.template.expand_template(c, c.sema.slice_tmpl, &.{c.sema.type_t}, &.{ elem });
    return sym.getStaticType().?;
}

pub fn getArrayType(c: *cy.Chunk, elem_t: *cy.Type) !*cy.Type {
    const elem = cy.Value.initType(elem_t);
    const sym = try cy.template.expand_template(c, c.sema.array_tmpl, &.{c.sema.type_t}, &.{ elem });
    return sym.getStaticType().?;
}

pub fn getMapType(c: *cy.Chunk, key_t: *cy.Type, val_t: *cy.Type) !*cy.Type {
    const key = cy.Value.initType(key_t);
    const val = cy.Value.initType(val_t);
    const sym = try cy.template.expand_template(c, c.sema.map_tmpl, &.{c.sema.type_t, c.sema.type_t}, &.{ key, val });
    return sym.getStaticType().?;
}

pub fn getVectorType(c: *cy.Chunk, elem_t: *cy.Type, n: i64) !*cy.Type {
    const n_arg = cy.Value.initInt(n);
    const elem_arg = cy.Value.initType(elem_t);
    const sym = try cy.template.expand_template(c, c.sema.vector_tmpl, &.{c.sema.type_t, c.sema.i64_t}, &.{ elem_arg, n_arg });
    return sym.getStaticType().?;
}

pub fn getEqFunc(c: *cy.Chunk, type_: *cy.Type, node: ?*ast.Node) !*cy.Func {
    const param = cy.Value.initType(type_);
    const func = try cy.template.expandFuncTemplate(c, c.sema.eq_fn.data.generic, &.{c.sema.type_t}, &.{param}, node);
    return func;
}

pub fn getCopyFunc(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !*cy.Func {
    return type_.copy_ctor orelse {
        const param = cy.Value.initType(type_);
        const func = try cy.template.expandFuncTemplate(c, c.sema.copy_fn.data.generic, &.{c.sema.type_t}, &.{param}, node);
        type_.copy_ctor = func;
        return func;
    };
}

pub fn get_partial_dtor(c: *cy.Chunk, type_: *cy.Type, layout: *PartialStructLayout, node: *ast.Node) !*cy.Func {
    const arg0 = cy.Value.initType(type_);
    const arg1 = cy.Value.initPtr(layout);
    const func = try cy.template.expandFuncTemplate(c, c.sema.partial_dtor_fn.data.generic, &.{c.sema.type_t, c.sema.partial_struct_layout_t}, &.{arg0, arg1}, node);
    return func;
}

/// Destructs the members of a `type_` without calling its custom `@deinit` (`sema_local.semaConsumeLocal`).
pub fn getMembersDtorFunc(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !*cy.Func {
    const param = cy.Value.initType(type_);
    return cy.template.expandFuncTemplate(c, c.sema.members_dtor_fn.data.generic, &.{c.sema.type_t}, &.{param}, node);
}

/// The destructor of `type_`, which the runtime can also find by the type (`core.getTypeDtor`). It is reached every
/// time it is asked for, also when it is cached: a failed compile takes back the reached mark of what it reached.
pub fn getDtorFunc(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !*cy.Func {
    const func = type_.dtor orelse b: {
        const param = cy.Value.initType(type_);
        const func = try cy.template.expandFuncTemplate(c, c.sema.dtor_fn.data.generic, &.{c.sema.type_t}, &.{param}, node);
        type_.dtor = func;
        break :b func;
    };
    try c.ir.reach(func);
    return func;
}

/// The function that destroys a heap object of `type_`. The runtime finds it by the type of the object
/// (`core.getDeinitObject`: a boxed value, the captures of a closure, a trait object), so it is reached like
/// `getDtorFunc`.
pub fn getDeinitObjFunc(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !*cy.Func {
    const func = type_.deinit_obj orelse b: {
        const param = cy.Value.initType(type_);
        const func = try cy.template.expandFuncTemplate(c, c.sema.deinit_obj_tmpl, &.{c.sema.type_t}, &.{param}, node);
        type_.deinit_obj = func;
        break :b func;
    };
    try c.ir.reach(func);
    return func;
}

/// The function that sends a heap object of `type_` that a trait object `^Dyn[T]` holds. The runtime finds it by the
/// type of the object (`core.getSendObject`), so it is reached like `getDeinitObjFunc`, but only once the program can
/// send a trait object (`noteDynObj`, `docs/decisions/project_dyn_send.md`).
pub fn getSendObjFunc(c: *cy.Chunk, type_: *cy.Type, node: ?*ast.Node) !*cy.Func {
    const func = type_.send_obj orelse b: {
        const param = cy.Value.initType(type_);
        const func = try cy.template.expandFuncTemplate(c, c.sema.send_obj_tmpl, &.{c.sema.type_t}, &.{param}, node);
        type_.send_obj = func;
        break :b func;
    };
    try c.ir.reach(func);
    return func;
}

/// Whether the program can send a trait object or a closure (`Sema.send_dyn_fn`).
pub fn canSendObjects(s: *const Sema) bool {
    return s.send_dyn_fn.info.reached or s.send_func_fn.info.reached;
}

/// A trait object or a closure holds a heap object of `type_`, the type that marks the object. Its `send_obj` is made
/// now if the program can send one, and otherwise when it comes to (`Compiler.semaReachedFuncs`).
pub fn noteDynObj(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !void {
    type_.dyn_obj = true;
    if (canSendObjects(c.sema)) _ = try getSendObjFunc(c, type_, node);
}

pub fn getToPrintStringFunc(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !*cy.Func {
    const param = cy.Value.initType(type_);
    const func = try cy.template.expandFuncTemplate(c, c.sema.to_print_string_fn.data.generic, &.{c.sema.type_t}, &.{param}, node);
    return func;
}

/// A `[&]T` or a `[&const]T`.
pub fn isSpanLike(c: *cy.Chunk, type_: *cy.Type) bool {
    return type_.isInstanceOf(c.sema.span_tmpl) or type_.isInstanceOf(c.sema.const_span_tmpl);
}
