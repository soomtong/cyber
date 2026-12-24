//! Completion and signature help ask about source that is being typed, which usually does not parse:
//! `x := v.` or `add(1, `. The compiler stops at a syntax error, so the server compiles a copy that is patched
//! around the cursor until it parses, and asks the compiler about that copy.
//!
//! The patches are tried in order, from the one that changes the least:
//!
//!   0. Only the word at the cursor is touched. `v.le|n` becomes `v`, an empty place gets a placeholder name.
//!   1. The rest of the line after the cursor is dropped and the brackets opened on the line are closed.
//!   2. The line is replaced by the receiver (or the placeholder) alone.
//!
//! This is text surgery, not parsing. A completion does not recognize a cursor inside a string or a comment. Patches 1
//! and 2 drop the `:` of a line that opens a block, so the copy does not parse when the block already has a body.
//! Signature help finds its call with the tokenizer (`enclosingCall`).
//! See docs/specs/2026-11-12-lsp-design.md.

const std = @import("std");
const cy = @import("../cyber.zig");

/// A name that no script declares. It parses as an expression where a name is expected.
pub const placeholder = "cy_lsp_placeholder_";

pub const num_attempts = 3;

pub const Kind = enum {
    /// After `expr.`: the members of `expr`.
    member,
    /// Anywhere else: the names in scope.
    scope,
};

pub const Patch = struct {
    kind: Kind,
    /// The source to compile. Owned by the caller.
    text: []u8,
    /// Where to ask in `text`: the end of the receiver for `member`, the place of the name for `scope`.
    pos: usize,
};

fn isIdent(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_';
}

fn wordStart(text: []const u8, offset: usize) usize {
    var i = offset;
    while (i > 0 and isIdent(text[i - 1])) i -= 1;
    return i;
}

fn wordEnd(text: []const u8, offset: usize) usize {
    var i = offset;
    while (i < text.len and isIdent(text[i])) i += 1;
    return i;
}

fn lineStart(text: []const u8, offset: usize) usize {
    return if (std.mem.findScalarLast(u8, text[0..offset], '\n')) |nl| nl + 1 else 0;
}

fn lineEnd(text: []const u8, offset: usize) usize {
    return std.mem.findScalarPos(u8, text, offset, '\n') orelse text.len;
}

/// A bracket or a string that is open while `appendClosers` scans.
const Opened = struct {
    /// The closing bracket, or the quote.
    close: u8,
    /// The number of quotes that end the string: 1 or 3. 0 for a bracket.
    quotes: u8 = 0,
};

/// Appends to `out` what closes the brackets and the strings that `text` opens from `start` on, innermost first. The
/// brackets in a string or a comment are not counted, but those in the `%{...}` of a string are. The text before
/// `start` is read only to know whether a string of several lines is open there.
fn appendClosers(alloc: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8, start: usize) !void {
    var stack: std.ArrayList(Opened) = .empty;
    defer stack.deinit(alloc);
    var i: usize = 0;
    var at_start = false;
    while (i < text.len) {
        if (!at_start and i >= start) {
            at_start = true;
            const top = stack.getLastOrNull();
            stack.clearRetainingCapacity();
            if (top) |t| if (t.quotes > 0) stack.appendAssumeCapacity(t);
        }
        const ch = text[i];
        if (stack.getLastOrNull()) |top| if (top.quotes > 0) {
            if (ch == top.close) {
                if (top.quotes == 1 or isTriple(text, i)) {
                    _ = stack.pop();
                    i += top.quotes;
                    continue;
                }
            } else if (ch == '\n' and top.quotes == 1) {
                // A string that is being typed does not reach into the next line.
                _ = stack.pop();
            } else if (ch == '\\' and top.close != '`') {
                i += 2;
                continue;
            } else if (ch == '%' and top.close != '`' and i + 1 < text.len and text[i + 1] == '{') {
                try stack.append(alloc, .{ .close = '}' });
                i += 2;
                continue;
            }
            i += 1;
            continue;
        };
        switch (ch) {
            '(' => try stack.append(alloc, .{ .close = ')' }),
            '[' => try stack.append(alloc, .{ .close = ']' }),
            '{' => try stack.append(alloc, .{ .close = '}' }),
            ')', ']', '}' => {
                if (stack.getLastOrNull()) |top| if (top.close == ch) {
                    _ = stack.pop();
                };
            },
            '\'', '"', '`' => {
                const quotes: u8 = if (isTriple(text, i)) 3 else 1;
                try stack.append(alloc, .{ .close = ch, .quotes = quotes });
                i += quotes;
                continue;
            },
            '-' => if (i + 1 < text.len and text[i + 1] == '-') {
                i = lineEnd(text, i);
                continue;
            },
            else => {},
        }
        i += 1;
    }
    while (stack.pop()) |e| try out.appendNTimes(alloc, e.close, @max(e.quotes, 1));
}

