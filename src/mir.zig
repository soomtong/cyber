//! MIR: the mid-level IR between the tree IR (`ir.zig`) and bytecode. A function body is a control flow graph of
//! basic blocks. A block is a list of statements without nested expressions and ends with one terminator. Values
//! live in places (a local and a path of field, index and deref projections), and an operand reads a place by copy
//! or by move. Ownership is explicit: `retain`, `drop` and the storage markers.
//!
//! The MIR is not in SSA form. A place maps to the register slots of a bytecode frame, and the borrow checks that move
//! here are about places (`docs/decisions/project_mid_ir.md`). The plan is `docs/specs/2026-12-14-mid-ir-plan.md`,
//! which has a draft of the shape below.
//!
//! The places and the operand lists of a body live in its arena. The lists of locals, blocks and statements are kept
//! for the next body (`Body.reset`).

const std = @import("std");
const cy = @import("cyber.zig");
const ast = cy.ast;
const ir = cy.ir;

pub const LocalId = u32;
pub const BlockId = u32;

pub const entry_block: BlockId = 0;

/// What a body is generated for.
pub const BodyKind = enum(u8) {
    main,
    func,
    lambda,
    generator,
};

pub const LocalKind = enum(u8) {
    /// The return value. Local 0 of a body.
    ret,
    param,
    /// A local the program names.
    user,
    /// A value the lowering keeps, like an operand that the evaluation order fixes (`project_eval_order.md`).
    temp,
    /// The closure that a lambda body runs in (the callee slot of its frame). Its captured values are places under
    /// it (`Proj.captured`). Right after the parameters, and only in a lambda body.
    closure,
};

pub const LocalFlags = packed struct(u8) {
    /// The value cannot be copied (`NoCopy`): a read of it is a move.
    no_copy: bool = false,
    /// The value owns a resource that `drop` gives back.
    managed: bool = false,
    /// The value is a borrow (`&T`, `&&T`).
    borrow: bool = false,
    /// A `_seq` local (`ir.DeclareLocal.seq`): later code does not change it before it is read.
    seq: bool = false,
    /// The counter of a range `for` that goes up to an end it does not include: adding 1 to it does not wrap.
    counter: bool = false,
    padding: u3 = 0,
};

pub const Local = struct {
    type: *cy.Type,
    kind: LocalKind,
    flags: LocalFlags = .{},
    name: []const u8 = "",
    node: ?*ast.Node = null,
    /// For the capture of a loop over a list (`ir.DeclareLocal.elem_mark`): the local of the mark of the list's buffer,
    /// or `no_local`.
    elem_mark: LocalId = no_local,
};

pub const no_local: LocalId = std.math.maxInt(LocalId);

pub const Proj = union(enum) {
    /// A field at a byte offset of the value.
    field: struct {
        offset: u32,
        type: *cy.Type,
    },
    /// An element of a vector, at the index that a local holds.
    index: LocalId,
    /// The value that a pointer or a borrow points at.
    deref,
    /// The payload of a case of a choice or an option (`case`, `unwrap_addr`, `unwrap_nz` of the tree IR).
    variant: struct {
        case: u32,
        type: *cy.Type,
    },
    /// A captured value of the closure local.
    captured: struct {
        idx: u8,
        type: *cy.Type,
    },
};

pub const Place = struct {
    local: LocalId,
    proj: []const Proj = &.{},

    pub fn of(local: LocalId) Place {
        return .{ .local = local };
    }
};

/// No inline site: the statement belongs to the body's own function.
pub const no_inline: u32 = std.math.maxInt(u32);

/// A call whose callee body was lowered in place of the call (`mir_lower.lowerInline`). The statements that came from
/// the callee name the site by its index in `Body.inline_sites`. The generator gives the site a frame of its own in the
/// stack trace (`ByteCodeBuffer.inline_sites`, `docs/decisions/project_bc_inline.md`).
pub const InlineSite = struct {
    func: *cy.Func,
    /// The call: a node of the caller's source, or of the enclosing callee's for a nested site.
    node: *ast.Node,
    /// The enclosing site, or `no_inline`.
    parent: u32,
};

pub const Const = struct {
    type: *cy.Type,
    /// The bits of the value, as a register holds them.
    bits: u64,
};

pub const Operand = union(enum) {
    copy: Place,
    move: Place,
    constant: Const,
};

/// `add`, `sub`, `imul` and `neg` panic on overflow for a signed integer type (`bc_emit.ovfBits`) and wrap for the
/// other types, like the tree IR. `wadd` and `wsub` always wrap (the counter of a range `for`).
pub const BinOp = enum(u8) {
    add,
    sub,
    wadd,
    wsub,
    mul,
    imul,
    div,
    idiv,
    mod,
    imod,
    pow,
    and_,
    or_,
    xor,
    lsl,
    lsr,
    asr,
    fadd,
    fsub,
    fmul,
    fdiv,
    fmod,

    fn isShift(self: BinOp) bool {
        return switch (self) {
            .lsl, .lsr, .asr => true,
            else => false,
        };
    }
};

pub const UnOp = enum(u8) {
    neg,
    not,
    fneg,
    fabs,
    /// Makes a `bool`.
    is_zero,
    /// `!` of a `bool`.
    lnot,
};

pub const CastOp = enum(u8) {
    trunc,
    zext,
    sext,
    f2i,
    i2f,
    bitcast,
    /// A checked cast at run time.
    cast,
    /// The payload of a `?T` whose none is zero (`?^T`, `?&T`). It has the bits of the option. For none it panics
    /// (`unwrap_nz`).
    unwrap_nz,
};

pub const BorrowKind = enum(u8) {
    /// `&T`
    shared,
    /// `&&T`
    exclusive,
    /// `Ptr[T]`
    raw,
};

pub const AggregateKind = enum(u8) {
    /// The fields of a struct, in order.
    init,
    /// A case of a choice or an option with its payload.
    init_case,
    /// All bytes zero.
    init_zero,
};

pub const Rvalue = union(enum) {
    use: Operand,
    binop: struct { op: BinOp, left: Operand, right: Operand },
    /// The address of an element: `base + index * scale`, wrapping, with no overflow check (one `add_mul_i16`). `type`
    /// is the type of the result, a pointer. `base` can be that pointer under another type.
    offset: struct { base: Operand, index: Operand, scale: u16, type: *cy.Type },
    unop: struct { op: UnOp, operand: Operand },
    compare: struct { cond: ir.Condition, left: Operand, right: Operand },
    cast: struct { op: CastOp, operand: Operand, to: *cy.Type },
    borrow: struct { kind: BorrowKind, place: Place, type: *cy.Type },
    /// A value made of its parts. With `box` the value is made in a new heap box, and the rvalue is that box, a `^T` of
    /// `type` (`lift` of an `init`).
    aggregate: struct { kind: AggregateKind, type: *cy.Type, case: u32 = 0, operands: []const Operand = &.{}, box: ?*cy.Type = null },
    /// A closure of a lambda. A `copy` capture is a local that the closure retains. A `move` capture is a new value
    /// that the closure takes over (the `^T` copy of a local). A pinned closure retains nothing (`Heap.allocClosure`).
    closure: struct { func: *cy.Func, captures: []const Operand, type: *cy.Type, pinned: bool },
    string: struct { str: []const u8, type: *cy.Type },
    func_ptr: struct { func: *cy.Func, type: *cy.Type },
    /// A function union (`func` of the tree IR): a function value boxed with its type.
    func_union: struct { operand: Operand, type: *cy.Type },
    /// The address of a global. A global is read and written through it (`bc_emit.pushGlobalAddr`).
    global_addr: struct { sym: *cy.Sym, type: *cy.Type },
    /// Moves a value into a new heap box (`lift`).
    lift: struct { operand: Operand, type: *cy.Type },
    /// A trait object of a borrow or a pointer (`trait`).
    trait_obj: struct { operand: Operand, impl_t: *cy.Type, generic_t: *cy.types.GenericTrait, type: *cy.Type },
    /// A value with undefined content.
    undef: *cy.Type,
    /// The address of the payload of the choice, option or result that `operand` points at. It panics when the tag of
    /// that value is not `tag` (`unwrap_addr`).
    unwrap_addr: struct { operand: Operand, tag: u8, type: *cy.Type },
};

