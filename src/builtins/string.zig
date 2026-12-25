const std = @import("std");
const unicode_case = @import("unicode_case.zig");
const uni = @import("../std/regex_unicode.zig");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const Ret = cy.C.Ret;
const RetOk = cy.C.RetOk;
const rt = cy.rt;
const Value = cy.Value;
const fatal = cy.fatal;
const bindings = @import("bindings.zig");
const string = cy.string;
const bt = cy.types.BuiltinTypes;

pub fn initPtrSpan(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.heap.Str);
    const span = t.param(cy.heap.PtrSpan);
    if (span.len == 0) {
        ret.* = try t.heap.init_str("");
        return RetOk;
    } else {
        ret.* = try t.heap.init_str(span.items(u8));
        return RetOk;
    }
}

/// `str(runes)`: the runes of a `[]r32` in UTF-8.
pub fn initRunes(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.heap.Str);
    const span = t.param(cy.heap.PtrSpan);
    const runes = if (span.len == 0) &[_]u32{} else span.items(u32);
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(t.alloc);
    try buf.ensureTotalCapacity(t.alloc, runes.len);
    for (runes) |cp| {
        if (cp > 0x10FFFF or !std.unicode.utf8ValidCodepoint(@intCast(cp))) {
            return t.ret_panic_fmt("Invalid rune {}.", &.{cy.fmt.v(cp)});
        }
        try appendRune(t.alloc, &buf, cp);
    }
    ret.* = try t.heap.init_str(buf.items);
    return RetOk;
}

pub fn isUtf8(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(bool);
    const span = t.param(cy.heap.PtrSpan);
    if (span.len == 0) {
        ret.* = true;
        return RetOk;
    }
    ret.* = cy.string.validateUtf8(span.items(u8)) != null;
    return RetOk;
}

pub fn concat(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.heap.Str);
    const str = t.param(*cy.heap.Str);
    const str2 = t.param(cy.heap.Str);
    defer t.heap.destructStr(&str2);
    ret.* = try concat2(&t.heap, str, &str2);
    return RetOk;
}

/// Joins `strs` with one of `args` between each two of them. `strs.len == args.len + 1`. Both spans are borrowed.
pub fn interpolate(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.heap.Str);
    const strs = t.param(cy.heap.Span).items(cy.heap.Str);
    const args = t.param(cy.heap.Span).items(cy.heap.Str);
    if (strs.len != args.len + 1) {
        return error.InvalidArgument;
    }
    if (args.len == 0) {
        t.heap.retainObjectOpt(@ptrCast(strs[0].buf));
        ret.* = strs[0];
        return RetOk;
    }

    var len: usize = 0;
    var ascii = true;
    for (strs) |*s| {
        len += s.len();
        ascii = ascii and s.ascii();
    }
    for (args) |*s| {
        len += s.len();
        ascii = ascii and s.ascii();
    }

    const res = if (ascii) try t.heap.init_astr_undef(len) else try t.heap.init_ustr_undef(len);
    const dst = res.mutSlice();
    var pos: usize = 0;
    for (args, 0..) |*arg, i| {
        const lit = strs[i].slice();
        @memcpy(dst[pos..pos+lit.len], lit);
        pos += lit.len;
        const a = arg.slice();
        @memcpy(dst[pos..pos+a.len], a);
        pos += a.len;
    }
    const last = strs[args.len].slice();
    @memcpy(dst[pos..pos+last.len], last);
    ret.* = res;
    return RetOk;
}

/// `str_join`: the strings of `parts` with `sep` between each two of them. Both are borrowed.
pub fn join(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.heap.Str);
    const parts = t.param(cy.heap.Span).items(cy.heap.Str);
    const sep = t.param(*cy.heap.Str);
    if (parts.len == 0) {
        ret.* = try t.heap.init_astr("");
        return RetOk;
    }
    var len: usize = sep.len() * (parts.len - 1);
    var ascii = parts.len == 1 or sep.ascii();
    for (parts) |*s| {
        len += s.len();
        ascii = ascii and s.ascii();
    }
    const res = if (ascii) try t.heap.init_astr_undef(len) else try t.heap.init_ustr_undef(len);
    const dst = res.mutSlice();
    const sep_s = sep.slice();
    var pos: usize = 0;
    for (parts, 0..) |*s, i| {
        if (i > 0) {
            @memcpy(dst[pos..pos+sep_s.len], sep_s);
            pos += sep_s.len;
        }
        const p = s.slice();
        @memcpy(dst[pos..pos+p.len], p);
        pos += p.len;
    }
    ret.* = res;
    return RetOk;
}

