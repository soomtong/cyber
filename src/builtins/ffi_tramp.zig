//! Prebuilt glue from the VM to an extern C function, so that `@initBindLib` (`c.zig`) does not start TinyCC for
//! the common signatures. Creating a TinyCC state and compiling with it took about 1 ms of every run that called a
//! libc function (`docs/decisions/project_startup_compile_cost.md`).
//!
//! The VM passes only the thread to a host function and writes the function's address into the call sites, so every
//! extern function needs a code address of its own. The addresses come from a fixed pool of small trampolines, each
//! with a slot. A slot keeps the address of the C function, how each argument is widened and the shape of the call.
//! The shape picks a typed call for the C ABI. Integers, pointers and `bool` go in general registers, widened to
//! 64 bits as their type says, which is what a C caller does for an `int` or a `short`. A `float` goes in a floating
//! point register.
//!
//! A slot is process wide and is never freed: the same function with the same signature takes the slot it had.
//! TinyCC still makes the glue for a signature outside the shapes (a struct by value, `f32`, more arguments) and when
//! the pool is full.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

/// How a value moves between a VM register and the C call.
const Ext = enum(u8) {
    /// `void` or `never`: nothing is returned.
    none,
    i8, i16, i32, i64,
    u8, u16, u32, u64,
    f64,
};

const Cls = enum { gp, f64 };

const Shape = struct {
    params: []const Cls,
    ret: Cls,
};

const max_params = 8;
/// The most parameters of a floating point shape. There is a shape for every mix of general and `float` parameters up
/// to this many.
const max_float_params = 3;

const shapes: []const Shape = blk: {
    var list: []const Shape = &.{};
    for (0..max_params + 1) |n| {
        const combos = if (n <= max_float_params) 1 << n else 1;
        for (0..combos) |mask| {
            var params: [n]Cls = undefined;
            for (0..n) |i| {
                params[i] = if ((mask >> i) & 1 == 1) .f64 else .gp;
            }
            const final = params;
            list = list ++ [_]Shape{.{ .params = &final, .ret = .gp }};
            if (n <= max_float_params) {
                list = list ++ [_]Shape{.{ .params = &final, .ret = .f64 }};
            }
        }
    }
    break :blk list;
};

fn shapeIndex(params: []const Ext, ret: Ext) ?u8 {
    const ret_cls: Cls = if (ret == .f64) .f64 else .gp;
    outer: for (shapes, 0..) |shape, i| {
        if (shape.ret != ret_cls or shape.params.len != params.len) continue;
        for (shape.params, params) |cls, ext| {
            const want: Cls = if (ext == .f64) .f64 else .gp;
            if (cls != want) continue :outer;
        }
        return @intCast(i);
    }
    return null;
}

const Slot = struct {
    ptr: *const anyopaque,
    shape: u8,
    nparams: u8,
    params: [max_params]Ext,
    ret: Ext,
    /// The byte size of the return type, for the VM's return register (`Thread.ret_sized`).
    ret_size: u8,
};

const pool_size = 256;
var slots: [pool_size]Slot = undefined;
var slot_count: usize = 0;
var slot_mutex: std.Io.Mutex = .init;

fn CallFn(comptime shape: Shape) type {
    var params: [shape.params.len]type = undefined;
    for (shape.params, 0..) |cls, i| {
        params[i] = if (cls == .f64) f64 else u64;
    }
    const attrs: [shape.params.len]std.builtin.Type.Fn.ParamAttributes = @splat(.{});
    return *const @Fn(&params, &attrs, if (shape.ret == .f64) f64 else u64, .{ .@"callconv" = .c });
}

fn ArgsTuple(comptime shape: Shape) type {
    var fields: [shape.params.len]type = undefined;
    for (shape.params, 0..) |cls, i| {
        fields[i] = if (cls == .f64) f64 else u64;
    }
    return @Tuple(&fields);
}

/// Widens a register's low bytes as the parameter's type says, like `*(T*)thread_param(...)` in the C glue.
fn widen(raw: u64, ext: Ext) u64 {
    return switch (ext) {
        .i8 => @bitCast(@as(i64, @as(i8, @truncate(@as(i64, @bitCast(raw)))))),
        .i16 => @bitCast(@as(i64, @as(i16, @truncate(@as(i64, @bitCast(raw)))))),
        .i32 => @bitCast(@as(i64, @as(i32, @truncate(@as(i64, @bitCast(raw)))))),
        .u8 => @as(u8, @truncate(raw)),
        .u16 => @as(u16, @truncate(raw)),
        .u32 => @as(u32, @truncate(raw)),
        .i64, .u64, .f64, .none => raw,
    };
}

