const std = @import("std");
const cy = @import("cyber.zig");
const TypeId = cy.TypeId;
const sema = cy.sema;
const log = cy.log.scoped(.ir);
const ast = cy.ast;

/// An IR is useful because the AST isn't suited to represent the result of sema.
/// The goal for the IR is to handle most of the heavy lifting such as type checking, lifetimes, arc, and  destructors.
/// This should allow codegen to perform a simple translation from the IR.
/// The IR is generated during the sema pass and thrown away after it is consumed by codegen.
///
/// A couple of reasons for an IR:
/// 1. Since there are static types and symbols, some statements and expressions become irrelevant.
/// 2. Backpatching for param copies and capturing variables.
/// 3. Additional IR can be added such as extracting managed temps into locals, perform value copying,
///    ARC retain/release, static variable initializers, and zero values.
/// 4. Keeps bytecode generation a simple translation: `mir_lower.zig` lowers the tree IR to the MIR, which
///    `mir_bc.zig` generates (`codegen.zig`).
///
/// The IR is a tree of nodes allocated from the arena of `Buffer`, linked by pointers.
/// A stmt node starts with its code and its AST node, then a pointer to the next stmt of its block (`Stmt.next`).
/// An expr node starts with its code, its AST node and its type (`Expr.type`).
/// Data specific to a node's code follows that header (`StmtImpl`, `ExprImpl`).

pub const StmtCode = enum(u8) {
    /// Main block. Only one chunk has IR for the main block.
    mainBlock,

    /// A function with its parameters and its body (`FuncBlock`).
    funcBlock,

    declare_local,
    discard,

    // For recovering local lifetimes and break control flow.
    block,

    // For recovering local lifetimes.
    pop_locals,

    if_block,
    switch_stmt,
    loop_block,
    forRangeStmt,
    yield,
    await_,
    breakpoint,
    suspend_,
    ret,
    ret_gen,
    break_,
    continue_,
    trap,

    set_local,
    set_ret,
    set_field,
    set_global,
    set_deref,

    release,

    /// Nop with a label.
    /// This can be useful for debugging without introducing any value management. e.g. In $destruct.
    nop_label,
};

pub const Continue = struct {
    base: Stmt = undefined,

    // Offset from the function's block.
    block_offset: u32,
};

pub const Break = struct {
    base: Stmt = undefined,

    // Offset from the function's block.
    block_offset: u32,
};

pub const SimpleStmt = struct {
    base: Stmt = undefined,
};

pub const Stmt = extern struct {
    code: StmtCode,
    node: *ast.Node,
    next: ?*Stmt,

    pub fn cast(self: *Stmt, comptime code: StmtCode) *StmtImpl(code) {
        if (cy.Trace) {
            if (self.code != code) {
                std.debug.panic("Expected {}, found {}.", .{code, self.code});
            }
        }
        return @ptrCast(@alignCast(self));
    }
};

pub const ExprCode = enum(u8) {
    and_op,
    bitcast,
    captured,
    case_cond,
    cast,
    const8,
    const16,
    const32,
    const64,
    falsev,
    field,
    func,
    func_ptr,
    init,
    init_case,
    init_zero,
    is_zero,
    lambda,
    lift,
    local,
    global,
    string,
    truev,
    undef,
    voidv,
    switch_case,
    or_op,
    neg,
    not,
    xor,
    lsl,
    asr,
    lsr,
    add,
    sub,
    imul,
    mul,
    idiv,
    div,
    mod,
    imod,
    fadd,
    fsub,
    fmod,
    fmul,
    fneg,
    fdiv,
    fabs,
    cmp,
    f2i,
    i2f,
    zext,
    sext,
    binary_op,
    unary_op,
    call_ptr,
    call_union,
    call,
    call_trait,
    retain,

    gen_next,
    gen_end,
    fiber_resume,

    unwrap_addr,
    unwrap_nz,
    trait,
    address_of,
    deref,
    trunc,
    case,
};

pub const SimpleExpr = extern struct {
    base: Expr = undefined,
};

pub const Expr = extern struct {
    code: ExprCode,
    node: *ast.Node,
    type: *cy.Type,

    pub fn cast(self: *Expr, comptime code: ExprCode) *ExprImpl(code) {
        if (cy.Trace) {
            if (self.code != code) {
                std.debug.panic("Expected {}, found {}.", .{code, self.code});
            }
        }
        return @ptrCast(@alignCast(self));
    }
};

pub const Condition = enum(u8) {
    eq,
    ne,
    gt,
    ge,
    lt,
    le,
    ult,
    ule,
    ugt,
    uge,

    pub fn isUnsigned(self: *Condition) bool {
        switch (self.*) {
            .ult, .ule, .ugt, .uge => return true,
            else => return false,
        }
    }
};

pub const GenNext = extern struct {
    base: Expr = undefined,
    gen: *Expr,
};