fn isTriple(text: []const u8, i: usize) bool {
    return i + 2 < text.len and text[i + 1] == text[i] and text[i + 2] == text[i];
}

/// The start of the receiver that ends at `end`. A receiver is names, `.`, and call or index brackets with what is in
/// them.
/// `self.items[i + 1].name` is one receiver, `a + b.c` gives `b.c`.
fn receiverStart(text: []const u8, end: usize) usize {
    var i = end;
    while (i > 0) {
        const ch = text[i - 1];
        if (isIdent(ch) or ch == '.') {
            i -= 1;
        } else if (ch == ')' or ch == ']') {
            // Back to the bracket that opens this one.
            var depth: usize = 0;
            var j = i;
            while (j > 0) {
                j -= 1;
                switch (text[j]) {
                    ')', ']' => depth += 1,
                    '(', '[' => {
                        depth -= 1;
                        if (depth == 0) break;
                    },
                    '\n' => return i,
                    else => {},
                }
            } else return i;
            if (depth != 0) return i;
            i = j;
        } else break;
    }
    return i;
}

/// The end of the code on the line, without a `--` comment and the spaces before it. Quotes are followed so
/// that `--` in a string is not taken for a comment.
fn codeEnd(line: []const u8) usize {
    var quote: u8 = 0;
    var end: usize = 0;
    var i: usize = 0;
    while (i < line.len) : (i += 1) {
        const ch = line[i];
        if (quote != 0) {
            if (ch == '\\') {
                i += 1;
            } else if (ch == quote) {
                quote = 0;
            }
            end = @min(i + 1, line.len);
            continue;
        }
        switch (ch) {
            '\'', '"', '`' => {
                quote = ch;
                end = i + 1;
            },
            '-' => {
                if (i + 1 < line.len and line[i + 1] == '-') break;
                end = i + 1;
            },
            ' ', '\t', '\r' => {},
            else => end = i + 1,
        }
    }
    return end;
}

/// The end of the receiver of a chain that is continued from the line before. When the `.` at `dot` is the first thing
/// on its line, this is the end of the code on the last line before it that has code. Blank lines and comment lines
/// are skipped. Null otherwise.
fn chainReceiverEnd(text: []const u8, dot: usize) ?usize {
    var line_start = lineStart(text, dot);
    for (text[line_start..dot]) |ch| {
        if (ch != ' ' and ch != '\t') return null;
    }
    while (line_start > 0) {
        const prev_start = lineStart(text, line_start - 1);
        const end = codeEnd(text[prev_start .. line_start - 1]);
        if (end > 0) return prev_start + end;
        line_start = prev_start;
    }
    return null;
}

