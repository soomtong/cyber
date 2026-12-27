const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const t = stdx.testing;
const cy = @import("cyber.zig");
const log = cy.log.scoped(.bytecode);
const fmt = @import("fmt.zig");
const debug = @import("debug.zig");
const v = fmt.v;
const ast = cy.ast;
const vmc = @import("vmc");
const bc_emit = @import("bc_emit.zig");

/// Surface bad inst generation by recording just the opcodes and comparing that by walking the bytecode.
/// Used with `checkBytecode`.
pub const RecordOpcodes = builtin.mode == .debug and false;

pub const StringSlice = struct {
    idx: u64,
    len_: u64, // sign bit indicates ascii

    pub fn len(self: *const StringSlice) usize {
        return @intCast(self.len_ & ~(@as(u64, 1) << 63));
    }

    pub fn ascii(self: *const StringSlice) bool {
        return self.len_ & (1 << 63) != 0;
    }
};

/// Holds vm instructions.
pub const ByteCodeBuffer = struct {
    alloc: std.mem.Allocator,

    /// TODO: Rename to `insts`.
    ops: std.ArrayList(Inst),

    /// TODO: Rename to `ops`.
    opcodes: std.ArrayList(OpCode),

    /// Zero delimited. slice -> isAscii.
    const_string_map: std.StringHashMapUnmanaged(bool),

    vm: *cy.VM,

    /// Maps bytecode insts back to source code.
    /// Contains entries ordered by `pc`. 
    debugTable: std.ArrayList(DebugSym),

    /// Ordered pc to each func's `CHK_STK` inst. Used to recover return reg size during unwind.
    func_table: std.ArrayList(usize),

    /// Maps the pc of a site to the pointer layout of its frame, an index in `ptr_layouts`. Ordered by `pc`.
    ptr_table: std.ArrayList(PcPtrLayout),
    /// Where a frame at a call, a `suspend` or an `await` goes on when its fiber is cancelled. Ordered by `pc`.
    cancel_table: std.ArrayList(PcCancelPad),

    /// The registers of each layout that hold a pointer, in order. Most registers of a frame hold none, so a layout
    /// is shorter as a list of them, quicker to hash and share (`bc_emit.get_uniq_ptr_layout`).
    ptr_layouts: std.ArrayList([]PtrEntry),
    ptr_layout_map: std.HashMapUnmanaged([]const PtrEntry, usize, PtrLayoutContext, 80),

    /// The layout of the frame being generated, one slot for each register.
    ptr_layout_builder: std.ArrayList(PtrSlot),
    /// `ptr_layout_builder` as a list of the registers that hold a pointer (`bc_emit.push_site_ptr_layout`).
    ptr_entry_builder: std.ArrayList(PtrEntry),

    /// Pc ranges of inlined callee bodies, ordered by `start`. See `mir_bc.enterSite`.
    inline_sites: std.ArrayList(InlineSite),

    markers: std.AutoHashMapUnmanaged(u32, *cy.Func),

    /// The required stack size for the main frame.
    mainStackSize: u32,

    main_pc: u32,

    pub fn init(alloc: std.mem.Allocator, vm: *cy.VM) ByteCodeBuffer {
        const new = ByteCodeBuffer{
            .alloc = alloc,
            .mainStackSize = 0,
            .main_pc = 0,
            .ops = .empty,
            .opcodes = .empty,
            .vm = vm,
            .debugTable = .empty,
            .func_table = .empty,
            .const_string_map = .empty,
            .ptr_table = .empty,
            .cancel_table = .empty,
            .ptr_layouts = .empty,
            .ptr_layout_map = .empty,
            .ptr_layout_builder = .empty,
            .ptr_entry_builder = .empty,
            .inline_sites = .empty,
            .markers = .empty,
        };
        return new;
    }

    pub fn deinit(self: *ByteCodeBuffer) void {
        self.ops.deinit(self.alloc);
        self.opcodes.deinit(self.alloc);
        {
            var iter = self.const_string_map.iterator();
            while (iter.next()) |e| {
                const str: [:0]const u8 = @ptrCast(e.key_ptr.*);
                self.alloc.free(str);
            }
        }
        self.const_string_map.deinit(self.alloc);
        self.debugTable.deinit(self.alloc);
        self.func_table.deinit(self.alloc);
        self.ptr_table.deinit(self.alloc);
        self.cancel_table.deinit(self.alloc);
        for (self.ptr_layouts.items) |layout| {
            self.alloc.free(layout);
        }
        self.ptr_layouts.deinit(self.alloc);
        self.ptr_layout_map.deinit(self.alloc);
        self.ptr_layout_builder.deinit(self.alloc);
        self.ptr_entry_builder.deinit(self.alloc);
        self.inline_sites.deinit(self.alloc);
        self.markers.deinit(self.alloc);
    }

    pub inline fn len(self: *ByteCodeBuffer) usize {
        return self.ops.items.len;
    }

    const ConstString = struct {
        slice: [:0]const u8,
        ascii: bool,
    };

    pub fn getOrPushConstString(self: *ByteCodeBuffer, str: []const u8) !ConstString {
        const res = try self.const_string_map.getOrPut(self.alloc, str);
        if (!res.found_existing) {
            // The new key still points at the caller's `str`. It must not stay in the map, `deinit` frees every key.
            res.key_ptr.* = self.alloc.dupeSentinel(u8, str, 0) catch |err| {
                self.const_string_map.removeByPtr(res.key_ptr);
                return err;
            };
            res.value_ptr.* = cy.string.isAstring(str);
        }
        return .{
            .slice = @ptrCast(res.key_ptr.*),
            .ascii = res.value_ptr.*,
        };
    }

    pub fn pushFailableDebugSym(self: *ByteCodeBuffer, pc: usize, file: u32, loc: u32, frameLoc: u32) !void {
        try self.debugTable.append(self.alloc, .{
            .pc = @intCast(pc),
            .loc = loc,
            .file = @intCast(file),
            .frameLoc = frameLoc,
        });
    }

    pub fn pushOperand(self: *ByteCodeBuffer, arg: u8) !void {
        const start = self.ops.items.len;
        try self.ops.resize(self.alloc, self.ops.items.len + 1);
        self.ops.items[start] = .{ .val = arg };
    }

    pub fn pushOperands(self: *ByteCodeBuffer, operands: []const u8) !void {
        const start = self.ops.items.len;
        try self.ops.resize(self.alloc, self.ops.items.len + operands.len);
        for (operands, 0..) |operand, i| {
            self.ops.items[start+i] = .{ .val = operand };
        }
    }

    pub fn pushOpSlice(self: *ByteCodeBuffer, code: OpCode, args: []const u16) !void {
        const start = self.ops.items.len;
        try self.ops.resize(self.alloc, self.ops.items.len + args.len + 1);
        self.ops.items[start] = Inst.initOpCode(code);
        if (RecordOpcodes) {
            try self.opcodes.append(self.alloc, code);
        }
        for (args, 0..) |arg, i| {
            self.ops.items[start+i+1] = .{ .val = arg };
        }
    }
    
    pub fn reserveData(self: *ByteCodeBuffer, size: usize) !usize {
        const start = self.ops.items.len;
        try self.ops.resize(self.alloc, self.ops.items.len + size);
        return start;
    }

    pub fn setOpArgU64(self: *ByteCodeBuffer, idx: usize, arg: u64) void {
        if (cy.Trace) {
            if (idx + 4 > self.ops.items.len) @panic("OutOfBounds");
        }
        @as(*align(2) u64, @ptrCast(&self.ops.items[idx])).* = arg;
    }

    pub fn setOpArgU48(self: *ByteCodeBuffer, idx: usize, arg: u48) void {
        if (cy.Trace) {
            if (idx + 3 > self.ops.items.len) @panic("OutOfBounds");
        }
        // Not `*u48`: its store size is 8 bytes, which wrote past the 6-byte operand
        // and, at the end of the buffer, over the allocator's metadata.
        std.mem.writeInt(u48, @as(*[6]u8, @ptrCast(&self.ops.items[idx])), arg, .little);
    }

    pub fn setOpArgU32(self: *ByteCodeBuffer, idx: usize, arg: u32) void {
        if (cy.Trace) {
            if (idx + 2 > self.ops.items.len) @panic("OutOfBounds");
        }
        @as(*align(2) u32, @ptrCast(&self.ops.items[idx])).* = arg;
    }

    pub fn setOpArgs1(self: *ByteCodeBuffer, idx: usize, arg: u8) void {
        self.ops.items[idx].val = arg;
    }
};