fn concat2(heap: *cy.Heap, left: *cy.heap.Str, right: *const cy.heap.Str) !cy.heap.Str {
    if (left.ascii() and right.ascii()) {
        return heap.init_astr_concat(left.slice(), right.slice());
    } else {
        return heap.init_ustr_concat(left.slice(), right.slice());
    }
}

pub fn sliceFn(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(cy.heap.Str);
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const buf = obj.buf;

    // A negative index arrives as a large `u64`. The cast checks it before `usize` on a 32-bit target.
    const start = std.math.cast(usize, t.param(u64)) orelse return t.ret_panic("Out of bounds.");
    const end = str.len;
    if (start > end) {
        return t.ret_panic("Out of bounds.");
    }
    if (end < start) {
        return t.ret_panic("Out of bounds.");
    }

    if (obj.ascii()) {
        t.heap.retainObjectOpt(@ptrCast(buf));
        ret.* = try t.heap.init_astr_slice(str[start..end], buf);
        return RetOk;
    } else {
        t.heap.retainObjectOpt(@ptrCast(buf));
        if (cy.string.isAstring(str[start..end])) {
            ret.* = try t.heap.init_astr_slice(str[start..end], buf);
            return RetOk;
        } else {
            ret.* = try t.heap.init_ustr_slice(str[start..end], buf);
            return RetOk;
        }
    }
}

pub fn slice2(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(cy.heap.Str);
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const buf = obj.buf;

    // A negative index arrives as a large `u64`. The cast checks it before `usize` on a 32-bit target.
    const start = std.math.cast(usize, t.param(u64)) orelse return t.ret_panic("Out of bounds.");
    const end = std.math.cast(usize, t.param(u64)) orelse return t.ret_panic("Out of bounds.");
    if (start > str.len) {
        return t.ret_panic("Out of bounds.");
    }
    if (end > str.len) {
        return t.ret_panic("Out of bounds.");
    }
    if (end < start) {
        return t.ret_panic("Out of bounds.");
    }

    if (obj.ascii()) {
        t.heap.retainObjectOpt(@ptrCast(buf));
        ret.* = try t.heap.init_astr_slice(str[start..end], buf);
        return RetOk;
    } else {
        t.heap.retainObjectOpt(@ptrCast(buf));
        if (cy.string.isAstring(str[start..end])) {
            ret.* = try t.heap.init_astr_slice(str[start..end], buf);
            return RetOk;
        } else {
            ret.* = try t.heap.init_ustr_slice(str[start..end], buf);
            return RetOk;
        }
    }
}

pub fn insertByte(t: *cy.Thread) anyerror!Ret {
    const ret = t.ret(cy.heap.Str);
    const str = t.param(*cy.heap.Str);
    const slice = str.slice();
    const idx = try cy.core.intAsIndex(t.param(i64), slice.len + 1);
    const byte = t.param(u8);
    if (str.ascii() and byte < 128) {
        ret.* = try t.heap.init_astr_concat3(slice[0..idx], &.{ byte }, slice[idx..]);
        return RetOk;
    } else {
        ret.* = try t.heap.init_ustr_concat3(slice[0..idx], &.{byte}, slice[idx..]);
        return RetOk;
    }
}

pub fn insertFn(t: *cy.Thread) anyerror!Ret {
    const ret = t.ret(cy.heap.Str);

    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const idx = t.param(i64);
    const insert = t.param(cy.heap.Str);
    defer t.heap.destructStr(&insert);
    if (idx < 0 or idx > str.len) {
        return error.OutOfBounds;
    }
    const uidx: usize = @intCast(idx);
    if (obj.ascii()) {
        if (insert.ascii()) {
            ret.* = try t.heap.init_astr_concat3(str[0..uidx], insert.slice(), str[uidx..]);
            return RetOk;
        } else {
            ret.* = try t.heap.init_ustr_concat3(str[0..uidx], insert.slice(), str[uidx..]);
            return RetOk;
        }
    } else {
        ret.* = try t.heap.init_ustr_concat3(str[0..uidx], insert.slice(), str[uidx..]);
        return RetOk;
    }
}

