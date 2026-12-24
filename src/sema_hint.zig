const std = @import("std");
const cy = @import("cyber.zig");
const bt = cy.types.BuiltinTypes;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const Sym = cy.Sym;
const sema = cy.sema;

// `docs/gen-api-json.cy` reads this table as text: one `.{ "from", "to" }` pair per entry, ending at `};`.
// If the format changes, the generator fails with `error.MissingAliases` or drops pairs.
const member_aliases = [_][2][]const u8{
    .{ "startswith", "starts_with" }, .{ "startsWith", "starts_with" }, .{ "hasPrefix", "starts_with" },
    .{ "endswith", "ends_with" }, .{ "endsWith", "ends_with" }, .{ "hasSuffix", "ends_with" },
    .{ "find", "index" }, .{ "indexOf", "index" },
    .{ "basename", "base" }, .{ "dirname", "dir" }, .{ "extname", "ext" }, .{ "isabs", "is_absolute" },
    .{ "rfind", "last_index" }, .{ "rindex", "last_index" }, .{ "lastIndexOf", "last_index" }, .{ "isNaN", "is_nan" }, .{ "isInf", "is_inf" }, .{ "indexOfNewLine", "index_newline" },
    .{ "strip", "trim" }, .{ "trimSpace", "trim" },
    .{ "lstrip", "trim_left" }, .{ "trimStart", "trim_left" }, .{ "trim_start", "trim_left" }, .{ "ltrim", "trim_left" },
    .{ "rstrip", "trim_right" }, .{ "trimEnd", "trim_right" }, .{ "trim_end", "trim_right" }, .{ "rtrim", "trim_right" },
    .{ "toLowerCase", "lower" }, .{ "toUpperCase", "upper" },
    .{ "toLower", "lower" }, .{ "toUpper", "upper" }, .{ "lowercase", "lower" }, .{ "uppercase", "upper" },
    .{ "to_lowercase", "lower" }, .{ "to_uppercase", "upper" },
    .{ "push", "append" }, .{ "add", "append" },
    .{ "length", "len" }, .{ "size", "len" }, .{ "count", "len" },
    // `Map` has `size` instead of `len`.
    .{ "length", "size" }, .{ "len", "size" }, .{ "count", "size" },
    .{ "includes", "contains" }, .{ "has", "contains" },
    .{ "splitlines", "lines" }, .{ "reversed", "reverse" },
    .{ "rjust", "pad_left" }, .{ "padStart", "pad_left" }, .{ "pad_start", "pad_left" },
    .{ "ljust", "pad_right" }, .{ "padEnd", "pad_right" }, .{ "pad_end", "pad_right" },
};

pub var suggest_buf: [256]u8 = undefined;

/// The replacement name from the last hint of `suggestMember`, `suggestField` or `suggestModuleSym`: `trim_left`, or
/// `len()` for a method. Empty when the hint offers no name.
var suggest_new_buf: [80]u8 = undefined;
var suggest_new: []const u8 = "";

pub fn setSuggestNew(comptime format: []const u8, args: anytype) void {
    suggest_new = std.fmt.bufPrint(&suggest_new_buf, format, args) catch "";
}

/// The edit that replaces `node`, where the unknown name `name` is written, with the name from the last hint. Without
/// such a name, or when the source at `node` is not `name`, the edit has no position and the report leaves the fix out
/// (`Chunk.reportErrorFix`).
pub fn suggestedFix(c: *cy.Chunk, name: []const u8, node: *ast.Node) cy.compiler.ReportFix {
    const none: cy.compiler.ReportFix = .{ .pos = cy.NullId, .end_pos = 0, .text = "" };
    if (suggest_new.len == 0) return none;
    const pos = node.pos();
    if (pos == cy.NullId) return none;
    const src = c.compiler.chunks.items[node.src()].src;
    const end = node.end();
    if (end > src.len or pos > end or !std.mem.eql(u8, src[pos..end], name)) return none;
    var text = suggest_new;
    // `v.length(1)` becomes `v.len(1)`: the source already has the parentheses.
    if (std.mem.endsWith(u8, text, "()") and end < src.len and src[end] == '(') text = text[0 .. text.len - 2];
    return .{ .pos = pos, .end_pos = end, .text = text };
}