fn printStderr(comptime format: []const u8, args: anytype) void {
    std.debug.print(format, args);
}

const DumpInstOptions = struct {
    prefix: ?[]const u8 = null,
    extra: ?[]const u8 = null,
};

pub fn write_inst(vm: *cy.VM, w: *std.Io.Writer, code: OpCode, chunk_id: ?usize, pc_off: ?usize, pc: [*]const Inst, opts: DumpInstOptions) !void {
    if (opts.prefix) |prefix| {
        if (pc_off) |off| {
            try w.print("{s}{}:{} {}: ", .{prefix, chunk_id.?, off, code});
        } else {
            try w.print("{s}@{x} {}: ", .{prefix, @intFromPtr(pc), code});
        }
    } else {
        if (pc_off) |off| {
            try w.print("{}:{} {}: ", .{chunk_id.?, off, code});
        } else {
            try w.print("@{x} {}: ", .{@intFromPtr(pc), code});
        }
    }
    switch (code) {
        .captured => {
            const dst = pc[1].val;
            const closure = pc[2].val;
            const member_idx = pc[3].val;
            try w.print("%{} = [%{} + {}]", .{dst, closure, member_idx});
        },
        .fneg32,
        .fneg,
        .neg => {
            const dst = pc[1].val;
            const child = pc[2].val;
            try w.print("%{} = -%{}", .{dst, child});
        },
        .ret_n => {
            const ret_size = pc[1].val;
            try w.print("ret %0..%{}", .{ret_size});
        },
        .or_,
        .and_,
        .xor,
        .lsl,
        .lsr,
        .ult,
        .ugt,
        .ule,
        .uge,
        .feq,
        .feq32,
        .lt,
        .flt,
        .flt32,
        .le,
        .fle,
        .fle32,
        .gt,
        .fgt,
        .fgt32,
        .ge,
        .fge,
        .fge32,
        .fdiv,
        .fdiv32,
        .idiv,
        .div,
        .fmul,
        .fmul32,
        .imul,
        .mul,
        .fsub,
        .fsub32,
        .sub,
        .fadd,
        .fadd32,
        .add => {
            const dst = pc[1].val;
            const lhs = pc[2].val;
            const rhs = pc[3].val;
            const op: []const u8 = switch (code) {
                .or_ => "||",
                .and_ => "&&",
                .xor => "^",
                .lsl => "<<",
                .lsr => ">>",
                .ult => "u<",
                .ugt => "u>",
                .ule => "u<=",
                .uge => "u>=",
                .feq32,
                .feq => "=",
                .lt,
                .flt32,
                .flt => "<",
                .le,
                .fle32,
                .fle => "<=",
                .gt,
                .fgt32,
                .fgt => ">",
                .ge,
                .fge32,
                .fge => ">=",
                .fdiv,
                .fdiv32,
                .idiv,
                .div => "/",
                .fmul,
                .fmul32,
                .imul,
                .mul => "*",
                .fsub,
                .fsub32,
                .sub => "-",
                .fadd,
                .fadd32,
                .add => "+",
                else => return error.TODO,
            };
            try w.print("%{} = %{} {s} %{}", .{dst, lhs, op, rhs});
        },
        .call_union => {
            const base = pc[1].val;
            try w.print("?..%{} = call_union(%{}..)", .{
                base, base + 4,
            });
        },
        .chk_stk => {
            const ret_size = pc[1].val;
            const frame_size = pc[2].val;
            try w.print("ret={}, frame={}", .{
                ret_size, frame_size,
            });
        },
        .call => {
            const base = pc[1].val;
            const func_pc: usize = @intCast(std.mem.readInt(u48, @ptrCast(pc + 2), .little));
            const func_id: u32 = @as(*const align(2) u32, @ptrFromInt(func_pc - 4)).*;

            const name = vm.funcSymDetails.items[func_id].name();
            // if (vm.funcSymDetails.items[func_id].func) |func| {
            //     if (func.parent.parent) |parent| {
            //         if (parent.type != .chunk) {
            //             _ = try fmt.printCount(w, "%{} = {}.{}(%{}..%{})", &.{
            //                 v(ret), v(parent.name()), v(name), v(ret + 5), v(ret + 5 + vm.funcSyms.items[func_id].nparams),
            //             });
            //             break :b;
            //         }
            //     }
            // }

            const sig = vm.sema.getFuncSig(vm.funcSymDetails.items[func_id].sig);
            var reg_size: usize = 0;
            for (sig.params()) |param| {
                reg_size += param.get_type().reg_size();
            }
            if (sig.ret.reg_size() > 0) {
                if (sig.ret.reg_size() == 1) {
                    try w.print("%{} = ", .{base - sig.ret.reg_size()});
                } else {
                    try w.print("%{}..%{} = ", .{base - sig.ret.reg_size(), base});
                }
            }
            if (vm.funcSymDetails.items[func_id].func) |func| {
                const parent = func.parent_mod_sym().name();
                try w.print("{s}.{s}(%{}..%{}) {}", .{
                    parent, name, base + 4, base + 4 + reg_size, func_id,
                });
            } else {
                try w.print("{s}(%{}..%{}) {}", .{
                    name, base + 4, base + 4 + reg_size, func_id,
                });
            }
        },
        .call_host => {
            const base = pc[1].val;
            const ptr_int = std.mem.readInt(u48, @ptrCast(pc + 2), .little);
            if (ptr_int == 0) {
                try w.print("?..%{} = <placeholder>(%{}..?)", .{
                    base, base + 4,
                });
            } else {
                const ptr: *anyopaque = @ptrFromInt(@as(usize, @intCast(ptr_int)));
                // The dispatch function of an extern function pointer is not a declared host function
                // (`emit.ensureExternFuncPtrDispatch`). Its first argument is the pointer.
                if (vm.host_funcs.get(ptr)) |func_id| {
                    const name = vm.funcSymDetails.items[func_id].name();
                    const sig = vm.sema.getFuncSig(vm.funcSymDetails.items[func_id].sig);
                    try w.print("%{} = {s}(%{}..%{})", .{
                        base - bc_emit.type_reg_size(sig.ret), name, base + 4, base + 4 + sig.numParams(),
                    });
                } else {
                    try w.print("?..%{} = <extern ptr %{}>(%{}..?)", .{ base, base + 4, base + 5 });
                }
            }
        },
        .call_ptr => {
            const base = pc[1].val;
            try w.print("?..%{} = %{}(%{}..)", .{
                base, base + 3, base + 4,
            });
        },
        .call_trait => {
            const base = pc[1].val;
            const vtable_idx = pc[2].val;
            try w.print("?..%{} = %{}.vtable[{}](%{}..)", .{
                base, base + 3, vtable_idx, base + 4,
            });
        },
        .closure => {
            const dst = pc[1].val;
            // const func_id = @as(*const align(1) u16, @ptrCast(pc + 1)).*;
            const func_id: usize = 0;
            const union_t = pc[2].val;
            const captured_info = pc[6].val;
            const num_captured = captured_info & 0x7fff;
            const is_stack_closure = (captured_info & 0x8000) != 0;
            try w.print("%{} = closure(id={}, union_t={}, ncap={}, stack={}, vals={any})", .{
                dst, func_id, union_t, num_captured, is_stack_closure,
                std.mem.sliceAsBytes(pc[7..7+num_captured]),
            });
        },
        .true => {
            const dst = pc[1].val;
            try w.print("%{} = true", .{dst});
        },
        .false => {
            const dst = pc[1].val;
            try w.print("%{} = false", .{dst});
        },
        .nops => {
            const ptr_len = @as(*const align(2) u64, @ptrCast(pc + 1)).*;
            const ptr: [*]u8 = @ptrFromInt(@as(usize, @intCast(ptr_len & 0xffffffffffff)));
            const len_: usize = @intCast(ptr_len >> 48);
            const str = ptr[0..len_];
            try w.print("'{s}'", .{str});
        },
        .const_str => {
            const dst = pc[1].val;
            const ptr_len = @as(*const align(2) u64, @ptrCast(pc + 2)).*;
            const ptr: [*]u8 = @ptrFromInt(@as(usize, @intCast(ptr_len & 0xffffffffffff)));
            const len_: usize = @intCast(ptr_len >> 48);
            const ascii = pc[6].val == 1;
            const str = ptr[0..len_];
            try w.print("%{}..%{} = '{s}' ascii={}", .{dst, dst+3, str, ascii});
        },
        .const_16 => {
            const dst = pc[1].val;
            const val = pc[2].val;
            try w.print("%{} = {}", .{dst, val});
        },
        .const_16s => {
            const dst = pc[1].val;
            const val: i16 = @bitCast(pc[2].val);
            try w.print("%{} = {}", .{dst, val});
        },
        .const_64 => {
            const dst = pc[1].val;
            const val = @as(*const align (2) u64, @ptrCast(pc + 2)).*;
            try w.print("%{} = {}", .{dst, val});
        },
        .mov_4,
        .mov_3,
        .mov_2,
        .mov => {
            const dst = pc[1].val;
            const src = pc[2].val;
            try w.print("%{} = %{}", .{dst, src});
        },
        .cmp_str,
        .cmp_8,
        .cmp => {
            const dst = pc[1].val;
            const left = pc[2].val;
            const right = pc[3].val;
            try w.print("%{} = (%{} == %{})", .{dst, left, right});
        },
        .str_len => {
            try w.print("%{} = [%{}].len", .{pc[1].val, pc[2].val});
        },
        .str_byte => {
            try w.print("%{} = [%{}][%{}]", .{pc[1].val, pc[2].val, pc[3].val});
        },
        .str_order => {
            try w.print("%{} = order([%{}], [%{}])", .{pc[1].val, pc[2].val, pc[3].val});
        },
        // .indexMap => {
        //     const map = pc[1].val;
        //     const index = pc[2].val;
        //     const dst = pc[3].val;
        //     _ = try fmt.printCount(w, "%{} = %{}[%{}]", &.{v(dst), v(map), v(index)});
        // },
        // .indexList => {
        //     const list = pc[1].val;
        //     const index = pc[2].val;
        //     const dst = pc[3].val;
        //     _ = try fmt.printCount(w, "%{} = %{}[%{}]", &.{v(dst), v(list), v(index)});
        // },
        .jump => {
            const jump: i16 = @bitCast(pc[1].val);
            const abs = @abs(jump);
            if (jump < 0) {
                if (pc_off) |off| {
                    try w.print("jmp @{}", .{off - abs});
                } else {
                    try w.print("jmp {*}", .{pc - abs});
                }
            } else {
                if (pc_off) |off| {
                    try w.print("jmp @{}", .{off + abs});
                } else {
                    try w.print("jmp {*}", .{pc + abs});
                }
            }
        },
        .jump_t => {
            const cond = pc[1].val;
            const jump = pc[2].val;
            if (pc_off) |off| {
                try w.print("if (%{}) jmp @{}", .{cond, off + jump});
            } else {
                try w.print("if (%{}) jmp {*}", .{cond, &pc[jump]});
            }
        },
        .jump_f => {
            const cond = pc[1].val;
            const jump = pc[2].val;
            if (pc_off) |off| {
                try w.print("if (!%{}) jmp @{}", .{cond, off + jump});
            } else {
                try w.print("if (!%{}) jmp {*}", .{cond, &pc[jump]});
            }
        },
        .is_zero => {
            const dst = pc[1].val;
            const val = pc[2].val;
            try w.print("%{} = (%{} == 0)", .{dst, val});
        },
        // .list => {
        //     const startLocal = pc[1].val;
        //     const numElems = pc[2].val;
        //     const type_id = @as(*const align(1) u16, @ptrCast(pc + 3)).*;
        //     const dst = pc[5].val;
        //     _ = try fmt.printCount(w, "%{} = List(type={}){{%{}..%{}}", &.{v(dst), v(type_id), v(startLocal), v(startLocal+numElems)});
        // },
        // .map => {
        //     const dst = pc[1].val;
        //     _ = try fmt.printCount(w, "%{} = new Map", &.{ v(dst) });
        // },
        .trait => {
            const dst = pc[1].val;
            const src = pc[2].val;
            const type_id = pc[3].val;
            const vtable = pc[4].val;

            try w.print("%{} = trait(type={}, vtable={}, %{})", .{
                dst, type_id, vtable, src,
            });
        },
        .new => {
            const dst = pc[1].val;
            const type_id = pc[2].val;
            const name = try vm.sema.allocTypeName(vm.sema.types.items[type_id]);
            defer vm.alloc.free(name);
            const size = pc[3].val;
            try w.print("%{} = {s}{{size={}}}", .{
                dst, name, size,
            });
        },
        .retain => {
            const reg = @as(*const align(1) u16, @ptrCast(pc + 1)).*;
            try w.print("%{}.rc += 1", .{reg});
        },
        .release_opt,
        .release => {
            const reg = pc[1].val;
            const jump = pc[2].val;
            try w.print("%{}.rc -= 1; jmp {}", .{reg, jump});
        },
        .release_only => {
            try w.print("%{} = %{}.rc -= 1", .{pc[1].val, pc[2].val});
        },
        .free_object => {
            try w.print("%{}, size=%{}", .{pc[1].val, pc[2].val});
        },
        .borrow_mark => {
            try w.print("%{} = %{}..+%{} flags={}", .{pc[1].val, pc[2].val, pc[3].val, pc[4].val});
        },
        .borrow_mark_dyn => {
            try w.print("%{} = %{}", .{pc[1].val, pc[2].val});
        },
        .borrow_end => {
            try w.print("%{}", .{pc[1].val});
        },
        .borrow_check => {
            try w.print("%{}..+%{}", .{pc[1].val, pc[2].val});
        },
        .dtor_str => {
            const reg = @as(*const align(1) u16, @ptrCast(pc + 1)).*;
            try w.print("destruct [%{}]", .{reg});
        },
        .copy_str => {
            const dst = pc[1].val;
            const src = pc[2].val;
            try w.print("%{}..%{} = copy [%{}]", .{dst, dst + 3, src});
        },
        .store_4w,
        .store_3w,
        .store_2w,
        .store_64,
        .store_32,
        .store_16,
        .store_8 => {
            const dst_ptr = pc[1].val;
            const dst_off = pc[2].val;
            const src = pc[3].val;
            try w.print("[%{} + {}] = %{}", .{dst_ptr, dst_off, src});
        },
        .store_n => {
            const dst_ptr = pc[1].val;
            const dst_off = pc[2].val;
            const src = pc[3].val;
            const size = pc[4].val;
            try w.print("[%{} + {}] = %{}.. size={}", .{dst_ptr, dst_off, src, size});
        },
        .await_op => {
            const local = pc[1].val;
            try w.print("await(%{})", .{local});
        },
        .fiber_resume => {
            const dst = pc[1].val;
            const fiber = pc[2].val;
            try w.print("%{} = resume(%{})", .{dst, fiber});
        },
        .addr => {
            const dst = pc[1].val;
            const reg = pc[2].val;
            try w.print("%{} = &%{}", .{dst, reg});
        },
        .add_mul_i16 => {
            const dst = pc[1].val;
            const left = pc[2].val;
            const idx = pc[3].val;
            const scale = pc[4].val;
            try w.print("%{} = %{} + %{} * {}", .{dst, left, idx, scale});
        },
        .add_i16 => {
            const dst = pc[1].val;
            const left = pc[2].val;
            const right_amt: i16 = @bitCast(pc[3].val);
            try w.print("%{} = %{} + {}", .{dst, left, right_amt});
        },
        .add_ovf, .sub_ovf, .mul_ovf => {
            const op: []const u8 = switch (code) {
                .add_ovf => "+",
                .sub_ovf => "-",
                else => "*",
            };
            try w.print("%{} = %{} {s} %{} i{}", .{pc[1].val, pc[2].val, op, pc[3].val, pc[4].val});
        },
        .add_i16_ovf => {
            const right_amt: i16 = @bitCast(pc[3].val);
            try w.print("%{} = %{} + {} i{}", .{pc[1].val, pc[2].val, right_amt, pc[4].val});
        },
        .mul_i16_ovf => {
            try w.print("%{} = %{} * {} i{}", .{pc[1].val, pc[2].val, @as(i16, @bitCast(pc[3].val)), pc[4].val});
        },
        .idiv_k, .imod_k, .lsl_k, .lsr_k => {
            const op: []const u8 = switch (code) {
                .idiv_k => "/",
                .imod_k => "%",
                .lsl_k => "<<",
                else => ">>",
            };
            try w.print("%{} = %{} {s} {}", .{pc[1].val, pc[2].val, op, @as(i16, @bitCast(pc[3].val))});
        },
        .load_8x, .load_64x => {
            try w.print("%{} = [%{} + %{} * {} + {}]", .{pc[1].val, pc[2].val, pc[3].val, pc[4].val, pc[5].val});
        },
        .store_8x, .store_64x => {
            try w.print("[%{} + %{} * {} + {}] = %{}", .{pc[1].val, pc[2].val, pc[3].val, pc[4].val, pc[5].val});
        },
        .dtor_str_l => {
            try w.print("%{}", .{pc[1].val});
        },
        .copy_str_l => {
            try w.print("%{} = %{}", .{pc[1].val, pc[2].val});
        },
        .neg_ovf => {
            try w.print("%{} = -%{} i{}", .{pc[1].val, pc[2].val, pc[3].val});
        },
        .and_64 => {
            const dst = pc[1].val;
            const src = pc[2].val;
            const val = @as(*const align (2) u64, @ptrCast(pc + 3)).*;
            try w.print("%{} = %{} && {}", .{dst, src, val});
        },
        .load_n => {
            const dst = pc[1].val;
            const src_ptr = pc[2].val;
            const src_off = pc[3].val;
            const size = pc[4].val;
            try w.print("%{} = [%{} + {}] size={}", .{dst, src_ptr, src_off, size});
        },
        .load_2w,
        .load_3w,
        .load_4w,
        .load_8,
        .load_32,
        .load_16,
        .load_64 => {
            const dst = pc[1].val;
            const src = pc[2].val;
            const src_off = pc[3].val;
            try w.print("%{} = [%{} + {}]", .{dst, src, src_off});
        },
        // .setIndexList => {
        //     const list = pc[1].val;
        //     const index = pc[2].val;
        //     const right = pc[3].val;
        //     _ = try fmt.printCount(w, "list={}, index={}, right={}", &.{v(list), v(index), v(right)});
        // },
        .ret_gen => {
            const type_id = pc[1].val;
            const ret_size = pc[2].val;
            const reg_end = pc[3].val;
            const resume_off = pc[4].val;
            try w.print("ret gen(type={}, %{}..%{}, resume_off={}, ret_size={})",
                .{type_id, ret_size+4, reg_end, resume_off, ret_size});
        },
        .gen_next => {
            const ret = pc[1].val;
            const base = pc[2].val;
            const gen = pc[3].val;
            try w.print("%{}..%{} = next(%{})", .{ret, base, gen });
        },
        .ret_y => {
            const ret_size = pc[1].val;
            const resume_off = pc[2].val;
            const done = pc[3].val == 1;
            try w.print("yield ret={}, resume_off={}, done={}", .{ret_size, resume_off, done});
        },
        // .sliceList => {
        //     const recv = pc[1].val;
        //     const range = pc[2].val;
        //     const dst = pc[3].val;
        //     _ = try fmt.printCount(w, "%{} = %{}[Range(%{})]", &.{v(dst), v(recv), v(range)});
        // },
        .castAbstract => {
            const dst = pc[1].val;
            const child = pc[2].val;
            const expTypeId = pc[3].val;
            try w.print("%{} = cast(type={}, %{})", .{dst, expTypeId, child});
        },
        .cast => {
            const dst = pc[1].val;
            const child = pc[2].val;
            const expTypeId = pc[3].val;
            try w.print("%{} = cast(type={}, %{})", .{dst, expTypeId, child});
        },
        .memsetz => {
            const dst_ptr = pc[1].val;
            const offset = pc[2].val;
            const len = pc[3].val;
            try w.print("[%{}+{}..{}] = 0", .{dst_ptr, offset, offset+len});
        },
        .lnot => {
            const dst = pc[1].val;
            const cond = pc[2].val;
            try w.print("%{} = !%{}", .{dst, cond});
        },
        .sext => {
            const dst = pc[1].val;
            const src = pc[2].val;
            const bits = pc[3].val;
            try w.print("%{} = sext({}, %{})", .{dst, bits, src});
        },
        .asr => {
            const dst = pc[1].val;
            const lhs = pc[2].val;
            const rhs = pc[3].val;
            const bits = pc[4].val;
            try w.print("%{} = asr({}, %{}, %{})", .{dst, bits, lhs, rhs});
        },
        .zext => {
            const dst = pc[1].val;
            const src = pc[2].val;
            const bits = pc[3].val;
            try w.print("%{} = zext({}, %{})", .{dst, bits, src});
        },
        .fn_union => {
            const dst = pc[1].val;
            const src = pc[2].val;
            const type_id = pc[3].val;
            try w.print("%{} = fnunion(%{}, type={})", .{dst, src, type_id});
        },
        .unwrap_nz => {
            const dst = pc[1].val;
            const src = pc[2].val;
            try w.print("%{} = %{}.?", .{dst, src});
        },
        .global_addr => {
            const dst = pc[1].val;
            const ptr_int = std.mem.readInt(u48, @ptrCast(pc + 6), .little);
            const sym: *cy.Sym = @ptrFromInt(@as(usize, @intCast(ptr_int)));
            try w.print("%{} = &global {s}", .{dst, sym.name()});
        },
        .chk_err_set => {
            const ptr_int = std.mem.readInt(u48, @ptrCast(pc + 3), .little);
            const result = if ((pc[2].val & 1) != 0) " result" else "";
            if ((pc[2].val & 2) != 0) {
                const ret_t: *cy.Type = @ptrFromInt(@as(usize, @intCast(ptr_int)));
                const err_t = if (ret_t.kind() == .result) ret_t.cast(.result).err_t else ret_t;
                try w.print("%{} in {s}{s} (call through a value)", .{pc[1].val, err_t.name(), result});
            } else {
                const func: *cy.Func = @ptrFromInt(@as(usize, @intCast(ptr_int)));
                try w.print("%{} in {s}{s}", .{pc[1].val, func.name(), result});
            }
        },
        .unwrap_addr => {
            const dst = pc[1].val;
            const choice_s = pc[2].val;
            const tag = pc[3].val;
            const offset = pc[4].val;
            try w.print("%{} = %{}.!{} + {}", .{dst, choice_s, tag, offset});
        },
        .loop_t, .loop_f => {
            const not = if (code == .loop_f) "!" else "";
            if (pc_off) |off| {
                try w.print("if ({s}%{}) jmp @{}", .{not, pc[1].val, off - pc[2].val});
            } else {
                try w.print("if ({s}%{}) jmp {*}", .{not, pc[1].val, pc - pc[2].val});
            }
        },
        else => {
            const name = @tagName(code);
            const loop = std.mem.startsWith(u8, name, "loop_");
            if (loop or std.mem.startsWith(u8, name, "j_")) {
                if (!std.mem.endsWith(u8, name, "k")) {
                    try w.print("%{}, %{}", .{pc[1].val, pc[2].val});
                } else if (std.mem.find(u8, name, "_u") != null) {
                    try w.print("%{}, {}", .{pc[1].val, pc[2].val});
                } else {
                    try w.print("%{}, {}", .{pc[1].val, @as(i16, @bitCast(pc[2].val))});
                }
                const dist: usize = pc[3].val;
                if (pc_off) |off| {
                    try w.print(" jmp @{}", .{if (loop) off - dist else off + dist});
                } else {
                    try w.print(" jmp {*}", .{if (loop) pc - dist else pc + dist});
                }
            }
        },
    }

    if (opts.extra) |extra| {
        if (extra.len > 0) {
            try w.print(" | {s}", .{extra});
        }
    }
}