pub const Stmt = struct {
    kind: Kind,
    /// Where a diagnostic or a debug symbol points. Inside an inlined body it is a node of the callee.
    node: *ast.Node,
    /// The inline site the statement came from (`Body.inline_sites`), or `no_inline`.
    inline_site: u32 = no_inline,

    pub const Kind = union(enum) {
        assign: struct { place: Place, rvalue: Rvalue },
        /// +1 on the reference count of the value at the place.
        retain: Place,
        /// A function that the VM runs as one instruction (`bc_emit.Intrinsic`): no frame, no script code.
        intrinsic: struct { dest: ?Place, kind: Intrinsic, args: []const Operand, text: []const u8 = "" },
        nop: []const u8,
        /// `breakpoint`: stops in a debugger.
        breakpoint,
    };
};

/// The functions of `core` that are one instruction each. They run no code of the program.
pub const Intrinsic = enum(u8) {
    /// `@destruct[str](&s)`: releases the buffer of the string behind the pointer.
    dtor_str,
    /// `==` of the strings behind two pointers: a `bool`.
    cmp_str,
    /// `@copy[str](&s)`: the string behind the pointer, with its buffer retained.
    copy_str,
    /// `@retain(obj)`.
    retain,
    /// `@releaseOnly(obj)`: takes one off the count of the object. A `bool`: whether that was the last one.
    release_only,
    /// `@freeObject(obj, size)`.
    free_object,
    /// `@borrow_mark(addr, size, ex, local, what, entry, unchecked)`: records a borrow and returns the `BorrowMark_`. The operands are
    /// the address, the size and the `MarkFlags`. `text` is `what`. It can panic.
    borrow_mark,
    /// `@borrow_mark_dyn(d, what)`: the same for the object of a `^Dyn[T]`. The operand is the address of the object.
    borrow_mark_dyn,
    /// `@borrow_pop(id)`.
    borrow_end,
    /// `@borrow_check(addr, size, what)`: panics when the place overlaps a mark. The operands are the address and the
    /// size. `text` is `what`.
    borrow_check,
    /// `s.len()` of the string behind the pointer: an `int`.
    str_len,
    /// `s[i]` of the string behind the pointer: a `byte`. It panics with 'Out of bounds.' as the host function does.
    str_byte,
    /// `str_order(a, b)` of the strings behind two pointers: -1, 0 or 1, by their bytes and then their lengths.
    str_order,
};

/// The flags of a borrow mark, as in `vm.c` `BORROW_MARK` and `core.zig` `borrowMark`.
pub const MarkFlags = packed struct(u16) {
    ex: bool,
    local: bool,
    entry: bool,
    /// Not checked against the marks that are there.
    unchecked: bool = false,
    /// Only checked against the exclusive marks that are there, and not recorded (`mir_opt.dropIdleMarks`). The id is
    /// not a mark's.
    check_only: bool = false,
    pad: u11 = 0,
};

pub const SwitchCase = struct {
    value: u64,
    target: BlockId,
};

pub const Callee = union(enum) {
    func: *cy.Func,
    /// A function value (`call_ptr`).
    ptr: Operand,
    /// A function union (`call_union`).
    func_union: Operand,
    /// An extern function pointer. Its dispatch function takes the pointer as the first argument.
    extern_ptr: Operand,
    /// A method of a trait object, by its slot in the vtable. `recv` is the trait object (`{vtable, receiver}`). `ret`
    /// is the method's return type, which the other two do not tell.
    trait: struct { recv: Operand, vtable_idx: u8, ret: *cy.Type },
    /// The next value of a generator (`gen_next`).
    gen_next: Operand,
    /// Ends a generator (`gen_end`).
    gen_end: Operand,
    fiber_resume: Operand,
};

pub const SuspendKind = enum(u8) {
    yield,
    await_,
    suspend_,
};

/// What happens to a frame when its fiber is cancelled at a call or a suspend (`sema_call.CancelPad`).
pub const Cancel = union(enum) {
    /// The site has no entry in the cancel table: a cancel there finds no pad.
    none,
    /// The frame keeps running and finishes (`PcCancelPad.keep`): a destruction routine.
    keep,
    /// The block that cleans up the frame (a cancel pad). It ends with `cancel_return`.
    pad: BlockId,
};

pub const Terminator = struct {
    kind: Kind,
    node: *ast.Node,
    inline_site: u32 = no_inline,

    pub const Kind = union(enum) {
        goto: BlockId,
        /// The first case that has the value of `discr` goes to its block. A `bool` is 0 or 1.
        switch_: struct { discr: Operand, cases: []const SwitchCase, otherwise: BlockId },
        return_,
        /// The end of a generator's start: returns the generator (`ret_gen`). Its first `next` goes on at `resume_`.
        /// `deinit` is the code that the generator's frame runs when it is destroyed before its end. It is laid out
        /// right after the site, where the VM looks for it.
        return_gen: struct { gen_t: *cy.Type, next_t: *cy.Type, resume_: BlockId, deinit: ?BlockId = null },
        /// The last `yield` of a generator (`ret_y` that marks it done): the frame goes back to the consumer, which
        /// reads the `?T` (of this type) in the return slot.
        yield_end: *cy.Type,
        /// The end of a cancel pad: the frame returns without a value.
        cancel_return,
        /// `dest` is written on the edge to `next` only.
        call: struct { dest: ?Place, callee: Callee, args: []const Operand, next: BlockId, cancel: Cancel = .none },
        /// Ends the counted pointer (`^T`, a function value) at the place (`release` of the tree IR). The reference
        /// count goes down by 1, and the last release runs `deinit` on the object under this frame. A `drop` is a
        /// terminator like a call: a destructor that runs script code can suspend the fiber, so the site can have a
        /// cancel pad. `optional`: the place holds a `?^T`, and none is skipped.
        drop: struct { place: Place, optional: bool = false, deinit: *cy.Func, next: BlockId, cancel: Cancel = .none },
        /// `yield` · `await` · `suspend`. For a `yield`, `ret_opt_t` is the `?T` that the caller resumes with, and
        /// `deinit` is the code that runs when the generator is destroyed while it is suspended here. The last `yield`
        /// is a `yield_end` instead.
        suspend_: struct {
            kind: SuspendKind,
            value: ?Operand = null,
            resume_: BlockId,
            cancel: Cancel = .none,
            ret_opt_t: ?*cy.Type = null,
            deinit: ?BlockId = null,
        },
        /// `trap`: the program cannot get here.
        unreachable_,
        panic: []const u8,
    };

    /// The blocks this terminator can go to: the normal ones in order (the first is the fall-through one when
    /// the code is laid out), then the cancel pad. The deinit code of a generator's `ret_gen` or `yield` comes
    /// first: the VM runs it from the instruction after the site.
    pub fn successors(self: *const Terminator) SuccIter {
        return .{ .term = self };
    }

    /// The number of normal successors: the ones `successors` gives before the cancel pad. The deinit code of a
    /// generator's `ret_gen` or `yield` is one of them.
    pub fn numNormal(self: *const Terminator) usize {
        return switch (self.kind) {
            .goto => 1,
            .switch_ => |s| s.cases.len + 1,
            .call, .drop => 1,
            .suspend_ => |s| 1 + @as(usize, @intFromBool(s.deinit != null)),
            .return_gen => |r| 1 + @as(usize, @intFromBool(r.deinit != null)),
            .return_, .yield_end, .cancel_return, .unreachable_, .panic => 0,
        };
    }
};