/// A hint for a member that `rec_t` does not have, such as ` Did you mean `x`?`, or an empty string.
/// First comes advice for special cases, such as a `!T` or `?T` that has to be unwrapped. Then the name is looked up
/// in this order: as a name from another language (`member_aliases`), without a `to_` prefix (`to_upper`), as a
/// camelCase spelling of a snake_case member, and as a misspelling of a member.
pub fn suggestMember(c: *cy.Chunk, rec_t: *cy.Type, name: []const u8, node: *ast.Node) ![]const u8 {
    var base_t = rec_t;
    switch (rec_t.kind()) {
        .pointer => base_t = rec_t.cast(.pointer).child_t,
        .borrow => base_t = rec_t.cast(.borrow).child_t,
        .ex_borrow => base_t = rec_t.cast(.ex_borrow).child_t,
        else => {},
    }
    suggest_new = "";
    if (name.len == 0 or name.len > 64) return "";

    if (base_t.kind() == .result and try hasMember(c, base_t.cast(.result).child_t, name, node)) {
        return " Unwrap it with `!` first, or handle the error with `(x !else y)` or `try`.";
    }
    if (base_t.kind() == .option and try hasMember(c, base_t.cast(.option).child_t, name, node)) {
        return " Unwrap it with `.?` first, or give a default in parentheses: `(x ?else y)`.";
    }
    if (base_t.id() == bt.Str and std.mem.eql(u8, name, "join")) {
        return " `join` is a method of a list: `xs.join(sep)`.";
    }
    if (std.mem.eql(u8, name, "pop")) {
        // `Array.pop` and `Array.last` exist only for elements that can be copied.
        if (base_t.instanceOf(c.sema.array_tmpl)) |inst| {
            const elem_t = inst.params[0].asPtr(*cy.Type);
            if (!elem_t.is_copyable()) {
                const elem_name = try c.sema.allocTypeName(elem_t);
                defer c.alloc.free(elem_name);
                return std.fmt.bufPrint(&suggest_buf, " `pop` would copy the element out, and `{s}` cannot be copied. Borrow an element with `&xs[i]` or `for xs |&e|:`, and remove it with `remove(i)`.", .{elem_name}) catch "";
            }
        }
        // A list type without `pop`. `Map.remove` takes a key, so a type without `last` gets no hint.
        if (try hasMember(c, base_t, "last", node) and try hasMember(c, base_t, "remove", node)) {
            return " Use `last()` and `remove(i)`.";
        }
    }
    if (std.mem.eql(u8, name, "items") and try hasMember(c, base_t, "keys", node)) {
        return " Iterate the map with `for m |e|:` and use `e.key` and `e.value`.";
    }
    for (member_aliases) |alias| {
        if (std.mem.eql(u8, alias[0], name) and try hasMember(c, base_t, alias[1], node)) {
            setSuggestNew("{s}", .{alias[1]});
            return std.fmt.bufPrint(&suggest_buf, " Did you mean `{s}`?", .{alias[1]}) catch "";
        }
    }

    // `to_upper` for `upper`.
    if (std.mem.startsWith(u8, name, "to_") and name.len > 3 and try hasMember(c, base_t, name[3..], node)) {
        setSuggestNew("{s}", .{name[3..]});
        return std.fmt.bufPrint(&suggest_buf, " Did you mean `{s}`?", .{name[3..]}) catch "";
    }

    // camelCase to snake_case.
    var snake_buf: [128]u8 = undefined;
    if (toSnakeCase(name, &snake_buf)) |snake| {
        if (try hasMember(c, base_t, snake, node)) {
            setSuggestNew("{s}", .{snake});
            return std.fmt.bufPrint(&suggest_buf, " Did you mean `{s}`?", .{snake}) catch "";
        }
    }

    // A misspelled member, which can also be a member of an embedded type: `h.twise()` for the `twice` that
    // `b use Base` brings in.
    var mods_buf: [66]?*cy.Module = undefined;
    typeMods(base_t, mods_buf[0..2]);
    var types_buf: [32]*cy.Type = undefined;
    const embedded = base_t.embeddedTypes(&types_buf);
    for (embedded, 0..) |t, i| typeMods(t, mods_buf[2 + 2 * i ..][0..2]);
    if (closestSym(c, mods_buf[0 .. 2 + 2 * embedded.len], name, node)) |cand| {
        setSuggestNew("{s}", .{cand});
        return std.fmt.bufPrint(&suggest_buf, " Did you mean `{s}`?", .{cand}) catch "";
    }
    return "";
}