/// The source patched for a completion at `offset`. Null if `attempt` has nothing to try here.
pub fn patchCompletion(alloc: std.mem.Allocator, text: []const u8, offset_: usize, attempt: usize) !?Patch {
    const offset = @min(offset_, text.len);
    const start = wordStart(text, offset);
    const end = wordEnd(text, offset);
    const kind: Kind = if (start > 0 and text[start - 1] == '.') .member else .scope;
    // A number is not a name: `1.` and `12|` complete nothing.
    if (kind == .scope and start < offset and std.ascii.isDigit(text[start])) return null;
    if (kind == .member) {
        const rec_start = wordStart(text, start - 1);
        if (rec_start < start - 1 and std.ascii.isDigit(text[rec_start])) return null;
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var pos: usize = undefined;
    switch (attempt) {
        0 => switch (kind) {
            .member => {
                // Without the `.` and the member, the receiver is an expression of its own. A receiver on the line
                // before a continued chain (`s\n    .le|n`) is joined with what follows the member.
                try out.appendSlice(alloc, text[0 .. chainReceiverEnd(text, start - 1) orelse start - 1]);
                pos = out.items.len;
                try out.appendSlice(alloc, text[end..]);
            },
            .scope => {
                try out.appendSlice(alloc, text[0..start]);
                pos = out.items.len;
                if (start == end) {
                    try out.appendSlice(alloc, placeholder);
                } else {
                    try out.appendSlice(alloc, text[start..end]);
                }
                try out.appendSlice(alloc, text[end..]);
            },
        },
        1 => {
            const head_end = if (kind == .member) chainReceiverEnd(text, start - 1) orelse start - 1 else start;
            const line_start = lineStart(text, head_end);
            try out.appendSlice(alloc, text[0..head_end]);
            pos = out.items.len;
            if (kind == .scope) {
                try out.appendSlice(alloc, if (start == offset) placeholder else text[start..offset]);
            }
            try appendClosers(alloc, &out, text[0..head_end], line_start);
            try out.appendSlice(alloc, text[lineEnd(text, offset)..]);
        },
        2 => {
            const rec_end = if (kind == .member) chainReceiverEnd(text, start - 1) orelse start - 1 else start;
            const line_start = lineStart(text, rec_end);
            var indent = line_start;
            while (indent < text.len and (text[indent] == ' ' or text[indent] == '\t')) indent += 1;
            try out.appendSlice(alloc, text[0..@min(indent, start)]);
            switch (kind) {
                .member => {
                    const rec_start = @max(receiverStart(text, rec_end), line_start);
                    if (rec_start >= rec_end) {
                        out.deinit(alloc);
                        return null;
                    }
                    try out.appendSlice(alloc, text[rec_start..rec_end]);
                    pos = out.items.len;
                },
                .scope => {
                    pos = out.items.len;
                    try out.appendSlice(alloc, if (start == offset) placeholder else text[start..offset]);
                },
            }
            try out.appendSlice(alloc, text[lineEnd(text, offset)..]);
        },
        else => return null,
    }
    return .{ .kind = kind, .text = try out.toOwnedSlice(alloc), .pos = pos };
}

pub const Call = struct {
    /// The end of the name that is called: the offset of its `(`.
    callee_end: usize,
    /// The argument that the cursor is in, counted from 0.
    arg: u32,
};

/// The call whose arguments the cursor at `offset` is in. Null if it is not inside the brackets of a call.
/// The text before the cursor is tokenized, so a bracket or a comma in a string or a comment is not counted,
/// and a cursor in a comment is in no call. A string that is still open at the cursor (an argument being typed)
/// is one token.
pub fn enclosingCall(alloc: std.mem.Allocator, text: []const u8, offset_: usize) !?Call {
    const offset = @min(offset_, text.len);
    var tokenizer = cy.Tokenizer.init(alloc, text[0..offset]);
    defer tokenizer.deinit();
    tokenizer.ignoreErrors = true;
    tokenizer.tokenize() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // `ignoreErrors` does not cover every error: a number that is being typed (`1e`) or a bad one anywhere
        // before the cursor stops the tokenizer. The bytes are scanned then.
        else => return if (inComment(text, offset)) null else enclosingCallInBytes(text, offset),
    };
    const tokens = tokenizer.tokens.items;
    // Everything but spaces and comments is in a token. A string still open at the cursor is one token, whatever it
    // holds.
    const last_end = if (tokens.len > 0) tokens[tokens.len - 1].data.end else 0;
    if (last_end < offset) {
        const rest = text[@max(last_end, lineStart(text, offset))..offset];
        if (std.mem.find(u8, rest, "--") != null) return null;
    }
    var depth: usize = 0;
    var commas: u32 = 0;
    var i = tokens.len;
    while (i > 0) {
        i -= 1;
        switch (tokens[i].tag()) {
            .right_paren, .right_bracket, .right_brace => depth += 1,
            .left_bracket, .space_left_bracket, .left_brace, .stringt_expr => {
                // The cursor is inside a literal, an index or the `%{` of a string, not directly in a call.
                if (depth == 0) return null;
                depth -= 1;
            },
            .left_paren => {
                if (depth == 0) {
                    // A call has the name right before its `(`: `(1 + ` is a group. The name can be a keyword (`meta.error(`).
                    const paren = tokens[i].pos();
                    if (paren == 0 or !isIdent(text[paren - 1])) return null;
                    return .{ .callee_end = paren, .arg = commas };
                }
                depth -= 1;
            },
            .comma => {
                if (depth == 0) commas += 1;
            },
            else => {},
        }
    }
    return null;
}

