const std = @import("std");
const stdx = @import("stdx");
const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const Value = cy.Value;
const sema = cy.sema;
const sema_borrow = cy.sema_borrow;
const sema_type = cy.sema_type;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_hint = cy.sema_hint;
const sema_move = cy.sema_move;
const sema_init = cy.sema_init;

/// What a number literal expression is made of (`numberLit`).
pub const NumberLit = enum { int, float };

/// Whether `node` is made of number literals only, and which kind. Null for any other expression. A number literal
/// expression is a literal, or `-`, `~` and the arithmetic and bitwise operators on such expressions.
///
/// The type of the expression comes from where it goes. The whole of it is computed as a `float` where a float is
/// expected (`var a float = 7 / 2` is 3.5) or when it has a float literal (`7 / 2 + 1.0` is 4.5). An operand that is
/// not a literal has a type of its own, so the expected type does not reach the literals beside it.
pub fn numberLit(node: *ast.Node) ?NumberLit {
    var res: NumberLit = .int;
    var cur = node;
    while (true) {
        switch (cur.type()) {
            .decLit, .binLit, .octLit, .hexLit, .dec_u => return res,
            .floatLit => return .float,
            .group => cur = cur.cast(.group).child,
            .unary_expr => {
                const unary = cur.cast(.unary_expr);
                if (unary.op != .minus and unary.op != .bitwiseNot) return null;
                cur = unary.child;
            },
            .binExpr => {
                // `a + b + c ...` nests to the left: only the right operands recurse.
                const bin = cur.cast(.binExpr);
                if (!isBitwiseOp(bin.op) and !sema_expr.isArithmeticOp(bin.op)) return null;
                if ((numberLit(bin.right) orelse return null) == .float) res = .float;
                cur = bin.left;
            },
            else => return null,
        }
    }
}

/// The digits of the value of the integer literal expression `node` (`100 * 3`, `-1`), where an integer narrower than
/// 64 bits or an `r64` is expected. The value is exact, because computing it in the expected type would wrap
/// (`b + 100 * 3` of `b byte`, `100 * 3 / 2`, N-166). The digits then go through the check of a plain literal, so a
/// value that does not fit gives the same error, also a negative value for `Raw[W]`.
///
/// Null for a literal without an operator, for another type, and for an expression that only panics when it runs (a
/// division by zero).
pub fn intLitText(c: *cy.Chunk, node: *ast.Node, target_t: ?*cy.Type, buf: *[48]u8) !?[]const u8 {
    const int_t = sema_expr.unaryOperandTarget(target_t) orelse return null;
    if (!isLitTarget(int_t) or !hasLitOp(node, int_t.kind() == .raw) or numberLit(node) != .int) return null;
    const signed = int_t.kind() == .int;
    const eval: LitEval = .{ .c = c, .bits = if (signed) int_t.cast(.int).bits else int_t.cast(.raw).bits, .signed = signed };
    var val = (try eval.value(node, 0)) orelse return null;
    if (signed and isBitPattern(node) and val >= eval.limit() and val < 2 * eval.limit()) {
        // The bits of a mask, as for a plain `0xff000000` (`i && (0xff << 24)`, `1 << 31`).
        val -= 2 * eval.limit();
    }
    return std.fmt.bufPrint(buf, "{}", .{val}) catch unreachable;
}

/// Whether an integer literal expression is fitted to the type (`intLitText`). An `int` computes it as it is.
pub fn isLitTarget(type_: *cy.Type) bool {
    return switch (type_.id()) {
        bt.R8, bt.I8, bt.R16, bt.I16, bt.R32, bt.I32, bt.R64 => true,
        else => false,
    };
}

/// Whether the number literal expression `node` has a binary operator. With `neg`, a `-` counts too. A negative literal
/// of a signed type has a check of its own.
fn hasLitOp(node: *ast.Node, neg: bool) bool {
    var cur = node;
    while (true) {
        switch (cur.type()) {
            .group => cur = cur.cast(.group).child,
            .unary_expr => {
                const unary = cur.cast(.unary_expr);
                if (neg and unary.op == .minus) return true;
                cur = unary.child;
            },
            .binExpr => return true,
            else => return false,
        }
    }
}

/// Whether the value of the literal expression `node` is made by a bitwise operator that can set the top bit.
fn isBitPattern(node: *ast.Node) bool {
    return switch (node.type()) {
        .group => isBitPattern(node.cast(.group).child),
        .unary_expr => node.cast(.unary_expr).op == .bitwiseNot,
        .binExpr => isBitwiseOp(node.cast(.binExpr).op) and node.cast(.binExpr).op != .bitwiseRightShift,
        else => false,
    };
}

