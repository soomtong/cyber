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

const zErrFunc = cy.core.zErrFunc;
const is_wasm = builtin.target.cpu.arch.isWasm();

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "ansi_", zErrFunc(ansi) },
    .{ "size_", zErrFunc(size) },
};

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