fn callShape(comptime shape: Shape, slot: *const Slot, regs: [*]const u64) u64 {
    var args: ArgsTuple(shape) = undefined;
    inline for (shape.params, 0..) |cls, i| {
        if (cls == .f64) {
            args[i] = @bitCast(regs[i]);
        } else {
            args[i] = widen(regs[i], slot.params[i]);
        }
    }
    const f: CallFn(shape) = @ptrCast(@alignCast(slot.ptr));
    const res = @call(.auto, f, args);
    return if (shape.ret == .f64) @bitCast(res) else res;
}

fn callSlot(slot: *const Slot, t: *cy.Thread) C.Ret {
    // `ret_sized` moves `fp_end` to the arguments. The return register that it returns is not kept but found again
    // after the call, because a C function that calls back into the VM can move the stack (N-77).
    _ = t.ret_sized(slot.ret_size);
    const regs: [*]const u64 = @ptrCast(@alignCast(t.c.fp_end.?));
    // Move `fp_end` past the arguments before the call, as `thread_param` leaves it. A C function that calls back into
    // the VM pushes its frame there.
    t.c.fp_end = t.c.fp_end.? + slot.nparams;
    var res: u64 = undefined;
    switch (slot.shape) {
        inline 0...shapes.len - 1 => |i| res = callShape(shapes[i], slot, regs),
        else => unreachable,
    }
    // Write only the bytes of the return type, like `*ret = f(...)`. The upper bits of a narrow C result are
    // unspecified.
    if (slot.ret == .none) return C.RetOk;
    const ret: *anyopaque = t.c.fp - ((slot.ret_size + 7) >> 3);
    switch (slot.ret_size) {
        0 => {},
        1 => @as(*u8, @ptrCast(ret)).* = @truncate(res),
        2 => @as(*align(1) u16, @ptrCast(ret)).* = @truncate(res),
        4 => @as(*align(1) u32, @ptrCast(ret)).* = @truncate(res),
        8 => @as(*align(1) u64, @ptrCast(ret)).* = res,
        else => unreachable,
    }
    return C.RetOk;
}

fn Trampoline(comptime i: usize) type {
    return struct {
        fn call(t: *cy.Thread) callconv(.c) C.Ret {
            return callSlot(&slots[i], t);
        }
    };
}

const trampolines: [pool_size]*const anyopaque = blk: {
    @setEvalBranchQuota(100_000);
    var list: [pool_size]*const anyopaque = undefined;
    for (0..pool_size) |i| {
        list[i] = @ptrCast(&Trampoline(i).call);
    }
    break :blk list;
};

fn extOf(type_: *cy.Type) ?Ext {
    switch (type_.kind()) {
        .void, .never => return .none,
        .bool => return .u8,
        .pointer => return .u64,
        .int => return switch (type_.cast(.int).bits) {
            8 => .i8, 16 => .i16, 32 => .i32, 64 => .i64,
            else => null,
        },
        .raw => return switch (type_.cast(.raw).bits) {
            8 => .u8, 16 => .u16, 32 => .u32, 64 => .u64,
            else => null,
        },
        .float => return if (type_.cast(.float).bits == 64) .f64 else null,
        else => return null,
    }
}

/// Returns the VM entry of the extern function `func` at `ptr`, or null when the function needs the C glue of TinyCC.
pub fn bind(func: *cy.Func, ptr: *const anyopaque) ?cy.vm.FuncSymbol {
    if (@sizeOf(usize) != 8 or builtin.cpu.arch.isWasm()) return null;
    const sig_params = func.sig.params();
    if (sig_params.len > max_params) return null;
    var params: [max_params]Ext = undefined;
    for (sig_params, 0..) |param, i| {
        const ext = extOf(param.get_type()) orelse return null;
        if (ext == .none) return null;
        if (param.get_type().reg_size() != 1) return null;
        params[i] = ext;
    }
    const ret = extOf(func.sig.ret) orelse return null;
    const ret_size = func.sig.ret.size();
    if (ret != .none and ret_size != 1 and ret_size != 2 and ret_size != 4 and ret_size != 8) return null;
    if (ret == .none and ret_size > 8) return null;
    const shape = shapeIndex(params[0..sig_params.len], ret) orelse return null;

    const new: Slot = .{
        .ptr = ptr,
        .shape = shape,
        .nparams = @intCast(sig_params.len),
        .params = params,
        .ret = ret,
        .ret_size = @intCast(ret_size),
    };

    slot_mutex.lockUncancelable(stdx.io());
    defer slot_mutex.unlock(stdx.io());
    for (slots[0..slot_count], 0..) |slot, i| {
        if (slot.ptr == new.ptr and slot.shape == new.shape and slot.nparams == new.nparams and slot.ret == new.ret and
            slot.ret_size == new.ret_size and std.mem.eql(Ext, slot.params[0..slot.nparams], new.params[0..new.nparams]))
        {
            return .initHostFunc(@ptrCast(@alignCast(trampolines[i])));
        }
    }
    if (slot_count == pool_size) return null;
    slots[slot_count] = new;
    slot_count += 1;
    return .initHostFunc(@ptrCast(@alignCast(trampolines[slot_count - 1])));
}
