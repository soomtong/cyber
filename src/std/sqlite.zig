//! Binds the `sqlite` module to SQLite, built from the amalgamation in `lib/sqlite` (`build.zig`). The functions here
//! open and close a database and run one call of SQL. A call returns its rows and its outcome as one `[]byte` that
//! `sqlite.cy` reads, so that the C API stays here and the types stay in Cyber.
//!
//! The arguments of a statement come as bytes too: for each, a tag and its value (see `Tag`). A `?` takes the next
//! argument, and `$1`, `?1` take the argument by number.
//!
//! A wasm build has no SQLite: `_open` returns 0 and `sqlite.cy` reports it.

const std = @import("std");
const builtin = @import("builtin");
const C = @import("../capi.zig");
const cli = @import("../cli.zig");
const zErrFunc = cli.zErrFunc;

pub const Src = @embedFile("sqlite.cy");

/// Whether this build has SQLite. `build.zig` leaves it out of wasm.
pub const enabled = !builtin.target.cpu.arch.isWasm();

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    C.mod_std(mod.?);
    for (funcs) |e| {
        C.mod_add_func(mod.?, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "_open", zErrFunc(open) },
    .{ "_close", zErrFunc(close) },
    .{ "_guard", zErrFunc(guard) },
    .{ "_unguard", zErrFunc(unguard) },
    .{ "_errcode", zErrFunc(errcode) },
    .{ "_errmsg", zErrFunc(errmsg) },
    .{ "_run", zErrFunc(run) },
    .{ "_version", zErrFunc(version) },
};

const Db = opaque {};
const Stmt = opaque {};

const sq = if (enabled) struct {
    extern fn sqlite3_open_v2(filename: [*:0]const u8, db: *?*Db, flags: c_int, vfs: ?[*:0]const u8) c_int;
    extern fn sqlite3_close_v2(db: ?*Db) c_int;
    extern fn sqlite3_busy_timeout(db: *Db, ms: c_int) c_int;
    extern fn sqlite3_extended_result_codes(db: *Db, onoff: c_int) c_int;
    extern fn sqlite3_errmsg(db: *Db) [*:0]const u8;
    extern fn sqlite3_extended_errcode(db: *Db) c_int;
    extern fn sqlite3_errstr(code: c_int) [*:0]const u8;
    extern fn sqlite3_error_offset(db: *Db) c_int;
    extern fn sqlite3_prepare_v2(db: *Db, sql: [*]const u8, n: c_int, stmt: *?*Stmt, tail: *?[*]const u8) c_int;
    extern fn sqlite3_step(stmt: *Stmt) c_int;
    extern fn sqlite3_finalize(stmt: ?*Stmt) c_int;
    extern fn sqlite3_column_count(stmt: *Stmt) c_int;
    extern fn sqlite3_column_name(stmt: *Stmt, i: c_int) ?[*:0]const u8;
    extern fn sqlite3_column_type(stmt: *Stmt, i: c_int) c_int;
    extern fn sqlite3_column_int64(stmt: *Stmt, i: c_int) i64;
    extern fn sqlite3_column_double(stmt: *Stmt, i: c_int) f64;
    extern fn sqlite3_column_blob(stmt: *Stmt, i: c_int) ?[*]const u8;
    extern fn sqlite3_column_text(stmt: *Stmt, i: c_int) ?[*]const u8;
    extern fn sqlite3_column_bytes(stmt: *Stmt, i: c_int) c_int;
    extern fn sqlite3_bind_parameter_count(stmt: *Stmt) c_int;
    extern fn sqlite3_bind_parameter_name(stmt: *Stmt, i: c_int) ?[*:0]const u8;
    extern fn sqlite3_bind_null(stmt: *Stmt, i: c_int) c_int;
    extern fn sqlite3_bind_int64(stmt: *Stmt, i: c_int, v: i64) c_int;
    extern fn sqlite3_bind_double(stmt: *Stmt, i: c_int, v: f64) c_int;
    extern fn sqlite3_bind_text64(stmt: *Stmt, i: c_int, v: [*]const u8, n: u64, d: isize, enc: u8) c_int;
    extern fn sqlite3_bind_blob64(stmt: *Stmt, i: c_int, v: ?*const anyopaque, n: u64, d: isize) c_int;
    extern fn sqlite3_total_changes64(db: *Db) i64;
    extern fn sqlite3_last_insert_rowid(db: *Db) i64;
    extern fn sqlite3_get_autocommit(db: *Db) c_int;
    extern fn sqlite3_libversion() [*:0]const u8;
} else struct {};