/// `fileExists` as `file_exists`, or null when `name` has no upper case letter. `name` is at most 64 bytes.
fn toSnakeCase(name: []const u8, buf: *[128]u8) ?[]const u8 {
    var len: usize = 0;
    var has_upper = false;
    for (name, 0..) |ch, i| {
        if (std.ascii.isUpper(ch)) {
            has_upper = true;
            if (i > 0) {
                buf[len] = '_';
                len += 1;
            }
            buf[len] = std.ascii.toLower(ch);
        } else {
            buf[len] = ch;
        }
        len += 1;
    }
    if (!has_upper) return null;
    return buf[0..len];
}

/// Functions that moved or were renamed: module uri, old name, hint, new name. The new name is only given when it is in
/// the same module, where the fix can write it over the old one.
const moved_module_syms = [_][4][]const u8{
    .{ "os", "baseName", " Use `path.base` from `use path`.", "" },
    .{ "os", "basename", " Use `path.base` from `use path`.", "" },
    .{ "os", "base_name", " Use `path.base` from `use path`.", "" },
    .{ "os", "dirname", " Use `path.dir` from `use path`.", "" },
    .{ "os", "read_file_str", " Use `os.read_file`. It returns `str`.", "read_file" },
    .{ "os", "readFileStr", " Use `os.read_file`. It returns `str`.", "read_file" },
    .{ "math", "random", " Use `random.float` from `use random`.", "" },
};

/// Hints for a std function that has a text and a bytes version, when the argument fits the other version:
/// module uri, function name, argument type, hint.
const call_arg_hints = [_][4][]const u8{
    .{ "os", "write_file", "[]byte", " Write bytes with `os.write_file_bytes`." },
    .{ "os", "write_file_bytes", "str", " Write text with `os.write_file`." },
};

/// Hints for a value that came from the text version of a std function where bytes are expected, or the reverse:
/// module name as written, function name, expected type, found type, hint.
const result_type_hints = [_][5][]const u8{
    .{ "os", "read_file", "[]byte", "str", " `os.read_file` returns `str`. Read bytes with `os.read_file_bytes`." },
    .{ "os", "read_file_bytes", "str", "[]byte", " `os.read_file_bytes` returns `[]byte`. Read text with `os.read_file`." },
};

/// The hint from `call_arg_hints` for the argument type `arg_t` of `func`, or an empty string.
pub fn callArgHint(c: *cy.Chunk, func: *cy.Func, arg_t: *cy.Type) ![]const u8 {
    if (func.type == .userLambda) return "";
    const mod_sym = func.parent.parent orelse return "";
    if (mod_sym.type != .chunk) return "";
    const uri = mod_sym.cast(.chunk).chunk.srcUri;
    const name = func.name();
    const arg_name = try c.sema.allocTypeName(arg_t);
    defer c.alloc.free(arg_name);
    for (call_arg_hints) |hint| {
        if (std.mem.eql(u8, hint[0], uri) and std.mem.eql(u8, hint[1], name) and std.mem.eql(u8, hint[2], arg_name)) {
            return hint[3];
        }
    }
    return "";
}

/// The call that produced the value of `node`: `os.read_file(p)!`, `(…)`, or a local declared with such a call
/// (`b := os.read_file(p)!`). Returns the callee as written: `os`, `read_file`.
fn producerCall(c: *cy.Chunk, node: *ast.Node) ?struct { []const u8, []const u8 } {
    var cur = node;
    var depth: u32 = 0;
    while (depth < 8) : (depth += 1) {
        switch (cur.type()) {
            .group => cur = cur.cast(.group).child,
            .unwrap_res => cur = cur.cast(.unwrap_res).res,
            .ident => {
                if (c.semaProcs.items.len == 0) return null;
                const name = c.nodeString(cur);
                const entry = c.proc().var_cache_entries.get(name) orelse return null;
                if (entry.type != .local) return null;
                const local = &c.varStack.items[entry.data.local.varId];
                if (local.type != .local) return null;
                const inner = local.inner.local;
                if (inner.isParam or !inner.hasInit) return null;
                cur = inner.init_node orelse return null;
            },
            .callExpr => {
                const callee = cur.cast(.callExpr).callee;
                if (callee.type() != .accessExpr) return null;
                const access = callee.cast(.accessExpr);
                if (access.left.type() != .ident or access.right.type() != .ident) return null;
                return .{ c.nodeString(access.left), c.nodeString(access.right) };
            },
            else => return null,
        }
    }
    return null;
}