/// The result of `enclosingCall` for text that does not tokenize, found by scanning the bytes. Brackets and commas in
/// strings are counted too.
fn enclosingCallInBytes(text: []const u8, offset: usize) ?Call {
    var depth: usize = 0;
    var commas: u32 = 0;
    var i = offset;
    // A call is not looked for further back than this.
    const limit = offset -| 4000;
    while (i > limit) {
        i -= 1;
        switch (text[i]) {
            ')', ']', '}' => depth += 1,
            '[', '{' => {
                if (depth == 0) return null;
                depth -= 1;
            },
            '(' => {
                if (depth == 0) {
                    if (i == 0 or !isIdent(text[i - 1])) return null;
                    return .{ .callee_end = i, .arg = commas };
                }
                depth -= 1;
            },
            ',' => {
                if (depth == 0) commas += 1;
            },
            else => {},
        }
    }
    return null;
}

/// Whether `offset` is after the `--` of a comment on its line. Quotes are followed like in `codeEnd`.
fn inComment(text: []const u8, offset: usize) bool {
    const start = lineStart(text, offset);
    const line = text[start..offset];
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < line.len) : (i += 1) {
        const ch = line[i];
        if (quote != 0) {
            if (ch == '\\') {
                i += 1;
            } else if (ch == quote) {
                quote = 0;
            }
            continue;
        }
        switch (ch) {
            '\'', '"', '`' => quote = ch,
            '-' => if (i + 1 < line.len and line[i + 1] == '-') return true,
            else => {},
        }
    }
    return false;
}

/// The source patched so that the call around `offset` parses. Attempt 0 is the source as it is.
/// The caller owns the result. The offsets before `offset` stay the same in every attempt.
pub fn patchCall(alloc: std.mem.Allocator, text: []const u8, offset_: usize, call: Call, attempt: usize) !?[]u8 {
    const offset = @min(offset_, text.len);
    switch (attempt) {
        0 => return try alloc.dupe(u8, text),
        1 => {
            // The arguments typed so far, a placeholder for the one that is missing, and the closing brackets.
            var out: std.ArrayList(u8) = .empty;
            errdefer out.deinit(alloc);
            try out.appendSlice(alloc, text[0..offset]);
            const typed = std.mem.trimEnd(u8, text[call.callee_end..offset], " \t\r\n");
            if (std.mem.endsWith(u8, typed, ",")) {
                try out.appendSlice(alloc, " " ++ placeholder);
            }
            // The call can be an argument of another one: everything opened on its line is closed.
            try appendClosers(alloc, &out, text[0..offset], lineStart(text, call.callee_end));
            try out.appendSlice(alloc, text[lineEnd(text, offset)..]);
            return try out.toOwnedSlice(alloc);
        },
        else => return null,
    }
}