pub const StringIndexContext = struct {
    buf: *std.ArrayList(u8),

    pub fn hash(self: StringIndexContext, s: cy.IndexSlice(u32)) u64 {
        return std.hash.Wyhash.hash(0, self.buf.items[s.start..s.end]);
    }

    pub fn eql(self: StringIndexContext, a: cy.IndexSlice(u32), b: cy.IndexSlice(u32)) bool {
        return std.mem.eql(u8, self.buf.items[a.start..a.end], self.buf.items[b.start..b.end]);
    }
};

pub const StringIndexInsertContext = struct {
    buf: *std.ArrayList(u8),

    pub fn hash(self: StringIndexInsertContext, s: []const u8) u64 {
        _ = self;
        return std.hash.Wyhash.hash(0, s);
    }

    pub fn eql(self: StringIndexInsertContext, a: []const u8, b: cy.IndexSlice(u32)) bool {
        return std.mem.eql(u8, a, self.buf.items[b.start..b.end]);
    }
};

pub const Inst = packed struct {
    val: u16,

    pub inline fn initOpCode(code_: OpCode) Inst {
        return .{
            .val = @backingInt(code_),
        };
    }

    pub inline fn opcode(self: *const Inst) OpCode {
        const code: u8 = @truncate(self.val);
        return @fromBackingInt(@intCast(code));
    }

    pub fn initArg(arg: u8) Inst {
        return .{
            .val = arg,
        };
    }
};