pub fn find(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(i64);
    const str = t.param(*cy.heap.Str).slice();
    const needle = t.param(*cy.heap.Str).slice();
    const from_i = t.param(i64);
    ret.* = -1;
    // A negative `from` finds nothing instead of trapping in `@intCast`.
    if (from_i < 0) return RetOk;
    const from: usize = @intCast(from_i);
    if (needle.len > 0 and from <= str.len and needle.len <= str.len - from) {
        const rest = str[from..];
        const found = if (needle.len == 1) string.indexOfChar(rest, needle[0]) else string.indexOf(rest, needle);
        if (found) |idx| ret.* = @intCast(from + idx);
    }
    return RetOk;
}

pub fn findByte(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(i64);
    const str = t.param(*cy.heap.Str).slice();
    const b = t.param(u8);
    const from_i = t.param(i64);
    ret.* = -1;
    // A negative `from` finds nothing instead of trapping in `@intCast`.
    if (from_i < 0) return RetOk;
    const from: usize = @intCast(from_i);
    if (from <= str.len) {
        if (string.indexOfChar(str[from..], b)) |idx| ret.* = @intCast(from + idx);
    }
    return RetOk;
}

pub fn index(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.value.Option(i64));
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const needle_s = t.param(cy.heap.Str);
    defer t.heap.destructStr(&needle_s);
    const needle = needle_s.slice();
    if (needle.len > 0 and needle.len <= str.len) {
        // For one byte, `indexOfChar` needs no second search when it finds nothing.
        const found = if (needle.len == 1) string.indexOfChar(str, needle[0]) else string.indexOf(str, needle);
        if (found) |idx| {
            ret.* = cy.value.Option(i64).some(@intCast(idx));
            return RetOk;
        }
    }
    ret.* = cy.value.Option(i64).none();
    return RetOk;
}

pub fn starts_with(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(bool);
    const str = t.param(*cy.heap.Str).slice();
    const needle = t.param(cy.heap.Str);
    defer t.heap.destructStr(&needle);

    ret.* = std.mem.startsWith(u8, str, needle.slice());
    return RetOk;
}

pub fn ends_with(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(bool);
    const str = t.param(*cy.heap.Str).slice();
    const needle = t.param(cy.heap.Str);
    defer t.heap.destructStr(&needle);

    ret.* = std.mem.endsWith(u8, str, needle.slice());
    return RetOk;
}

pub fn isAscii(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(bool);
    const str = t.param(*cy.heap.Str).slice();
    const ascii = cy.string.isAstring(str);
    ret.* = ascii;
    return RetOk;
}

pub fn index_any_rune(t: *cy.Thread) anyerror!Ret {
    const ret = t.ret(cy.value.Option(i64));
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const set_list = t.param(cy.heap.Span).items(u64);

    const tempBuf = &t.c.vm.u8Buf;
    tempBuf.clearRetainingCapacity();
    defer if (tempBuf.capacity > 4096) tempBuf.clearAndFree(t.alloc);

    var set_is_ascii = true;
    for (set_list) |rune| {
        if (rune >= 0 and rune < 128) {
            try tempBuf.append(t.alloc, @intCast(rune));
        } else {
            set_is_ascii = false;
        }
    }
    const set_str = tempBuf.items;

    if (set_list.len > 0) {
        if (obj.ascii()) {
            if (set_is_ascii) {
                if (@call(.never_inline, string.indexOfAsciiSet, .{str, set_str})) |idx| {
                    ret.* = cy.value.Option(i64).some(@intCast(idx));
                    return RetOk;
                }
            } else {
                // Reduce search set to just ASCII codepoints.
                if (set_str.len > 0) {
                    if (string.indexOfAsciiSet(str, set_str)) |idx| {
                        ret.* = cy.value.Option(i64).some(@intCast(idx));
                        return RetOk;
                    }
                }
            }
        } else {
            if (set_is_ascii) {
                if (string.indexOfAsciiSet(str, set_str)) |idx| {
                    ret.* = cy.value.Option(i64).some(@intCast(idx));
                    return RetOk;
                }
            } else {
                // Scalar.
                var idx: usize = 0;
                var iter = std.unicode.Utf8Iterator{
                    .bytes = str,
                    .i = 0,
                };
                while (true) {
                    idx = iter.i;
                    const cp = iter.nextCodepoint() orelse {
                        break;
                    };
                    for (set_list) |set_rune| {
                        if (set_rune == cp) {
                            ret.* = cy.value.Option(i64).some(@intCast(idx));
                            return RetOk;
                        }
                    }
                }
            }
        }
    }
    ret.* = cy.value.Option(i64).none();
    return RetOk;
}

