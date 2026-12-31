//! Binds the `postgres` module. The client is all in `postgres.cy`; the module is marked standard so that it can fill
//! a struct of a row field by field, as `json` does.

const C = @import("../capi.zig");

pub const Src = @embedFile("postgres.cy");

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    C.mod_std(mod.?);
    return C.to_bytes(Src);
}