const SQLITE_OK = 0;
const SQLITE_ROW = 100;
const SQLITE_DONE = 101;
const SQLITE_NOMEM = 7;
const SQLITE_RANGE = 25;
const SQLITE_MISUSE = 21;
const SQLITE_INTEGER = 1;
const SQLITE_FLOAT = 2;
const SQLITE_TEXT = 3;
const SQLITE_BLOB = 4;
/// `SQLITE_TRANSIENT`: SQLite copies the value before the bind returns.
const SQLITE_TRANSIENT: isize = -1;
const SQLITE_UTF8: u8 = 1;

/// The tag of an argument or a cell, mirrored by `sqlite.cy`.
const Tag = enum(u8) { null = 0, int = 1, float = 2, text = 3, blob = 4 };

fn handle(h: i64) ?*Db {
    if (h == 0) return null;
    return @ptrFromInt(@as(usize, @intCast(h)));
}

/// `fn _open(path str, flags int, busy_ms int) -> int`: a handle, also when the open failed (`_errcode` tells), or 0
/// when there is no memory or no SQLite.
fn open(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const path = C.str_bytes(C.thread_str(t));
    const flags = C.thread_int(t);
    const busy_ms = C.thread_int(t);
    ret.* = 0;
    if (!enabled) return C.RetOk;
    const alloc = C.thread_allocator(t);
    const pathz = try alloc.dupeSentinel(u8, path, 0);
    defer alloc.free(pathz);
    var db: ?*Db = null;
    _ = sq.sqlite3_open_v2(pathz, &db, @intCast(flags), null);
    const d = db orelse return C.RetOk;
    _ = sq.sqlite3_extended_result_codes(d, 1);
    _ = sq.sqlite3_busy_timeout(d, @intCast(std.math.clamp(busy_ms, 0, std.math.maxInt(c_int))));
    ret.* = @intCast(@intFromPtr(d));
    return C.RetOk;
}

/// `fn _close(db int)`.
fn close(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const h = C.thread_int(t);
    if (enabled) _ = sq.sqlite3_close_v2(handle(h));
    return C.RetOk;
}

fn cleanup(ctx: ?*anyopaque) callconv(.c) void {
    if (enabled) _ = sq.sqlite3_close_v2(@ptrCast(ctx));
}

/// `fn _guard(db int) -> int`: a cleanup that closes the database when the `Conn` is swept without `@deinit`, such
/// as in a panic. `_unguard` forgets it.
fn guard(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const h = C.thread_int(t);
    ret.* = 0;
    if (handle(h)) |d| {
        ret.* = @bitCast(C.thread_add_cleanup(t, cleanup, d));
    }
    return C.RetOk;
}

/// `fn _unguard(id int)`.
fn unguard(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const id = C.thread_int(t);
    if (id != 0) C.vm_remove_cleanup(C.thread_vm(t), @bitCast(id));
    return C.RetOk;
}

/// `fn _errcode(db int) -> int`: the extended result code of the last call.
fn errcode(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const h = C.thread_int(t);
    ret.* = SQLITE_NOMEM;
    if (enabled) {
        if (handle(h)) |d| ret.* = sq.sqlite3_extended_errcode(d);
    }
    return C.RetOk;
}

