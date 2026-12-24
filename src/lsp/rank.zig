//! The order of a completion list. The client matches the names with what is typed and orders them by `sortText`,
//! which is the rank from here. A lower rank comes first.
//!
//! Two things decide. The first is what the place takes (`complete.Place`): a type after `x `, a local before a builtin
//! for an operand. The second is how often scripts use the name (`rank_uses.zig`, generated from `examples/`). At a type
//! and after a `.`, the names are all of one kind, and only the second tells them apart.
//! `src/tools/lsp_rank.py measure` tells how often the name that is wanted comes first.
//! See docs/decisions/project_flix_seven_questions.md, 2.3.

const std = @import("std");
const c = @import("../capi.zig");
const uses = @import("rank_uses.zig");
const Place = @import("complete.zig").Place;

const name_uses = std.StaticStringMap(u16).initComptime(uses.names);
const member_uses = std.StaticStringMap(u16).initComptime(uses.members);

/// The rank of `item` at `place`. `typed` is the part of the name before the cursor.
pub fn rank(place: Place, item: c.Item, typed: []const u8) u32 {
    const name = c.from_bytes(item.name);
    const count = (if (place == .member or place == .type_member) member_uses.get(name) else name_uses.get(name)) orelse 0;
    // Most uses of a module are calls (`time.now()`), which say nothing about its types.
    const counts = place != .type or item.kind != c.ItemModule;
    const weight = @max(floorOf(item), if (counts) count else 0);
    // A name that starts like what is typed is before one that differs in case.
    const case_differs = typed.len > 0 and (name.len == 0 or name[0] != typed[0]);
    return @as(u32, tierOf(place, item)) << 17 | @as(u32, std.math.maxInt(u16) - weight) << 1 | @intFromBool(case_differs);
}

/// The least weight of a name. The tables do not know the names that the source declares itself, which are more likely
/// than most builtins. A builtin that no script uses comes last: `core` has many that are not meant for scripts.
fn floorOf(item: c.Item) u16 {
    return switch (item.origin) {
        c.OriginLocal => 40 * uses.step,
        c.OriginMain, c.OriginModule => 20 * uses.step,
        else => 0,
    };
}

/// What the place takes, before the weight. Lower comes first.
fn tierOf(place: Place, item: c.Item) u8 {
    switch (place) {
        .type, .type_member => return switch (item.kind) {
            // `x File`, `x os.File`
            c.ItemType, c.ItemModule => 0,
            else => 1,
        },
        .value => return switch (item.origin) {
            c.OriginLocal => 0,
            c.OriginMain, c.OriginModule => 1,
            else => 2,
        },
        // A statement often starts with a call of a builtin (`print`), so the origin only counts through the weight.
        .stmt => return switch (item.kind) {
            c.ItemType, c.ItemConstant => 1,
            else => 0,
        },
        .member => return if (item.kind == c.ItemType) 1 else 0,
        .none, .use_ => return 0,
    }
}

fn testItem(name: []const u8, kind: c.ItemKind, origin: c.ItemOrigin) c.Item {
    return .{ .name = c.to_bytes(name), .detail = c.to_bytes(""), .kind = kind, .origin = origin };
}

test "The rank of a name depends on the place." {
    const t = std.testing;
    const local = testItem("size", c.ItemLocal, c.OriginLocal);
    const str = testItem("str", c.ItemType, c.OriginBuiltin);
    const unused = testItem("ScopeState", c.ItemType, c.OriginBuiltin);
    const own = testItem("Scene", c.ItemType, c.OriginMain);
    const print = testItem("print", c.ItemFunction, c.OriginBuiltin);
    const func = testItem("plan", c.ItemFunction, c.OriginMain);

    // A type: a common builtin, a type of the source, a builtin that scripts do not use, what is not a type.
    try t.expect(rank(.type, str, "s") < rank(.type, own, "s"));
    try t.expect(rank(.type, own, "s") < rank(.type, unused, "s"));
    try t.expect(rank(.type, unused, "s") < rank(.type, local, "s"));
    // An operand: a local, what the source declares, a builtin however common.
    try t.expect(rank(.value, local, "") < rank(.value, func, ""));
    try t.expect(rank(.value, func, "") < rank(.value, print, ""));
    // A statement: `print` before a function of the source.
    try t.expect(rank(.stmt, print, "p") < rank(.stmt, func, "p"));
    // The case of what is typed decides between names that are equal otherwise.
    const upper = testItem("Plan", c.ItemFunction, c.OriginMain);
    try t.expect(rank(.stmt, func, "p") < rank(.stmt, upper, "p"));
    try t.expect(rank(.stmt, upper, "P") < rank(.stmt, func, "P"));
    try t.expectEqual(rank(.stmt, func, ""), rank(.stmt, upper, ""));
    // A member of a module, where a type is taken.
    const now = testItem("now", c.ItemFunction, c.OriginModule);
    const duration = testItem("Duration", c.ItemType, c.OriginModule);
    try t.expect(rank(.type_member, duration, "") < rank(.type_member, now, ""));
    try t.expect(rank(.member, now, "") < rank(.member, duration, ""));
    // A member.
    const len = testItem("len", c.ItemMethod, c.OriginBuiltin);
    const last = testItem("lossy", c.ItemMethod, c.OriginBuiltin);
    try t.expect(rank(.member, len, "l") < rank(.member, last, "l"));
}