pub const Param = struct {
    start: usize,
    end: usize,
};

/// The parameters in the header of a function, as ranges of `label`: `fn add(a int, b int) -> int` has
/// `a int` and `b int`. The receiver of a method (`fn (&Vec2) len()`) is not a parameter of the call.
pub fn signatureParams(alloc: std.mem.Allocator, label: []const u8) ![]Param {
    var out: std.ArrayList(Param) = .empty;
    errdefer out.deinit(alloc);

    var i: usize = 0;
    if (std.mem.startsWith(u8, label, "fn (")) {
        i = (matching(label, 3) orelse return out.toOwnedSlice(alloc)) + 1;
    }
    const open = std.mem.findScalarPos(u8, label, i, '(') orelse return out.toOwnedSlice(alloc);
    const close = matching(label, open) orelse return out.toOwnedSlice(alloc);

    var depth: usize = 0;
    var start = open + 1;
    i = open + 1;
    while (i <= close) : (i += 1) {
        const ch = label[i];
        if (i == close or (ch == ',' and depth == 0)) {
            var s = start;
            var e = i;
            while (s < e and label[s] == ' ') s += 1;
            while (e > s and label[e - 1] == ' ') e -= 1;
            if (e > s) try out.append(alloc, .{ .start = s, .end = e });
            start = i + 1;
        } else switch (ch) {
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => depth -|= 1,
            else => {},
        }
    }
    return out.toOwnedSlice(alloc);
}

/// The bracket that closes the one at `open`.
fn matching(text: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    var i = open;
    while (i < text.len) : (i += 1) {
        switch (text[i]) {
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => {
                depth -= 1;
                if (depth == 0) return i;
            },
            else => {},
        }
    }
    return null;
}

fn expectPatch(text: []const u8, attempt: usize, kind: Kind, expected: []const u8) !void {
    const t = std.testing;
    // `|` marks the cursor in `text` and the place to ask in `expected`.
    const offset = std.mem.findScalar(u8, text, '|').?;
    const src = try std.mem.concat(t.allocator, u8, &.{ text[0..offset], text[offset + 1 ..] });
    defer t.allocator.free(src);
    const patch = (try patchCompletion(t.allocator, src, offset, attempt)).?;
    defer t.allocator.free(patch.text);
    const marked = try std.mem.concat(t.allocator, u8, &.{ patch.text[0..patch.pos], "|", patch.text[patch.pos..] });
    defer t.allocator.free(marked);
    try t.expectEqual(kind, patch.kind);
    try t.expectEqualStrings(expected, marked);
}