pub const GenEnd = extern struct {
    base: Expr = undefined,
    gen: *Expr,
};

pub const Compare = extern struct {
    base: Expr = undefined,
    left: *Expr,
    right: *Expr,
    cond: Condition,
};

pub const Case = extern struct {
    base: Expr = undefined,
    child: *Expr,
    union_t: *cy.Type,
    case: u32,
};

pub const Yield = extern struct {
    base: Stmt = undefined,
    deinit_head: ?*Stmt,
    ret_opt_t: *cy.Type,
    end: bool,
};

pub const ReturnGen = extern struct {
    base: Stmt = undefined,
    deinit_head: ?*Stmt,
    gen_t: *cy.Type,
    next_t: *cy.Type,
};

pub const Return = extern struct {
    base: Stmt = undefined,
    return_value: bool,
};

pub const Release = extern struct {
    base: Stmt = undefined,
    reg: u32,
    optional: bool,
    deinit_obj: *cy.Func,
};

pub const Retain = extern struct {
    base: Expr = undefined,
    expr: *Expr,
};

pub const Lift = extern struct {
    base: Expr = undefined,
    child: *Expr,
};

pub const Trunc = extern struct {
    base: Expr = undefined,
    expr: *Expr,
    from_bits: u8,
    to_bits: u8,
};

pub const Await = extern struct {
    base: Stmt = undefined,
    expr: *Expr,
};

pub const AddressOf = extern struct {
    base: Expr = undefined,
    expr: *Expr,
};

pub const Deref = extern struct {
    base: Expr = undefined,
    expr: *Expr,
};

pub const Trait = extern struct {
    base: Expr = undefined,
    ref: *Expr,
    impl_t: *cy.Type,
    generic_t: *cy.types.GenericTrait,
    trait_t: *cy.Type,
};

pub const UnwrapAddr = extern struct {
    base: Expr = undefined,
    choice: *Expr,
    tag: u8,
};

pub const UnwrapNZ = extern struct {
    base: Expr = undefined,
    option: *Expr,
};

pub const PopLocals = extern struct {
    base: Stmt = undefined,
    local_end: usize,
};

pub const Block = extern struct {
    base: Stmt = undefined,
    bodyHead: ?*Stmt,
};

pub const SwitchStmt = extern struct {
    base: Stmt = undefined,
    cases: [*]*Expr,
    numCases: u32,
};

const Loc = u32;
const Reg = packed struct {
    id: u31,
    temp: bool,
};

pub const SwitchCase = extern struct {
    base: Expr = undefined,
    // else case if `numConds` == 0.
    numConds: u32,
    body_head: ?*Stmt,
    conds: [*]*Expr,
    fallthrough: bool,
};

pub const CaseCond = extern struct {
    base: Expr = undefined,
    body_head: ?*Stmt,
    expr: *Expr,
};

pub const LoopBlock = extern struct {
    base: Stmt = undefined,
    body_head: ?*Stmt,
};

pub const Captured = extern struct {
    base: Expr = undefined,
    idx: u8,
};

pub const Bitcast = extern struct {
    base: Expr = undefined,
    expr: *Expr,
};

pub const Cast = extern struct {
    base: Expr = undefined,
    expr: *Expr,
    type: *cy.Type,
    isRtCast: bool,
};

/// The field `idx` of the receiver `rec`. For a nested field (`a.b.c`), `rec` is a `Field` too.
pub const Field = extern struct {
    base: Expr = undefined,
    /// Receiver.
    rec: *Expr,

    /// Field index of receiver.
    idx: u8,
};

pub const SetField = extern struct {
    base: Stmt = undefined,
    field: *Expr,
    right: *Expr,
};

pub const Init = extern struct {
    base: Expr = undefined,
    args: [*]*Expr,
    nargs: u32,
};

pub const InitZero = extern struct {
    base: Expr = undefined,
    size: u64,
};

pub const InitCase = extern struct {
    base: Expr = undefined,
    child: *Expr,
    case: u32,
};

pub const ForRangeStmt = extern struct {
    base: Stmt = undefined,
    start: *Expr,
    end: *Expr,
    /// The step of `for (a..b).step_by(k)`, at least 1, or `null` for 1.
    step: ?*Expr,
    has_each_local: bool,
    eachLocal: u8,
    increment: bool,
    end_inclusive: bool,
    declHead: ?*Stmt,
    bodyHead: ?*Stmt,
};

/// An entry of `Buffer.borrow_roots`. `read` is set when the local was only read. A read of a borrow, a pointer or a
/// value that holds one can lead to a change of what the local points to, but not of the local. `replaces` is set when
/// the local itself is borrowed with `&&x` or `*x`, and not a part of it or what it points to: only that can replace a
/// reference. `shared` is set for a `&x` or `&x.a`, which cannot change a managed value.
pub const LentSet = std.StaticBitSet(256);