pub fn index_rune(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.value.Option(i64));
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const needle = t.param(i64);

    // A negative number, a number beyond 0x10FFFF and a surrogate are not found, because no string holds them.
    if (needle >= 0 and needle <= 0x10FFFF and std.unicode.utf8ValidCodepoint(@intCast(needle))) {
        const code: u21 = @intCast(needle);
        if (code < 128) {
            if (string.indexOfChar(str, @intCast(code))) |idx| {
                ret.* = cy.value.Option(i64).some(@intCast(idx));
                return RetOk;
            }
        } else if (!obj.ascii()) {
            var buf: [4]u8 = undefined;
            if (std.unicode.utf8Encode(code, &buf)) |n| {
                if (string.indexOf(str, buf[0..n])) |idx| {
                    ret.* = cy.value.Option(i64).some(@intCast(idx));
                    return RetOk;
                }
            } else |_| {}
        }
    }
    ret.* = cy.value.Option(i64).none();
    return RetOk;
}

pub fn index_newline(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.value.Option(i64));
    const str = t.param(*cy.heap.Str).slice();
    if (cy.string.indexOfNewLine(str)) |idx| {
        ret.* = cy.value.Option(i64).some(@intCast(idx));
        return RetOk;
    } else {
        ret.* = cy.value.Option(i64).none();
        return RetOk;
    }
}

pub fn upper(t: *cy.Thread) !Ret {
    return caseMap(t, true);
}

pub fn lower(t: *cy.Thread) !Ret {
    return caseMap(t, false);
}

/// `str.upper` and `str.lower`: apply the full case mappings of Unicode, like Python's `str.upper` and Rust's
/// `str::to_uppercase`. A letter can become more than one letter (`ß` to `SS`), and a capital sigma becomes a final `ς`
/// at the end of a word (Final_Sigma). Mappings that belong to one language (Turkish, Lithuanian) are not applied.
/// Bytes that are not valid UTF-8 are kept as they are.
fn caseMap(t: *cy.Thread, comptime to_upper: bool) !Ret {
    const ret = t.ret(cy.heap.Str);
    const str_v = t.param(*cy.heap.Str);
    const str = str_v.slice();
    if (str_v.ascii()) {
        const new = try t.heap.init_astr_undef(str.len);
        if (to_upper) {
            _ = std.ascii.upperString(new.mutSlice(), str);
        } else {
            _ = std.ascii.lowerString(new.mutSlice(), str);
        }
        ret.* = new;
        return RetOk;
    }
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(t.alloc);
    try buf.ensureTotalCapacity(t.alloc, str.len);
    var i: usize = 0;
    while (i < str.len) {
        const b = str[i];
        if (b < 0x80) {
            try buf.append(t.alloc, if (to_upper) std.ascii.toUpper(b) else std.ascii.toLower(b));
            i += 1;
            continue;
        }
        const n: usize = std.unicode.utf8ByteSequenceLength(b) catch 1;
        const cp = if (n > 1 and i + n <= str.len) std.unicode.utf8Decode(str[i..i + n]) catch null else null;
        if (cp == null) {
            try buf.append(t.alloc, b);
            i += 1;
            continue;
        }
        if (to_upper) {
            if (findFull(&unicode_case.upper_full, cp.?)) |to| {
                for (to) |c| try appendRune(t.alloc, &buf, c);
            } else {
                try appendRune(t.alloc, &buf, findPair(&unicode_case.upper, cp.?) orelse cp.?);
            }
        } else if (cp.? == 0x3a3) {
            const final = casedBefore(str[0..i]) and !casedAfter(str[i + n ..]);
            try appendRune(t.alloc, &buf, if (final) 0x3c2 else 0x3c3);
        } else if (findFull(&unicode_case.lower_full, cp.?)) |to| {
            for (to) |c| try appendRune(t.alloc, &buf, c);
        } else {
            try appendRune(t.alloc, &buf, findPair(&unicode_case.lower, cp.?) orelse cp.?);
        }
        i += n;
    }
    ret.* = try t.heap.init_str(buf.items);
    return RetOk;
}

