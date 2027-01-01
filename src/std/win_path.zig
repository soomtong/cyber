//! Paths for the Windows calls that take one, as `pathToUtf16Le` in `os.windows.cy` makes them: a path that is 248
//! units or more when it is absolute (the limit of `CreateDirectoryW`, under the 260 of `MAX_PATH`) is made absolute
//! and gets the `\\?\` prefix, which the calls take up to 32767 units, as Go and Rust do.

const std = @import("std");

extern "kernel32" fn GetFullPathNameW(name: [*:0]const u16, len: u32, buf: ?[*]u16, file_part: ?*?[*:0]u16) callconv(.winapi) u32;

/// `path` in UTF-16LE with a NUL at the end, for a Windows call. A path that is 248 units or more when it is absolute,
/// or any path when `always` is true, is made absolute with `GetFullPathNameW` and gets `\\?\` (`\\?\UNC\` for a
/// share). Another path goes as it is, and so does one that has such a prefix already or that `GetFullPathNameW`
/// refuses: the call that takes it then gives the error. Free the result with `alloc`.
pub fn prefixedW(alloc: std.mem.Allocator, path: []const u8, always: bool) error{ OutOfMemory, InvalidWtf8 }![:0]u16 {
    const w = try std.unicode.wtf8ToWtf16LeAllocZ(alloc, path);
    errdefer alloc.free(w);
    if (hasDevicePrefix(w) or (!always and w.len < 248 and isAbsolute(w))) return w;
    // A relative path can be short while the directory it is in is long.
    const size = GetFullPathNameW(w.ptr, 0, null, null);
    if (size == 0) return w;
    const full = try alloc.alloc(u16, size);
    defer alloc.free(full);
    const n = GetFullPathNameW(w.ptr, size, full.ptr, null);
    // A failure, or the current directory changed between the two calls.
    if (n == 0 or n >= size or (!always and n < 248)) return w;
    const abs = full[0..n];
    const bs: u16 = '\\';
    const res = if (hasDevicePrefix(abs))
        // `//?/C:/...` comes back as `\\?\C:\...`, which Windows takes.
        try alloc.dupeSentinel(u16, abs, 0)
    else if (n >= 2 and abs[0] == bs and abs[1] == bs)
        // `\\server\share\...` becomes `\\?\UNC\server\share\...`.
        try concatZ(alloc, std.unicode.utf8ToUtf16LeStringLiteral("\\\\?\\UNC"), abs[1..])
    else if (n >= 3 and abs[1] == ':' and abs[2] == bs)
        try concatZ(alloc, std.unicode.utf8ToUtf16LeStringLiteral("\\\\?\\"), abs)
    else
        return w;
    alloc.free(w);
    return res;
}

/// Whether `p` is `C:\...` or `\\server\...`, with `/` or `\`, which Windows does not join to the current directory.
fn isAbsolute(p: []const u16) bool {
    if (p.len < 2) return false;
    if (p[1] == ':') return p.len >= 3 and isSep(p[2]);
    return isSep(p[0]) and isSep(p[1]);
}

fn isSep(c: u16) bool {
    return c == '\\' or c == '/';
}

/// Whether `p` starts with `\\?\`, `\??\` or `\\.\`, which Windows does not change.
fn hasDevicePrefix(p: []const u16) bool {
    if (p.len < 4 or p[0] != '\\' or p[3] != '\\') return false;
    return (p[1] == '\\' and (p[2] == '?' or p[2] == '.')) or (p[1] == '?' and p[2] == '?');
}

fn concatZ(alloc: std.mem.Allocator, a: []const u16, b: []const u16) error{OutOfMemory}![:0]u16 {
    const out = try alloc.allocSentinel(u16, a.len + b.len, 0);
    @memcpy(out[0..a.len], a);
    @memcpy(out[a.len..], b);
    return out;
}