/// The local whose value holds the place: `x`, `x.a.b`. Null when the place is behind a reference.
pub fn valueRoot(expr: *Expr) ?u8 {
    const cur = valueBase(expr);
    return if (cur.code == .local) cur.cast(.local).id else null;
}

fn rootType(expr: *Expr) *cy.Type {
    return valueBase(expr).type;
}

/// Follows the parts of a value held in place: fields, the payload of an option (`o.?`) and of a case of a choice held by
/// value (`t.!pair`, a `deref` of an `unwrap_addr` of an `address_of`). A choice behind a pointer is not followed.
fn valueBase(expr: *Expr) *Expr {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .deref => {
                const ptr = cur.cast(.deref).expr;
                if (ptr.code != .unwrap_addr) return cur;
                const choice = ptr.cast(.unwrap_addr).choice;
                if (choice.code != .address_of) return cur;
                cur = choice.cast(.address_of).expr;
            },
            else => return cur,
        }
    }
}

pub const BorrowRoot = struct {
    id: u8,
    read: bool = false,
    replaces: bool = false,
    shared: bool = false,
};

/// Whether a local of the type reaches its value through a borrow or a pointer.
pub fn isIndirectType(type_: *cy.Type) bool {
    return switch (type_.kind()) {
        .borrow, .ex_borrow, .pointer, .borrow_trait, .ref_trait, .dyn_trait => true,
        else => false,
    };
}

/// Whether a value of the type is a number or an enum, which leads to no other memory.
pub fn isPlainType(type_: *cy.Type) bool {
    return switch (type_.kind()) {
        .int, .float, .bool, .enum_t => !type_.isManaged(),
        else => false,
    };
}

/// The IR id of the local at the root of a place: `x`, `x.a.b`, `p.*`, `p.a` of a borrow `p`.
/// What an entry of `Buffer.local_writes` does to its local.
pub const LocalWrite = struct {
    kind: enum { ex_borrow, whole, part },
    /// The field that a `part` write assigns (`h.p` of `h.p = &c`). Null for a write of the whole local.
    place: ?*Expr = null,
};

/// The local that the place `expr` is a part of, through fields, dereferences, unwraps, payloads and elements, as
/// `sema_alias.placeLocalRoot` finds it.
fn writeRoot(expr: *Expr) ?u8 {
    var cur = expr;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .case => cur = cur.cast(.case).child,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0 or !std.mem.startsWith(u8, call.func.name(), "@index")) return null;
                cur = call.args[0];
            },
            .local => return cur.cast(.local).id,
            else => return null,
        }
    }
    return null;
}

pub fn rootLocal(expr: *Expr) ?u8 {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .local => return cur.cast(.local).id,
            else => return null,
        }
    }
}

pub const Local = extern struct {
    base: Expr = undefined,
    id: u8,
    /// Whether this is the read of `move x`. If so, the local is dead from here on and the consumer owns the value
    /// (`sema_move.seqPush`).
    moved: bool = false,
};

pub const Lambda = extern struct {
    base: Expr = undefined,
    func: *cy.Func,

    // If `numCaptures` > 0, this is a closure.
    numCaptures: u8,
    captures: [*]u8,
    /// For each capture, the `^T` copy of the local that the closure keeps (`^copy(x)`), or null when it captures the
    /// local itself (`^T`, `&T`). The closure takes the new reference over (`Heap.owned_capture_bit`).
    copies: [*]?*Expr,

    // Captures locals and must be pinned. (Initialized as an `OpaqueFunc`)
    pinned_closure: bool,
};

pub const FuncBlock = extern struct {
    base: Stmt = undefined,
    func: *cy.Func,
    bodyHead: ?*Stmt,
    params: [*]FuncParam,

    // For methods only.
    parentType: ?*cy.Type,

    /// IR node count of the body, set by `inline_policy.can_inline` when the function is inlinable (`FuncInfo.bc_inline == 1`).
    bc_inline_cost: u32 = 0,
    /// The function has `#[inline]`, so every site is treated as hot.
    bc_inline_attr: bool = false,

    /// Mark a func block to skip generation.
    /// Useful for removing temporary compile-time functions.
    skip: bool = false,
};

pub const PushBlock = extern struct {
    maxLocals: u8,
};

pub const MainBlock = extern struct {
    base: Stmt = undefined,
    bodyHead: ?*Stmt,
};

pub const FuncParam = extern struct {
    reg: u8,
    namePtr: [*]const u8,
    nameLen: u16,
    declType: *cy.Type,

    pub fn name(self: FuncParam) []const u8 {
        return self.namePtr[0..self.nameLen];
    }
};

pub const Discard = extern struct {
    base: Stmt = undefined,
    expr: *Expr,
};