/// Computes an integer literal expression exactly. `~` and `>>` work on the bits of the expected type.
const LitEval = struct {
    c: *cy.Chunk,
    /// The width of the expected type.
    bits: u32,
    signed: bool,

    /// The first positive value that does not fit.
    fn limit(self: *const LitEval) i128 {
        return @as(i128, 1) << @intCast(if (self.signed) self.bits - 1 else self.bits);
    }

    fn toBits(self: *const LitEval, val: i128) i128 {
        return val & ((@as(i128, 1) << @intCast(self.bits)) - 1);
    }

    fn overflow(self: *const LitEval, node: *ast.Node) anyerror {
        return self.c.reportError("The integer literal does not fit the target type.", node);
    }

    fn value(self: *const LitEval, node: *ast.Node, depth: usize) anyerror!?i128 {
        if (depth > 128) return null;
        const c = self.c;
        switch (node.type()) {
            .group => return self.value(node.cast(.group).child, depth + 1),
            .decLit => return try semaParseInt(c, u64, node.cast(.decLit).value.slice(), 10, node),
            .hexLit => return try semaParseInt(c, u64, node.cast(.hexLit).asHex(), 16, node),
            .octLit => return try semaParseInt(c, u64, node.cast(.octLit).asOct(), 8, node),
            .binLit => return try semaParseInt(c, u64, node.cast(.binLit).asBin(), 2, node),
            .unary_expr => {
                const unary = node.cast(.unary_expr);
                const val = (try self.value(unary.child, depth + 1)) orelse return null;
                if (unary.op == .bitwiseNot) {
                    // `~15 / 16` of a `byte` is 240 / 16. The operand of a signed type can be a bit pattern too.
                    if (val >= @as(i128, 1) << @intCast(self.bits)) return self.overflow(unary.child);
                    return if (~val < -self.limit() or (~val < 0 and !self.signed)) self.toBits(~val) else ~val;
                }
                return std.math.negate(val) catch return self.overflow(node);
            },
            .binExpr => {
                const bin = node.cast(.binExpr);
                const l = (try self.value(bin.left, depth + 1)) orelse return null;
                const r = (try self.value(bin.right, depth + 1)) orelse return null;
                return switch (bin.op) {
                    .plus => std.math.add(i128, l, r) catch return self.overflow(node),
                    .minus => std.math.sub(i128, l, r) catch return self.overflow(node),
                    .star => std.math.mul(i128, l, r) catch return self.overflow(node),
                    .slash => if (r == 0) null else std.math.divTrunc(i128, l, r) catch return self.overflow(node),
                    .percent => if (r == 0) null else if (r == -1) 0 else @rem(l, r),
                    .pow => if (r < 0) null else cy.cte.evalIntPow(i128, l, r) orelse return self.overflow(node),
                    .bitwiseAnd => l & r,
                    .bitwiseOr => l | r,
                    .bitwiseXor => l ^ r,
                    .bitwiseLeftShift => if (r < 0 or r > 63) null else
                        std.math.shlExact(i128, l, @intCast(r)) catch return self.overflow(node),
                    .bitwiseRightShift => if (r < 0 or r > 63) null else
                        (if (l < 0) self.toBits(l) else l) >> @intCast(r),
                    else => null,
                };
            },
            else => return null,
        }
    }
};

pub fn isBitwiseOp(op: cy.BinaryExprOp) bool {
    return switch (op) {
        .bitwiseAnd, .bitwiseOr, .bitwiseXor, .bitwiseLeftShift, .bitwiseRightShift => true,
        else => false,
    };
}

/// The type that the operands of the operator `op` at `node` are expected to have, when the whole expression is
/// expected to be a `target_t`. A float target reaches the operands only in a number literal expression (`numberLit`),
/// and not through a bitwise operator, whose operands are integers. Any other type is passed on as it is.
pub fn operandTarget(c: *cy.Chunk, node: *ast.Node, op: cy.BinaryExprOp, target_t: ?*cy.Type) ?*cy.Type {
    const base_t = sema_expr.unaryOperandTarget(target_t);
    const to_float = base_t != null and base_t.?.kind() == .float;
    const rest_t = if (to_float) null else target_t;
    if (isBitwiseOp(op)) return rest_t;
    const lit = numberLit(node) orelse return rest_t;
    if (to_float) return base_t;
    return if (lit == .float) c.sema.f64_t else rest_t;
}

pub fn semaStringTarget(c: *cy.Chunk, lit: []const u8, opt_target: ?*cy.Type, node: *ast.Node) !sema.ExprResult {
    if (opt_target) |target_t| {
        if (target_t.isPointer()) {
            const child_t = target_t.cast(.pointer).child_t;
            if (child_t.id() == bt.R8 or child_t.id() == bt.I8) {
                return c.semaStringAs(lit, target_t, node);
            }
        }

        var base_t = target_t;
        if (target_t.kind() == .option) {
            base_t = target_t.cast(.option).child_t;
        }

        var target_bits: ?u32 = null;
        if (base_t.id() == bt.Type) {
            // `type` is a host type with an integer layout. A code point is not a type.
        } else if (base_t.kind() == .int) {
            target_bits = base_t.cast(.int).bits;
        } else if (base_t.kind() == .raw) {
            target_bits = base_t.cast(.raw).bits;
        }
        if (target_bits) |bits| {
            if (try semaTryStringLitCodepoint(c, lit, bits, node)) |val| {
                switch (bits) {
                    8 => return semaConst8(c, val.byte, base_t, node),
                    16 => return semaConst16(c, val.u16, base_t, node),
                    32 => return semaConst32(c, val.u32, base_t, node),
                    64 => return semaConst(c, val.val, base_t, node),
                    else => @panic("unexpected"),
                }
            }
        }
    }        
    return semaStringAs(c, lit, c.sema.str_t, node);
}

pub fn semaString(c: *cy.Chunk, lit: []const u8, node: *ast.Node) !sema.ExprResult {
    return semaStringAs(c, lit, c.sema.str_t, node);
}

pub fn semaStringAs(c: *cy.Chunk, lit: []const u8, type_: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const raw = c.unescapeString(lit) catch |err| {
        if (err == error.InvalidEscapeSeq) return reportEscapeError(c, lit, node);
        return err;
    };
    if (raw.ptr != lit.ptr) {
        // Dupe and track in ast.strs.
        const dupe = try c.alloc.dupe(u8, raw);
        c.parser.ast.strs.append(c.alloc, dupe) catch |err| {
            c.alloc.free(dupe);
            return err;
        };
        return c.semaRawStringAs(dupe, type_, node);
    } else {
        return c.semaRawStringAs(raw, type_, node);
    }
}

pub fn semaRawString(c: *cy.Chunk, raw: []const u8, node: *ast.Node) !sema.ExprResult {
    return semaRawStringAs(c, raw, c.sema.str_t, node);
}

pub fn semaRawStringAs(c: *cy.Chunk, raw: []const u8, type_: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const expr = try c.ir.newExpr(.string, type_, node, .{ .raw_ptr = raw.ptr, .raw_len = raw.len });
    return sema.ExprResult.initOwned(expr);
}

