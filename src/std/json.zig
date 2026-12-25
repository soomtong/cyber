const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const core = @import("../builtins/core.zig");

const Src = @embedFile("json.cy");

const funcs = [_]struct{[]const u8, C.BindFunc}{
    .{"scan_plain", core.cFunc(scanPlain)},
};

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

/// `scan_plain(s, from)`: the index of the first byte at or after `from` that ends a run of plain string bytes, that
/// is `"`, `\` or a control byte below 0x20, or `s.len()` when there is none.
fn scanPlain(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    const s = t.param(*cy.heap.Str).slice();
    const from = t.param(i64);
    // A negative `from` scans from the start instead of trapping in `@intCast`.
    var i: usize = if (from < 0) 0 else @intCast(from);
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '"' or c == '\\' or c < 0x20) break;
    }
    ret.* = @intCast(i);
    return C.RetOk;
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_json", .linkage = .strong });
}