pub const SuccIter = struct {
    term: *const Terminator,
    i: usize = 0,

    pub fn next(self: *SuccIter) ?BlockId {
        while (true) {
            const i = self.i;
            self.i += 1;
            const res: ?BlockId = switch (self.term.kind) {
                .goto => |b| if (i == 0) b else return null,
                .switch_ => |s| if (i < s.cases.len) s.cases[i].target else if (i == s.cases.len) s.otherwise else return null,
                .call => |c| switch (i) {
                    0 => c.next,
                    1 => if (c.cancel == .pad) c.cancel.pad else null,
                    else => return null,
                },
                .drop => |d| switch (i) {
                    0 => d.next,
                    1 => if (d.cancel == .pad) d.cancel.pad else null,
                    else => return null,
                },
                .suspend_ => |s| switch (i) {
                    0 => s.deinit,
                    1 => s.resume_,
                    2 => if (s.cancel == .pad) s.cancel.pad else null,
                    else => return null,
                },
                .return_gen => |r| switch (i) {
                    0 => r.deinit,
                    1 => r.resume_,
                    else => return null,
                },
                .return_, .yield_end, .cancel_return, .unreachable_, .panic => return null,
            };
            // An absent cancel pad or deinit block is skipped.
            if (res) |b| return b;
        }
    }
};

pub const Block = struct {
    stmts: std.ArrayList(Stmt) = .empty,
    /// The storage markers, in order. Most of a body is markers, so they are kept apart from the statements: a pass
    /// over the statements does not step over them.
    marks: std.ArrayList(Mark) = .empty,
    term: ?Terminator = null,
    /// The start of a loop: a jump back to this block repeats it.
    loop_head: bool = false,
    /// A pass has emptied the block and nothing leads to it.
    dead: bool = false,
};

/// `storage_live` or `storage_dead` of a local: where its storage starts or ends. It comes before the statement
/// `at` of its block, or before the terminator when `at` is the number of statements. Markers with one `at` are in
/// the order they were made.
pub const Mark = struct {
    at: u32,
    local: LocalId,
    live: bool,

    /// Sets or unsets the marker's local in a set of live storage.
    pub fn apply(self: Mark, set: *std.DynamicBitSetUnmanaged) void {
        set.setValue(self.local, self.live);
    }
};

/// The lists of a block, kept for another one (`Body.spare`).
const Spare = struct {
    stmts: std.ArrayList(Stmt) = .empty,
    marks: std.ArrayList(Mark) = .empty,
};