pub fn semaConst16(c: *cy.Chunk, val: u16, type_: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const expr = try c.ir.newExpr(.const16, type_, node, .{ .val = val });
    return sema.ExprResult.init2(expr);
}

pub fn semaConst32(c: *cy.Chunk, val: u32, type_: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const expr = try c.ir.newExpr(.const32, type_, node, .{ .val = val });
    return sema.ExprResult.init2(expr);
}

pub fn semaConst(c: *cy.Chunk, val: u64, type_: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const expr = try c.ir.newExpr(.const64, type_, node, .{ .val = val });
    return sema.ExprResult.init2(expr);
}

pub fn semaConst8(c: *cy.Chunk, val: u8, type_: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const expr = try c.ir.newExpr(.const8, type_, node, .{ .val = val });
    return sema.ExprResult.init2(expr);
}

pub fn semaVoid(c: *cy.Chunk, node: *ast.Node) !sema.ExprResult {
    const loc = try c.ir.newExpr(.voidv, c.sema.void_t, node, .{});
    return sema.ExprResult.init(loc, c.sema.void_t);
}

pub fn semaTrue(c: *cy.Chunk, node: *ast.Node) !sema.ExprResult {
    const loc = try c.ir.newExpr(.truev, c.sema.bool_t, node, .{});
    return sema.ExprResult.init(loc, c.sema.bool_t);
}

pub fn semaFalse(c: *cy.Chunk, node: *ast.Node) !sema.ExprResult {
    const irIdx = try c.ir.newExpr(.falsev, c.sema.bool_t, node, .{});
    return sema.ExprResult.init(irIdx, c.sema.bool_t);
}

/// `buf` is assumed to be big enough.
pub fn unescapeString(buf: []u8, literal: []const u8, always_copy: bool) ![]const u8 {
    var i = std.mem.findScalar(u8, literal, '\\') orelse {
        if (always_copy) {
            @memcpy(buf[0..literal.len], literal);
            return buf[0..literal.len];
        } else {
            return literal;
        }
    };
    @memcpy(buf[0..i], literal[0..i]);
    var len = i;
    var res = try unescapeSeq(literal[i+1..]);
    len += res.write(buf[len..]);
    var rest = literal[i+1+res.advance..];

    while (true) {
        i = std.mem.findScalar(u8, rest, '\\') orelse break;
        @memcpy(buf[len..len+i], rest[0..i]);
        len += i;
        res = try unescapeSeq(rest[i+1..]);
        len += res.write(buf[len..]);
        rest = rest[i+1+res.advance..];
    }

    @memcpy(buf[len..len+rest.len], rest);
    return buf[0..len+rest.len];
}

const CharAdvance = struct {
    /// A byte, or with `rune` a code point that is written in UTF-8.
    char: u21,
    advance: u8,
    rune: bool = false,

    pub fn init(char: u8, advance: u8) CharAdvance {
        return CharAdvance{ .char = char, .advance = advance };
    }

    /// Writes the byte or the UTF-8 of the rune to `buf` and returns the number of bytes.
    fn write(self: CharAdvance, buf: []u8) usize {
        if (!self.rune) {
            buf[0] = @intCast(self.char);
            return 1;
        }
        return std.unicode.utf8Encode(self.char, buf) catch unreachable;
    }
};

/// Reports the first escape sequence in `lit` that `unescapeSeq` does not take.
pub fn reportEscapeError(c: *cy.Chunk, lit: []const u8, node: *ast.Node) anyerror {
    var i: usize = 0;
    while (std.mem.findScalarPos(u8, lit, i, '\\')) |pos| {
        const seq = lit[pos + 1 ..];
        if (unescapeSeq(seq)) |res| {
            i = pos + 1 + res.advance;
            continue;
        } else |_| {}
        if (seq.len == 0) break;
        if (seq[0] == 'u') {
            const end = (std.mem.indexOfScalar(u8, seq[0..@min(seq.len, 12)], '}') orelse @min(seq.len, 2) - 1) + 1;
            return c.reportErrorFmt("Invalid escape sequence `\\{}`. `\\u` takes 1 to 6 hex digits of a rune in braces: `{}`, `{}`. A surrogate or a number above 10FFFF is not a rune.", &.{v(seq[0..end]), v(@as([]const u8, "\\u{E9}")), v(@as([]const u8, "\\u{1F600}"))}, node);
        }
        if (seq[0] == 'x') {
            const end = @min(seq.len, 3);
            return c.reportErrorFmt("Invalid escape sequence `\\{}`. `\\x` takes two hex digits: `\\x41`. Write `\\\\` for a backslash.", &.{v(seq[0..end])}, node);
        }
        const len = std.unicode.utf8ByteSequenceLength(seq[0]) catch 1;
        const end = @min(seq.len, len);
        return c.reportErrorFmt("Invalid escape sequence `\\{}`. A backslash in a string is followed by one of: n t r 0 a b e \\ ' \" ` xHH u{H}. Write `\\\\{}` for a backslash.", &.{v(seq[0..end]), v(seq[0..end])}, node);
    }
    return c.reportErrorFmt("A string cannot end with a single backslash. Write `\\\\` for a backslash.", &.{}, node);
}

