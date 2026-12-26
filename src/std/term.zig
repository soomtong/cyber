//! Kernels of the `term` module: whether a standard stream takes ANSI escapes, and the size of the terminal.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

pub const Src = @embedFile("term.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_term", .linkage = .strong });
}

const uni = @import("regex_unicode.zig");
const width_table = @import("term_width.zig");
const zErrFunc = cy.core.zErrFunc;
const is_wasm = builtin.target.cpu.arch.isWasm();

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "ansi_", zErrFunc(ansi) },
    .{ "size_", zErrFunc(size) },
    .{ "display_width_", zErrFunc(displayWidth) },
};

comptime {
    // The general categories come from the same UCD as the wide characters.
    std.debug.assert(std.mem.eql(u8, uni.version, width_table.version));
}

/// Whether `cp` is in a sorted table of ranges `{ lo, hi }`.
fn inRanges(table: []const [2]u32, cp: u32) bool {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (table[mid][1] < cp) {
            lo = mid + 1;
        } else if (table[mid][0] > cp) {
            hi = mid;
        } else return true;
    }
    return false;
}

fn tableOf(comptime name: []const u8) []const uni.R {
    inline for (uni.names) |n| {
        if (n.kind == 0 and comptime std.mem.eql(u8, n.name, name)) return uni.tables[n.table];
    }
    @compileError("No general category " ++ name);
}

/// The format characters (Cf) that show a sign over the digits after them, so they take a column as `wcwidth` gives.
const prepended_marks = [_][2]u32{
    .{ 0x600, 0x605 }, .{ 0x6dd, 0x6dd }, .{ 0x70f, 0x70f }, .{ 0x890, 0x891 }, .{ 0x8e2, 0x8e2 }, .{ 0x110bd, 0x110bd },
    .{ 0x110cd, 0x110cd },
};

/// The columns that `cp` takes in a terminal: 0 for a control character, a line or paragraph separator, a combining
/// mark (Mn, Me), a format character (Cf, but the soft hyphen and the prepended marks show) and a Hangul vowel or final
/// consonant that joins the syllable before it, 2 for a wide or fullwidth character (East Asian Width `W` or `F`), and
/// 1 for the rest.
pub fn codepointWidth(cp: u32) u2 {
    if (cp < 0x20 or (cp >= 0x7f and cp < 0xa0)) return 0;
    // The soft hyphen (U+00AD) is a Cf that terminals show as a hyphen, as `wcwidth` counts it.
    if (cp < 0x300) return 1;
    if (cp == 0x2028 or cp == 0x2029) return 0;
    if ((cp >= 0x1160 and cp <= 0x11ff) or (cp >= 0xd7b0 and cp <= 0xd7ff)) return 0;
    if (inRanges(&prepended_marks, cp)) return 1;
    if (inRanges(tableOf("mn"), cp) or inRanges(tableOf("me"), cp) or inRanges(tableOf("cf"), cp)) return 0;
    if (inRanges(&width_table.wide, cp)) return 2;
    return 1;
}

/// The index after the escape sequence that starts at `i` (an ESC), as `term.strip` reads it, or `i` when the ESC does
/// not start one.
fn escapeEnd(s: []const u8, i: usize) usize {
    if (i + 1 >= s.len) return i;
    const b = s[i + 1];
    if (b == '[') {
        var j = i + 2;
        while (j < s.len and s[j] >= 0x20 and s[j] <= 0x3f) j += 1;
        if (j < s.len and s[j] >= 0x40 and s[j] <= 0x7e) j += 1;
        return j;
    }
    if (b == ']' or b == 'P' or b == 'X' or b == '^' or b == '_') {
        var j = i + 2;
        while (j < s.len) {
            if (s[j] == 0x07) return j + 1;
            if (s[j] == 0x1b and j + 1 < s.len and s[j + 1] == '\\') return j + 2;
            j += 1;
        }
        return j;
    }
    if (b >= 0x20 and b <= 0x7e) {
        var j = i + 1;
        while (j < s.len and s[j] >= 0x20 and s[j] <= 0x2f) j += 1;
        if (j < s.len and s[j] >= 0x30 and s[j] <= 0x7e) return j + 1;
    }
    return i;
}

