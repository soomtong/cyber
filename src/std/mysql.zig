//! Binds the `mysql` module. The client is all in `mysql.cy`; the module is marked standard so that it can fill a
//! struct of a row field by field, as `json` does.

const C = @import("../capi.zig");

pub const Src = @embedFile("mysql.cy");

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    C.mod_std(mod.?);
    return C.to_bytes(Src);
}