pub fn unescapeSeq(seq: []const u8) error{InvalidEscapeSeq}!CharAdvance {
    if (seq.len == 0) {
        return error.InvalidEscapeSeq;
    }
    switch (seq[0]) {
        'a' => {
            return CharAdvance.init(0x07, 1);
        },
        'b' => {
            return CharAdvance.init(0x08, 1);
        },
        'e' => {
            return CharAdvance.init(0x1b, 1);
        },
        'n' => {
            return CharAdvance.init('\n', 1);
        },
        'r' => {
            return CharAdvance.init('\r', 1);
        },
        't' => {
            return CharAdvance.init('\t', 1);
        },
        '\\' => {
            return CharAdvance.init('\\', 1);
        },
        '"' => {
            return CharAdvance.init('"', 1);
        },
        '\'' => {
            return CharAdvance.init('\'', 1);
        },
        '0' => {
            return CharAdvance.init(0, 1);
        },
        '`' => {
            return CharAdvance.init('`', 1);
        },
        'x' => {
            if (seq.len < 3) {
                return error.InvalidEscapeSeq;
            }
            const ch = std.fmt.parseInt(u8, seq[1..3], 16) catch return error.InvalidEscapeSeq;
            return CharAdvance.init(ch, 3);
        },
        'u' => {
            // `\u{1F600}`: 1 to 6 hex digits of a Unicode scalar value, as in Rust and Swift.
            if (seq.len < 4 or seq[1] != '{') return error.InvalidEscapeSeq;
            const close = std.mem.indexOfScalar(u8, seq[2..@min(seq.len, 9)], '}') orelse return error.InvalidEscapeSeq;
            if (close == 0) return error.InvalidEscapeSeq;
            const cp = std.fmt.parseInt(u21, seq[2..2 + close], 16) catch return error.InvalidEscapeSeq;
            if (!std.unicode.utf8ValidCodepoint(cp)) return error.InvalidEscapeSeq;
            return CharAdvance{ .char = cp, .advance = @intCast(close + 3), .rune = true };
        },
        else => {
            return error.InvalidEscapeSeq;
        }
    }
}

pub fn semaTryStringLitCodepoint(c: *cy.Chunk, lit: []const u8, bits: u32, node: *ast.Node) !?cy.Value {
    if (lit.len == 0) {
        return null;
    }
    if (lit[0] == '\\') {
        const res = unescapeSeq(lit[1..]) catch {
            return reportEscapeError(c, lit, node);
        };
        if (lit.len > res.advance + 1) {
            return null;
        }
        if (res.char > 0xFF and bits < 32) {
            return null;
        }
        return Value.initRaw(res.char);
    } else {
        const len = std.unicode.utf8ByteSequenceLength(lit[0]) catch {
            return null;
        };
        if (lit.len != len) {
            return null;
        }
        const val = stdx.utf8Decode(lit[0..0+len]) catch {
            return null;
        };
        if (val <= 0xFF) {
            const byte: u8 = @intCast(val);
            return Value.initRaw(byte);
        } else {
            if (bits >= 32) {
                return Value.initRaw(val);
            } else {
                return null;
            }
        }
    }
}

pub fn semaStringLitCodepoint(c: *cy.Chunk, lit: []const u8, node: *ast.Node) !u64 {
    if (lit.len == 0) {
        return c.reportErrorFmt("Expected one valid UTF-8 rune.", &.{}, node);
    }
    var val: u64 = undefined;
    if (lit[0] == '\\') {
        const res = unescapeSeq(lit[1..]) catch {
            return reportEscapeError(c, lit, node);
        };
        val = res.char;
        if (lit.len > res.advance + 1) {
            return c.reportErrorFmt("Invalid escape sequence.", &.{}, node);
        }
    } else {
        const len = std.unicode.utf8ByteSequenceLength(lit[0]) catch {
            return c.reportErrorFmt("Expected one valid UTF-8 rune.", &.{}, node);
        };
        if (lit.len != len) {
            return c.reportErrorFmt("Expected one valid UTF-8 rune.", &.{}, node);
        }
        val = stdx.utf8Decode(lit[0..0+len]) catch {
            return c.reportErrorFmt("Expected one valid UTF-8 rune.", &.{}, node);
        };
    }
    return val;
}

/// Gives the borrow of a function value the type `&OpaqueFunc`. It borrows from the same owner: the closure must not be
/// replaced or moved while the borrow is alive (N-219).
fn semaBorrowAsOpaque(c: *cy.Chunk, borrow: sema.ExprResult, target_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    var res = try sema_expr.semaBitcast(c, borrow, target_t, node);
    res.data.value.parent_local = borrow.recParentLocal();
    return res;
}