/// `fn _errmsg(db int) -> str`.
fn errmsg(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.str);
    const h = C.thread_int(t);
    var msg: []const u8 = "out of memory";
    if (enabled) {
        if (handle(h)) |d| msg = std.mem.span(sq.sqlite3_errmsg(d));
    }
    ret.* = C.str_init(t, msg);
    return C.RetOk;
}

/// `fn _version() -> str`: the version of SQLite, such as `3.55.0`, or `''` without it.
fn version(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.str);
    ret.* = C.str_init(t, if (enabled) std.mem.span(sq.sqlite3_libversion()) else "");
    return C.RetOk;
}

/// The outcome of `_run`, read by `sqlite.cy`:
/// - `0`, then the changes (i64), the last row id (i64), whether no transaction is open (byte), the number of columns
///   (u32), each name (u32 length and bytes), then the cells row by row: a tag and the value (i64, f64 bits, or a u32
///   length and the bytes).
/// - `1`, then the extended code (i64), the offset in the SQL of the error or -1 (i64), and the message.
const Out = struct {
    buf: std.ArrayList(u8) = .empty,
    alloc: std.mem.Allocator,

    fn byte(self: *Out, b: u8) !void {
        try self.buf.append(self.alloc, b);
    }
    fn int(self: *Out, v: i64) !void {
        var w: [8]u8 = undefined;
        std.mem.writeInt(i64, &w, v, .little);
        try self.buf.appendSlice(self.alloc, &w);
    }
    fn bytes(self: *Out, b: []const u8) !void {
        if (b.len > std.math.maxInt(u32)) return error.OutOfMemory;
        var w: [4]u8 = undefined;
        std.mem.writeInt(u32, &w, @intCast(b.len), .little);
        try self.buf.appendSlice(self.alloc, &w);
        try self.buf.appendSlice(self.alloc, b);
    }
};

const Fail = struct {
    code: c_int,
    offset: i64 = -1,
    msg: ?[]const u8 = null,
};

/// The arguments, read from the bytes of `sqlite.cy`.
const Arg = union(Tag) {
    null,
    int: i64,
    float: f64,
    text: []const u8,
    blob: []const u8,
};

fn readArgs(alloc: std.mem.Allocator, data: []const u8) ![]Arg {
    var list: std.ArrayList(Arg) = .empty;
    errdefer list.deinit(alloc);
    var i: usize = 0;
    while (i < data.len) {
        const tag: Tag = @enumFromInt(data[i]);
        i += 1;
        switch (tag) {
            .null => try list.append(alloc, .null),
            .int, .float => {
                const v = std.mem.readInt(i64, data[i..][0..8], .little);
                i += 8;
                try list.append(alloc, if (tag == .int) .{ .int = v } else .{ .float = @bitCast(v) });
            },
            .text, .blob => {
                const n = std.mem.readInt(u32, data[i..][0..4], .little);
                i += 4;
                const b = data[i .. i + n];
                i += n;
                try list.append(alloc, if (tag == .text) .{ .text = b } else .{ .blob = b });
            },
        }
    }
    return list.toOwnedSlice(alloc);
}

/// The argument number that a placeholder names: `$1` or `?1` give 1. `null` for another name, such as `:x`.
fn placeholderNumber(name: []const u8) ?usize {
    if (name.len < 2 or (name[0] != '$' and name[0] != '?')) return null;
    return std.fmt.parseInt(usize, name[1..], 10) catch null;
}