/// What the error calls the two types that `redeclaredTypeHint` gets.
pub const RedeclaredNames = enum {
    /// 'Expected ..., found ...'
    expected_found,
    /// The operands of an operator.
    left_right,
};

/// A hint for a session in which an input declared a type again and a value or a declaration still has the earlier type.
/// Both have the same name in the error. `a_t` is the type that is expected or on the left. An empty string if the two are
/// not such a pair. `buf` holds the text.
pub fn redeclaredTypeHint(a_t: *cy.Type, b_t: *cy.Type, names: RedeclaredNames, buf: []u8) []const u8 {
    const pair = redeclaredPair(a_t, b_t) orelse return "";
    const name = pair.a.name();
    // The chunks of a session are numbered in the order of its inputs.
    const a_is_older = pair.a.sym().head.getRootChunk().id < pair.b.sym().head.getRootChunk().id;
    const which: [2][]const u8 = switch (names) {
        .expected_found => if (a_is_older) .{ "expected ", "" } else .{ "", " that was found" },
        .left_right => .{ "", if (a_is_older) " on the left" else " on the right" },
    };
    return std.fmt.bufPrint(buf, " The {s}`{s}`{s} is from an earlier input. `{s}` was declared again since. Declare or make again what has the earlier one.", .{which[0], name, which[1], name}) catch "";
}

const RedeclaredPair = struct { a: *cy.Type, b: *cy.Type };

/// The types that `a` and `b` differ in, if two inputs of a session declared them under one name: `P` and `P`, also for
/// `[]P` and `[]P`, `fn(P)` and `fn(P)`, and `?P` and `P`.
fn redeclaredPair(a: *cy.Type, b: *cy.Type) ?RedeclaredPair {
    if (a == b or a.kind() == .null or b.kind() == .null) return null;
    if (a.kind() == b.kind()) {
        switch (a.kind()) {
            .pointer => return redeclaredPair(a.cast(.pointer).child_t, b.cast(.pointer).child_t),
            .borrow => return redeclaredPair(a.cast(.borrow).child_t, b.cast(.borrow).child_t),
            .ex_borrow => return redeclaredPair(a.cast(.ex_borrow).child_t, b.cast(.ex_borrow).child_t),
            .option => return redeclaredPair(a.cast(.option).child_t, b.cast(.option).child_t),
            .result => return redeclaredPair(a.cast(.result).child_t, b.cast(.result).child_t),
            .func_ptr => return redeclaredInSig(a.cast(.func_ptr).sig, b.cast(.func_ptr).sig),
            .func_sym => return redeclaredInSig(a.cast(.func_sym).sig, b.cast(.func_sym).sig),
            .func => return redeclaredInSig(a.cast(.func).sig, b.cast(.func).sig),
            else => {},
        }
    } else switch (a.kind()) {
        // A `P` goes where a `?P` or a `!P` is expected.
        .option => return redeclaredPair(a.cast(.option).child_t, b),
        .result => return redeclaredPair(a.cast(.result).child_t, b),
        else => {},
    }
    const a_sym = a.sym();
    const b_sym = b.sym();
    if (a_sym.instance) |a_inst| {
        const b_inst = b_sym.instance orelse return null;
        if (a_inst.type != .sym or b_inst.type != .sym or a_inst.params.len != b_inst.params.len) return null;
        if (a_inst.getSymTemplate() == b_inst.getSymTemplate()) {
            for (a_inst.params, b_inst.params, a_inst.param_types, b_inst.param_types) |a_param, b_param, a_param_t, b_param_t| {
                if (a_param_t.id() != bt.Type or b_param_t.id() != bt.Type) continue;
                if (redeclaredPair(a_param.asPtr(*cy.Type), b_param.asPtr(*cy.Type))) |pair| return pair;
            }
            return null;
        }
        // `Box[int]` of two inputs that each declare `Box`.
    }
    const a_chunk = a_sym.head.getRootChunk();
    const b_chunk = b_sym.head.getRootChunk();
    if (a_chunk == b_chunk or !a_chunk.session_main or !b_chunk.session_main) return null;
    if (!std.mem.eql(u8, a.name(), b.name())) return null;
    return .{ .a = a, .b = b };
}