pub const Body = struct {
    /// The places and slices the statements point to. `reset` empties it.
    arena: std.heap.ArenaAllocator,
    /// The allocator of `locals`, `blocks` and the statement lists of the blocks, which `reset` keeps for the next
    /// body: growing them one item at a time costs more than the lowering itself.
    gpa: std.mem.Allocator,
    kind: BodyKind,
    /// The function of the body, or `null` for the main block.
    func: ?*cy.Func,
    node: *ast.Node,
    locals: std.ArrayList(Local) = .empty,
    blocks: std.ArrayList(Block) = .empty,
    /// Locals `1..1 + num_params` are the parameters.
    num_params: u32 = 0,
    /// A lambda body that runs in a closure: local `1 + num_params` is the closure (`LocalKind.closure`).
    has_closure: bool = false,
    /// Whether some statement may take the address of a whole local (`Rvalue.borrow`). Without such a statement
    /// `mir_opt.forwardAddrs` has nothing to do.
    local_addrs: bool = false,
    /// The emptied lists of the blocks before the last `reset`, for `addBlock`.
    spare: std.ArrayList(Spare) = .empty,
    /// The calls whose callee bodies were lowered in place (`Stmt.inline_site`).
    inline_sites: std.ArrayList(InlineSite) = .empty,
    /// The successors of each block, in the order of `Terminator.successors`: `succ_list[succ_start[b]..succ_start[b +
    /// 1]]`. Made by `buildSuccs` once the terminators are set, for the passes that walk the edges more than once.
    succ_start: std.ArrayList(u32) = .empty,
    succ_list: std.ArrayList(BlockId) = .empty,

    pub fn init(alloc: std.mem.Allocator, kind: BodyKind, func: ?*cy.Func, node: *ast.Node) Body {
        return .{ .arena = .init(alloc), .gpa = alloc, .kind = kind, .func = func, .node = node };
    }

    pub fn deinit(self: *Body) void {
        for (self.blocks.items) |*b| {
            b.stmts.deinit(self.gpa);
            b.marks.deinit(self.gpa);
        }
        for (self.spare.items) |*l| {
            l.stmts.deinit(self.gpa);
            l.marks.deinit(self.gpa);
        }
        self.blocks.deinit(self.gpa);
        self.spare.deinit(self.gpa);
        self.inline_sites.deinit(self.gpa);
        self.succ_start.deinit(self.gpa);
        self.succ_list.deinit(self.gpa);
        self.locals.deinit(self.gpa);
        self.arena.deinit();
    }

    /// Empties the body for another function, keeping the memory of its lists.
    pub fn reset(self: *Body, kind: BodyKind, func: ?*cy.Func, node: *ast.Node) !void {
        try self.spare.ensureUnusedCapacity(self.gpa, self.blocks.items.len);
        // `items.len = 0` and not `clearRetainingCapacity`, which fills the items in a safe build.
        for (self.blocks.items) |*b| {
            b.stmts.items.len = 0;
            b.marks.items.len = 0;
            self.spare.appendAssumeCapacity(.{ .stmts = b.stmts, .marks = b.marks });
        }
        self.blocks.items.len = 0;
        self.locals.items.len = 0;
        self.inline_sites.items.len = 0;
        self.succ_start.items.len = 0;
        self.succ_list.items.len = 0;
        self.num_params = 0;
        self.has_closure = false;
        self.local_addrs = false;
        _ = self.arena.reset(.retain_capacity);
        self.kind = kind;
        self.func = func;
        self.node = node;
    }

    pub fn allocator(self: *Body) std.mem.Allocator {
        return self.arena.allocator();
    }

    /// Makes room for one more item of `list`. The capacity starts at `min` and doubles. The lowering adds blocks,
    /// locals and statements one at a time, and an `ArrayList` would grow often: for a large item it starts at a
    /// capacity of one and grows by half. In a safe build each growth fills the new and the old memory.
    fn reserveOne(self: *Body, comptime T: type, list: *std.ArrayList(T), comptime min: usize) !void {
        if (list.items.len < list.capacity) return;
        try list.ensureTotalCapacityPrecise(self.gpa, @max(min, list.capacity * 2));
    }

    pub fn addLocal(self: *Body, local: Local) !LocalId {
        const id: LocalId = @intCast(self.locals.items.len);
        try self.reserveOne(Local, &self.locals, 32);
        self.locals.appendAssumeCapacity(local);
        if (local.kind == .param) self.num_params += 1;
        if (local.kind == .closure) self.has_closure = true;
        return id;
    }

    /// The first local after the return value, the parameters and the closure. The locals from here on get registers of
    /// their own.
    pub fn firstFree(self: *const Body) LocalId {
        return 1 + self.num_params + @intFromBool(self.has_closure);
    }

    pub fn addBlock(self: *Body) !BlockId {
        const id: BlockId = @intCast(self.blocks.items.len);
        try self.reserveOne(Block, &self.blocks, 16);
        const lists = self.spare.pop() orelse Spare{};
        self.blocks.appendAssumeCapacity(.{ .stmts = lists.stmts, .marks = lists.marks });
        return id;
    }

    pub fn push(self: *Body, block: BlockId, kind: Stmt.Kind, node: *ast.Node) !void {
        return self.pushAt(block, kind, node, no_inline);
    }

    pub fn terminate(self: *Body, block: BlockId, kind: Terminator.Kind, node: *ast.Node) void {
        self.terminateAt(block, kind, node, no_inline);
    }

    /// `push` of a statement that came from the body of the inline site `site`.
    pub fn pushAt(self: *Body, block: BlockId, kind: Stmt.Kind, node: *ast.Node, site: u32) !void {
        const b = &self.blocks.items[block];
        std.debug.assert(b.term == null);
        try self.reserveOne(Stmt, &b.stmts, 8);
        b.stmts.appendAssumeCapacity(.{ .kind = kind, .node = node, .inline_site = site });
    }

    /// Makes `succ_start` and `succ_list` from the terminators.
    pub fn buildSuccs(self: *Body) !void {
        const nb = self.blocks.items.len;
        try self.succ_start.resize(self.gpa, nb + 1);
        self.succ_list.items.len = 0;
        for (self.blocks.items, 0..) |*b, i| {
            self.succ_start.items[i] = @intCast(self.succ_list.items.len);
            // A block without a terminator gets no successors, so that the verifier reports it.
            const term = b.term orelse continue;
            var it = term.successors();
            while (it.next()) |succ| try self.succ_list.append(self.gpa, succ);
        }
        self.succ_start.items[nb] = @intCast(self.succ_list.items.len);
    }

    /// The successors of block `b` (`buildSuccs`).
    pub fn succs(self: *const Body, b: BlockId) []const BlockId {
        return self.succ_list.items[self.succ_start.items[b]..self.succ_start.items[b + 1]];
    }

    /// Adds a storage marker of `local` at the end of the block so far.
    pub fn mark(self: *Body, block: BlockId, local: LocalId, live: bool) !void {
        const b = &self.blocks.items[block];
        std.debug.assert(b.term == null);
        try self.reserveOne(Mark, &b.marks, 16);
        b.marks.appendAssumeCapacity(.{ .at = @intCast(b.stmts.items.len), .local = local, .live = live });
    }

    pub fn terminateAt(self: *Body, block: BlockId, kind: Terminator.Kind, node: *ast.Node, site: u32) void {
        const b = &self.blocks.items[block];
        std.debug.assert(b.term == null);
        b.term = .{ .kind = kind, .node = node, .inline_site = site };
    }

    /// A place with projections, copied into the arena.
    pub fn place(self: *Body, local: LocalId, proj: []const Proj) !Place {
        return .{ .local = local, .proj = try self.allocator().dupe(Proj, proj) };
    }

    pub fn dupe(self: *Body, comptime T: type, items: []const T) ![]const T {
        return self.allocator().dupe(T, items);
    }

    /// The type of the value at `p`, or `null` when a projection does not fit the type it applies to.
    pub fn placeType(self: *const Body, p: Place) ?*cy.Type {
        var t = self.locals.items[p.local].type;
        for (p.proj) |proj| {
            switch (proj) {
                .field => |f| t = f.type,
                .variant => |v| t = v.type,
                .captured => |c| t = c.type,
                .deref => t = t.getRefLikeChild() orelse return null,
                .index => {
                    if (t.kind() != .vector) return null;
                    t = t.cast(.vector).elem_t;
                },
            }
        }
        return t;
    }

    pub fn operandType(self: *const Body, op: Operand) ?*cy.Type {
        return switch (op) {
            .copy, .move => |p| self.placeType(p),
            .constant => |c| c.type,
        };
    }

    /// The type of the value an rvalue makes. `null` for a comparison and `is_zero`: they make a `bool`, and the body
    /// does not hold that type.
    pub fn rvalueType(self: *const Body, rv: Rvalue) ?*cy.Type {
        return switch (rv) {
            .use => |op| self.operandType(op),
            .binop => |b| self.operandType(b.left),
            .offset => |o| o.type,
            .unop => |u| if (u.op == .is_zero) null else self.operandType(u.operand),
            .compare => null,
            .cast => |c| c.to,
            .borrow => |b| b.type,
            .aggregate => |a| a.box orelse a.type,
            .closure => |c| c.type,
            .string => |s| s.type,
            .func_ptr => |f| f.type,
            .func_union => |f| f.type,
            .global_addr => |g| g.type,
            .lift => |l| l.type,
            .trait_obj => |t| t.type,
            .undef => |t| t,
            .unwrap_addr => |u| u.type,
        };
    }
};

/// The blocks that the entry reaches, in reverse postorder over every edge: a block comes before its successors, except
/// along a back edge. The data flow passes visit the blocks in this order.
pub fn reversePostorder(body: *const Body, alloc: std.mem.Allocator) ![]BlockId {
    var scratch: OrderScratch = .{};
    defer scratch.deinit(alloc);
    var res: std.ArrayList(BlockId) = .empty;
    errdefer res.deinit(alloc);
    try blockOrder(body, alloc, .all, &scratch, &res, null);
    return res.toOwnedSlice(alloc);
}

/// The order in which the bytecode lays the blocks out: reverse postorder over the normal edges. The first successor of
/// a block comes right after it when it can, so a loop's back edge is a backward `jump` and an `if` falls through into
/// its body. The deinit code of a generator is the first successor of its site, so it comes right after the site. The
/// cancel pads are the side code: they come after the body, in the order in which the walk over the blocks finds their
/// sites. That can differ from the order of the sites in the code.
pub fn layout(body: *const Body, alloc: std.mem.Allocator) ![]BlockId {
    var scratch: OrderScratch = .{};
    defer scratch.deinit(alloc);
    var res: std.ArrayList(BlockId) = .empty;
    errdefer res.deinit(alloc);
    try blockOrder(body, alloc, .layout, &scratch, &res, null);
    return res.toOwnedSlice(alloc);
}

/// Writes the `layout` of the body into `res`, using the lists of `scratch`. `main_len` gets the number of blocks
/// before the side code (the cancel pads).
pub fn layoutSplit(body: *const Body, alloc: std.mem.Allocator, scratch: *OrderScratch, res: *std.ArrayList(BlockId),
    main_len: *usize) !void {
    return blockOrder(body, alloc, .layout, scratch, res, main_len);
}

const OrderMode = enum { all, layout };

/// The working lists of `layoutSplit`, kept from one body to the next.
pub const OrderScratch = struct {
    visited: std.ArrayList(usize) = .empty,
    post: std.ArrayList(BlockId) = .empty,
    side: std.ArrayList(BlockId) = .empty,
    stack: std.ArrayList(OrderFrame) = .empty,
    succs: std.ArrayList(BlockId) = .empty,

    pub fn deinit(self: *OrderScratch, alloc: std.mem.Allocator) void {
        self.visited.deinit(alloc);
        self.post.deinit(alloc);
        self.side.deinit(alloc);
        self.stack.deinit(alloc);
        self.succs.deinit(alloc);
    }
};

/// A block on the stack of the DFS in `blockOrder`. Its successors wait in `succs` from `start`.
const OrderFrame = struct { block: BlockId, start: usize };