pub const DebugTableEntry = extern struct {
    ptr: [*]Inst,
    chunk: *cy.Chunk,
};

pub const DebugSym = extern struct {
    /// Start position of an inst.
    pc: u32,

    /// Source pos.
    loc: u32,

    /// Indexes into `Chunk.funcs_debug`. The source chunk is `FuncDebugInfo.src_chunk`.
    frameLoc: u32,

    /// ChunkId.
    file: u16,
};

/// An inlined callee body occupying `[start, end)`. Debug syms inside it point to the innermost callee.
/// The stack trace adds a caller frame at `call_loc` for each site from the innermost to the outermost.
/// Sites are properly nested and ordered by `start`.
pub const InlineSite = struct {
    start: u32,
    end: u32,
    /// Source pos of the call expression.
    call_loc: u32,
    /// Caller's index into `Chunk.funcs_debug`. For a nested site, the enclosing inlined callee.
    caller_frame: u32,
    /// Enclosing site index, or `NullId`.
    parent: u32,
};

pub const PcCancelPad = extern struct {
    pc: u32,
    /// The pc of the pad, which destructs the frame's locals and returns. `keep` means that the frame has no pad and
    /// keeps running (a destruction routine, `sema_call.CancelPad.keep`).
    pad: u32,

    pub const keep: u32 = std.math.maxInt(u32);
};