fn appendRune(alloc: std.mem.Allocator, buf: *std.ArrayList(u8), c: u32) !void {
    var tmp: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(@intCast(c), &tmp) catch unreachable;
    try buf.appendSlice(alloc, tmp[0..n]);
}

/// Returns the mapping of `cp` in a sorted table of `{ from, to }`, or null.
fn findPair(table: []const [2]u32, cp: u32) ?u32 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (table[mid][0] < cp) {
            lo = mid + 1;
        } else if (table[mid][0] > cp) {
            hi = mid;
        } else return table[mid][1];
    }
    return null;
}

/// Returns the code points that `cp` maps to in a sorted table of `{ from, to... }`, or null.
fn findFull(table: []const [4]u32, cp: u32) ?[]const u32 {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (table[mid][0] < cp) {
            lo = mid + 1;
        } else if (table[mid][0] > cp) {
            hi = mid;
        } else {
            const row = &table[mid];
            var len: usize = 1;
            while (len < 4 and row[len] != 0) len += 1;
            return row[1..len];
        }
    }
    return null;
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

/// The condition of Final_Sigma on the text `s` before the sigma: whether the last code point of `s` that is
/// not case-ignorable is a cased one.
fn casedBefore(s: []const u8) bool {
    var end = s.len;
    while (end > 0) {
        var start = end - 1;
        while (start > 0 and end - start < 4 and s[start] & 0xc0 == 0x80) start -= 1;
        // A byte that is not part of a valid sequence (`\xff`, a lone continuation byte) is neither cased nor
        // case-ignorable, as in the forward pass of `lower`.
        const n = std.unicode.utf8ByteSequenceLength(s[start]) catch return false;
        if (n != end - start) return false;
        const cp = std.unicode.utf8Decode(s[start..end]) catch return false;
        if (!inRanges(&unicode_case.case_ignorable, cp)) return inRanges(&unicode_case.cased, cp);
        end = start;
    }
    return false;
}

/// The condition of Final_Sigma on the text `s` after the sigma: whether the first code point of `s` that is not
/// case-ignorable is a cased one. The sigma is final only when this is false and `casedBefore` is true.
fn casedAfter(s: []const u8) bool {
    var i: usize = 0;
    while (i < s.len) {
        const n: usize = std.unicode.utf8ByteSequenceLength(s[i]) catch return false;
        if (i + n > s.len) return false;
        const cp = std.unicode.utf8Decode(s[i..i + n]) catch return false;
        if (!inRanges(&unicode_case.case_ignorable, cp)) return inRanges(&unicode_case.cased, cp);
        i += n;
    }
    return false;
}

pub fn less(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(bool);
    const str = t.param(cy.heap.Str);
    defer t.heap.destructStr(&str);
    const right = t.param(cy.heap.Str);
    defer t.heap.destructStr(&right);
    ret.* = std.mem.lessThan(u8, str.slice(), right.slice());
    return RetOk;
}

pub fn order(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(i64);
    const a = t.param(*cy.heap.Str);
    const b = t.param(*cy.heap.Str);
    ret.* = switch (std.mem.order(u8, a.slice(), b.slice())) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
    return RetOk;
}

pub fn lenFn(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(i64);
    const str = t.param(*cy.heap.Str);
    ret.* = str.len();
    return RetOk;
}

pub fn count(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(i64);
    const str = t.param(*cy.heap.Str);
    if (str.ascii()) {
        ret.* = str.len();
    } else {
        ret.* = @intCast(cy.string.countRunes(str.slice()));
    }
    return RetOk;
}

pub fn seek_pos(t: *cy.Thread) anyerror!Ret {
    const ret = t.ret(i64);
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const idx = t.param(i64);
    // A string has at most as many runes as bytes. The rune index one past the last rune is valid and gives the
    // length, for the end of a slice.
    if (idx < 0 or idx > str.len) {
        return t.ret_panic_fmt("The rune index {} is out of bounds.", &.{cy.fmt.v(idx)});
    }
    if (obj.ascii()) {
        ret.* = idx;
        return RetOk;
    } else {
        const uidx: usize = @intCast(idx);
        var bad_byte: bool = undefined;
        const start = string.ustringSeekByRuneIndex(str, 0, 0, uidx, &bad_byte) catch {
            return t.ret_panic_fmt("The rune index {} is out of bounds.", &.{cy.fmt.v(idx)});
        };
        ret.* = @intCast(start);
        return RetOk;
    }
}