/// The columns that `s` takes in a terminal (`codepointWidth` of each code point). Escape sequences take none, and a
/// byte that is not valid UTF-8 takes one. Two sequences of emoji change the width of the code point before them:
/// - A skin tone modifier (U+1F3FB to U+1F3FF) after a wide character joins it and takes 0.
/// - The variation selector 16 (U+FE0F) after a character of 1 column asks for its emoji form, which takes 2.
pub fn textWidth(s: []const u8) usize {
    var w: usize = 0;
    var i: usize = 0;
    // The width of the last code point that was counted, for the emoji sequences.
    var prev: u2 = 0;
    while (i < s.len) {
        const b = s[i];
        if (b >= 0x20 and b < 0x7f) {
            w += 1;
            i += 1;
            prev = 1;
            continue;
        }
        if (b == 0x1b) {
            const end = escapeEnd(s, i);
            if (end > i) {
                i = end;
                continue;
            }
        }
        const n = std.unicode.utf8ByteSequenceLength(b) catch {
            w += 1;
            i += 1;
            prev = 1;
            continue;
        };
        if (i + n > s.len) {
            w += 1;
            i += 1;
            prev = 1;
            continue;
        }
        const cp = std.unicode.utf8Decode(s[i..][0..n]) catch {
            w += 1;
            i += 1;
            prev = 1;
            continue;
        };
        i += n;
        if (cp >= 0x1f3fb and cp <= 0x1f3ff and prev == 2) {
            prev = 0;
            continue;
        }
        if (cp == 0xfe0f) {
            if (prev == 1) w += 1;
            prev = 0;
            continue;
        }
        const cw = codepointWidth(cp);
        w += cw;
        // A combining mark leaves the character before it as it was, so that `❤` + a mark + VS16 still widens.
        if (cw != 0) prev = cw;
    }
    return w;
}

/// `fn display_width_(text str) -> int`
fn displayWidth(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const text = t.param(cy.heap.Str);
    defer t.heap.destructStr(&text);
    ret.* = @intCast(textWidth(text.slice()));
    return C.RetOk;
}

fn streamFile(stream: i64) std.Io.File {
    return if (stream == 1) std.Io.File.stderr() else std.Io.File.stdout();
}

/// `fn ansi_(stream int) -> bool`: whether stdout (0) or stderr (1) is a terminal that takes ANSI escapes. On
/// Windows this turns them on for the console when it can.
fn ansi(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const stream = t.param(i64);
    ret.* = false;
    if (comptime is_wasm) return C.RetOk;
    streamFile(stream).enableAnsiEscapeCodes(stdx.io()) catch return C.RetOk;
    ret.* = true;
    return C.RetOk;
}

/// `fn size_(stream int) -> int`: the size of the terminal of the stream, as the columns times 65536 plus the rows.
/// Returns 0 when the stream is not a terminal or the terminal does not tell its size.
fn size(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const stream = t.param(i64);
    ret.* = 0;
    if (comptime is_wasm) return C.RetOk;
    const io = stdx.io();
    const file = streamFile(stream);
    if (builtin.os.tag == .windows) {
        var info = std.os.windows.CONSOLE.USER_IO.GET_SCREEN_BUFFER_INFO;
        switch (info.operate(io, file) catch return C.RetOk) {
            .SUCCESS => {
                const cols: i64 = info.Data.dwWindowSize.X;
                const rows: i64 = info.Data.dwWindowSize.Y;
                if (cols > 0 and rows > 0) ret.* = cols * 65536 + rows;
            },
            else => {},
        }
        return C.RetOk;
    }
    var ws: std.posix.winsize = .{ .row = 0, .col = 0, .xpixel = 0, .ypixel = 0 };
    const res = io.operate(.{ .device_io_control = .{
        .file = file,
        .code = std.posix.T.IOCGWINSZ,
        .arg = &ws,
    } }) catch return C.RetOk;
    if (res.device_io_control >= 0 and ws.col > 0 and ws.row > 0) {
        ret.* = @as(i64, ws.col) * 65536 + ws.row;
    }
    return C.RetOk;
}