pub const PcPtrLayout = extern struct {
    pc: u32,
    layout: u32,
};

pub const CallTraitInstLen = vmc.CALL_TRAIT_INST_LEN;
pub const CallPtrInstLen = vmc.CALL_PTR_INST_LEN;
pub const CallUnionInstLen = vmc.CALL_UNION_INST_LEN;

test "getInstLenAt" {
    var code = Inst.initOpCode(.call);
    try t.eq(vmc.CALL_INST_LEN, getInstLenAt(@ptrCast(&code)));
}

/// The `loop_x` of a `j_x`, or of `jump_t` · `jump_f`.
pub fn loopOf(code: OpCode) OpCode {
    return switch (code) {
        .jump_t => .loop_t,
        .jump_f => .loop_f,
        else => @fromBackingInt(@as(u8, @intCast(@backingInt(code) + (vmc.CodeLOOP_LT - vmc.CodeJ_LT)))),
    };
}

pub fn getInstLenAt(pc: [*]const Inst) u8 {
    switch (pc[0].opcode()) {
        .end,
        .ret_0,
        .ret,
        .suspend_op,
        .fiber_end,
        .trap_debug,
        .trap => {
            return 1;
        },
        .retain_nz => {
            return 2;
        },
        .await_op,
        .retain,
        .true,
        .false,
        .dtor_str,
        .dtor_str_l,
        .borrow_end,
        .ret_n,
        .call_ptr,
        .call_union,
        .jump => {
            return 2;
        },
        .fiber_resume,
        .copy_str,
        .copy_str_l,
        .str_len,
        .release_only,
        .free_object,
        .const_16s,
        .const_16 => {
            return 3;
        },
        .fneg32,
        .fneg,
        .neg,
        .release_opt,
        .release,
        .unwrap_nz,
        .i2f,
        .i2f32,
        .u2f,
        .u2f32,
        .f2i,
        .f32_2i,
        .fabs,
        .f32abs,
        .is_zero,
        .lnot,
        .not,
        // .map,
        // .appendList,
        // .sliceList,
        .jump_t,
        .jump_f,
        .loop_t,
        .loop_f,
        .extern_func,
        .call_trait,
        .mov,
        .mov_2,
        .mov_3,
        .mov_4,
        .addr,
        .chk_stk,
        // .setIndexList,
        // .setIndexMap,
        // .indexList,
        // .indexMap,
        .nop32 => {
            return 3;
        },
        .ret_y,
        .captured,
        // .list,
        .neg_ovf,
        .zext,
        .sext => {
            return 4;
        },
        .gen_next,
        .gen_end,
        .fn_union,
        .lsl,
        .lsr,
        .fadd,
        .fadd32,
        .fsub,
        .fsub32,
        .fmul,
        .fmul32,
        .fdiv,
        .fdiv32,
        .fmod,
        .fmod32,
        .add,
        .sub,
        .imul,
        .mul,
        .div,
        .pow,
        .imod,
        .mod,
        .and_,
        .or_,
        .xor,
        .cmp_8,
        .cmp,
        .cmp_str,
        .str_byte,
        .str_order,
        .castAbstract,
        .memsetz,
        .feq32,
        .feq,
        .flt,
        .fgt,
        .fle,
        .fge,
        .flt32,
        .fgt32,
        .fle32,
        .fge32,
        .lt,
        .gt,
        .le,
        .ge,
        .ult,
        .ugt,
        .ule,
        .uge,
        .add_i16,
        .idiv_k,
        .imod_k,
        .lsl_k,
        .lsr_k,
        .j_lt,
        .j_le,
        .j_ult,
        .j_ule,
        .j_eq,
        .j_ne,
        .j_lt_k,
        .j_ge_k,
        .j_ult_k,
        .j_uge_k,
        .j_eq_k,
        .j_ne_k,
        .j_eq_8,
        .j_ne_8,
        .j_eq_8k,
        .j_ne_8k,
        .j_flt,
        .j_fle,
        .j_fnlt,
        .j_fnle,
        .j_feq,
        .j_fne,
        .loop_inc_lt,
        .loop_lt,
        .loop_le,
        .loop_ult,
        .loop_ule,
        .loop_eq,
        .loop_ne,
        .loop_lt_k,
        .loop_ge_k,
        .loop_ult_k,
        .loop_uge_k,
        .loop_eq_k,
        .loop_ne_k,
        .loop_eq_8,
        .loop_ne_8,
        .loop_eq_8k,
        .loop_ne_8k,
        .loop_flt,
        .loop_fle,
        .loop_fnlt,
        .loop_fnle,
        .loop_feq,
        .loop_fne,
        .mov_n,
        .new,
        .const_32,
        .load_8,
        .load_16,
        .load_32,
        .load_64,
        .load_2w,
        .load_3w,
        .load_4w,
        .store_8,
        .store_16,
        .store_32,
        .store_64,
        .store_2w,
        .store_3w,
        .store_4w => {
            return 4;
        },
        .ret_gen,
        .add_mul_i16,
        .asr,
        .idiv,
        .add_ovf,
        .sub_ovf,
        .mul_ovf,
        .add_i16_ovf,
        .mul_i16_ovf,
        .cast => {
            return 5;
        },
        .unwrap_addr,
        .fn_vm,
        .fn_host,
        .trait,
        .load_n,
        .store_n,
        .call,
        .call_host,
        .nops => {
            return 5;
        },
        .chk_err_set,
        .load_8x,
        .load_64x,
        .store_8x,
        .store_64x,
        .const_64 => {
            return 6;
        },
        .and_64,
        .borrow_mark_dyn,
        .borrow_check,
        .const_str => {
            return 7;
        },
        .borrow_mark,
        .global_addr => {
            return 9;
        },
        .closure => {
            const numCaptured = pc[6].val & 0x7fff;
            return 7 + @as(u8, @intCast(numCaptured));
        },
    }
}

