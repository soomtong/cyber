//! Selection ranges and document links. Both are read from the text alone, so they work in a document that does not
//! compile.

const std = @import("std");

/// A range of the text as byte offsets. `end` is exclusive.
pub const Span = struct {
    start: usize,
    end: usize,
};

const Line = struct {
    start: usize,
    /// Before the line break, and before the `\r` of a `\r\n`.
    end: usize,
    /// The number of bytes of indentation.
    indent: usize,
    blank: bool,
};

fn isWord(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_' or ch >= 0x80;
}

fn splitLines(arena: std.mem.Allocator, text: []const u8) ![]Line {
    var lines: std.ArrayList(Line) = .empty;
    var start: usize = 0;
    while (true) {
        const nl = std.mem.findScalarPos(u8, text, start, '\n');
        var end = nl orelse text.len;
        if (end > start and text[end - 1] == '\r') end -= 1;
        var indent: usize = 0;
        while (start + indent < end and (text[start + indent] == ' ' or text[start + indent] == '\t')) indent += 1;
        try lines.append(arena, .{ .start = start, .end = end, .indent = indent, .blank = start + indent == end });
        start = (nl orelse break) + 1;
    }
    return lines.items;
}

const Ranges = struct {
    arena: std.mem.Allocator,
    at: usize,
    list: std.ArrayList(Span) = .empty,

    /// Appends a range that holds the position and is larger than the one before it.
    fn add(self: *Ranges, start: usize, end: usize) !void {
        if (start > self.at or end < self.at or start >= end) return;
        if (self.list.items.len > 0) {
            const prev = self.list.items[self.list.items.len - 1];
            if (start > prev.start or end < prev.end) return;
            if (start == prev.start and end == prev.end) return;
        }
        try self.list.append(self.arena, .{ .start = start, .end = end });
    }
};

/// The ranges that "expand selection" steps through at byte offset `at`, from the smallest to the whole text:
/// - the word
/// - the text of a string literal, then the literal
/// - what each pair of brackets around the position holds, then the pair
/// - the code of the line
/// - the statement with its block
/// - for each block around it: the statements of the block, then the statement that opens the block
/// - the text
/// Each range holds the one before it.
pub fn selectionRanges(arena: std.mem.Allocator, text: []const u8, at_: usize) ![]const Span {
    const at = @min(at_, text.len);
    var out: Ranges = .{ .arena = arena, .at = at };

    var word_start = at;
    while (word_start > 0 and isWord(text[word_start - 1])) word_start -= 1;
    var word_end = at;
    while (word_end < text.len and isWord(text[word_end])) word_end += 1;
    try out.add(word_start, word_end);

    const lines = try splitLines(arena, text);
    var cur: usize = 0;
    for (lines, 0..) |line, i| {
        if (line.start <= at) cur = i;
    }

    // Strings and brackets. Brackets are matched over the whole text, without the ones in strings and comments.
    // A string ends at its quote or at the end of the line. A triple quoted string ends at its quote.
    var pairs: std.ArrayList(Span) = .empty;
    var stack: std.ArrayList(usize) = .empty;
    var string: ?Span = null;
    var string_quote: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        switch (ch) {
            '\'', '"', '`' => {
                const triple = i + 2 < text.len and text[i + 1] == ch and text[i + 2] == ch;
                const quote_len: usize = if (triple) 3 else 1;
                var j = i + quote_len;
                var closed = false;
                while (j < text.len) : (j += 1) {
                    if (text[j] == '\\' and ch != '`') {
                        j += 1;
                    } else if (text[j] == '\n' and !triple) {
                        break;
                    } else if (text[j] == ch and (!triple or (j + 2 < text.len and text[j + 1] == ch and text[j + 2] == ch))) {
                        closed = true;
                        break;
                    }
                }
                j = @min(j, text.len);
                const end = if (closed) j + quote_len else j;
                if (closed and at >= i and at <= end) {
                    string = .{ .start = i + quote_len, .end = j };
                    string_quote = quote_len;
                }
                i = @max(end, i + 1);
                continue;
            },
            '-' => if (i + 1 < text.len and text[i + 1] == '-') {
                i = std.mem.findScalarPos(u8, text, i, '\n') orelse text.len;
                continue;
            },
            '(', '[', '{' => try stack.append(arena, i),
            ')', ']', '}' => if (stack.pop()) |open| {
                if (open < at and at <= i) try pairs.append(arena, .{ .start = open, .end = i + 1 });
            },
            else => {},
        }
        i += 1;
    }
    if (string) |s| {
        try out.add(s.start, s.end);
        try out.add(s.start - string_quote, s.end + string_quote);
    }
    // The pairs close from the inside out.
    for (pairs.items) |pair| {
        try out.add(pair.start + 1, pair.end - 1);
        try out.add(pair.start, pair.end);
    }

    // The line, then the blocks by indentation.
    var li = cur;
    while (lines[li].blank and li > 0) li -= 1;
    if (!lines[li].blank) {
        const line = lines[cur];
        if (!line.blank) try out.add(line.start + line.indent, codeEnd(text, line));
        while (true) {
            const level = lines[li].indent;
            // The statement and the lines under it that are indented more.
            var last = li;
            var j = li + 1;
            while (j < lines.len) : (j += 1) {
                if (lines[j].blank) continue;
                if (lines[j].indent <= level) break;
                last = j;
            }
            try out.add(lines[li].start + level, lines[last].end);

            // The statements of the same block, up to the line that opens it.
            var first = li;
            var parent: ?usize = null;
            j = li;
            while (j > 0) {
                j -= 1;
                if (lines[j].blank) continue;
                if (lines[j].indent < level) {
                    parent = j;
                    break;
                }
                first = j;
            }
            j = last + 1;
            while (j < lines.len) : (j += 1) {
                if (lines[j].blank) continue;
                if (lines[j].indent < level) break;
                last = j;
            }
            try out.add(lines[first].start + lines[first].indent, lines[last].end);
            li = parent orelse break;
        }
    }
    try out.add(0, text.len);
    // An empty text still has one range.
    if (out.list.items.len == 0) try out.list.append(arena, .{ .start = at, .end = at });
    return out.list.items;
}