pub fn semaFitTarget(c: *cy.Chunk, expr: sema.ExprResult, target_t: *cy.Type, node: *ast.Node) !?sema.ExprResult {
    if (try cy.sema_err.fitTarget(c, expr, target_t, node)) |res| {
        return res;
    }
    switch (target_t.kind()) {
        .struct_t => {
            // if (target_t.id() == bt.Object and expr.type.id() != bt.Object) {
            //     if (expr.type.isObjectLike()) {
            //         // Ensure `deinitObject` for child type.
            //         if (expr.type.kind() == .pointer) {
            //             _ = try getDeinitObjFunc(c, expr.type.getRefLikeChild().?, node);
            //         } else {
            //             _ = try getDeinitObjFunc(c, expr.type, node);
            //         }

            //         // Cast.
            //         var owned = try semaOwn(c, expr, node);
            //         owned = try sema_object(c, owned, node);
            //         owned.owned = true;
            //         return owned;
            //     }
            // }
        },
        .option => {
            // Check if type is compatible with Optional's some payload.
            const child_t = target_t.cast(.option).child_t;
            if (expr.type.id() == child_t.id()) {
                return try sema_init.semaWrapSome(c, target_t.cast(.option), expr, node);
            }
            // `^Circle` for `?^Dyn[Shape]`: the reference becomes the `Dyn` value, then the payload. A function for
            // `?Func[F]` becomes the closure the same way.
            if (child_t.kind() == .ref_trait or child_t.kind() == .func) {
                if (try semaFitTarget(c, expr, child_t, node)) |new| {
                    return try sema_init.semaWrapSome(c, target_t.cast(.option), new, node);
                }
            }
        },
        .result => {
            if (expr.type.id() == bt.Error) {
                return try sema_init.semaInitChoice(c, target_t, 0, 0, expr, node);
            }

            const child_t = target_t.cast(.result).child_t;
            if (expr.type.id() == child_t.id()) {
                const owned = try sema_move.semaOwn(c, expr, node);
                return try sema_init.semaInitChoice(c, target_t, 1, 1, owned, node);
            }

            // Does not match the child type. Attempt to fit child type.
            // T -> !S
            // T -> !?T
            if (try semaFitTarget(c, expr, child_t, node)) |new| {
                return try sema_init.semaInitChoice(c, target_t, 1, 1, new, node);
            }
        },
        .ref_trait => {
            if (expr.type.isRefPointer()) {
                const child_t = expr.type.cast(.pointer).child_t;
                if (child_t.kind() == .struct_t or child_t.kind() == .enum_t or child_t.kind() == .choice) {
                    if (child_t.implementsTrait(target_t.cast(.ref_trait).generic)) {
                        try sema_type.checkDynReceivers(c, child_t, target_t.cast(.ref_trait).generic, node);
                        _ = try sema.getDeinitObjFunc(c, child_t, node);
                        // `spawn` can send the trait object (`project_dyn_send.md`).
                        try sema.noteDynObj(c, child_t, node);
                        // The `Dyn` value holds its own count of the reference: a local `^T` stays alive.
                        const owned = try sema_move.semaOwn(c, expr, node);
                        const loc = try c.ir.newExpr(.trait, target_t, node, .{
                            .ref = owned.ir,
                            .impl_t = child_t,
                            .trait_t = target_t,
                            .generic_t = target_t.cast(.ref_trait).generic,
                        });
                        return sema.ExprResult.initOwned(loc);
                    }
                }
            }
        },
        .borrow => {
            // Implicit Ref to Borrow.
            const borrow = target_t.cast(.borrow);
            if (expr.type.isRefPointer()) {
                if (borrow.child_t.id() == expr.type.cast(.pointer).child_t.id()) {
                    // A temporary holds a reference that a call returns (`rdm(getg())`) until the statement ends, like
                    // `&getg().*`. A local cannot keep the borrow then (N-19).
                    const held = try sema_move.semaManage(c, expr, node);
                    var res = try sema_expr.semaBitcast(c, held, target_t, node);
                    // A borrow of a local is checked like that of `&r.*`: the local must not be replaced while the
                    // borrow is alive (N-216). The reference in a field, an element or a global is held at run time
                    // (`sema_alias`), so replacing it is no conflict.
                    if (held.ir.code == .local) {
                        const id = held.recParentLocal().?;
                        try sema_borrow.checkSharedBorrowOf(c, id, node);
                        res.data.value.parent_local = id;
                    }
                    return res;
                }
            }
            if (borrow.child_t.kind() == .func) {
                // A function for a `&OpaqueFunc[F]` parameter, when its signature stands for `F`: a `fn() -> int`
                // is not a `fn() -> ?int`.
                const target_sig = borrow.child_t.cast(.func).sig;
                if (expr.type.kind() == .func_ptr and cy.sema_err.sigFits(expr.type.cast(.func_ptr).sig, target_sig)) {
                    var ptr = expr;
                    if (expr.type.cast(.func_ptr).sig != target_sig) {
                        // A smaller error set of the return type: the same pointer.
                        ptr = try sema_expr.semaBitcast(c, expr, try sema.getFuncPtrType(c, target_sig), node);
                    }
                    const ir_expr = try c.ir.newExpr(.func, borrow.child_t, node, .{
                        .expr = ptr.ir,
                    });
                    const new = sema.ExprResult.initOwned(ir_expr);
                    return try sema_borrow.semaBorrow(c, new, node);
                }
                // A closure (`Func` or `OpaqueFunc`) or a borrow of one is borrowed as an `OpaqueFunc`.
                // Both are the same function union, so only the type changes.
                const target_func = borrow.child_t.cast(.func);
                if (target_func.opaque_) {
                    if (expr.type.kind() == .func and cy.sema_err.sigFits(expr.type.cast(.func).sig, target_func.sig)) {
                        return try semaBorrowAsOpaque(c, try sema_borrow.semaBorrow(c, expr, node), target_t, node);
                    }
                    if (expr.type.kind() == .borrow) {
                        const child_t = expr.type.cast(.borrow).child_t;
                        if (child_t.kind() == .func and cy.sema_err.sigFits(child_t.cast(.func).sig, target_func.sig)) {
                            return try semaBorrowAsOpaque(c, expr, target_t, node);
                        }
                    }
                }
            }
        },
        .borrow_trait => {
            if (expr.type.kind() == .borrow) {
                const child_t = expr.type.cast(.borrow).child_t;
                if (child_t.kind() == .struct_t or child_t.kind() == .enum_t or child_t.kind() == .choice) {
                    if (child_t.implementsTrait(target_t.cast(.borrow_trait).generic)) {
                        try sema_type.checkDynReceivers(c, child_t, target_t.cast(.borrow_trait).generic, node);
                        const loc = try c.ir.newExpr(.trait, target_t, node, .{
                            .ref = expr.ir,
                            .impl_t = child_t,
                            .trait_t = target_t,
                            .generic_t = target_t.cast(.borrow_trait).generic,
                        });
                        // `&Dyn[T]` borrows what the `&T` borrows: the owner stays borrowed while it is alive.
                        var res = sema.ExprResult.init(loc, target_t);
                        res.data.value.parent_local = expr.recParentLocal();
                        return res;
                    }
                }
            }
        },
        .func_ptr => {
            if (expr.type.id() == c.sema.ptr_void_t.id()) {
                return try sema_expr.semaBitcast(c, expr, target_t, node);
            }
            // A smaller error set of the return type (`sema_err.sigFits`): the same pointer.
            if (expr.type.kind() == .func_ptr and cy.sema_err.sigFits(expr.type.cast(.func_ptr).sig, target_t.cast(.func_ptr).sig)) {
                return try sema_expr.semaBitcast(c, expr, target_t, node);
            }
        },
        .func => {
            const target_sig = target_t.cast(.func).sig;
            if (expr.type.kind() == .func_ptr and cy.sema_err.sigFits(expr.type.cast(.func_ptr).sig, target_sig)) {
                var ptr = expr;
                if (expr.type.cast(.func_ptr).sig != target_sig) {
                    ptr = try sema_expr.semaBitcast(c, expr, try sema.getFuncPtrType(c, target_sig), node);
                }
                const loc = try c.ir.newExpr(.func, target_t, node, .{
                    .expr = ptr.ir,
                });
                return sema.ExprResult.initOwned(loc);
            }
            // A closure of the same kind with a smaller error set of the return type: the same function union.
            if (expr.type.kind() == .func and expr.type.cast(.func).opaque_ == target_t.cast(.func).opaque_ and
                cy.sema_err.sigFits(expr.type.cast(.func).sig, target_sig)) {
                const owned = try sema_move.semaOwn(c, expr, node);
                const res = try sema_expr.sema_bitcast_nocheck(c, owned, target_t, node);
                return sema.ExprResult.initOwned(res.ir);
            }
        },
        .pointer => {
            const target_ptr = target_t.cast(.pointer);

            // Ptr[T] -> Ptr[void]
            if (target_t.id() == c.sema.ptr_void_t.id()) {
                if (expr.type.isPointer()) {
                    return try sema_expr.semaBitcast(c, expr, target_t, node);
                }
                if (expr.type.kind() == .func_ptr) {
                    return try sema_expr.semaBitcast(c, expr, target_t, node);
                }
            }

            // Ptr[void] -> Ptr[T] (mimics unsafe C)
            if (expr.type.id() == c.sema.ptr_void_t.id() and target_t.isPointer()) {
                return try sema_expr.semaBitcast(c, expr, target_t, node);
            }

            if (expr.type.isPointer()) {
                const expr_ptr = expr.type.cast(.pointer);
                // Ptr[Int[Bits]] -> Ptr[Raw[Bits]] (mimics unsafe C)
                if (expr_ptr.child_t.kind() == .int and target_ptr.child_t.kind() == .raw and !cy.types.isNameType(target_ptr.child_t)) {
                    if (expr_ptr.child_t.cast(.int).bits == target_ptr.child_t.cast(.raw).bits) {
                        return try sema_expr.semaBitcast(c, expr, target_t, node);
                    }
                }
                // Ptr[Raw[Bits]] -> Ptr[Int[Bits]] (mimics unsafe C)
                if (expr_ptr.child_t.kind() == .raw and target_ptr.child_t.kind() == .int and !cy.types.isNameType(expr_ptr.child_t)) {
                    if (expr_ptr.child_t.cast(.raw).bits == target_ptr.child_t.cast(.int).bits) {
                        return try sema_expr.semaBitcast(c, expr, target_t, node);
                    }
                }
            }

            // &T -> Ptr[T]
            if (!target_ptr.ref and expr.type.kind() == .borrow) {
                const borrow_t = expr.type.cast(.borrow);
                if (target_ptr.child_t.id() == borrow_t.child_t.id()) {
                    return try sema_expr.semaBitcast(c, expr, target_t, node);
                }

                // &Int[Bits] -> Ptr[Raw[Bits]]
                if (target_ptr.child_t.kind() == .raw and borrow_t.child_t.kind() == .int and !cy.types.isNameType(target_ptr.child_t)) {
                    if (borrow_t.child_t.cast(.int).bits == target_ptr.child_t.cast(.raw).bits) {
                        return try sema_expr.semaBitcast(c, expr, target_t, node);
                    }
                }

                // &Raw[Bits] -> Ptr[Int[Bits]]
                if (target_ptr.child_t.kind() == .int and borrow_t.child_t.kind() == .raw and !cy.types.isNameType(borrow_t.child_t)) {
                    if (borrow_t.child_t.cast(.raw).bits == target_ptr.child_t.cast(.int).bits) {
                        return try sema_expr.semaBitcast(c, expr, target_t, node);
                    }
                }
            }

            if (expr.type.kind() == .borrow) {
                // &T -> Ptr[void]
                if (target_t.id() == c.sema.ptr_void_t.id()) {
                    return try sema_expr.semaBitcast(c, expr, target_t, node);
                }

                const borrow_t = expr.type.cast(.borrow);

                // &[N]T -> Ptr[T]
                if (borrow_t.child_t.kind() == .vector) {
                    if (borrow_t.child_t.cast(.vector).elem_t.id() == target_ptr.child_t.id()) {
                        return try sema_expr.semaBitcast(c, expr, target_t, node);
                    }
                }

                // &[..N]T -> Ptr[T]
                if (borrow_t.child_t.kind() == .partial_vector) {
                    if (borrow_t.child_t.cast(.partial_vector).elem_t.id() == target_ptr.child_t.id()) {
                        // The elements start after the length word. The address is added as an integer, like
                        // `sema_access.sema_ptr_index`: the code generators take no pointer operand in an `add`.
                        const intptr = try sema_expr.sema_bitcast_nocheck(c, expr, c.sema.i64_t, node);
                        const offset = try semaConst(c, 8, c.sema.i64_t, node);
                        const add = try c.ir.newExpr(.add, c.sema.i64_t, node, .{
                            .left = intptr.ir,
                            .right = offset.ir,
                        });
                        return try sema_expr.sema_bitcast_nocheck(c, cy.sema.ExprResult.init2(add), target_t, node);
                    }
                }
            }
        },
        .float => {
            if (target_t.id() == bt.F64) {
                if (expr.type.id() == bt.F32) {
                    // f32 -> f64
                    const sym = try c.getResolvedSymOrFail(&c.sema.f64_t.sym().head, "@init", node);
                    const init_sym = try sema_call.requireFuncSym(c, sym, node);
                    return try c.semaCallFuncSym1(init_sym, node, expr, node);
                }
            }
            // Int[] -> Float[]
            if (expr.type.kind() == .int) {
                return try semaIntToFloat(c, target_t, expr, node);
            }

            // Raw[] -> Float[]. A distinct raw type (`symbol`, `error`) is a name, not a number.
            if (expr.type.kind() == .raw and !expr.type.cast(.raw).distinct) {
                return try semaIntToFloat(c, target_t, expr, node);
            }
        },
        .int => {
            if (expr.type.kind() == .int) {
                const int_t = expr.type.cast(.int);
                const target_int_t = target_t.cast(.int);
                if (int_t.bits < target_int_t.bits) {
                    // Widen.
                    return try semaSext(c, target_t, int_t.bits, expr, node);
                }
            }
            // Raw[] -> Int[]. A distinct raw type (`symbol`, `error`) is a name, not a number.
            if (expr.type.kind() == .raw and !cy.types.isNameType(expr.type)) {
                const raw_t = expr.type.cast(.raw);
                const target_int_t = target_t.cast(.int);
                if (raw_t.bits == target_int_t.bits) {
                    return try sema_expr.semaBitcast(c, expr, target_t, node);
                }
                if (raw_t.bits < target_int_t.bits) {
                    // Widen.
                    return try semaZext(c, target_t, raw_t.bits, expr, node);
                }
            }
        },
        .raw => {
            const target_raw_t = target_t.cast(.raw);
            if (target_raw_t.distinct) {
                return null;
            }
            if (expr.type.kind() == .raw) {
                const raw_t = expr.type.cast(.raw);
                if (raw_t.distinct) {
                    return null;
                }
                if (raw_t.bits < target_raw_t.bits) {
                    // Widen.
                    return try semaZext(c, target_t, raw_t.bits, expr, node);
                }
            }

            // Int[] -> Raw[]
            if (expr.type.kind() == .int) {
                const int_t = expr.type.cast(.int);

                if (int_t.bits == target_raw_t.bits) {
                    return try sema_expr.semaBitcast(c, expr, target_t, node);
                }
                if (int_t.bits < target_raw_t.bits) {
                    // Widen.
                    return try semaZext(c, target_t, int_t.bits, expr, node);
                }
            }
        },
        else => {},
    }
    return null;
}