fn redeclaredInSig(a: *cy.FuncSig, b: *cy.FuncSig) ?RedeclaredPair {
    if (a.params_len != b.params_len) return null;
    for (a.params(), b.params()) |a_param, b_param| {
        if (redeclaredPair(a_param.get_type(), b_param.get_type())) |pair| return pair;
    }
    return redeclaredPair(a.ret, b.ret);
}

/// The hint from `result_type_hints` when `node` has the type `act_t` but `exp_t` was expected, or an empty string.
pub fn resultTypeHint(c: *cy.Chunk, exp_t: *cy.Type, act_t: *cy.Type, node: *ast.Node) ![]const u8 {
    const call = producerCall(c, node) orelse return "";
    const exp_name = try c.sema.allocTypeName(exp_t);
    defer c.alloc.free(exp_name);
    const act_name = try c.sema.allocTypeName(act_t);
    defer c.alloc.free(act_name);
    for (result_type_hints) |hint| {
        if (std.mem.eql(u8, hint[0], call[0]) and std.mem.eql(u8, hint[1], call[1]) and
            std.mem.eql(u8, hint[2], exp_name) and std.mem.eql(u8, hint[3], act_name)) {
            return hint[4];
        }
    }
    return "";
}

/// A hint for a symbol that the module `mod_sym` does not have: ` Did you mean `x`?`, or an empty string.
/// Like `suggestMember`, names from other languages are mapped first, then a camelCase name is tried as snake_case.
pub fn suggestModuleSym(c: *cy.Chunk, mod_sym: *cy.Sym, name: []const u8, node: *ast.Node) ![]const u8 {
    suggest_new = "";
    if (name.len == 0 or name.len > 64) return "";
    if (mod_sym.type == .chunk) {
        const uri = mod_sym.cast(.chunk).chunk.srcUri;
        for (moved_module_syms) |moved| {
            if (std.mem.eql(u8, moved[0], uri) and std.mem.eql(u8, moved[1], name)) {
                suggest_new = moved[3];
                return moved[2];
            }
        }
    }
    for (member_aliases) |alias| {
        if (std.mem.eql(u8, alias[0], name) and try c.getResolvedSym(mod_sym, alias[1], node) != null) {
            setSuggestNew("{s}", .{alias[1]});
            return std.fmt.bufPrint(&suggest_buf, " Did you mean `{s}`?", .{alias[1]}) catch "";
        }
    }
    var snake_buf: [128]u8 = undefined;
    if (toSnakeCase(name, &snake_buf)) |snake| {
        if (try c.getResolvedSym(mod_sym, snake, node) != null) {
            setSuggestNew("{s}", .{snake});
            return std.fmt.bufPrint(&suggest_buf, " Did you mean `{s}`?", .{snake}) catch "";
        }
    }
    // A symbol whose name is close, like `suggestMember`.
    const mod = mod_sym.getMod() orelse return "";
    if (closestSym(c, &.{mod}, name, node)) |cand| {
        setSuggestNew("{s}", .{cand});
        return std.fmt.bufPrint(&suggest_buf, " Did you mean `{s}`?", .{cand}) catch "";
    }
    return "";
}

/// The modules that declare the members of `t`: its own and, for a template instance (`Box[int]`), the template's,
/// which holds the methods.
fn typeMods(t: *cy.Type, out: *[2]?*cy.Module) void {
    out[0] = t.sym().getMod();
    out[1] = if (t.sym().instance) |inst| (if (inst.type == .sym) inst.getSymTemplate().getMod() else null) else null;
}

/// The name in `mods` that is closest to `name`: within two edits, or one edit for a name of three or four letters.
/// Shorter names get no suggestion. Neither does a private symbol of another module, since using it is an error too.
fn closestSym(c: *cy.Chunk, mods: []const ?*cy.Module, name: []const u8, node: *ast.Node) ?[]const u8 {
    const max_dist: usize = if (name.len >= 5) 2 else if (name.len >= 3) 1 else 0;
    if (max_dist == 0) return null;
    var best: ?[]const u8 = null;
    var best_dist: usize = max_dist + 1;
    for (mods) |opt_mod| {
        const mod = opt_mod orelse continue;
        var iter = mod.symMap.iterator();
        while (iter.next()) |entry| {
            const cand = entry.key_ptr.*;
            if (cand.len == 0 or !(std.ascii.isAlphabetic(cand[0]) or cand[0] == '_')) continue;
            if (std.mem.eql(u8, cand, name)) continue;
            if (!cy.module.is_sym_visible(c, entry.value_ptr.*, node)) continue;
            // An internal member (`_len`) is only suggested for a name that is written like one.
            if (cand[0] == '_' and name[0] != '_') continue;
            const d = editDistance(name, cand, best_dist) orelse continue;
            if (d < best_dist or (d == best_dist and best != null and std.mem.lessThan(u8, cand, best.?))) {
                best = cand;
                best_dist = d;
            }
        }
    }
    return best;
}