pub fn rune_at(t: *cy.Thread) anyerror!Ret {
    const ret = t.ret(u32);

    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const idx = t.param(i64);
    if (idx < 0 or idx >= str.len) {
        return t.ret_panic("Out of bounds.");
    }
    if (obj.ascii()) {
        ret.* = @intCast(str[@intCast(idx)]);
        return RetOk;
    } else {
        const uidx: usize = @intCast(idx);
        const rune_len = std.unicode.utf8ByteSequenceLength(str[uidx]) catch {
            ret.* = @intCast(std.unicode.replacement_character);
            return RetOk;
        };
        if (uidx + rune_len > str.len) {
            ret.* = @intCast(std.unicode.replacement_character);
            return RetOk;
        }
        const rune = stdx.utf8Decode(str[uidx..uidx+rune_len]) catch {
            ret.* = @intCast(std.unicode.replacement_character);
            return RetOk;
        };
        ret.* = @intCast(rune);
        return RetOk;
    }
}

pub fn runeStrAt(t: *cy.Thread) anyerror!Ret {
    const ret = t.ret(cy.heap.Str);
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();
    const idx = t.param(i64);

    if (idx < 0 or idx >= str.len) {
        return t.ret_panic("Out of bounds.");
    }
    const uidx: usize = @intCast(idx);
    if (obj.ascii()) {
        // TODO: return slice.
        ret.* = try t.heap.init_astr(str[uidx..uidx + 1]);
        return RetOk;
    } else {
        var bad_byte: bool = undefined;
        const slice = string.runeSliceAt(str, uidx, &bad_byte);

        if (slice.len == 1 and !bad_byte) {
            // TODO: If single ascii runes are interned by default,
            //       it's better to fetch that instead to reduce dependency on parent.
            _ = try t.heap.copy_str(obj.*);
            ret.* = try t.heap.init_astr_slice(slice, obj.buf);
            return RetOk;
        } else {
            _ = try t.heap.copy_str(obj.*);
            ret.* = try t.heap.init_ustr_slice(slice, obj.buf);
            return RetOk;
        }
    }
}

pub fn stringReplace(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.heap.Str);
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();

    const needle = t.param(cy.heap.Str);
    defer t.heap.destructStr(&needle);

    const replace = t.param(cy.heap.Str);
    defer t.heap.destructStr(&replace);

    if (obj.ascii()) {
        if (try astringReplace(t, str, needle, replace)) |val| {
            ret.* = val;
            return RetOk;
        } else {
            ret.* = try t.heap.copy_str(obj.*);
            return RetOk;
        }
    } else {
        if (try ustringReplace(t, str, needle, replace)) |val| {
            ret.* = val;
            return RetOk;
        } else {
            ret.* = try t.heap.copy_str(obj.*);
            return RetOk;
        }
    }
}

fn astringReplace(t: *cy.Thread, str: []const u8, needlev: cy.heap.Str, replacev: cy.heap.Str) !?cy.heap.Str {
    const needle = needlev.slice();
    const replacement = replacev.slice();

    var idxes: std.ArrayList(usize) = .empty;
    defer idxes.deinit(t.alloc);
    const newLen = try string.prepReplacement(t.alloc, str, needle, replacement, &idxes);
    if (idxes.items.len > 0) {
        if (replacev.ascii()) {
            const new = try t.heap.init_astr_undef(newLen);
            const newBuf = new.mutSlice();
            string.replaceAtIdxes(newBuf, str, needle.len, replacement, idxes.items);
            return new;
        } else {
            const new = try t.heap.init_ustr_undef(newLen);
            const newBuf = new.mutSlice();
            string.replaceAtIdxes(newBuf, str, needle.len, replacement, idxes.items);
            return new;
        }
    } else {
        return null;
    }
}