fn bindArgs(d: *Db, st: *Stmt, args: []const Arg, used: []bool) !?Fail {
    _ = d;
    const n: usize = @intCast(sq.sqlite3_bind_parameter_count(st));
    var next: usize = 0;
    var i: usize = 1;
    while (i <= n) : (i += 1) {
        var at: usize = undefined;
        if (sq.sqlite3_bind_parameter_name(st, @intCast(i))) |namez| {
            const name = std.mem.span(namez);
            at = (placeholderNumber(name) orelse
                return .{ .code = SQLITE_RANGE, .msg = "A placeholder has a name: use `?` or `$1`, `$2`, ..." }) - 1;
        } else {
            at = next;
            next += 1;
        }
        if (at >= args.len) return .{ .code = SQLITE_RANGE, .msg = "The statement has more placeholders than arguments." };
        used[at] = true;
        const rc = switch (args[at]) {
            .null => sq.sqlite3_bind_null(st, @intCast(i)),
            .int => |v| sq.sqlite3_bind_int64(st, @intCast(i), v),
            .float => |v| sq.sqlite3_bind_double(st, @intCast(i), v),
            .text => |v| sq.sqlite3_bind_text64(st, @intCast(i), v.ptr, v.len, SQLITE_TRANSIENT, SQLITE_UTF8),
            .blob => |v| sq.sqlite3_bind_blob64(st, @intCast(i), if (v.len == 0) "" else v.ptr, v.len, SQLITE_TRANSIENT),
        };
        if (rc != SQLITE_OK) return .{ .code = rc };
    }
    return null;
}

/// Writes the names of the columns of `st` and returns their number.
fn writeNames(out: *Out, st: *Stmt) !usize {
    const n: usize = @intCast(sq.sqlite3_column_count(st));
    var w: [4]u8 = undefined;
    std.mem.writeInt(u32, &w, @intCast(n), .little);
    try out.buf.appendSlice(out.alloc, &w);
    for (0..n) |i| {
        const name = if (sq.sqlite3_column_name(st, @intCast(i))) |z| std.mem.span(z) else "";
        try out.bytes(name);
    }
    return n;
}

fn writeRow(out: *Out, st: *Stmt, ncols: usize) !void {
    for (0..ncols) |i| {
        const col: c_int = @intCast(i);
        switch (sq.sqlite3_column_type(st, col)) {
            SQLITE_INTEGER => {
                try out.byte(@intFromEnum(Tag.int));
                try out.int(sq.sqlite3_column_int64(st, col));
            },
            SQLITE_FLOAT => {
                try out.byte(@intFromEnum(Tag.float));
                try out.int(@bitCast(sq.sqlite3_column_double(st, col)));
            },
            SQLITE_TEXT => {
                const p = sq.sqlite3_column_text(st, col);
                const len: usize = @intCast(sq.sqlite3_column_bytes(st, col));
                try out.byte(@intFromEnum(Tag.text));
                try out.bytes(if (p) |q| q[0..len] else "");
            },
            SQLITE_BLOB => {
                const p = sq.sqlite3_column_blob(st, col);
                const len: usize = @intCast(sq.sqlite3_column_bytes(st, col));
                try out.byte(@intFromEnum(Tag.blob));
                try out.bytes(if (p) |q| q[0..len] else "");
            },
            else => try out.byte(@intFromEnum(Tag.null)),
        }
    }
}

/// How `_run` runs its SQL, mirrored by `sqlite.cy`.
const Mode = enum(i64) {
    /// Each statement of the SQL, without arguments and rows, as `exec(sql)`.
    many = 0,
    /// One statement, without its rows, as `exec(sql, args)`.
    one = 1,
    /// One statement and its rows, as `query`.
    rows = 2,
};