pub const DeclareLocal = extern struct {
    base: Stmt = undefined,
    name_ptr: [*]const u8,
    name_len: u16,
    decl_t: *cy.Type,
    id: u8,
    /// Whether the local holds an operand's value until the operation reads it (`sema_move.seqFlush`, `_seq`). Such a
    /// local is read once, and nothing writes it in between.
    seq: bool = false,
    /// For the capture of `for xs |x|` that copies an element of a `[]T`: the local of the mark of the buffer
    /// (`sema_alias.markLoopSlice`), or `cy.NullU8`. No element of the buffer is replaced while the mark holds, so the
    /// copy can stand in for the element without a reference of its own (`mir_elem.elideElemRetains`).
    elem_mark: u8 = cy.NullU8,

    // If null, only reserve the local.
    init: ?*Expr,

    pub fn name(self: DeclareLocal) []const u8 {
        return self.name_ptr[0..self.name_len];
    }
};

pub const Slice = extern struct {
    base: Expr = undefined,
    recvT: *cy.Type,
    rec: *Expr,
    left: *Expr,
    right: *Expr,
};

pub const BinOp2 = extern struct {
    base: Expr = undefined,
    left: *Expr,
    right: *Expr,
};

pub const BinOp = extern struct {
    base: Expr = undefined,
    leftT: *cy.Type,
    rightT: *cy.Type,
    op: cy.BinaryExprOp,
    left: *Expr,
    right: *Expr,
};

pub const SetDeref = extern struct {
    base: Stmt = undefined,
    ptr: *Expr,
    right: *Expr,
};

pub const SetReturn = extern struct {
    base: Stmt = undefined,
    right: *Expr,
};

pub const SetLocal = extern struct {
    base: Stmt = undefined,
    id: u8,
    right: *Expr,
};

pub const SetGlobal = extern struct {
    base: Stmt = undefined,
    sym: *cy.Sym,
    expr: *Expr,
};

pub const Global = extern struct {
    base: Expr = undefined,
    sym: *cy.Sym,
};

pub const FuncPtr = extern struct {
    base: Expr = undefined,
    func: *cy.Func,
};

pub const Func = extern struct {
    base: Expr = undefined,
    expr: *Expr,
};

pub const Call = extern struct {
    base: Expr = undefined,
    func: *cy.Func,
    numArgs: u8,
    args: [*]const *Expr,
};

pub const CallTrait = extern struct {
    base: Expr = undefined,
    trait: *Expr,
    args: [*]*Expr,
    nargs: u8,
    vtable_idx: u8,
    /// The index in `args` of the `scope` parameter of the method, or `cy.NullU8` for the receiver, which a trait
    /// declaration does not name.
    scope_idx: u8 = 255,
};

pub const CallPtr = extern struct {
    base: Expr = undefined,
    callee: *Expr,
    args: [*]*Expr,
    nargs: u8,
};

pub const CallUnion = extern struct {
    base: Expr = undefined,
    callee: *Expr,
    args: [*]*Expr,
    nargs: u8,
};

pub const Const64 = extern struct {
    base: Expr = undefined,
    val: u64,
};

pub const Const16 = extern struct {
    base: Expr = undefined,
    val: u16,
};

pub const Const32 = extern struct {
    base: Expr = undefined,
    val: u32,
};

pub const Const8 = extern struct {
    base: Expr = undefined,
    val: u8,
};

pub const IsZero = extern struct {
    base: Expr = undefined,
    child: *Expr,
};

pub const NopLabel = extern struct {
    base: Stmt = undefined,
    label_idx: usize,
    label_len: usize,
};

pub const String = extern struct {
    base: Expr = undefined,
    raw_ptr: [*]const u8,
    raw_len: usize,

    pub fn raw(self: *String) []const u8 {
        return self.raw_ptr[0..self.raw_len];
    }
};

pub const UnOp = extern struct {
    base: Expr = undefined,
    expr: *Expr,
    childT: *cy.Type,
    op: cy.UnaryOp,
};

pub const Widen = extern struct {
    base: Expr = undefined,
    expr: *Expr,
    src_bits: u32,
};

pub const UnOp2 = extern struct {
    base: Expr = undefined,
    expr: *Expr,
};

pub const StmtBlock = extern struct {
    first: ?*Stmt,
    last: ?*Stmt,
};

pub const IfBlock = extern struct {
    base: Stmt = undefined,
    cond_expr: *Expr,
    body_head: ?*Stmt,
};

pub fn StmtImpl(comptime code: StmtCode) type {
    return comptime switch (code) {
        .mainBlock => MainBlock,
        .funcBlock => FuncBlock,
        .declare_local => DeclareLocal,
        .discard => Discard,
        .if_block => IfBlock,
        .forRangeStmt => ForRangeStmt,
        .set_local => SetLocal,
        .set_ret => SetReturn,
        .set_field => SetField,
        .set_global => SetGlobal,
        .set_deref => SetDeref,
        .block => Block,
        .pop_locals => PopLocals,
        .loop_block => LoopBlock,
        .switch_stmt => SwitchStmt,
        .release => Release,
        .nop_label => NopLabel,
        .yield => Yield,
        .await_ => Await,
        .breakpoint => SimpleStmt,
        .suspend_ => SimpleStmt,
        .ret_gen => ReturnGen,
        .ret => Return,
        .break_ => Break,
        .continue_ => Continue,
        else => SimpleStmt,
    };
}