test "A completion is asked on source that is patched around the cursor." {
    const t = std.testing;
    const p = placeholder;

    // The word at the cursor: the member is taken out, an empty place gets a name.
    try expectPatch("x := v.|\ny := 1", 0, .member, "x := v|\ny := 1");
    try expectPatch("print(v.le|n())", 0, .member, "print(v|())");
    try expectPatch("x := |\n", 0, .scope, "x := |" ++ p ++ "\n");
    try expectPatch("x := pri|nt", 0, .scope, "x := |print");
    try expectPatch("|", 0, .scope, "|" ++ p);

    // The rest of the line is dropped and the brackets are closed.
    try expectPatch("print(add(v.|, 2 +\ny := 1", 1, .member, "print(add(v|))\ny := 1");
    try expectPatch("a := [1, f(|\n", 1, .scope, "a := [1, f(|" ++ p ++ ")]\n");
    try expectPatch("a := to|tal +\n", 1, .scope, "a := |to\n");

    // The line is replaced by the receiver or the name.
    try expectPatch("    if self.items[i + 1].na|\n    pass", 2, .member, "    self.items[i + 1]|\n    pass");
    try expectPatch("  return a + b.c.| )", 2, .member, "  b.c|");
    try expectPatch("    while to|\n", 2, .scope, "    |to\n");
    try expectPatch("    if |\n", 2, .scope, "    |" ++ p ++ "\n");

    // Nothing to complete after a number, and no receiver to keep.
    try t.expectEqual(@as(?Patch, null), try patchCompletion(t.allocator, "x := 12", 7, 0));
    try t.expectEqual(@as(?Patch, null), try patchCompletion(t.allocator, "x := 1.", 7, 0));
    try t.expectEqual(@as(?Patch, null), try patchCompletion(t.allocator, "x := (.", 7, 2));
    try t.expectEqual(@as(?Patch, null), try patchCompletion(t.allocator, "x := v.", 7, 3));
    // A name that ends in a digit is still a name.
    const patch = (try patchCompletion(t.allocator, "x := v2.", 8, 0)).?;
    defer t.allocator.free(patch.text);
    try t.expectEqualStrings("x := v2", patch.text);
}