pub const OpCode = enum(u8) {
    /// Copies a 64-bit constant to a dst local.
    const_64 = vmc.CodeCONST_64,
    const_str = vmc.CodeCONST_STR,
    const_16s = vmc.CodeCONST_16S,
    const_16 = vmc.CodeCONST_16,
    const_32 = vmc.CodeCONST_32,
    true = vmc.CodeTrue,
    false = vmc.CodeFalse,
    lnot = vmc.CodeLNOT,
    is_zero = vmc.CodeIsZero,
    mov = vmc.CodeMOV,
    mov_2 = vmc.CodeMOV_2,
    mov_3 = vmc.CodeMOV_3,
    mov_4 = vmc.CodeMOV_4,
    mov_n = vmc.CodeMOV_N,

    // setIndexList = vmc.CodeSetIndexList,
    // setIndexMap = vmc.CodeSetIndexMap,

    // indexList = vmc.CodeIndexList,
    // indexMap = vmc.CodeIndexMap,

    // appendList = vmc.CodeAppendList,

    // First operand points the first elem and also the dst local.
    // Second operand contains the number of elements.
    // list = vmc.CodeList,
    // First operand points the first entry value and also the dst local.
    // Second operand contains the number of elements.
    // Const key indexes follow the size operand.
    // map = vmc.CodeMap,
    // sliceList = vmc.CodeSliceList,
    jump_f = vmc.CodeJUMP_F,
    jump_t = vmc.CodeJUMP_T,
    /// Jumps the pc by an 16-bit integer offset.
    jump = vmc.CodeJUMP,

    /// A comparison and a jump forward: left, right (a register, or an immediate for `_k`), distance.
    j_lt = vmc.CodeJ_LT,
    j_le = vmc.CodeJ_LE,
    j_ult = vmc.CodeJ_ULT,
    j_ule = vmc.CodeJ_ULE,
    j_eq = vmc.CodeJ_EQ,
    j_ne = vmc.CodeJ_NE,
    j_lt_k = vmc.CodeJ_LT_K,
    j_ge_k = vmc.CodeJ_GE_K,
    j_ult_k = vmc.CodeJ_ULT_K,
    j_uge_k = vmc.CodeJ_UGE_K,
    j_eq_k = vmc.CodeJ_EQ_K,
    j_ne_k = vmc.CodeJ_NE_K,
    j_eq_8 = vmc.CodeJ_EQ_8,
    j_ne_8 = vmc.CodeJ_NE_8,
    j_eq_8k = vmc.CodeJ_EQ_8K,
    j_ne_8k = vmc.CodeJ_NE_8K,
    j_flt = vmc.CodeJ_FLT,
    j_fle = vmc.CodeJ_FLE,
    j_fnlt = vmc.CodeJ_FNLT,
    j_fnle = vmc.CodeJ_FNLE,
    j_feq = vmc.CodeJ_FEQ,
    j_fne = vmc.CodeJ_FNE,

    /// The same at the end of a loop: a checkpoint, the comparison and a jump back (`loopOf`).
    loop_lt = vmc.CodeLOOP_LT,
    loop_le = vmc.CodeLOOP_LE,
    loop_ult = vmc.CodeLOOP_ULT,
    loop_ule = vmc.CodeLOOP_ULE,
    loop_eq = vmc.CodeLOOP_EQ,
    loop_ne = vmc.CodeLOOP_NE,
    loop_lt_k = vmc.CodeLOOP_LT_K,
    loop_ge_k = vmc.CodeLOOP_GE_K,
    loop_ult_k = vmc.CodeLOOP_ULT_K,
    loop_uge_k = vmc.CodeLOOP_UGE_K,
    loop_eq_k = vmc.CodeLOOP_EQ_K,
    loop_ne_k = vmc.CodeLOOP_NE_K,
    loop_eq_8 = vmc.CodeLOOP_EQ_8,
    loop_ne_8 = vmc.CodeLOOP_NE_8,
    loop_eq_8k = vmc.CodeLOOP_EQ_8K,
    loop_ne_8k = vmc.CodeLOOP_NE_8K,
    loop_flt = vmc.CodeLOOP_FLT,
    loop_fle = vmc.CodeLOOP_FLE,
    loop_fnlt = vmc.CodeLOOP_FNLT,
    loop_fnle = vmc.CodeLOOP_FNLE,
    loop_feq = vmc.CodeLOOP_FEQ,
    loop_fne = vmc.CodeLOOP_FNE,
    loop_t = vmc.CodeLOOP_T,
    loop_f = vmc.CodeLOOP_F,

    release_opt = vmc.CodeReleaseOpt,
    release = vmc.CodeRelease,
    dtor_str = vmc.CodeDTOR_STR,
    copy_str = vmc.CodeCOPY_STR,
    /// `dtor_str` and `copy_str` of a string in registers.
    dtor_str_l = vmc.CodeDTOR_STR_L,
    copy_str_l = vmc.CodeCOPY_STR_L,

    chk_stk = vmc.CodeCHK_STK,
    call = vmc.CodeCALL,
    call_host = vmc.CodeCALL_HOST,
    call_trait = vmc.CodeCALL_TRAIT,
    ret_0 = vmc.CodeRET_0,
    ret = vmc.CodeRET,
    ret_n = vmc.CodeRET_N,
    call_ptr = vmc.CodeCALL_PTR,
    call_union = vmc.CodeCALL_UNION,

    load_8 = vmc.CodeLOAD_8,
    load_16 = vmc.CodeLOAD_16,
    load_32 = vmc.CodeLOAD_32,
    load_64 = vmc.CodeLOAD_64,
    load_2w = vmc.CodeLOAD_2W,
    load_3w = vmc.CodeLOAD_3W,
    load_4w = vmc.CodeLOAD_4W,
    load_n = vmc.CodeLOAD_N,
    /// `add_mul_i16` and a load: dst, base, index, scale, offset.
    load_8x = vmc.CodeLOAD_8X,
    load_64x = vmc.CodeLOAD_64X,

    closure = vmc.CodeCLOSURE,
    cmp_8 = vmc.CodeCMP_8,
    cmp = vmc.CodeCMP,
    cmp_str = vmc.CodeCMP_STR,
    /// dst, a pointer to a `str`: its length.
    str_len = vmc.CodeSTR_LEN,
    /// dst, a pointer to a `str`, an index: the byte, or a panic out of bounds.
    str_byte = vmc.CodeSTR_BYTE,
    /// dst, two pointers to `str`s: -1, 0 or 1 as the first sorts before, equal to or after the second.
    str_order = vmc.CodeSTR_ORDER,

    feq32 = vmc.CodeFEQ32,
    flt32 = vmc.CodeFLT32,
    fgt32 = vmc.CodeFGT32,
    fle32 = vmc.CodeFLE32,
    fge32 = vmc.CodeFGE32,
    fadd32 = vmc.CodeFADD32,
    fsub32 = vmc.CodeFSUB32,
    fmul32 = vmc.CodeFMUL32,
    fdiv32 = vmc.CodeFDIV32,
    fmod32 = vmc.CodeFMOD32,
    fneg32 = vmc.CodeFNEG32,

    feq = vmc.CodeFEQ,
    flt = vmc.CodeFLT,
    fgt = vmc.CodeFGT,
    fle = vmc.CodeFLE,
    fge = vmc.CodeFGE,
    fadd = vmc.CodeFADD,
    fsub = vmc.CodeFSUB,
    fmul = vmc.CodeFMUL,
    fdiv = vmc.CodeFDIV,
    fmod = vmc.CodeFMOD,
    fneg = vmc.CodeFNEG,

    lt = vmc.CodeLT,
    gt = vmc.CodeGT,
    le = vmc.CodeLE,
    ge = vmc.CodeGE,
    ult = vmc.CodeULT,
    ugt = vmc.CodeUGT,
    ule = vmc.CodeULE,
    uge = vmc.CodeUGE,

    new = vmc.CodeNEW,
    trait = vmc.CodeTrait,

    addr = vmc.CodeADDR,
    unwrap_addr = vmc.CodeUnwrapAddr,
    unwrap_nz = vmc.CodeUnwrapNZ,

    store_8 = vmc.CodeSTORE_8,
    store_16 = vmc.CodeSTORE_16,
    store_32 = vmc.CodeSTORE_32,
    store_64 = vmc.CodeSTORE_64,
    store_2w = vmc.CodeSTORE_2W,
    store_3w = vmc.CodeSTORE_3W,
    store_4w = vmc.CodeSTORE_4W,
    store_n = vmc.CodeSTORE_N,
    /// `add_mul_i16` and a store: base, index, scale, offset, src.
    store_8x = vmc.CodeSTORE_8X,
    store_64x = vmc.CodeSTORE_64X,
    memsetz = vmc.CodeMEMSETZ,

    ret_gen = vmc.CodeRET_GEN,
    ret_y = vmc.CodeRET_Y,
    gen_next = vmc.CodeGEN_NEXT,
    gen_end = vmc.CodeGEN_END,
    fiber_resume = vmc.CodeFIBER_RESUME,
    suspend_op = vmc.CodeSUSPEND,
    fiber_end = vmc.CodeFIBER_END,
    retain_nz = vmc.CodeRetainNZ,
    retain = vmc.CodeRetain,
    captured = vmc.CodeCaptured,

    and_ = vmc.CodeAND,
    and_64 = vmc.CodeAnd64,
    or_ = vmc.CodeOR,
    xor = vmc.CodeXOR,
    not = vmc.CodeNOT,
    lsl = vmc.CodeLSL,
    lsr = vmc.CodeLSR,
    asr = vmc.CodeASR,
    add = vmc.CodeAdd,
    add_i16 = vmc.CodeAddI16,
    add_mul_i16 = vmc.CodeAddMulI16,
    sub = vmc.CodeSub,
    imul = vmc.CodeIMUL,
    mul = vmc.CodeMUL,
    idiv = vmc.CodeIDIV,
    div = vmc.CodeDIV,
    mod = vmc.CodeMOD,
    imod = vmc.CodeIMOD,
    pow = vmc.CodePow,
    neg = vmc.CodeNeg,
    /// Signed `+`, `-` and `*` that panic with 'Integer overflow.' when the result does not fit in `bits` (the last
    /// operand). The plain ops wrap: they are for `Raw` types and for addresses.
    add_ovf = vmc.CodeAddOvf,
    sub_ovf = vmc.CodeSubOvf,
    mul_ovf = vmc.CodeMulOvf,
    add_i16_ovf = vmc.CodeAddI16Ovf,
    mul_i16_ovf = vmc.CodeMulI16Ovf,
    /// 64-bit operations with an immediate right operand that needs no check.
    idiv_k = vmc.CodeIDIV_K,
    imod_k = vmc.CodeIMOD_K,
    lsl_k = vmc.CodeLSL_K,
    lsr_k = vmc.CodeLSR_K,
    neg_ovf = vmc.CodeNegOvf,
    zext = vmc.CodeZEXT,
    sext = vmc.CodeSEXT,
    f2i = vmc.CodeF2I,
    f32_2i = vmc.CodeF32_2I,
    i2f = vmc.CodeI2F,
    i2f32 = vmc.CodeI2F32,
    u2f = vmc.CodeU2F,
    u2f32 = vmc.CodeU2F32,
    fabs = vmc.CodeFABS,
    f32abs = vmc.CodeF32ABS,
    fn_vm = vmc.CodeFN_VM,
    fn_host = vmc.CodeFN_HOST,
    fn_union = vmc.CodeFN_UNION,
    extern_func = vmc.CodeExternFunc,
    /// Follows a call of a `#[bind]` function that returns an error set. Panics when the error is not in the set.
    /// [ret reg] [0: `E`, 1: `E!T`, | 2: through a value, the operand is the return type] [*cy.Func or *cy.Type u48]
    chk_err_set = vmc.CodeCHK_ERR_SET,

    /// `@releaseOnly`: takes one off the count of an object and says whether that was the last one.
    release_only = vmc.CodeReleaseOnly,
    /// `add_i16 x, x, 1` and `loop_lt x, end` in one: the end of a loop over a range.
    loop_inc_lt = vmc.CodeLOOP_INC_LT,
    /// `@freeObject`: object, size.
    free_object = vmc.CodeFREE_OBJECT,
    /// Records a borrow that a call, a loop or a local keeps, and gives its id: address, size, flags (`mir.MarkFlags`),
    /// the text of the place (4 words). It panics when the borrow cannot be with another.
    borrow_mark = vmc.CodeBORROW_MARK,
    /// The same for a trait object, whose header gives the size: the object, the text of the place (4 words).
    borrow_mark_dyn = vmc.CodeBORROW_MARK_DYN,
    borrow_end = vmc.CodeBORROW_END,
    borrow_check = vmc.CodeBORROW_CHECK,
    /// `const_64` for the address of a global that holds heap values: panics in a spawned thread.
    /// [dst] [address u64] [*cy.Sym u48]
    global_addr = vmc.CodeGLOBAL_ADDR,

    cast = vmc.CodeCast,
    castAbstract = vmc.CodeCastAbstract,

    await_op = vmc.CodeAWAIT,

    nop32 = vmc.CodeNOP32,
    nops = vmc.CodeNOPS,
    trap = vmc.CodeTRAP,
    trap_debug = vmc.CodeTRAP_DEBUG,

    /// Indicates the end of the main script.
    end = vmc.CodeEND,
};