pub fn ExprImpl(comptime code: ExprCode) type {
    const res = switch (code) {
        .lambda => Lambda,
        .switch_case => SwitchCase,
        .case_cond => CaseCond,
        .call_ptr => CallPtr,
        .call_union => CallUnion,
        .call => Call,
        .call_trait => CallTrait,
        .sext,
        .zext => Widen,
        .f2i,
        .i2f,
        .fabs,
        .fneg,
        .neg,
        .not => UnOp2,
        .unary_op => UnOp,
        .binary_op => BinOp,
        .cmp => Compare,
        .fadd,
        .fsub,
        .fmod,
        .fmul,
        .fdiv,
        .asr,
        .lsr,
        .lsl,
        .xor,
        .or_op,
        .and_op,
        .add,
        .sub,
        .imul,
        .mul,
        .idiv,
        .div,
        .imod,
        .mod => BinOp2,
        .global => Global,
        .func_ptr => FuncPtr,
        .func => Func,
        .const64 => Const64,
        .const32 => Const32,
        .const16 => Const16,
        .const8 => Const8,
        .is_zero => IsZero,
        .local => Local,
        .string => String,
        .init => Init,
        .init_case => InitCase,
        .init_zero => InitZero,
        .lift => Lift,
        .retain => Retain,
        .field => Field,
        .cast => Cast,
        .bitcast => Bitcast,
        .captured => Captured,
        .unwrap_addr => UnwrapAddr,
        .unwrap_nz => UnwrapNZ,
        .case => Case,
        .trait => Trait,
        .address_of => AddressOf,
        .deref => Deref,
        .trunc => Trunc,
        .gen_next => GenNext,
        .gen_end => GenEnd,
        .fiber_resume => UnOp2,
        else => SimpleExpr,
    };
    if (@typeInfo(res).@"struct".layout != .@"extern") {
        @compileError(@typeName(res));
    }
    return res;
}