fn ustringReplace(t: *cy.Thread, str: []const u8, needlev: cy.heap.Str, replacev: cy.heap.Str) !?cy.heap.Str {
    const needle = needlev.slice();
    const replacement = replacev.slice();

    var idxes: std.ArrayList(usize) = .empty;
    defer idxes.deinit(t.alloc);
    const newLen = try string.prepReplacement(t.alloc, str, needle, replacement, &idxes);
    if (idxes.items.len > 0) {
        const new = try t.heap.init_ustr_undef(newLen);
        const newBuf = new.mutSlice();
        cy.string.replaceAtIdxes(newBuf, str, needle.len, replacement, idxes.items);
        return new;
    } else {
        return null;
    }
}

pub fn repeat(t: *cy.Thread) !Ret {
    const ret = t.ret(cy.heap.Str);
    const obj = t.param(*cy.heap.Str);
    const str = obj.slice();

    const n = t.param(i64);
    if (n < 0) {
        return t.ret_panic("Invalid argument.");
    }

    // The copy loop below counts in `u32`.
    const len64 = std.math.mul(u64, @intCast(n), str.len) catch return t.ret_panic("Invalid argument.");
    if (n > std.math.maxInt(u32) or len64 > std.math.maxInt(u32)) {
        return t.ret_panic("Invalid argument.");
    }
    const un: u32 = @intCast(n);
    const len: usize = @intCast(len64);
    if (un > 1 and len > 0) {
        var new: cy.heap.Str = undefined;
        var buf: []u8 = undefined;
        if (obj.ascii()) {
            new = try t.heap.init_astr_undef(len);
            buf = new.mutSlice();
        } else {
            new = try t.heap.init_ustr_undef(len);
            buf = new.mutSlice();
        }
        // This is already quite fast since it has good cache locality.
        // Might be faster if the front of the buffer up to a certain size was used to memcpy instead of just 1 `str`.
        var i: u32 = 0;
        var dst: u32 = 0;
        while (i < un) : (i += 1) {
            @memcpy(buf[dst..dst + str.len], str);
            dst += @intCast(str.len);
        }

        ret.* = new;
        return RetOk;
    } else {
        if (un == 0) {
            ret.* = try t.heap.init_empty_str();
            return RetOk;
        } else {
            ret.* = try t.heap.copy_str(obj.*);
            return RetOk;
        }
    }
}

fn uniTable(comptime name: []const u8) u16 {
    for (uni.names) |n| {
        if (std.mem.eql(u8, n.name, name)) return n.table;
    }
    @compileError("no Unicode table " ++ name);
}

/// The Unicode tables of `r.is_letter()` and the other tests of a rune. The index is the class number that core.cy
/// passes: letter (L), digit (Nd), number (N), space (White_Space), upper (Lu), lower (Ll), punctuation (P).
const rune_tables = [_]u16{
    uniTable("l"), uniTable("nd"), uniTable("n"), uni.space, uniTable("lu"), uniTable("ll"), uniTable("p"),
};

/// `r.is_letter()` and the other tests of a rune: whether the code point is in the Unicode table of the class `id`
/// (`rune_tables`). The tables are those of `regex`.
pub fn runeIn(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(bool);
    const cp = t.param(i64);
    const id = t.param(i64);
    if (cp < 0 or cp > 0x10FFFF) {
        ret.* = false;
        return RetOk;
    }
    const table = uni.tables[rune_tables[@intCast(@min(@max(id, 0), rune_tables.len - 1))]];
    const c: u32 = @intCast(cp);
    var lo: usize = 0;
    var hi: usize = table.len;
    ret.* = false;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const r = table[mid];
        if (c < r[0]) {
            hi = mid;
        } else if (c > r[1]) {
            lo = mid + 1;
        } else {
            ret.* = true;
            break;
        }
    }
    return RetOk;
}

/// `r.upper()` and `r.lower()`: the simple case mapping of a rune, one rune to one (`ß` stays `ß`).
pub fn runeCase(t: *cy.Thread) callconv(.c) Ret {
    const ret = t.ret(i64);
    const cp = t.param(i64);
    const to_upper = t.param(bool);
    if (cp < 0 or cp > 0x10FFFF) {
        ret.* = cp;
        return RetOk;
    }
    const table: []const [2]u32 = if (to_upper) &unicode_case.upper else &unicode_case.lower;
    ret.* = findPair(table, @intCast(cp)) orelse cp;
    return RetOk;
}
