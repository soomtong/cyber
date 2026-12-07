const C = @import("../capi.zig");

const Src = @embedFile("url.cy");

/// `url` is written in Cyber only: it binds no functions.
pub fn bind(_: *C.VM, _: *C.Sym) callconv(.c) C.Bytes {
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_url", .linkage = .strong });
}