/// `suggestMember` for a field access `x.name`. A suggested method is written as a call: `len()`.
pub fn suggestField(c: *cy.Chunk, rec_t: *cy.Type, name: []const u8, node: *ast.Node) ![]const u8 {
    suggest_new = "";
    if (name.len <= 64) {
        const own_t = rec_t.getRefLikeChild() orelse rec_t;
        if ((try c.accessResolvedSym(own_t, name, node)) orelse embeddedSym(own_t, name)) |sym| {
            if (sym.type == .func or sym.type == .variant_func) {
                setSuggestNew("{s}()", .{name});
                return std.fmt.bufPrint(&suggest_buf, " Did you mean the method `{s}()`?", .{name}) catch "";
            }
        }
    }
    const hint = try suggestMember(c, rec_t, name, node);
    const prefix = " Did you mean `";
    if (!std.mem.startsWith(u8, hint, prefix) or !std.mem.endsWith(u8, hint, "`?")) {
        return hint;
    }
    var target_buf: [128]u8 = undefined;
    const target_src = hint[prefix.len .. hint.len - 2];
    if (target_src.len > target_buf.len) return hint;
    @memcpy(target_buf[0..target_src.len], target_src);
    const target = target_buf[0..target_src.len];
    const base_t = rec_t.getRefLikeChild() orelse rec_t;
    const sym = (try c.accessResolvedSym(base_t, target, node)) orelse embeddedSym(base_t, target) orelse return hint;
    // `.variant_func`: a method of a template (`twice` of `b use Base[int]`) that the instance has not expanded.
    if (sym.type != .func and sym.type != .variant_func) {
        return hint;
    }
    setSuggestNew("{s}()", .{target});
    return std.fmt.bufPrint(&suggest_buf, " Did you mean the method `{s}()`?", .{target}) catch "";
}

/// The member `name` of the nearest type that `t` embeds. Unlike a normal lookup, an ambiguous name is not an error.
fn embeddedSym(t: *cy.Type, name: []const u8) ?*cy.Sym {
    var types_buf: [32]*cy.Type = undefined;
    for (t.embeddedTypes(&types_buf)) |embedded_t| {
        var mods: [2]?*cy.Module = undefined;
        typeMods(embedded_t, &mods);
        for (mods) |opt_mod| {
            const mod = opt_mod orelse continue;
            if (mod.getSym(name)) |sym| return sym;
        }
    }
    return null;
}

/// Whether `type_` or a type that it embeds has the member `name`.
fn hasMember(c: *cy.Chunk, type_: *cy.Type, name: []const u8, node: *ast.Node) !bool {
    return (try c.accessResolvedSym(type_, name, node)) != null or embeddedSym(type_, name) != null;
}

/// Levenshtein distance, or null when it is more than `limit`.
pub fn editDistance(a: []const u8, b: []const u8, limit: usize) ?usize {
    if (a.len > 64 or b.len > 64) return null;
    const diff = if (a.len > b.len) a.len - b.len else b.len - a.len;
    if (diff > limit) return null;
    var prev: [65]usize = undefined;
    var cur: [65]usize = undefined;
    for (0..b.len + 1) |j| prev[j] = j;
    for (a, 0..) |ach, i| {
        cur[0] = i + 1;
        var row_min = cur[0];
        for (b, 0..) |bch, j| {
            const cost: usize = if (std.ascii.toLower(ach) == std.ascii.toLower(bch)) 0 else 1;
            cur[j + 1] = @min(@min(prev[j + 1] + 1, cur[j] + 1), prev[j] + cost);
            row_min = @min(row_min, cur[j + 1]);
        }
        if (row_min > limit) return null;
        @memcpy(prev[0 .. b.len + 1], cur[0 .. b.len + 1]);
    }
    return if (prev[b.len] <= limit) prev[b.len] else null;
}