/// The end of the code of a line: without a trailing comment and the spaces before it.
fn codeEnd(text: []const u8, line: Line) usize {
    var quote: u8 = 0;
    var end = line.start + line.indent;
    var i = end;
    while (i < line.end) : (i += 1) {
        const ch = text[i];
        if (quote != 0) {
            if (ch == '\\' and quote != '`') {
                i += 1;
            } else if (ch == quote) {
                quote = 0;
            }
            end = @min(i + 1, line.end);
            continue;
        }
        switch (ch) {
            '\'', '"', '`' => {
                quote = ch;
                end = i + 1;
            },
            '-' => {
                if (i + 1 < line.end and text[i + 1] == '-') break;
                end = i + 1;
            },
            ' ', '\t' => {},
            else => end = i + 1,
        }
    }
    return end;
}

pub const Link = struct {
    /// The range of the path or the url, without its quotes.
    start: usize,
    end: usize,
    spec: []const u8,
};

/// The module that each `use` statement of the text names with a path or a url (`use lib './lib.cy'`). A module that
/// is named without one (`use os`) is a standard module and has no file to open.
pub fn useLinks(arena: std.mem.Allocator, text: []const u8) ![]const Link {
    var out: std.ArrayList(Link) = .empty;
    var start: usize = 0;
    while (start < text.len) {
        const nl = std.mem.findScalarPos(u8, text, start, '\n') orelse text.len;
        const line = text[start..nl];
        start = nl + 1;
        const word: usize = if (std.mem.startsWith(u8, line, "-use")) 4 else if (std.mem.startsWith(u8, line, "use")) 3 else continue;
        // `use{ a } from 'mod'` has no space.
        if (word >= line.len or std.mem.findScalar(u8, " \t{", line[word]) == null) continue;
        const head = word;
        // The first quote that is not in a comment. The items of `use { a, b } from 'mod'` can take several lines, and
        // the path is on the line of the `}`.
        var i: usize = (nl - line.len) + head;
        var in_braces = false;
        while (i < text.len) : (i += 1) {
            const ch = text[i];
            if (ch == '\n') {
                if (!in_braces) break;
                // A list that is not closed ends where the next statement starts.
                if (i + 1 < text.len and std.mem.findScalar(u8, " \t\r\n}", text[i + 1]) == null) break;
            } else if (ch == '-' and i + 1 < text.len and text[i + 1] == '-') {
                // The line break is looked at next: it can end a list that is not closed.
                i = (std.mem.findScalarPos(u8, text, i, '\n') orelse text.len) - 1;
                if (!in_braces) break;
            } else if (ch == '{') {
                in_braces = true;
            } else if (ch == '}') {
                in_braces = false;
            } else if (ch == '\'' or ch == '"') {
                if (in_braces) break;
                const line_end = std.mem.findScalarPos(u8, text, i, '\n') orelse text.len;
                const close = std.mem.findScalarPos(u8, text[0..line_end], i + 1, ch) orelse break;
                if (close > i + 1) try out.append(arena, .{ .start = i + 1, .end = close, .spec = text[i + 1 .. close] });
                break;
            }
        }
        if (i > start) start = (std.mem.findScalarPos(u8, text, i, '\n') orelse text.len) + 1;
    }
    return out.items;
}