/// The IR of a chunk: the nodes live in `arena` until codegen has consumed them.
pub const Buffer = struct {
    arena: std.heap.ArenaAllocator,
    alloc: std.mem.Allocator,

    /// Used to store strings.
    buf: std.ArrayList(u8),

    stmtBlockStack: std.ArrayList(StmtBlock),

    /// Main and func blocks.
    func_blocks: std.ArrayList(*Stmt),

    /// Number of pending operands in `Chunk.seq_pending`. A statement that is added while operands are pending
    /// runs before the expression they belong to, so they are evaluated first (`sema_move.seqFlush`).
    seq_pending: usize = 0,

    /// Number of call expressions created so far. Tells whether analyzing an expression produced a call
    /// (`sema_assign.holdOperand`). A call of a builtin index (`pureCall`) is not counted: it changes no place.
    call_count: u32 = 0,

    /// Number of call expressions created so far, a builtin index included. It can panic, so a place that a statement
    /// finds before its value keeps its order to it (`sema_assign.StorePlace`).
    any_call_count: u32 = 0,

    /// `call_count` without the release of a temporary (`@destruct`). A key of `m[k] op= y` that is a place is held only
    /// when it calls a function itself (`sema_assign.holdOperand`, N-236).
    key_call_count: u32 = 0,

    /// `key_call_count` without the `@init` of a builtin type (`?V(v)`), which only wraps a value. A call after a branch
    /// expression in the same argument can change what the branch borrowed (`sema_alias.BranchLocal.end_calls`, N-362).
    code_call_count: u32 = 0,

    /// The locals (IR ids) that an expression can change a place through, in order. An entry is added for the local at
    /// the root of a place whose address is taken (`&x`, `&x.a`, `&p.*`, a `&self` receiver) and for each read of a
    /// local that holds a borrow or a pointer. Tells whether a later operand can change a place
    /// (`sema_move.seqMayChange`).
    borrow_roots: std.ArrayListUnmanaged(BorrowRoot) = .empty,

    /// The IR ids of the locals that a statement assigns (`set_local`), assigns a field of (`set_field`) or borrows
    /// exclusively (`&&i`), in order. A path that is read again after the statement cannot trust such a local as an
    /// index (`sema_alias.slicePath`) or as its start (`sema_alias.rootWritten`).
    local_writes: std.ArrayListUnmanaged(u8) = .empty,
    /// For each entry of `local_writes`, what it writes (`sema_alias.rootWritten`).
    local_write_infos: std.ArrayListUnmanaged(LocalWrite) = .empty,

    /// The IR ids of the parameters of the current proc that the caller lends and that hold their value (a `str`, a
    /// struct: `Type.lentValue`), and the first node that writes one of them or a member of it. `sema_local.lendParams`
    /// copies a parameter whose body writes it, so such a node is an internal error (`sema_local.popProc2`).
    lent: LentSet = .empty,
    lent_write: ?*ast.Node = null,

    /// `Compiler.reached_funcs`, where a function goes when IR first refers to it (`FuncInfo.reached`).
    reached_funcs: ?*std.ArrayListUnmanaged(*cy.Func) = null,
    reached_alloc: std.mem.Allocator = undefined,

    /// Tells a call of a builtin index from other calls (`pureCall`).
    compiler: ?*cy.Compiler = null,

    pub fn init(self: *Buffer, alloc: std.mem.Allocator) void {
        self.* = .{
            .arena = .{ .child_allocator = alloc, .state = .{} },
            .alloc = undefined,
            .stmtBlockStack = .empty,
            .func_blocks = .empty,
            .buf = .empty,
        };
        self.alloc = self.arena.allocator();
    }

    /// Whether `func` is the index of a builtin list, a span, a string or a fixed-size array (`xs[j]`, `xs[a..b]`). It
    /// changes nothing and calls no code of the program, so a call of it does not count in `call_count`: a place read
    /// before it cannot have changed (`sema_move.seqMayChange`, `xs[i] == xs[j]`). It can still panic, in its order. An
    /// `@index` that returns a copy is not one when the copy runs code of the program (a `@copy` of `[&const]U`).
    pub fn pureCall(self: *Buffer, func: *cy.Func) bool {
        const name = func.name();
        const by_value = std.mem.eql(u8, name, "@index");
        if (!std.mem.eql(u8, name, "@index_addr") and !by_value and !std.mem.eql(u8, name, "@slice")) return false;
        if (by_value) {
            var path: cy.sema_call.TypePath = .{};
            if (cy.sema_call.copyRunsProgram(func.sig.ret, &path)) return false;
        }
        const comp = self.compiler orelse return false;
        const decl = func.decl orelse return false;
        if (!comp.chunks.items[decl.src()].is_builtin) return false;
        const params = func.sig.params();
        if (params.len == 0) return false;
        const rec_t = params[0].get_type();
        const t = rec_t.getRefLikeChild() orelse rec_t;
        if (t.kind() == .vector or t.id() == cy.types.BuiltinTypes.Str) return true;
        const s = comp.sema;
        return t.isInstanceOf(s.slice_tmpl) or t.isInstanceOf(s.span_tmpl) or t.isInstanceOf(s.const_span_tmpl);
    }

    /// Whether `func` is the `@init` of a type that a builtin module declares and runs no code of the program (`?V(v)`,
    /// not `str(x)`, which runs the `text()` of `x`).
    fn builtinInit(self: *Buffer, func: *cy.Func) bool {
        if (!std.mem.eql(u8, func.name(), "@init")) return false;
        const comp = self.compiler orelse return false;
        const decl = func.decl orelse return false;
        const chunk = comp.chunks.items[decl.src()];
        if (!chunk.is_builtin) return false;
        // Only a wrap of the value itself: an option or a choice around it, whose copy runs no `@copy` of the program.
        const ret_t = func.sig.ret;
        if (ret_t.kind() != .option) return false;
        if (!cy.sema_call.builtinInstanceRunsNone(chunk, func)) return false;
        for (func.sig.params()) |param| {
            var path: cy.sema_call.TypePath = .{};
            if (cy.sema_call.copyRunsProgram(param.get_type(), &path)) return false;
        }
        return true;
    }

    /// Whether `func` is a function of a builtin module that can run no code of the program and change no place of it:
    /// no type argument around it carries code (`builtinInstanceRunsNone`), and every parameter is a value that reaches
    /// no memory it could write, plain data or a `str`, also by a shared borrow or as a `[&const]T` of them
    /// (`name + 'x'`). A list, even by a shared borrow (`&[]T`), can be changed (`xs.set`, `xs.sort`), so a call with
    /// one counts, unless the function only reads its arguments: a copy that runs no `@copy` of the program (of a
    /// `str`), a list literal (`@lit_sequence`), a string template (`interpolate`) and `len`.
    fn builtinRunsNone(self: *Buffer, func: *cy.Func) bool {
        const comp = self.compiler orelse return false;
        const decl = func.decl orelse return false;
        const chunk = comp.chunks.items[decl.src()];
        if (!chunk.is_builtin) return false;
        if (!cy.sema_call.builtinInstanceRunsNone(chunk, func)) return false;
        const name = func.name();
        if (std.mem.eql(u8, name, "@copy")) {
            var path: cy.sema_call.TypePath = .{};
            return !cy.sema_call.copyRunsProgram(func.sig.ret, &path);
        }
        if (std.mem.eql(u8, name, "@lit_sequence") or std.mem.eql(u8, name, "interpolate") or std.mem.eql(u8, name, "len")) {
            return true;
        }
        for (func.sig.params()) |param| {
            if (!readOnlyValue(comp, param.get_type())) return false;
        }
        return true;
    }

    /// Whether a value of `t` reaches no memory that can be written through it (`builtinRunsNone`).
    fn readOnlyValue(comp: *cy.Compiler, t: *cy.Type) bool {
        const val_t = if (t.kind() == .borrow) t.cast(.borrow).child_t else t;
        if (val_t.id() == cy.types.BuiltinTypes.Str or val_t.isPlainData(0)) return true;
        if (val_t.isInstanceOf(comp.sema.const_span_tmpl)) {
            const elem_t = val_t.sym().instance.?.params[0].asPtr(*cy.Type);
            return elem_t.id() == cy.types.BuiltinTypes.Str or elem_t.isPlainData(0);
        }
        return false;
    }

    /// Whether the release of a temporary (`@destruct` of `args`) can run code of the program, such as a `@deinit`.
    fn destructRunsProgram(self: *Buffer, args: []const *Expr) bool {
        const comp = self.compiler orelse return true;
        if (comp.chunks.items.len == 0) return true;
        const chunk = comp.chunks.items[0];
        for (args) |arg| {
            const t = arg.type.getRefLikeChild() orelse arg.type;
            if (cy.sema_call.destructMayRunScript(chunk, t, 0)) return true;
        }
        return false;
    }

    pub fn reach(self: *Buffer, func: *cy.Func) !void {
        if (func.info.reached) return;
        func.info.reached = true;
        if (self.reached_funcs) |list| try list.append(self.reached_alloc, func);
    }

    /// A trait object of `impl_t` calls the methods that implement `trait` through its vtable. The methods of a type
    /// that is resolved in this compile are not known yet: `Compiler.resolveImplFuncs` reaches them by `as_object`.
    fn reachImpl(self: *Buffer, impl_t: *cy.Type, trait: *cy.types.GenericTrait) !void {
        for (impl_t.impls()) |*impl| {
            if (impl.trait != trait) continue;
            impl.as_object = true;
            for (impl.funcs) |func| try self.reach(func);
        }
    }

    pub fn deinit(self: *Buffer, alloc: std.mem.Allocator) void {
        self.stmtBlockStack.deinit(alloc);
        self.func_blocks.deinit(alloc);
        self.buf.deinit(alloc);
        self.arena.deinit();
    }

    pub fn curBlock(self: *Buffer) *StmtBlock {
        return &self.stmtBlockStack.items[self.stmtBlockStack.items.len-1];
    }

    pub fn pushStmtBlock(self: *Buffer, alloc: std.mem.Allocator) !void {
        if (self.seq_pending > 0) try cy.sema_move.seqFlushBlock(@as(*cy.Chunk, @alignCast(@fieldParentPtr("ir", self))));
        try self.stmtBlockStack.append(alloc, .{
            .first = null,
            .last = null,
        });
    }

    pub fn pushStmtBlock2(self: *Buffer, alloc: std.mem.Allocator, block: StmtBlock) !void {
        if (self.seq_pending > 0) try cy.sema_move.seqFlushBlock(@as(*cy.Chunk, @alignCast(@fieldParentPtr("ir", self))));
        try self.stmtBlockStack.append(alloc, block);
    }

    pub fn popStmtBlock(self: *Buffer) StmtBlock {
        return self.stmtBlockStack.pop().?;
    }

    pub fn newData(self: *Buffer, comptime T: type) !*T {
        return self.alloc.new(T);
    }

    pub fn allocArray(self: *Buffer, comptime T: type, len: usize) ![]T {
        return self.alloc.alloc(T, len);
    }

    pub fn newExpr(self: *Buffer, comptime code: ExprCode, type_: *cy.Type, node: *ast.Node, data: ExprImpl(code)) !*Expr {
        log.tracev("ir expr: {} {s}", .{code, type_.name()});
        switch (code) {
            .call => {
                self.any_call_count +%= 1;
                if (!self.pureCall(data.func)) {
                    self.call_count +%= 1;
                    if (!std.mem.eql(u8, data.func.name(), "@destruct")) {
                        self.key_call_count +%= 1;
                        if (!self.builtinInit(data.func) and !self.builtinRunsNone(data.func)) self.code_call_count +%= 1;
                    } else if (self.destructRunsProgram(data.args[0..data.numArgs])) self.code_call_count +%= 1;
                }
            },
            .call_ptr, .call_union, .call_trait, .gen_next, .fiber_resume => {
                self.any_call_count +%= 1;
                self.call_count +%= 1;
                self.key_call_count +%= 1;
                self.code_call_count +%= 1;
            },
            else => {},
        }
        // A body that is checked only when it is reached (`Chunk.lazy_bodies`) is reached here.
        switch (code) {
            .call, .func_ptr => try self.reach(data.func),
            .trait => try self.reachImpl(data.impl_t, data.generic_t),
            .address_of => {
                // A member of a value that a parameter is lent (`str`, a struct), or of its payload (`t.!pair`), is the
                // caller's value too. A raw pointer is also made to read the value (`@copy` of a struct). A `*p` of the
                // source is found by `sema_move.changesValue`. A member that owns no memory is written only in the
                // function's own copy of the bits.
                const value = valueRoot(data.expr);
                if (type_.kind() == .ex_borrow and value != null and self.lent.isSet(value.?) and
                    data.expr.type.isManaged() and self.lent_write == null)
                {
                    self.lent_write = node;
                }
                if (rootLocal(data.expr)) |id| {
                    const member_of_value = value != null and data.expr.code == .field and rootType(data.expr).lentValue();
                    try self.borrow_roots.append(self.alloc, .{
                        .id = id,
                        .replaces = (data.expr.code == .local or member_of_value) and type_.kind() != .borrow,
                        .shared = type_.kind() == .borrow,
                    });
                    if (type_.kind() == .ex_borrow) try self.addLocalWrite(id, .{ .kind = .ex_borrow });
                }
            },
            .local => if (!isPlainType(type_)) try self.borrow_roots.append(self.alloc, .{ .id = data.id, .read = true }),
            else => {},
        }
        const new = try self.alloc.create(ExprImpl(code));
        new.* = data;
        new.base = .{
            .code = code,
            .type = type_,
            .node = node,
        };
        return @ptrCast(new);
    }

    fn addLocalWrite(self: *Buffer, id: u8, info: LocalWrite) !void {
        try self.local_writes.append(self.alloc, id);
        try self.local_write_infos.append(self.alloc, info);
    }

    /// Drops the entries of `local_writes` from `len` on.
    pub fn truncLocalWrites(self: *Buffer, len: usize) void {
        self.local_writes.items.len = @min(self.local_writes.items.len, len);
        self.local_write_infos.items.len = @min(self.local_write_infos.items.len, len);
    }

    pub fn newStmt(self: *Buffer, comptime code: StmtCode, node: *ast.Node, data: StmtImpl(code)) !*Stmt {
        if (code == .release) try self.reach(data.deinit_obj);
        if (code == .set_local) try self.addLocalWrite(data.id, .{ .kind = .whole });
        // A part of a local (`h.p = &c`, `h.o.?.p = &c`, `hs[0].p = &c`, `p.* = v`): a path through it reads another value
        // afterwards.
        if (code == .set_field) if (writeRoot(data.field)) |id| try self.addLocalWrite(id, .{ .kind = .part, .place = data.field });
        // A write through a pointer into the local is taken as a write of all of it.
        if (code == .set_deref) if (writeRoot(data.ptr)) |id| try self.addLocalWrite(id, .{ .kind = .part });
        if (code == .set_field and self.lent_write == null and data.field.type.isManaged()) {
            if (valueRoot(data.field)) |id| {
                if (self.lent.isSet(id)) self.lent_write = node;
            }
        }
        const new = try self.alloc.create(StmtImpl(code));
        log.tracev("ir stmt: {} {*}", .{code, new});
        new.* = data;
        new.base = .{
            .code = code,
            .node = node,
            .next = null,
        };
        return @ptrCast(new);
    }

    pub fn pushStmt(self: *Buffer, comptime code: StmtCode, node: *ast.Node, data: StmtImpl(code)) !*Stmt {
        if (self.seq_pending > 0) try cy.sema_move.seqFlush(@as(*cy.Chunk, @alignCast(@fieldParentPtr("ir", self))));
        const stmt = try self.newStmt(code, node, data);
        self.appendStmt(stmt);
        return stmt;
    }

    pub fn getAndClearStmtBlock(self: *Buffer) ?*Stmt {
        const b = &self.stmtBlockStack.items[self.stmtBlockStack.items.len-1];
        defer {
            b.first = null;
            b.last = null;
        }
        return b.first;
    }

    /// Adds an entry to `borrow_roots` that no expression of the IR gives. The list is in the arena of the buffer, so
    /// it is not appended to with the allocator of the chunk.
    pub fn noteBorrow(self: *Buffer, root: BorrowRoot) !void {
        try self.borrow_roots.append(self.alloc, root);
    }

    /// Whether no statement was added to the block after `stmt`. A check of the arguments of a call is such a statement
    /// (`v := f(&ys[0], &&xs[0])`), and it has to run before the call.
    pub fn isLastStmt(self: *Buffer, stmt: *Stmt) bool {
        return self.stmtBlockStack.items[self.stmtBlockStack.items.len - 1].last == stmt;
    }

    pub fn appendStmt(self: *Buffer, stmt: *Stmt) void {
        const list = &self.stmtBlockStack.items[self.stmtBlockStack.items.len-1];
        if (list.last == null) {
            // Set head stmt.
            list.first = stmt;
            list.last = stmt;
        } else {
            // Attach to last.
            list.last.?.next = stmt;
            list.last = stmt;
        }
    }
};