/// Whether the code being checked is in a builtin module, a generic function or a method of a template. There a `T` can
/// turn out to be a `!T` without the writer knowing (`test.eq`), so checks such as `checkPrintCall` skip it.
pub fn inGenericCode(c: *cy.Chunk) bool {
    if (c.is_builtin) return true;
    var i = c.semaProcs.items.len;
    while (i > 0) {
        i -= 1;
        const func = c.semaProcs.items[i].func orelse continue;
        if (func.instance != null) return true;
        // A body of a builtin module that is checked with the main chunk (`compiler.semaReachedFuncs`).
        if (func.decl) |decl| {
            const src = decl.src();
            if (src < c.compiler.chunks.items.len and c.compiler.chunks.items[src].is_builtin) return true;
        }
        if (func.parent.getStaticType()) |parent_t| {
            if (parent_t.sym().instance != null) return true;
        }
    }
    return false;
}

/// Reports `print(f())` where `f` returns `!T`: the value has to be unwrapped first.
pub fn checkPrintCall(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, func: *cy.Func, node: *ast.Node) !void {
    if (inGenericCode(c)) return;
    for (c.sema.print_syms) |sym| {
        if (sym != func_sym) continue;
        const params = func.sig.params();
        if (params.len != 1) return;
        const arg_t = params[0].get_type();
        if (arg_t.kind() != .result) return;
        const type_name = try c.sema.allocTypeName(arg_t);
        defer c.alloc.free(type_name);
        return c.reportErrorFmt("Cannot print `{}`. Unwrap it with `!` first, or handle the error with `!else` or `try`.", &.{v(type_name)}, node);
    }
}

/// Reports a `Scope.start` whose arguments hold a borrow, unless it is the call that `semaScopeStart` checks.
pub fn checkScopeStartCall(c: *cy.Chunk, func: *cy.Func, node: *ast.Node) !void {
    if (c.scope_start_call == node) return;
    const params = func.sig.params();
    // `reifyStructType` does not mark a `FnTuple` as a borrow container, so each field is checked.
    const args_t = params[params.len - 1].get_type();
    for (args_t.cast(.struct_t).fields()) |field| {
        if (!field.type.info.borrow_only) continue;
        const type_name = try c.sema.allocTypeName(field.type);
        defer c.alloc.free(type_name);
        return c.reportErrorFmt("Cannot borrow a stack value across fibers. The parameter type is `{}`. Only `s.start(func, {...})` on the name of a `scope |s|:` block takes a borrow. Use `^T` otherwise.", &.{v(type_name)}, node);
    }
}

/// What a function value that does not fit was meant for: a call parameter, or a value (a variable, a field, a return
/// value, an element).
pub const FuncTarget = enum { param, value };

var func_value_buf: [2048]u8 = undefined;

/// A hint for a function value of the type `act_t` that does not fit `exp_t` because it can hold a closure and `exp_t`
/// cannot. Otherwise an empty string. For a lambda that just became a closure, the hint names the local that it
/// captured (`Chunk.last_closure`).
pub fn funcValueHint(c: *cy.Chunk, exp_t: *cy.Type, act_t: *cy.Type, node: *ast.Node, target: FuncTarget) ![]const u8 {
    return funcValueHint2(c, exp_t, null, act_t, node, target);
}

/// `funcValueHint` for a parameter of an inline function type of a template (`f fn(T) -> %U`), written `spec_src`.
pub fn funcTemplateArgHint(c: *cy.Chunk, spec_src: []const u8, act_t: *cy.Type, node: *ast.Node) ![]const u8 {
    return funcValueHint2(c, null, spec_src, act_t, node, .param);
}

/// `funcValueHint` for a parameter of the type `exp_t` that infers template parameters, written `spec_src`
/// (`f Func[fn(T) -> %U]`).
pub fn funcTemplateParamHint(c: *cy.Chunk, exp_t: *cy.Type, spec_src: []const u8, act_t: *cy.Type, node: *ast.Node) ![]const u8 {
    return funcValueHint2(c, exp_t, spec_src, act_t, node, .param);
}

/// The function type in a parameter spec: `fn(T) -> %U` of `Func[fn(T) -> %U]` or `OpaqueFunc[...]`, else the spec.
fn funcSpecInner(spec_src: []const u8) []const u8 {
    for ([_][]const u8{"Func[", "OpaqueFunc["}) |prefix| {
        if (std.mem.startsWith(u8, spec_src, prefix) and std.mem.endsWith(u8, spec_src, "]")) {
            return spec_src[prefix.len..spec_src.len - 1];
        }
    }
    return spec_src;
}