fn expectRanges(text: []const u8, needle: []const u8, expected: []const []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const at = std.mem.find(u8, text, needle).?;
    const ranges = try selectionRanges(arena_state.allocator(), text, at);
    var got: std.ArrayList([]const u8) = .empty;
    for (ranges) |r| try got.append(arena_state.allocator(), text[r.start..r.end]);
    try std.testing.expectEqual(expected.len, got.items.len);
    for (expected, got.items) |want, have| try std.testing.expectEqualStrings(want, have);
}

test "Selection ranges grow from the word to the text." {
    const text =
        \\use os
        \\
        \\fn area(w int, h int) -> int:
        \\    if w > 0:
        \\        print('size %{w}', [w, h * 2])  -- shown
        \\        return w * h
        \\    return 0
        \\
        \\print(area(2, 3))
        \\
    ;
    // In brackets, in a call, in a block of a block.
    try expectRanges(text, "h * 2", &.{
        "h",
        "w, h * 2",
        "[w, h * 2]",
        "'size %{w}', [w, h * 2]",
        "('size %{w}', [w, h * 2])",
        "print('size %{w}', [w, h * 2])",
        "print('size %{w}', [w, h * 2])  -- shown",
        "print('size %{w}', [w, h * 2])  -- shown\n        return w * h",
        "if w > 0:\n        print('size %{w}', [w, h * 2])  -- shown\n        return w * h",
        "if w > 0:\n        print('size %{w}', [w, h * 2])  -- shown\n        return w * h\n    return 0",
        "fn area(w int, h int) -> int:\n    if w > 0:\n        print('size %{w}', [w, h * 2])  -- shown\n        return w * h\n    return 0",
        text[0 .. text.len - 1],
        text,
    });
    // In a string: its text, then the literal. A bracket inside a string is not one.
    try expectRanges("x := f('a (b', 1)\n", "(b", &.{ "a (b", "'a (b'", "'a (b', 1", "('a (b', 1)", "x := f('a (b', 1)", "x := f('a (b', 1)\n" });
    // A comment: the bracket in it pairs with nothing.
    try expectRanges("a := 1 -- (\nb := (a)\n", "a)", &.{ "a", "(a)", "b := (a)", "a := 1 -- (\nb := (a)", "a := 1 -- (\nb := (a)\n" });
    // Lines that end with `\r\n`.
    try expectRanges("fn f():\r\n    one()\r\n", "one", &.{ "one", "one()", "fn f():\r\n    one()", "fn f():\r\n    one()\r\n" });
}

test "Selection ranges of a text without code." {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqual(@as(usize, 1), (try selectionRanges(arena, "", 0)).len);
    try std.testing.expectEqual(@as(usize, 1), (try selectionRanges(arena, "\n\n", 1)).len);
    // Past the end, and brackets that never close.
    _ = try selectionRanges(arena, "f((('", 99);
    _ = try selectionRanges(arena, ")]}", 1);
}

test "The modules that `use` statements name with a path." {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const text = "use os\nuse lib './lib.cy'  -- 'no'\nuse web \"https://host/web.cy\"\n    use x 'inner.cy'\n-- use y 'c.cy'\nuse z ''\n";
    const links = try useLinks(arena_state.allocator(), text);
    try std.testing.expectEqual(@as(usize, 2), links.len);
    try std.testing.expectEqualStrings("./lib.cy", links[0].spec);
    try std.testing.expectEqualStrings("./lib.cy", text[links[0].start..links[0].end]);
    try std.testing.expectEqualStrings("https://host/web.cy", links[1].spec);

    // The path of a list in braces is after the `}`, which can be lines below the `use`.
    const braces = "use { a, b } from 'one.cy'\nuse {\n    c,  -- 'no'\n    d,\n} from \"two.cy\"\n-use { e } from 'three.cy'\nuse { f,  -- note\nuse g 'four.cy'\nuse { h } 'five.cy'\nuse{ k } from 'six.cy'\n";
    const found = try useLinks(arena_state.allocator(), braces);
    try std.testing.expectEqual(@as(usize, 6), found.len);
    try std.testing.expectEqualStrings("one.cy", found[0].spec);
    try std.testing.expectEqualStrings("two.cy", braces[found[1].start..found[1].end]);
    try std.testing.expectEqualStrings("three.cy", found[2].spec);
    // A list that is not closed does not hide the statement after it.
    try std.testing.expectEqualStrings("four.cy", found[3].spec);
    try std.testing.expectEqualStrings("five.cy", found[4].spec);
    try std.testing.expectEqualStrings("six.cy", found[5].spec);
}