test "The call around the cursor and the parameters of a signature." {
    const t = std.testing;

    const alloc = t.allocator;
    const src = "x := add(1, mul(2, 3), [4, 5], ";
    var call = (try enclosingCall(alloc, src, src.len)).?;
    try t.expectEqualStrings("add", src[call.callee_end - 3 .. call.callee_end]);
    try t.expectEqual(@as(u32, 3), call.arg);
    // Inside the inner call.
    call = (try enclosingCall(alloc, src, std.mem.find(u8, src, "3").?)).?;
    try t.expectEqualStrings("mul", src[call.callee_end - 3 .. call.callee_end]);
    try t.expectEqual(@as(u32, 1), call.arg);
    call = (try enclosingCall(alloc, "v.len(", 6)).?;
    try t.expectEqual(@as(usize, 5), call.callee_end);
    try t.expectEqual(@as(u32, 0), call.arg);
    // Not in a call: outside of brackets, in a group, in a literal.
    try t.expectEqual(@as(?Call, null), try enclosingCall(alloc, "x := 1 + ", 9));
    try t.expectEqual(@as(?Call, null), try enclosingCall(alloc, "x := (1 + ", 10));
    try t.expectEqual(@as(?Call, null), try enclosingCall(alloc, "f([1, ", 6));

    // Brackets and commas in strings and comments are not counted.
    const strs = "add('a, b', ')', \"(\", ";
    call = (try enclosingCall(alloc, strs, strs.len)).?;
    try t.expectEqual(@as(usize, 3), call.callee_end);
    try t.expectEqual(@as(u32, 3), call.arg);
    const commented = "add(1, -- (x, y\n    2, ";
    call = (try enclosingCall(alloc, commented, commented.len)).?;
    try t.expectEqual(@as(usize, 3), call.callee_end);
    try t.expectEqual(@as(u32, 2), call.arg);
    // A string that is still open at the cursor is the argument being typed.
    const typing = "add(1, 'a, (b";
    call = (try enclosingCall(alloc, typing, typing.len)).?;
    try t.expectEqual(@as(u32, 1), call.arg);
    // A cursor in a comment is in no call. `--` in a string that is still open is not a comment.
    try t.expectEqual(@as(?Call, null), try enclosingCall(alloc, "-- add(1, ", 10));

    // The `%{` of a string opens what its `}` closes, a `--` in a string that ended is no comment, and a keyword can
    // be the name of a function.
    const interp = "add('a', '%{x} b', ";
    call = (try enclosingCall(alloc, interp, interp.len)).?;
    try t.expectEqual(@as(usize, 3), call.callee_end);
    try t.expectEqual(@as(u32, 2), call.arg);
    try t.expectEqual(@as(?Call, null), try enclosingCall(alloc, "add('%{x", 8));
    const lines = "add('''\na -- b''', ";
    call = (try enclosingCall(alloc, lines, lines.len)).?;
    try t.expectEqual(@as(u32, 1), call.arg);
    call = (try enclosingCall(alloc, "meta.error(", 11)).?;
    try t.expectEqual(@as(usize, 10), call.callee_end);
    const multi = "add(1, \'\'\'\n  a -- b";
    call = (try enclosingCall(alloc, multi, multi.len)).?;
    try t.expectEqual(@as(u32, 1), call.arg);
    // A number being typed does not tokenize: the bytes are scanned.
    for ([_][]const u8{ "scale(2, 1e", "x := 0q\nscale(2, " }) |typed| {
        call = (try enclosingCall(alloc, typed, typed.len)).?;
        try t.expectEqualStrings("scale", typed[call.callee_end - 5 .. call.callee_end]);
        try t.expectEqual(@as(u32, 1), call.arg);
    }

    call = (try enclosingCall(alloc, src, src.len)).?;
    const patched = (try patchCall(t.allocator, src ++ "\ny := 1", src.len, call, 1)).?;
    defer t.allocator.free(patched);
    try t.expectEqualStrings("x := add(1, mul(2, 3), [4, 5],  " ++ placeholder ++ ")\ny := 1", patched);
    const open = (try patchCall(t.allocator, "add(", 4, .{ .callee_end = 3, .arg = 0 }, 1)).?;
    defer t.allocator.free(open);
    try t.expectEqualStrings("add()", open);
    const nested = (try patchCall(t.allocator, "n := add(1, mul(", 16, .{ .callee_end = 15, .arg = 0 }, 1)).?;
    defer t.allocator.free(nested);
    try t.expectEqualStrings("n := add(1, mul())", nested);

    const label = "fn add(a int, b Map[str, int], f fn(int, int) -> int) -> int";
    const params = try signatureParams(t.allocator, label);
    defer t.allocator.free(params);
    try t.expectEqual(@as(usize, 3), params.len);
    try t.expectEqualStrings("a int", label[params[0].start..params[0].end]);
    try t.expectEqualStrings("b Map[str, int]", label[params[1].start..params[1].end]);
    try t.expectEqualStrings("f fn(int, int) -> int", label[params[2].start..params[2].end]);

    // The receiver of a method is not an argument of the call.
    const method = "fn (&Vec2) scale(by float) -> Vec2";
    const method_params = try signatureParams(t.allocator, method);
    defer t.allocator.free(method_params);
    try t.expectEqual(@as(usize, 1), method_params.len);
    try t.expectEqualStrings("by float", method[method_params[0].start..method_params[0].end]);

    const none = try signatureParams(t.allocator, "fn now() -> int");
    defer t.allocator.free(none);
    try t.expectEqual(@as(usize, 0), none.len);
}

test "The closers of a text skip its strings and comments." {
    const t = std.testing;
    const S = struct {
        fn check(exp: []const u8, text: []const u8, start: usize) !void {
            var out: std.ArrayList(u8) = .empty;
            defer out.deinit(t.allocator);
            try appendClosers(t.allocator, &out, text, start);
            try t.expectEqualStrings(exp, out.items);
        }
    };
    try S.check(")", "add('a, b', ')', ", 0);
    try S.check("])", "add([1, ", 0);
    try S.check("')", "add('(", 0);
    try S.check(")}')", "add('%{f(1, ", 0);
    try S.check(")", "add('%{x}', `raw \\`, '\\'(', ", 0);
    try S.check(")", "add(1, -- it's (\n  2, ", 0);
    // Only what is opened from `start` on is closed. A string of several lines that is open there ends in the text.
    try S.check(")", "f(\nadd(", 3);
    try S.check(")", "x := '''a\nb''' + f(", 11);
    // A string left open on a line before.
    try S.check(")", "x := 'a\nadd(", 8);
}