fn funcValueHint2(c: *cy.Chunk, exp_t: ?*cy.Type, spec_src: ?[]const u8, act_t: *cy.Type, node: *ast.Node, target: FuncTarget) ![]const u8 {
    if (act_t.kind() != .func) return "";
    const act = act_t.cast(.func);
    if (exp_t) |t| {
        switch (t.kind()) {
            .func_ptr => {
                if (t.cast(.func_ptr).sig != act.sig) return "";
            },
            .func => {
                const exp = t.cast(.func);
                // A `Func` converts to an `OpaqueFunc`. Only a pinned closure does not fit a `Func`.
                if (exp.sig != act.sig or exp.opaque_ or !act.opaque_) return "";
            },
            else => return "",
        }
    }
    const alloc = c.alloc;
    const sig_str = try c.sema.allocFuncSigStr(act.sig, true, c);
    defer alloc.free(sig_str);
    // Keep the template parameters as written: `Func[fn(int) -> int]` would lose `T` and `%U`.
    const fn_src = if (spec_src) |src|
        try alloc.dupe(u8, funcSpecInner(src))
    else
        try std.fmt.allocPrint(alloc, "fn{s}", .{sig_str});
    defer alloc.free(fn_src);
    const exp_name = if (exp_t) |t| try c.sema.allocTypeName(t) else try alloc.dupe(u8, spec_src orelse "a function type");
    defer alloc.free(exp_name);

    // `(|x| x + n)` is the lambda too.
    var lambda_n = node;
    while (lambda_n.type() == .group) lambda_n = lambda_n.cast(.group).child;
    const capture: ?[]const u8 = if (c.last_closure == lambda_n and c.last_closure_capture.len > 0) c.last_closure_capture else null;
    var why: []const u8 = undefined;
    var fix: []const u8 = undefined;
    if (act.opaque_) {
        if (capture) |name| {
            why = if (c.last_closure_pin_func)
                try std.fmt.allocPrint(alloc, "The lambda captures the `OpaqueFunc` `{s}`, so it is a pinned closure too, which `{s}` cannot hold.", .{name, exp_name})
            else
                try std.fmt.allocPrint(alloc, "The lambda captures the borrow `{s}`, so it is a pinned closure, which `{s}` cannot hold.", .{name, exp_name});
        } else {
            why = try std.fmt.allocPrint(alloc, "An `OpaqueFunc` can hold a pinned closure, which `{s}` cannot hold.", .{exp_name});
        }
        fix = switch (target) {
            .param => try std.fmt.allocPrint(alloc, "Declare the parameter as `&OpaqueFunc[{s}]`.", .{fn_src}),
            .value => if (capture != null and !c.last_closure_pin_func)
                try std.fmt.allocPrint(alloc, "Pass it to a `&OpaqueFunc[{s}]` parameter, or capture a copy or a `^T` in place of the borrow.", .{fn_src})
            else
                try std.fmt.allocPrint(alloc, "Pass it to a `&OpaqueFunc[{s}]` parameter.", .{fn_src}),
        };
    } else {
        why = if (capture) |name|
            try std.fmt.allocPrint(alloc, "The lambda captures `{s}`, so it is a closure, which `{s}` cannot hold.", .{name, exp_name})
        else
            try std.fmt.allocPrint(alloc, "A `Func` can hold a closure, which `{s}` cannot hold.", .{exp_name});
        fix = switch (target) {
            .param => if (spec_src != null)
                try std.fmt.allocPrint(alloc, "Declare the parameter as `&OpaqueFunc[{s}]`.", .{fn_src})
            else
                try std.fmt.allocPrint(alloc, "Declare the parameter as `Func[{s}]`, or `&OpaqueFunc[{s}]` if the function only calls it.", .{fn_src, fn_src}),
            .value => try std.fmt.allocPrint(alloc, "Use the type `Func[{s}]` to hold it.", .{fn_src}),
        };
    }
    defer alloc.free(why);
    defer alloc.free(fix);
    // A hint that is too long for the buffer is left out, not cut off.
    return std.fmt.bufPrint(&func_value_buf, " {s} {s}", .{why, fix}) catch "";
}
