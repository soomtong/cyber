//! Binds the `pool` module. It is all in `pool.cy`; the module is marked standard so that `get` can be marked
//! `#[runs_script]`, as the `get` of the client modules that use it is.

const C = @import("../capi.zig");

pub const Src = @embedFile("pool.cy");

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    C.mod_std(mod.?);
    return C.to_bytes(Src);
}