pub fn semaCZero(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !sema.ExprResult {
    switch (type_.id()) {
        bt.R8,
        bt.I8  => return c.semaConst8(0, type_, node),
        bt.Bool  => return c.semaFalse(node),
        bt.R16,
        bt.I16   => return c.semaConst16(0, type_, node),
        bt.R32,
        bt.F32,
        bt.I32   => return c.semaConst32(0, type_, node),
        bt.R64,
        bt.I64,
        bt.F64 => return c.semaConst(0, type_, node),
        else => {
            switch (type_.kind()) {
                .struct_t => {
                    const struct_t = type_.cast(.struct_t);
                    if (!struct_t.cstruct) {
                        const name = try c.sema.allocTypeName(type_);
                        defer c.alloc.free(name);
                        return c.reportErrorFmt("Cannot initialize `{}` with zeros.", &.{v(name)}, node);
                    }
                    const ir_args = try c.ir.allocArray(*ir.Expr, struct_t.fields_len);
                    for (struct_t.fields(), 0..) |field, i| {
                        const arg = try semaCZero(c, field.type, node);
                        ir_args[i] = arg.ir;
                    }
                    const loc = try c.ir.newExpr(.init, @ptrCast(struct_t), node, .{
                        .nargs = @as(u32, @intCast(struct_t.fields_len)),
                        .args = ir_args.ptr,
                    });
                    return sema.ExprResult.initOwned(loc);
                },
                .c_union => {
                    const union_t = type_.cast(.c_union);
                    const expr = try c.ir.newExpr(.init_zero, type_, node, .{ .size = union_t.size });
                    return sema.ExprResult.initOwned(expr);
                },
                .vector => {
                    const array_t = type_.cast(.vector);
                    if (!array_t.elem_t.isCZeroEligible()) {
                        const name = try c.sema.allocTypeName(array_t.elem_t);
                        defer c.alloc.free(name);
                        return c.reportErrorFmt("Cannot initialize `{}` with zeros.", &.{v(name)}, node);
                    }
                    const expr = try c.ir.newExpr(.init_zero, type_, node, .{ .size = array_t.size });
                    return sema.ExprResult.initOwned(expr);
                },
                .func_ptr => {
                    const func_ptr = type_.cast(.func_ptr);
                    if (func_ptr.sig.extern_) {
                        return c.semaConst(0, type_, node);
                    }
                },
                .pointer => {
                    const pointer = type_.cast(.pointer);
                    if (!pointer.ref) {
                        return c.semaConst(0, type_, node);
                    }
                },
                else => {},
            }
            const name = try c.sema.allocTypeName(type_);
            defer c.alloc.free(name);
            return c.reportErrorFmt("Cannot initialize `{}` with zeros.", &.{v(name)}, node);
        },
    }
}

pub fn reportExpectedType(c: *cy.Chunk, exp_t: *cy.Type, act_t: *cy.Type, node: *ast.Node) anyerror {
    if (act_t.id() == bt.Void) try sema_call.checkSliceInPlaceAssign(c, node);
    const exp_name = try c.sema.allocTypeName(exp_t);
    defer c.alloc.free(exp_name);
    const act_name = try c.sema.allocTypeName(act_t);
    defer c.alloc.free(act_name);
    var hint = try sema_hint.resultTypeHint(c, exp_t, act_t, node);
    if (hint.len == 0) hint = try sema_hint.funcValueHint(c, exp_t, act_t, node, .value);
    var type_hint_buf: [512]u8 = undefined;
    if (hint.len == 0) hint = sema_hint.redeclaredTypeHint(exp_t, act_t, .expected_found, &type_hint_buf);
    return c.reportErrorFmt("Expected type `{}`, found `{}`.{}", &.{v(exp_name), v(act_name), v(hint)}, node);
}

pub fn semaInferSignedLit(c: *cy.Chunk, literal: []const u8, target_t: *cy.Type, base: u8, node: *ast.Node) !?sema.ExprResult {
    switch (target_t.id()) {
        bt.F32 => {
            const val = try std.fmt.parseFloat(f32, literal);
            return try c.semaConst32(@bitCast(val), target_t, node);
        },
        bt.F64 => {
            const val = try std.fmt.parseFloat(f64, literal);
            return try c.semaConst(@bitCast(val), target_t, node);
        },
        bt.R8 => {
            const val = try semaParseInt(c, u8, literal, base, node);
            return try c.semaConst8(val, target_t, node);
        },
        bt.I8 => {
            const val = try semaParseInt(c, i8, literal, base, node);
            return try c.semaConst8(@bitCast(val), target_t, node);
        },
        bt.R16 => {
            const val = try semaParseInt(c, u16, literal, base, node);
            return try c.semaConst16(val, target_t, node);
        },
        bt.I16 => {
            const val = try semaParseInt(c, i16, literal, base, node);
            return try c.semaConst16(@bitCast(val), target_t, node);
        },
        bt.R32 => {
            const val = try semaParseInt(c, u32, literal, base, node);
            return try c.semaConst32(val, target_t, node);
        },
        bt.I32 => {
            const val = try semaParseInt(c, i32, literal, base, node);
            return try c.semaConst32(@bitCast(val), target_t, node);
        },
        bt.R64 => {
            const val = try semaParseInt(c, u64, literal, base, node);
            return try c.semaConst(val, target_t, node);
        },
        bt.I64 => {
            const val = try semaParseInt(c, i64, literal, base, node);
            return try c.semaConst(@bitCast(val), target_t, node);
        },
        else => {
            if (target_t.kind() == .option) {
                return semaInferSignedLit(c, literal, target_t.cast(.option).child_t, base, node);
            } else if (target_t.kind() == .result) {
                return semaInferSignedLit(c, literal, target_t.cast(.result).child_t, base, node);
            }
        },
    }
    return null;
}

pub fn semaInferUnsignedLit(c: *cy.Chunk, literal: []const u8, target_t: *cy.Type, base: u8, node: *ast.Node) !?sema.ExprResult {
    switch (target_t.id()) {
        // The digits are in `base`. They are not a decimal float literal.
        bt.F32 => {
            const int = try semaParseInt(c, u64, literal, base, node);
            const val: f32 = @floatFromInt(int);
            return try c.semaConst32(@bitCast(val), target_t, node);
        },
        bt.F64 => {
            const int = try semaParseInt(c, u64, literal, base, node);
            const val: f64 = @floatFromInt(int);
            return try c.semaConst(@bitCast(val), target_t, node);
        },
        bt.R8,
        bt.I8 => {
            const val = try semaParseInt(c, u8, literal, base, node);
            return try c.semaConst8(val, target_t, node);
        },
        bt.R16,
        bt.I16 => {
            const val = try semaParseInt(c, u16, literal, base, node);
            return try c.semaConst16(val, target_t, node);
        },
        bt.R32,
        bt.I32 => {
            const val = try semaParseInt(c, u32, literal, base, node);
            return try c.semaConst32(val, target_t, node);
        },
        bt.R64 => {
            const val = try semaParseInt(c, u64, literal, base, node);
            return try c.semaConst(val, target_t, node);
        },
        else => {
            if (target_t.kind() == .option) {
                return semaInferUnsignedLit(c, literal, target_t.cast(.option).child_t, base, node);
            } else if (target_t.kind() == .result) {
                return semaInferUnsignedLit(c, literal, target_t.cast(.result).child_t, base, node);
            }
        },
    }
    return null;
}

pub fn semaParseFloat(c: *cy.Chunk, comptime T: type, literal: []const u8, node: *ast.Node) !T {
    return std.fmt.parseFloat(T, literal) catch |err| {
        switch (err) {
            // error.Overflow => {
            //     return c.reportError("Parsing decimal literal overflows integer type.", node);
            // },
            error.InvalidCharacter => {
                return c.reportError("The number has an invalid character.", node);
            },
        }
        return err;
    };
}

pub fn semaParseInt(c: *cy.Chunk, comptime T: type, literal: []const u8, base: u8, node: *ast.Node) !T {
    return std.fmt.parseInt(T, literal, base) catch |err| {
        switch (err) {
            error.Overflow => {
                return c.reportError("The integer literal does not fit the target type.", node);
            },
            error.InvalidCharacter => {
                return c.reportError("The number has an invalid character.", node);
            },
        }
        return err;
    };
}

pub fn semaSext(c: *cy.Chunk, target_t: *cy.Type, src_bits: u32, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const ext = try c.ir.newExpr(.sext, target_t, node, .{
        .expr = expr.ir,
        .src_bits = src_bits,
    });
    return sema.ExprResult.init2(ext);
}

pub fn semaZext(c: *cy.Chunk, target_t: *cy.Type, src_bits: u32, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const ext = try c.ir.newExpr(.zext, target_t, node, .{
        .expr = expr.ir,
        .src_bits = src_bits,
    });
    return sema.ExprResult.init2(ext);
}

pub fn semaIntToFloat(c: *cy.Chunk, target_t: *cy.Type, int: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const expr = try c.ir.newExpr(.i2f, target_t, node, .{
        .expr = int.ir,
    });
    return sema.ExprResult.init2(expr);
}

/// `@name` that names no declaration. It used to be a symbol literal.
pub fn reportOldSymbolLit(c: *cy.Chunk, at_name: []const u8, node: *ast.Node) anyerror {
    return c.reportErrorFmt("Undeclared `{}`. A symbol literal is written `symbol.{}`.", &.{v(at_name), v(at_name[1..])}, node);
}
