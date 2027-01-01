const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const fmt = @import("../fmt.zig");
const bindings = @import("../builtins/bindings.zig");
const log = cy.log.scoped(.testmod);

const Src = @embedFile("test.cy");

const time_mod = @import("time.zig");
const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct{[]const u8, C.BindFunc}{
    .{ "env_", zErrFunc(env) },
    .{ "mono_ns_", zErrFunc(time_mod.monoNs) },
    .{ "exit_", zErrFunc(exit) },
    .{ "is_main_thread_", zErrFunc(isMainThread) },
};

/// `fn is_main_thread_() -> bool`: whether this is the main thread of the VM, not one of `spawn`.
fn isMainThread(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    ret.* = t == t.c.vm.main_thread;
    return C.RetOk;
}

/// `fn exit_(status int) -> never`: ends the process of `cyber test` after a file failed, without the report of a
/// panic, which would say only that cases failed. Called only when `cyber test` runs the file in a process of its own.
fn exit(t: *cy.Thread) anyerror!C.Ret {
    const status = t.param(i64);
    std.process.exit(@intCast(std.math.clamp(status, 0, 255)));
}

/// `fn env_(name str) -> str`: the environment variable `name`, or `''`. The runner reads its options from the
/// environment that `cyber test` sets, since a module of the library has no command line.
fn env(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const name = t.param(cy.heap.Str);
    const val = stdx.getEnvVarOwned(t.alloc, name.slice()) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            ret.* = try t.heap.init_str("");
            return C.RetOk;
        },
    };
    defer t.alloc.free(val);
    ret.* = try t.heap.init_str(val);
    return C.RetOk;
}

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_test", .linkage = .strong });
}