fn blockOrder(body: *const Body, alloc: std.mem.Allocator, mode: OrderMode, scratch: *OrderScratch,
    res: *std.ArrayList(BlockId), main_len: ?*usize) !void {
    const n = body.blocks.items.len;
    res.items.len = 0;
    try res.ensureTotalCapacity(alloc, n);
    if (main_len) |len| len.* = 0;
    if (n == 0) return;

    const words = (n + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
    try scratch.visited.resize(alloc, words);
    @memset(scratch.visited.items, 0);
    var visited: std.DynamicBitSetUnmanaged = .{ .bit_length = n, .masks = scratch.visited.items.ptr };
    const post = &scratch.post;
    post.items.len = 0;
    try post.ensureTotalCapacity(alloc, n);
    // The roots of the side code, in the order their sites are found (layout only).
    const side = &scratch.side;
    side.items.len = 0;

    // An iterative DFS. A frame's successors wait in `succs` from `start` and are taken from the end. So the first
    // successor is visited and finished last, and comes right after its block in the reversed order.
    const stack = &scratch.stack;
    stack.items.len = 0;
    const succs = &scratch.succs;
    succs.items.len = 0;

    var root_i: usize = 0;
    var root: ?BlockId = entry_block;
    while (root) |r| {
        post.items.len = 0;
        visited.set(r);
        try stack.append(alloc, .{ .block = r, .start = 0 });
        try pushSuccs(body, r, mode, succs, side, alloc);
        while (stack.items.len > 0) {
            const top = stack.items[stack.items.len - 1];
            if (succs.items.len > top.start) {
                const succ = succs.pop().?;
                if (succ < n and !visited.isSet(succ)) {
                    visited.set(succ);
                    try stack.append(alloc, .{ .block = succ, .start = succs.items.len });
                    try pushSuccs(body, succ, mode, succs, side, alloc);
                }
            } else {
                post.appendAssumeCapacity(top.block);
                stack.items.len -= 1;
            }
        }
        std.mem.reverse(BlockId, post.items);
        res.appendSliceAssumeCapacity(post.items);
        if (r == entry_block) {
            if (main_len) |len| len.* = res.items.len;
        }

        root = null;
        while (root_i < side.items.len) : (root_i += 1) {
            const b = side.items[root_i];
            if (b < n and !visited.isSet(b)) {
                root = b;
                root_i += 1;
                break;
            }
        }
    }
}

/// Pushes the successors of `block` to visit. In the layout mode the cancel pad goes to `side` instead.
fn pushSuccs(body: *const Body, block: BlockId, mode: OrderMode, succs: *std.ArrayList(BlockId),
    side: *std.ArrayList(BlockId), alloc: std.mem.Allocator) !void {
    const term = if (body.blocks.items[block].term) |*t| t else return;
    const num_normal = term.numNormal();
    var it = term.successors();
    var i: usize = 0;
    while (it.next()) |succ| : (i += 1) {
        if (mode == .layout and i >= num_normal) {
            try side.append(alloc, succ);
        } else {
            try succs.append(alloc, succ);
        }
    }
}

// ------------------------------------------------------------------------------------------------- printer

/// Writes the body as text, for debugging and for tests.
///
///     fn add (func)
///       _0: int ret
///       _1: int param a
///     bb0:
///       _0 = add copy _1, const 1: int
///       return
pub fn write(body: *const Body, w: *std.Io.Writer) !void {
    const name = if (body.func) |f| f.name() else "main";
    try w.print("fn {s} ({s})\n", .{ name, @tagName(body.kind) });
    for (body.locals.items, 0..) |local, i| {
        try w.print("  _{}: {s} {s}", .{ i, local.type.name(), @tagName(local.kind) });
        if (local.name.len > 0) try w.print(" {s}", .{local.name});
        if (local.flags.no_copy) try w.writeAll(" no_copy");
        if (local.flags.managed) try w.writeAll(" managed");
        if (local.flags.borrow) try w.writeAll(" borrow");
        try w.writeByte('\n');
    }
    for (body.blocks.items, 0..) |block, i| {
        try w.print("bb{}:\n", .{i});
        var mi: usize = 0;
        for (0..block.stmts.items.len + 1) |si| {
            while (mi < block.marks.items.len and block.marks.items[mi].at == si) : (mi += 1) {
                const m = block.marks.items[mi];
                try w.print("  {s} _{}\n", .{ if (m.live) "storage_live" else "storage_dead", m.local });
            }
            if (si == block.stmts.items.len) break;
            try w.writeAll("  ");
            try writeStmt(w, block.stmts.items[si]);
            try w.writeByte('\n');
        }
        try w.writeAll("  ");
        if (block.term) |term| {
            try writeTerm(w, term);
        } else {
            try w.writeAll("<no terminator>");
        }
        try w.writeByte('\n');
    }
}

pub fn writePlace(w: *std.Io.Writer, p: Place) !void {
    try w.print("_{}", .{p.local});
    for (p.proj) |proj| {
        switch (proj) {
            .field => |f| try w.print(".@{}", .{f.offset}),
            .index => |l| try w.print("[_{}]", .{l}),
            .deref => try w.writeAll(".*"),
            .variant => |v| try w.print(".case{}", .{v.case}),
            .captured => |c| try w.print(".cap{}", .{c.idx}),
        }
    }
}

pub fn writeOperand(w: *std.Io.Writer, op: Operand) !void {
    switch (op) {
        .copy => |p| {
            try w.writeAll("copy ");
            try writePlace(w, p);
        },
        .move => |p| {
            try w.writeAll("move ");
            try writePlace(w, p);
        },
        .constant => |c| try w.print("const {}: {s}", .{ c.bits, c.type.name() }),
    }
}

fn writeOperands(w: *std.Io.Writer, ops: []const Operand) !void {
    for (ops, 0..) |op, i| {
        if (i > 0) try w.writeAll(", ");
        try writeOperand(w, op);
    }
}

pub fn writeRvalue(w: *std.Io.Writer, rv: Rvalue) !void {
    switch (rv) {
        .use => |op| try writeOperand(w, op),
        .binop => |b| {
            try w.print("{s} ", .{@tagName(b.op)});
            try writeOperand(w, b.left);
            try w.writeAll(", ");
            try writeOperand(w, b.right);
        },
        .offset => |o| {
            try w.writeAll("offset ");
            try writeOperand(w, o.base);
            try w.writeAll(", ");
            try writeOperand(w, o.index);
            try w.print(" * {}", .{o.scale});
        },
        .unop => |u| {
            try w.print("{s} ", .{@tagName(u.op)});
            try writeOperand(w, u.operand);
        },
        .compare => |c| {
            try w.print("cmp.{s} ", .{@tagName(c.cond)});
            try writeOperand(w, c.left);
            try w.writeAll(", ");
            try writeOperand(w, c.right);
        },
        .cast => |c| {
            try w.print("{s} ", .{@tagName(c.op)});
            try writeOperand(w, c.operand);
            try w.print(" to {s}", .{c.to.name()});
        },
        .borrow => |b| {
            try w.writeAll(switch (b.kind) {
                .shared => "&",
                .exclusive => "&&",
                .raw => "raw &",
            });
            try writePlace(w, b.place);
        },
        .aggregate => |a| {
            if (a.box != null) try w.writeAll("box ");
            try w.print("{s} {s}", .{ @tagName(a.kind), a.type.name() });
            if (a.kind == .init_case) try w.print(".{}", .{a.case});
            try w.writeAll(" {");
            try writeOperands(w, a.operands);
            try w.writeAll("}");
        },
        .closure => |c| {
            try w.print("closure {s}{s} [", .{ if (c.pinned) "pinned " else "", c.func.name() });
            try writeOperands(w, c.captures);
            try w.writeAll("]");
        },
        .string => |s| try w.print("string {f}", .{std.zig.fmtString(s.str)}),
        .func_ptr => |f| try w.print("func_ptr {s}", .{f.func.name()}),
        .func_union => |f| {
            try w.print("func_union {s} ", .{f.type.name()});
            try writeOperand(w, f.operand);
        },
        .global_addr => |g| try w.print("&global {s}", .{g.sym.name()}),
        .lift => |l| {
            try w.print("lift {s} ", .{l.type.name()});
            try writeOperand(w, l.operand);
        },
        .trait_obj => |t| {
            try w.print("trait_obj {s} ", .{t.type.name()});
            try writeOperand(w, t.operand);
        },
        .undef => |t| try w.print("undef {s}", .{t.name()}),
        .unwrap_addr => |u| {
            try w.print("unwrap_addr.{} ", .{u.tag});
            try writeOperand(w, u.operand);
        },
    }
}

pub fn writeStmt(w: *std.Io.Writer, stmt: Stmt) !void {
    switch (stmt.kind) {
        .assign => |a| {
            try writePlace(w, a.place);
            try w.writeAll(" = ");
            try writeRvalue(w, a.rvalue);
        },
        .retain => |p| {
            try w.writeAll("retain ");
            try writePlace(w, p);
        },
        .intrinsic => |x| {
            if (x.dest) |dest| {
                try writePlace(w, dest);
                try w.writeAll(" = ");
            }
            try w.print("{s}(", .{@tagName(x.kind)});
            try writeOperands(w, x.args);
            try w.writeAll(")");
            if (x.text.len > 0) try w.print(" {f}", .{std.zig.fmtString(x.text)});
        },
        .nop => |label| try w.print("nop {f}", .{std.zig.fmtString(label)}),
        .breakpoint => try w.writeAll("breakpoint"),
    }
}

fn writeCallee(w: *std.Io.Writer, callee: Callee) !void {
    switch (callee) {
        .func => |f| try w.writeAll(f.name()),
        .ptr => |op| {
            try w.writeAll("ptr(");
            try writeOperand(w, op);
            try w.writeAll(")");
        },
        .func_union => |op| {
            try w.writeAll("union(");
            try writeOperand(w, op);
            try w.writeAll(")");
        },
        .extern_ptr => |op| {
            try w.writeAll("extern_ptr(");
            try writeOperand(w, op);
            try w.writeAll(")");
        },
        .trait => |t| {
            try w.print("trait[{}](", .{t.vtable_idx});
            try writeOperand(w, t.recv);
            try w.writeAll(")");
        },
        .gen_next, .gen_end, .fiber_resume => |op| {
            try w.print("{s}(", .{@tagName(callee)});
            try writeOperand(w, op);
            try w.writeAll(")");
        },
    }
}

fn writeCancel(w: *std.Io.Writer, cancel: Cancel) !void {
    switch (cancel) {
        .none => {},
        .keep => try w.writeAll(" cancel keep"),
        .pad => |b| try w.print(" cancel bb{}", .{b}),
    }
}

pub fn writeTerm(w: *std.Io.Writer, term: Terminator) !void {
    switch (term.kind) {
        .goto => |b| try w.print("goto bb{}", .{b}),
        .switch_ => |s| {
            try w.writeAll("switch ");
            try writeOperand(w, s.discr);
            try w.writeAll(" [");
            for (s.cases, 0..) |case, i| {
                if (i > 0) try w.writeAll(", ");
                try w.print("{} => bb{}", .{ case.value, case.target });
            }
            try w.print("] else bb{}", .{s.otherwise});
        },
        .return_ => try w.writeAll("return"),
        .return_gen => |r| {
            try w.print("return_gen {s} -> bb{}", .{ r.gen_t.name(), r.resume_ });
            if (r.deinit) |b| try w.print(" deinit bb{}", .{b});
        },
        .yield_end => |t| try w.print("yield_end {s}", .{t.name()}),
        .cancel_return => try w.writeAll("cancel_return"),
        .call => |c| {
            if (c.dest) |dest| {
                try writePlace(w, dest);
                try w.writeAll(" = ");
            }
            try w.writeAll("call ");
            try writeCallee(w, c.callee);
            try w.writeAll("(");
            try writeOperands(w, c.args);
            try w.print(") -> bb{}", .{c.next});
            try writeCancel(w, c.cancel);
        },
        .suspend_ => |s| {
            try w.print("{s}", .{@tagName(s.kind)});
            if (s.value) |op| {
                try w.writeAll(" ");
                try writeOperand(w, op);
            }
            try w.print(" -> bb{}", .{s.resume_});
            try writeCancel(w, s.cancel);
            if (s.deinit) |b| try w.print(" deinit bb{}", .{b});
        },
        .drop => |d| {
            try w.writeAll(if (d.optional) "drop? " else "drop ");
            try writePlace(w, d.place);
            try w.print(" with {s} -> bb{}", .{ d.deinit.name(), d.next });
            try writeCancel(w, d.cancel);
        },
        .unreachable_ => try w.writeAll("unreachable"),
        .panic => |msg| try w.print("panic {f}", .{std.zig.fmtString(msg)}),
    }
}

// ------------------------------------------------------------------------------------------------- verifier

pub const IssueKind = enum(u8) {
    no_blocks,
    no_terminator,
    bad_block,
    bad_local,
    /// A projection does not fit the type it applies to.
    bad_projection,
    type_mismatch,
    /// A block the entry does not reach.
    unreachable_block,
    /// A local is used where its storage may not be live.
    use_before_live,
    /// A storage marker follows one with a higher `at`, or lies past the terminator.
    bad_mark,
    /// Local 0 is not the return value, or a parameter is not right after it.
    bad_local_order,
    /// A captured value is written: the closure's captures are read only (`Proj.captured`).
    writes_captured,

    pub fn message(self: IssueKind) []const u8 {
        return switch (self) {
            .no_blocks => "The body has no blocks.",
            .no_terminator => "The block has no terminator.",
            .bad_block => "A terminator goes to a block that does not exist.",
            .bad_local => "A local that does not exist is used.",
            .bad_projection => "A projection does not fit the type of the place.",
            .type_mismatch => "The value does not have the type of its destination.",
            .unreachable_block => "The entry does not reach the block.",
            .use_before_live => "A local is used where its storage may not be live.",
            .bad_mark => "A storage marker is out of order or past the terminator.",
            .bad_local_order => "Local 0 must be the return value, followed by the parameters.",
            .writes_captured => "A captured value of the closure is written.",
        };
    }
};

pub const Issue = struct {
    kind: IssueKind,
    block: BlockId = 0,
    /// The statement in the block, or `null` for the terminator or the body.
    stmt: ?u32 = null,
    local: ?LocalId = null,
};

/// Applies the markers from `marks[i]` that come before the statement `si` (or the terminator, when `si` is the number
/// of statements) to `set`. Returns the index of the first marker after them.
pub fn applyMarks(marks: []const Mark, i: usize, si: usize, set: *std.DynamicBitSetUnmanaged) usize {
    var j = i;
    while (j < marks.len and marks[j].at <= si) : (j += 1) marks[j].apply(set);
    return j;
}

/// Returns a local that `stmt` uses and `set` does not hold, or `null`. For the checks of the generator (`mir_bc`).
pub fn stmtUseOutside(body: *const Body, stmt: Stmt, set: *const std.DynamicBitSetUnmanaged) ?LocalId {
    const v = Verifier{ .body = body };
    if (v.stmtUses(stmt, set)) |iss| return iss.local orelse 0;
    return null;
}

/// `stmtUseOutside` for a terminator.
pub fn termUseOutside(body: *const Body, term: Terminator, set: *const std.DynamicBitSetUnmanaged) ?LocalId {
    const v = Verifier{ .body = body };
    if (v.termUses(term, set)) |iss| return iss.local orelse 0;
    return null;
}

/// Checks the invariants of a body that later passes rely on. Returns the first issue found, or `null`.
pub fn verify(body: *const Body, alloc: std.mem.Allocator) !?Issue {
    var v = Verifier{ .body = body };
    if (v.checkShape()) |issue| return issue;
    return v.checkLive(alloc);
}

const Verifier = struct {
    body: *const Body,
    block: BlockId = 0,
    stmt: ?u32 = null,

    fn issue(self: *const Verifier, kind: IssueKind, local: ?LocalId) Issue {
        return .{ .kind = kind, .block = self.block, .stmt = self.stmt, .local = local };
    }

    fn checkShape(self: *Verifier) ?Issue {
        const body = self.body;
        if (body.blocks.items.len == 0) return .{ .kind = .no_blocks };
        if (body.locals.items.len == 0) return .{ .kind = .bad_local_order };
        for (body.locals.items, 0..) |local, i| {
            const ok = if (i == 0)
                local.kind == .ret
            else if (i <= body.num_params)
                local.kind == .param
            else if (i == body.num_params + 1 and body.kind == .lambda and local.kind == .closure)
                true
            else
                local.kind == .user or local.kind == .temp;
            if (!ok) return .{ .kind = .bad_local_order, .local = @intCast(i) };
        }
        for (body.blocks.items, 0..) |block, bi| {
            self.block = @intCast(bi);
            for (block.stmts.items, 0..) |stmt, si| {
                self.stmt = @intCast(si);
                if (self.checkStmt(stmt)) |iss| return iss;
            }
            self.stmt = null;
            var at: u32 = 0;
            for (block.marks.items) |m| {
                if (m.local >= body.locals.items.len) return self.issue(.bad_local, m.local);
                if (m.at < at or m.at > block.stmts.items.len) return self.issue(.bad_mark, m.local);
                at = m.at;
            }
            const term = block.term orelse return self.issue(.no_terminator, null);
            if (self.checkTerm(term)) |iss| return iss;
        }
        return null;
    }

    fn checkPlace(self: *const Verifier, p: Place) ?Issue {
        const n = self.body.locals.items.len;
        if (p.local >= n) return self.issue(.bad_local, p.local);
        for (p.proj, 0..) |proj, i| {
            if (proj == .index and proj.index >= n) return self.issue(.bad_local, proj.index);
            // A captured value is the first projection of the closure.
            if (proj == .captured and (i != 0 or self.body.locals.items[p.local].kind != .closure)) {
                return self.issue(.bad_projection, p.local);
            }
        }
        if (self.body.placeType(p) == null) return self.issue(.bad_projection, p.local);
        return null;
    }

    /// Checks a place that is written. A write can go through a captured value to what it points at, but cannot replace
    /// the captured value itself: `mir_bc.locate` reads it into a scratch register.
    fn checkDest(self: *const Verifier, p: Place) ?Issue {
        if (self.checkPlace(p)) |iss| return iss;
        if (p.proj.len > 0 and p.proj[0] == .captured) {
            for (p.proj[1..]) |proj| {
                if (proj == .deref) return null;
            }
            return self.issue(.writes_captured, p.local);
        }
        return null;
    }

    fn checkOperand(self: *const Verifier, op: Operand) ?Issue {
        return switch (op) {
            .copy, .move => |p| self.checkPlace(p),
            .constant => null,
        };
    }

    fn checkOperands(self: *const Verifier, ops: []const Operand) ?Issue {
        for (ops) |op| {
            if (self.checkOperand(op)) |iss| return iss;
        }
        return null;
    }

    fn checkRvalue(self: *const Verifier, rv: Rvalue) ?Issue {
        const body = self.body;
        switch (rv) {
            .use => |op| return self.checkOperand(op),
            .binop => |b| {
                if (self.checkOperand(b.left)) |iss| return iss;
                if (self.checkOperand(b.right)) |iss| return iss;
                if (!b.op.isShift() and body.operandType(b.left) != body.operandType(b.right)) {
                    return self.issue(.type_mismatch, null);
                }
                return null;
            },
            .offset => |o| {
                if (self.checkOperand(o.base)) |iss| return iss;
                return self.checkOperand(o.index);
            },
            .unop => |u| return self.checkOperand(u.operand),
            .compare => |c| {
                if (self.checkOperand(c.left)) |iss| return iss;
                if (self.checkOperand(c.right)) |iss| return iss;
                if (body.operandType(c.left) != body.operandType(c.right)) return self.issue(.type_mismatch, null);
                return null;
            },
            .cast => |c| return self.checkOperand(c.operand),
            .borrow => |b| return self.checkPlace(b.place),
            .aggregate => |a| return self.checkOperands(a.operands),
            .closure => |c| return self.checkOperands(c.captures),
            .func_union => |f| return self.checkOperand(f.operand),
            .lift => |l| return self.checkOperand(l.operand),
            .trait_obj => |t| return self.checkOperand(t.operand),
            .unwrap_addr => |u| return self.checkOperand(u.operand),
            .string, .func_ptr, .global_addr, .undef => return null,
        }
    }

    fn checkStmt(self: *const Verifier, stmt: Stmt) ?Issue {
        const body = self.body;
        switch (stmt.kind) {
            .assign => |a| {
                if (self.checkDest(a.place)) |iss| return iss;
                if (self.checkRvalue(a.rvalue)) |iss| return iss;
                const dst_t = body.placeType(a.place).?;
                if (body.rvalueType(a.rvalue)) |src_t| {
                    if (src_t != dst_t) return self.issue(.type_mismatch, a.place.local);
                } else if (dst_t.kind() != .bool) {
                    // A comparison or `is_zero`.
                    return self.issue(.type_mismatch, a.place.local);
                }
                return null;
            },
            .retain => |p| return self.checkPlace(p),
            .intrinsic => |x| {
                if (self.checkOperands(x.args)) |iss| return iss;
                if (x.dest) |dest| return self.checkDest(dest);
                return null;
            },
            .nop, .breakpoint => return null,
        }
    }

    fn checkTerm(self: *const Verifier, term: Terminator) ?Issue {
        const body = self.body;
        var it = term.successors();
        while (it.next()) |succ| {
            if (succ >= body.blocks.items.len) return self.issue(.bad_block, null);
        }
        switch (term.kind) {
            .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => return null,
            .switch_ => |s| return self.checkOperand(s.discr),
            .drop => |d| return self.checkPlace(d.place),
            .call => |c| {
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |op| {
                        if (self.checkOperand(op)) |iss| return iss;
                    },
                    .trait => |t| {
                        if (self.checkOperand(t.recv)) |iss| return iss;
                        // A trait object: the vtable and the receiver in two registers.
                        const recv_t = body.operandType(t.recv).?;
                        if (recv_t.kind() != .borrow_trait and recv_t.kind() != .ref_trait) return self.issue(.type_mismatch, null);
                    },
                }
                if (self.checkOperands(c.args)) |iss| return iss;
                if (c.dest) |dest| {
                    if (self.checkDest(dest)) |iss| return iss;
                    // The result slot is as large as the callee's return type.
                    const ret_t: ?*cy.Type = switch (c.callee) {
                        .func => |f| f.sig.ret,
                        .ptr, .extern_ptr => |op| if (body.operandType(op)) |t| (if (t.kind() == .func_ptr) t.cast(.func_ptr).sig.ret else null) else null,
                        .func_union => |op| if (body.operandType(op)) |t| (if (t.kind() == .func) t.cast(.func).sig.ret else null) else null,
                        .trait => |t| t.ret,
                        else => body.placeType(dest),
                    };
                    if (ret_t == null or body.placeType(dest).? != ret_t.?) return self.issue(.type_mismatch, dest.local);
                }
                return null;
            },
            .suspend_ => |s| {
                if (s.value) |op| return self.checkOperand(op);
                return null;
            },
        }
    }

    /// Checks that the entry reaches every block, and then that every local is used only where its storage is live. A
    /// local other than the return value and the parameters is live where every path from the entry has a
    /// `storage_live` of it and no `storage_dead` after that. This is a forward must-analysis: at a join the sets of
    /// the predecessors meet, and a loop is iterated until nothing changes.
    fn checkLive(self: *Verifier, alloc: std.mem.Allocator) !?Issue {
        const body = self.body;
        const nb = body.blocks.items.len;
        const nl = body.locals.items.len;

        const order = try reversePostorder(body, alloc);
        defer alloc.free(order);
        {
            var reached = try std.DynamicBitSetUnmanaged.initEmpty(alloc, nb);
            defer reached.deinit(alloc);
            for (order) |b| reached.set(b);
            for (0..nb) |b| {
                if (reached.isSet(b) == body.blocks.items[b].dead) return .{ .kind = .unreachable_block, .block = @intCast(b) };
            }
        }

        // `out[b]`: the locals live at the end of block `b`. Unvisited blocks start full (the top of the meet).
        const outs = try alloc.alloc(std.DynamicBitSetUnmanaged, nb);
        var num_init: usize = 0;
        defer {
            for (outs[0..num_init]) |*s| s.deinit(alloc);
            alloc.free(outs);
        }
        for (outs) |*s| {
            s.* = try .initFull(alloc, nl);
            num_init += 1;
        }

        var entry = try std.DynamicBitSetUnmanaged.initEmpty(alloc, nl);
        defer entry.deinit(alloc);
        // The return value, the parameters and the closure of a lambda.
        for (0..nl) |l| {
            switch (body.locals.items[l].kind) {
                .ret, .param, .closure => entry.set(l),
                .user, .temp => {},
            }
        }

        // Predecessors, by walking the successors.
        var preds = try alloc.alloc(std.ArrayList(BlockId), nb);
        defer {
            for (preds) |*p| p.deinit(alloc);
            alloc.free(preds);
        }
        for (preds) |*p| p.* = .empty;
        for (body.blocks.items, 0..) |block, b| {
            var it = block.term.?.successors();
            while (it.next()) |succ| try preds[succ].append(alloc, @intCast(b));
        }

        var cur = try std.DynamicBitSetUnmanaged.initEmpty(alloc, nl);
        defer cur.deinit(alloc);
        var changed = true;
        while (changed) {
            changed = false;
            for (order) |b| {
                blockIn(b, preds[b].items, outs, &entry, &cur);
                for (body.blocks.items[b].marks.items) |m| m.apply(&cur);
                if (!cur.eql(outs[b])) {
                    outs[b].setRangeValue(.{ .start = 0, .end = nl }, false);
                    outs[b].setUnion(cur);
                    changed = true;
                }
            }
        }

        // The uses, against the fixed point.
        for (order) |b| {
            self.block = b;
            blockIn(b, preds[b].items, outs, &entry, &cur);
            const block = &body.blocks.items[b];
            var mi: usize = 0;
            for (block.stmts.items, 0..) |stmt, si| {
                mi = applyMarks(block.marks.items, mi, si, &cur);
                self.stmt = @intCast(si);
                if (self.stmtUses(stmt, &cur)) |iss| return iss;
            }
            _ = applyMarks(block.marks.items, mi, block.stmts.items.len, &cur);
            self.stmt = null;
            if (self.termUses(body.blocks.items[b].term.?, &cur)) |iss| return iss;
        }
        return null;
    }

    fn blockIn(b: BlockId, preds: []const BlockId, outs: []std.DynamicBitSetUnmanaged,
        entry: *const std.DynamicBitSetUnmanaged, cur: *std.DynamicBitSetUnmanaged) void {
        cur.setRangeValue(.{ .start = 0, .end = cur.bit_length }, true);
        if (b == entry_block) cur.setIntersection(entry.*);
        for (preds) |p| cur.setIntersection(outs[p]);
    }

    fn placeUses(self: *const Verifier, p: Place, cur: *const std.DynamicBitSetUnmanaged) ?Issue {
        if (!cur.isSet(p.local)) return self.issue(.use_before_live, p.local);
        for (p.proj) |proj| {
            if (proj == .index and !cur.isSet(proj.index)) return self.issue(.use_before_live, proj.index);
        }
        return null;
    }

    fn operandUses(self: *const Verifier, op: Operand, cur: *const std.DynamicBitSetUnmanaged) ?Issue {
        return switch (op) {
            .copy, .move => |p| self.placeUses(p, cur),
            .constant => null,
        };
    }

    fn operandsUse(self: *const Verifier, ops: []const Operand, cur: *const std.DynamicBitSetUnmanaged) ?Issue {
        for (ops) |op| {
            if (self.operandUses(op, cur)) |iss| return iss;
        }
        return null;
    }

    fn stmtUses(self: *const Verifier, stmt: Stmt, cur: *const std.DynamicBitSetUnmanaged) ?Issue {
        switch (stmt.kind) {
            .assign => |a| {
                if (self.placeUses(a.place, cur)) |iss| return iss;
                return switch (a.rvalue) {
                    .use => |op| self.operandUses(op, cur),
                    .binop => |x| self.operandUses(x.left, cur) orelse self.operandUses(x.right, cur),
                    .offset => |x| self.operandUses(x.base, cur) orelse self.operandUses(x.index, cur),
                    .compare => |x| self.operandUses(x.left, cur) orelse self.operandUses(x.right, cur),
                    .unop => |x| self.operandUses(x.operand, cur),
                    .cast => |x| self.operandUses(x.operand, cur),
                    .borrow => |x| self.placeUses(x.place, cur),
                    .aggregate => |x| self.operandsUse(x.operands, cur),
                    .closure => |x| self.operandsUse(x.captures, cur),
                    .func_union => |x| self.operandUses(x.operand, cur),
                    .lift => |x| self.operandUses(x.operand, cur),
                    .trait_obj => |x| self.operandUses(x.operand, cur),
                    .unwrap_addr => |x| self.operandUses(x.operand, cur),
                    .string, .func_ptr, .global_addr, .undef => null,
                };
            },
            .retain => |p| return self.placeUses(p, cur),
            .intrinsic => |x| {
                if (self.operandsUse(x.args, cur)) |iss| return iss;
                if (x.dest) |dest| return self.placeUses(dest, cur);
                return null;
            },
            .nop, .breakpoint => return null,
        }
    }

    fn termUses(self: *const Verifier, term: Terminator, cur: *const std.DynamicBitSetUnmanaged) ?Issue {
        switch (term.kind) {
            .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => return null,
            .switch_ => |s| return self.operandUses(s.discr, cur),
            .drop => |d| return self.placeUses(d.place, cur),
            .call => |c| {
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |op| {
                        if (self.operandUses(op, cur)) |iss| return iss;
                    },
                    .trait => |t| if (self.operandUses(t.recv, cur)) |iss| return iss,
                }
                if (self.operandsUse(c.args, cur)) |iss| return iss;
                if (c.dest) |dest| return self.placeUses(dest, cur);
                return null;
            },
            .suspend_ => |s| {
                if (s.value) |op| return self.operandUses(op, cur);
                return null;
            },
        }
    }
};
