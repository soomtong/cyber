//! Positions of the Language Server Protocol and byte offsets of the compiler.
//! The compiler reports byte offsets. A client counts the characters of a line in UTF-16 code units
//! unless it agreed to `utf-8` in `initialize`.

const std = @import("std");

pub const Encoding = enum {
    utf8,
    utf16,

    pub fn name(self: Encoding) []const u8 {
        return switch (self) {
            .utf8 => "utf-8",
            .utf16 => "utf-16",
        };
    }
};

pub const Position = struct {
    line: u32,
    character: u32,
};

/// The position of a byte offset of `src`. Lines end at `\n`, as the compiler counts them. An offset between the `\r`
/// and the `\n` of a `\r\n` is the end of its line, before the `\r`, as in `toOffset`.
pub fn fromOffset(src: []const u8, offset: usize, enc: Encoding) Position {
    const end = @min(offset, src.len);
    var line: u32 = 0;
    var line_start: usize = 0;
    for (src[0..end], 0..) |ch, i| {
        if (ch == '\n') {
            line += 1;
            line_start = i + 1;
        }
    }
    return .{ .line = line, .character = units(src[line_start..lineTextEnd(src, line_start, end)], enc) };
}

/// `end` without the `\r` of a `\r\n` that it splits.
fn lineTextEnd(src: []const u8, line_start: usize, end: usize) usize {
    if (end > line_start and end < src.len and src[end] == '\n' and src[end - 1] == '\r') return end - 1;
    return end;
}

/// The byte offset of `pos` in `src`. A position past the end of its line is the end of the line, and a line past the
/// end is the end of the source. The end of a line is before its `\r\n`: an offset between the `\r` and the `\n` would
/// split the line break.
pub fn toOffset(src: []const u8, pos: Position, enc: Encoding) usize {
    var line_start: usize = 0;
    var line: u32 = 0;
    while (line < pos.line) : (line += 1) {
        const nl = std.mem.findScalarPos(u8, src, line_start, '\n') orelse return src.len;
        line_start = nl + 1;
    }
    var line_end = std.mem.findScalarPos(u8, src, line_start, '\n') orelse src.len;
    if (line_end < src.len and line_end > line_start and src[line_end - 1] == '\r') line_end -= 1;
    const text = src[line_start..line_end];
    switch (enc) {
        .utf8 => return line_start + @min(pos.character, text.len),
        .utf16 => {
            var i: usize = 0;
            var n: u32 = 0;
            while (i < text.len and n < pos.character) {
                const len = seqLen(text[i..]);
                n += if (len == 4) 2 else 1;
                i += len;
            }
            return line_start + i;
        },
    }
}

/// The starts of the lines of a source, to convert many of its offsets. Each conversion is a binary search instead of
/// a scan from the start of the source. Gives the same positions as `fromOffset`.
pub const LineIndex = struct {
    src: []const u8,
    /// The offset of the first byte of each line. The first is 0.
    starts: []const u32,

    pub fn init(alloc: std.mem.Allocator, src: []const u8) !LineIndex {
        var starts: std.ArrayList(u32) = .empty;
        errdefer starts.deinit(alloc);
        try starts.append(alloc, 0);
        var at: usize = 0;
        while (std.mem.findScalarPos(u8, src, at, '\n')) |nl| {
            try starts.append(alloc, @intCast(nl + 1));
            at = nl + 1;
        }
        return .{ .src = src, .starts = try starts.toOwnedSlice(alloc) };
    }

    pub fn deinit(self: *LineIndex, alloc: std.mem.Allocator) void {
        alloc.free(self.starts);
    }

    pub fn fromOffset(self: LineIndex, offset: usize, enc: Encoding) Position {
        const end = @min(offset, self.src.len);
        // The last line that starts at or before `end`.
        var lo: usize = 0;
        var hi: usize = self.starts.len;
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (self.starts[mid] <= end) lo = mid else hi = mid;
        }
        const line_start = self.starts[lo];
        return .{ .line = @intCast(lo), .character = units(self.src[line_start..lineTextEnd(self.src, line_start, end)], enc) };
    }
};

/// The length of `text` in the units of `enc`.
pub fn units(text: []const u8, enc: Encoding) u32 {
    switch (enc) {
        .utf8 => return @intCast(text.len),
        .utf16 => {
            var i: usize = 0;
            var n: u32 = 0;
            while (i < text.len) {
                const len = seqLen(text[i..]);
                // A code point outside the basic plane is a surrogate pair.
                n += if (len == 4) 2 else 1;
                i += len;
            }
            return n;
        },
    }
}

/// Bytes of the code point at the start of `text`. An invalid byte counts as one character.
fn seqLen(text: []const u8) usize {
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return 1;
    if (len > text.len) return 1;
    return len;
}

test "Positions count UTF-16 code units or bytes." {
    const src = "a := 1\nx := '한글😀' + b\r\nlast";
    const b = std.mem.find(u8, src, "b").?;
    try std.testing.expectEqual(Position{ .line = 0, .character = 3 }, fromOffset(src, 3, .utf16));
    // `한글` is 6 bytes and 2 units, the emoji is 4 bytes and 2 units.
    try std.testing.expectEqual(Position{ .line = 1, .character = 14 }, fromOffset(src, b, .utf16));
    try std.testing.expectEqual(Position{ .line = 1, .character = 20 }, fromOffset(src, b, .utf8));
    try std.testing.expectEqual(Position{ .line = 2, .character = 4 }, fromOffset(src, src.len + 10, .utf16));

    try std.testing.expectEqual(b, toOffset(src, .{ .line = 1, .character = 14 }, .utf16));
    try std.testing.expectEqual(b, toOffset(src, .{ .line = 1, .character = 20 }, .utf8));
    // Past the end of the line and past the last line.
    try std.testing.expectEqual(@as(usize, 6), toOffset(src, .{ .line = 0, .character = 99 }, .utf16));
    try std.testing.expectEqual(src.len, toOffset(src, .{ .line = 9, .character = 0 }, .utf16));
    // The end of a line that ends with `\r\n` is before the `\r`, in both encodings.
    const crlf_end = std.mem.find(u8, src, "\r\n").?;
    try std.testing.expectEqual(crlf_end, toOffset(src, .{ .line = 1, .character = 99 }, .utf16));
    try std.testing.expectEqual(crlf_end, toOffset(src, .{ .line = 1, .character = 99 }, .utf8));
    try std.testing.expectEqual(@as(usize, 3), toOffset("ab\r", .{ .line = 0, .character = 9 }, .utf8));
    // The offset between the `\r` and the `\n` is the end of the line both ways.
    const end_pos = fromOffset(src, crlf_end + 1, .utf16);
    try std.testing.expectEqual(fromOffset(src, crlf_end, .utf16), end_pos);
    try std.testing.expectEqual(crlf_end, toOffset(src, end_pos, .utf16));
}

test "A line index gives the positions of fromOffset." {
    const t = std.testing;
    for ([_][]const u8{ "", "\n", "a", "a := 1\nx := '한글😀' + b\r\nlast", "\n\nx\n", "one\r\ntwo\r\n" }) |src| {
        var index = try LineIndex.init(t.allocator, src);
        defer index.deinit(t.allocator);
        for (0..src.len + 2) |offset| {
            for ([_]Encoding{ .utf8, .utf16 }) |enc| {
                try t.expectEqual(fromOffset(src, offset, enc), index.fromOffset(offset, enc));
            }
        }
    }
}