test "bytecode internals." {
    try t.eq(212, std.enums.values(OpCode).len);
    try t.eq(@sizeOf(Inst), 2);
    try t.eq(@sizeOf(DebugSym), 16);
}

pub const PtrLayoutContext = struct {
    pub fn hash(_: @This(), key: []const PtrEntry) u64 {
        var c = std.hash.Wyhash.init(0);
        c.update(std.mem.sliceAsBytes(key));
        return c.final();
    }
    pub fn eql(_: @This(), a: []const PtrEntry, b: []const PtrEntry) bool {
        return std.mem.eql(u8, std.mem.sliceAsBytes(a), std.mem.sliceAsBytes(b));
    }
};

/// A register of a frame that holds a pointer in its layout (`ByteCodeBuffer.ptr_layouts`). Hashed as bytes, so it
/// has no padding.
pub const PtrEntry = extern struct {
    slot: PtrSlot,
    reg: u32,
    pad: u32 = 0,

    comptime {
        std.debug.assert(@sizeOf(PtrEntry) == 16);
    }
};

/// One register of a frame's pointer layout (`bc_emit.mark_stack_ptr_regs`, `thread.patch_frame_ptrs`).
/// A register inside a result, a choice or an option with a tag holds a pointer only in some cases. Up to two
/// tag checks, outermost first, say which: the register `back` registers before this one holds a tag whose bit
/// is set in `tags`. `back == 0` is no check. A check that does not fit is left out, which only makes the
/// register patched in more cases (the range check of the value still applies).
pub const PtrSlot = packed struct(u64) {
    /// The register holds a pointer: the whole value, or its lower 4 bytes on a 32-bit target.
    ptr: bool = false,
    /// On a 32-bit target, the upper 4 bytes hold a pointer: a struct packs two 4 byte fields in one register.
    ptr_hi: bool = false,
    /// On a 32-bit target, the two halves are pointers in different cases of the choice whose tag is `back0`
    /// registers before: the lower half when the tag's bit is set in `tags0`, the upper half when it is set in
    /// `tags1`. There is no second check then (`back1` is 0).
    split: bool = false,
    back0: u14 = 0,
    tags0: u16 = 0,
    back1: u15 = 0,
    tags1: u16 = 0,

    pub const max_back = std.math.maxInt(u14);
    /// A tag value above this has no bit.
    pub const max_tag = 15;

    pub fn eql(a: PtrSlot, b: PtrSlot) bool {
        return @as(u64, @bitCast(a)) == @as(u64, @bitCast(b));
    }

    /// Whether the register holds a pointer in either half.
    pub fn any(self: PtrSlot) bool {
        return self.ptr or self.ptr_hi;
    }
};