/// Runs `sql` as `mode` says. `rows` gets the names of the columns and the rows when the mode keeps them.
fn runSql(d: *Db, sql: []const u8, args: []const Arg, mode: Mode, rows: *Out) !?Fail {
    const many = mode == .many;
    const used = try rows.alloc.alloc(bool, args.len);
    defer rows.alloc.free(used);
    @memset(used, false);

    var rest = sql;
    var first = true;
    var names_done = false;
    while (true) {
        var st_opt: ?*Stmt = null;
        var tail: ?[*]const u8 = null;
        if (rest.len > std.math.maxInt(c_int)) return .{ .code = SQLITE_RANGE, .msg = "The SQL is too long." };
        const rc = sq.sqlite3_prepare_v2(d, rest.ptr, @intCast(rest.len), &st_opt, &tail);
        if (rc != SQLITE_OK) {
            const off = sq.sqlite3_error_offset(d);
            return .{ .code = sq.sqlite3_extended_errcode(d), .offset = if (off >= 0) off + @as(i64, @intCast(sql.len - rest.len)) else -1 };
        }
        const consumed = if (tail) |p| @intFromPtr(p) - @intFromPtr(rest.ptr) else rest.len;
        rest = rest[consumed..];
        // Only white space or a comment was left.
        const st = st_opt orelse break;
        defer _ = sq.sqlite3_finalize(st);
        if (!first and !many) {
            return .{ .code = SQLITE_MISUSE, .msg = "A statement with arguments or rows must be one statement: run the others with `exec`." };
        }
        first = false;
        if (try bindArgs(d, st, args, used)) |f| return f;
        const ncols = if (mode == .rows) try writeNames(rows, st) else 0;
        names_done = true;
        while (true) {
            const s = sq.sqlite3_step(st);
            if (s == SQLITE_ROW) {
                if (mode == .rows) try writeRow(rows, st, ncols);
                continue;
            }
            if (s == SQLITE_DONE) break;
            return .{ .code = sq.sqlite3_extended_errcode(d) };
        }
        if (rest.len == 0) break;
    }
    if (!names_done and !many) {
        // No statement at all, such as an empty string.
        return .{ .code = SQLITE_MISUSE, .msg = "The SQL has no statement." };
    }
    for (used) |u| {
        if (!u) return .{ .code = SQLITE_RANGE, .msg = "The statement has fewer placeholders than arguments." };
    }
    return null;
}

/// `fn _run(db int, sql str, args [&const]byte, mode int) -> []byte`. See `Out` and `Mode`.
fn run(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.Slice);
    const h = C.thread_int(t);
    const sql = C.str_bytes(C.thread_str(t));
    const span = C.thread_span(t);
    const mode = std.enums.fromInt(Mode, C.thread_int(t)) orelse .rows;
    const alloc = C.thread_allocator(t);

    var out: Out = .{ .alloc = alloc };
    defer out.buf.deinit(alloc);
    if (!enabled) return C.thread_ret_panic(t, "This build of Cyber has no SQLite.");
    const d = handle(h) orelse return C.thread_ret_panic(t, "The SQLite connection is closed.");

    const data: []const u8 = if (span.len == 0) "" else @as([*]const u8, @ptrCast(span.ptr))[0..@intCast(span.len)];
    const args = try readArgs(alloc, data);
    defer alloc.free(args);

    var rows: Out = .{ .alloc = alloc };
    defer rows.buf.deinit(alloc);
    const before = sq.sqlite3_total_changes64(d);
    const fail = try runSql(d, sql, args, mode, &rows);
    if (fail) |f| {
        try out.byte(1);
        try out.int(f.code);
        try out.int(f.offset);
        const msg = f.msg orelse if (f.code == SQLITE_RANGE or f.code == SQLITE_MISUSE)
            std.mem.span(sq.sqlite3_errstr(f.code))
        else
            std.mem.span(sq.sqlite3_errmsg(d));
        try out.bytes(msg);
    } else {
        try out.byte(0);
        try out.int(sq.sqlite3_total_changes64(d) - before);
        try out.int(sq.sqlite3_last_insert_rowid(d));
        try out.byte(if (sq.sqlite3_get_autocommit(d) != 0) 1 else 0);
        if (mode == .rows) {
            try out.buf.appendSlice(alloc, rows.buf.items);
        } else {
            try out.buf.appendSlice(alloc, &.{ 0, 0, 0, 0 });
        }
    }
    const res = C.slice_init(t, out.buf.items.len, 1);
    if (out.buf.items.len > 0) @memcpy(C.slice_items(res, u8), out.buf.items);
    ret.* = res;
    return C.RetOk;
}
