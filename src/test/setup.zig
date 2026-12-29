const std = @import("std");
const stdx = @import("stdx");
const t = stdx.testing;
const builtin = @import("builtin");
const is_wasm = builtin.target.cpu.arch.isWasm();
const test_config = @import("test_config");
const app_debug = @import("../app_debug.zig");
const cli = @import("../cli.zig");
const os_mod = @import("../std/os.zig");
const c = @import("../capi.zig");
const log = std.log.scoped(.setup);


pub const Config = struct {
    uri: []const u8 = "src/test/main.cy",

    cli: bool = true,

    /// Don't print panic errors.
    silent: bool = true,

    // Whether to collectCycles at end of eval.
    cleanupGC: bool = false,

    preEval: ?*const fn (run: *VMrunner) void = null,

    debug: bool = false,

    reload: bool = false,

    ctx: ?*anyopaque = null,

    chdir: ?[]const u8 = null,

    pub fn withReload(self: Config) Config {
        var new = self;
        new.reload = true;
        return new;
    }

    pub fn withSilent(self: Config) Config {
        var new = self;
        new.silent = true;
        return new;
    }

    pub fn withDebug(self: Config) Config {
        var new = self;
        new.debug = true;
        return new;
    }

    pub fn withChdir(self: Config, dir: []const u8) Config {
        var new = self;
        new.chdir = dir;
        return new;
    }

    pub fn init(uri: []const u8) Config {
        return .{
            .uri = uri,
        };
    }
};

export fn test_init(args: *const anyopaque) void {
    os_mod.process_args = @as(*const std.process.Args, @ptrCast(@alignCast(args))).*;
    if (!is_wasm) {
        app_debug.attachSegfaultHandler(sig_handler);
    }
}

fn sig_handler(sig: app_debug.Sig, info: *const std.posix.siginfo_t, ctx_ptr: ?*anyopaque) callconv(.c) void {
    app_debug.handleSegfaultPosix(sig, info, ctx_ptr, sig_handler_inner);
}

fn sig_handler_inner() callconv(.c) void {
    if (test_vm) |vm| {
        app_debug.vm_segv_handler(@ptrCast(@alignCast(vm))) catch @panic("error");
    }
}

export fn zpanic(msg: [*]const u8, msg_len: usize, first_trace_addr: usize) noreturn {
    app_debug.defaultPanic(msg[0..msg_len], first_trace_addr, panic_handler);
}

fn panic_handler() !void {
    if (test_vm) |vm| {
        try app_debug.vm_panic_handler(@ptrCast(@alignCast(vm)));
    }
}

var test_vm: ?*c.VM = null;

/// The frames the allocator of a VM records for each allocation, from `CYBER_TEST_STACK_FRAMES` (default 0), as
/// `stackTraceFrames` in test_runner.zig reads it for the testing allocator.
fn stackTraceFrames() usize {
    if (is_wasm) return 0;
    const val = stdx.getEnvVarOwned(t.alloc, "CYBER_TEST_STACK_FRAMES") catch return 0;
    defer t.alloc.free(val);
    return std.fmt.parseInt(usize, val, 10) catch 0;
}

fn vm_logger(_: ?*c.VM, str: c.Bytes) callconv(.c) void {
    std.debug.print("{s}\n", .{c.from_bytes(str)});
}

fn logger(str: c.Bytes) callconv(.c) void {
    std.debug.print("{s}\n", .{c.from_bytes(str)});
}

pub const VMrunner = struct {
    vm: *c.VM,
    ctx: ?*anyopaque = null,
    cli: bool,
    main_path: []const u8 = "",

    /// The allocator of this VM alone, so that a leak is reported with the case that made it.
    gpa: *std.heap.SafeAllocator,

    pub fn init(enable_cli: bool) !VMrunner {
        const gpa = try t.alloc.create(std.heap.SafeAllocator);
        errdefer t.alloc.destroy(gpa);
        gpa.* = .init(std.heap.page_allocator, .{ .stack_trace_frames = stackTraceFrames() });
        const vm = c.vm_initx(gpa.allocator());
        test_vm = vm;
        if (enable_cli) {
            try cli.init_cli(vm, gpa.allocator());
        } else {
            c.vm_set_logger(vm, vm_logger);
            c.set_logger(logger);
        }
        return .{
            .vm = @ptrCast(vm),
            .cli = enable_cli,
            .gpa = gpa,
        };
    }

    /// Returns the number of blocks that the VM did not free. The allocator prints each of them.
    pub fn deinit(self: *VMrunner) usize {
        if (self.cli) {
            cli.deinit_cli(self.vm);
        }
        // std.debug.print("total ops: {}\n", .{self.main_trace().totalOpCounts});
        c.vm_deinit(self.vm);
        test_vm = null;
        const leaks = self.gpa.deinit();
        t.alloc.destroy(self.gpa);
        return leaks;
    }

    // pub fn main_trace(self: *VMrunner) *vmc.TraceInfo {
    //     return self.internal().main_thread.c.trace;
    // }

    pub fn expectErrorReport(self: *VMrunner, res: EvalResult, expErr: c.ResultCode, expReport: []const u8) !void {
        var errorMismatch = false;
        if (res.code == c.Success) {
            const val_dump = c.value_desc(self.vm, res.val_t, res.value);
            defer c.vm_freeb(self.vm, val_dump);
            std.debug.print("expected error.{s}, found: {s}\n", .{
                c.from_bytes(c.resultName(expErr)), val_dump,
            });
            return error.TestUnexpectedError;
        } else {
            if (res.code != expErr) {
                std.debug.print("expected error.{s}, found error.{s}\n", .{ c.from_bytes(c.resultName(expErr)), c.from_bytes(c.resultName(res.code)) });
                errorMismatch = true;
                // Continue to compare report.
            }
        }
        const report = try self.getErrorSummary(res.code);
        defer c.vm_freeb(self.vm, report);

        const final_exp = try expand_tmpl_macros(self.main_path, expReport);
        defer t.alloc.free(final_exp);
        try t.eqStr(final_exp, report);

        if (errorMismatch) {
            return error.TestUnexpectedError;
        }
    }

    pub fn expectErrorReport2(self: *VMrunner, res: EvalResult, expReport: []const u8, starts_with: bool) !void {
        const errorMismatch = false;
        if (res.code == c.Success) {
            const val_dump = c.value_desc(self.vm, res.val_t, res.value);
            defer c.vm_freeb(self.vm, val_dump);
            std.debug.print("expected error, found: {s}\n", .{ val_dump });
            return error.TestUnexpectedError;
        }
        // Continue to compare report.
        const report = try self.getErrorSummary(res.code);
        defer c.vm_freeb(self.vm, report);

        if (starts_with) {
            try std.testing.expectStringStartsWith(expReport, report);
        } else {
            const final_exp = try expand_tmpl_macros(self.main_path, expReport);
            defer t.alloc.free(final_exp);
            try t.eqStr(final_exp, report);
        }

        if (errorMismatch) {
            return error.TestUnexpectedError;
        }
    }

    pub fn expectErrorReport3(self: *VMrunner, res: EvalResult, exp_start: []const u8, exp_end: []const u8) !void {
        const errorMismatch = false;
        if (res.code == c.Success) {
            const val_dump = c.value_desc(self.vm, res.val_t, res.value);
            defer c.vm_freeb(self.vm, val_dump);
            std.debug.print("expected error, found: {s}\n", .{ val_dump });
            return error.TestUnexpectedError;
        }
        // Continue to compare report.
        const report = try self.getErrorSummary(res.code);
        defer c.vm_freeb(self.vm, report);
        try std.testing.expectStringStartsWith(report, exp_start);

        const final_exp_end = try expand_tmpl_macros(self.main_path, exp_end);
        defer t.alloc.free(final_exp_end);
        try std.testing.expectStringEndsWith(report, final_exp_end);

        if (errorMismatch) {
            return error.TestUnexpectedError;
        }
    }

    fn getErrorSummary(self: *VMrunner, code: c.ResultCode) ![]const u8 {
        if (code == c.ErrorCompile) {
            return c.vm_compile_error_summary(self.vm);
        } else if (code == c.ErrorPanic) {
            const main_thread = c.vm_main_thread(self.vm);
            return c.thread_panic_summary(main_thread);
        }
        return error.Unsupported;
    }

    pub fn evalPass(run: *VMrunner, config: Config, src: []const u8) !void {
        return run.eval(config, src, null);
    }

    pub fn eval(run: *VMrunner, config: Config, opt_src: ?[]const u8, optCb: ?*const fn (*VMrunner, EvalResult) anyerror!void) !void {
        const vm = run.vm;
        defer {
            if (config.silent) {
                c.setSilent(false);
            }
            if (config.debug) {
                c.setVerbose(false);
                t.setLogLevel(.warn);
            }
        }
        if (config.silent) {
            c.setSilent(true);
        }
        if (config.debug) {
            c.setVerbose(true);
            t.setLogLevel(.debug);
        }

        // Set and restore cwd.
        const io = stdx.io();
        var cwdBuf: [1024]u8 = undefined;
        const cwd = cwdBuf[0..try std.process.currentPath(io, &cwdBuf)];
        if (config.chdir) |chdir| {
            try std.process.setCurrentPath(io, chdir);
        }
        defer {
            if (config.chdir != null) {
                std.process.setCurrentPath(io, cwd) catch @panic("error");
            }
        }

        run.ctx = config.ctx;
        if (config.preEval) |preEval| {
            preEval(run);
        }

        if (!is_wasm) {
            run.main_path = c.vm_resolve(vm, config.uri);
        } else {
            run.main_path = try t.alloc.print("/{s}", .{config.uri});
        }
        defer {
            c.vm_freeb(vm, run.main_path);
        }

        var res: c.EvalResult = undefined;
        const c_config = c.EvalConfig{
            .single_run = false,
            .gen_all_debug_syms = config.debug,
            .backend = c.BackendVM,
        };
        c.vm_reset(vm);
        var res_code: c.ResultCode = undefined;
        if (opt_src) |src| {
            res_code = c.vm_evalx(vm, config.uri, src, c_config, &res);
        } else {
            res_code = c.vm_eval_path(vm, config.uri, c_config, &res);
        }
        // As the CLI (`main.resumeAtTimers`): an eval that waits while timers are left resumes at the next one.
        while (res_code == c.Await) {
            const ns = c.vm_next_timer(vm);
            if (ns < 0) break;
            if (ns > 0) std.Io.sleep(io, .fromNanoseconds(ns), .awake) catch {};
            res_code = c.vm_resume(vm, &res);
        }

        defer {
            const main_thread = c.vm_main_thread(vm);
            if (c.TRACE()) {
                c.vm_release_result(vm);
                const grc = c.thread_rc(main_thread);
                if (grc != 0) {
                    c.thread_dump_live_objects(main_thread);
                    std.debug.panic("unreleased refcount: {}", .{grc});
                }
            }

            const count = c.thread_count_objects(main_thread);
            if (count != 0) {
                c.thread_dump_live_objects(main_thread);
                std.debug.panic("unfreed objects: {}", .{count});
            }
        }

        if (optCb) |cb| {
            const res_ = EvalResult{
                .code = res_code,
                .value = @ptrCast(res.res),
                .val_t = res.res_t,
            };
            cb(run, res_) catch |err| {
                if (err == error.EvalError) {
                    errReport(vm, res_code);
                }
                return err;
            };
        } else {
            if (res_code == c.Success) {
            }
            if (res_code == c.Await) {
                // // Consume all ready tasks.
                // var cont_code = res_code;
                // while (cont_code == c.Await) {
                //     cont_code = vm.runReadyTasks();
                // }
                // if (cont_code != c.Success) {
                //     errReport(vm, cont_code);
                //     return error.EvalError;
                // }
                return error.EvalError;
            } else {
                if (res_code != c.Success) {
                    errReport(vm, res_code);
                    return error.EvalError;
                }
            }
        }
    }
};

pub fn compile(config: Config, opt_src: ?[]const u8) !void {
    var run = try VMrunner.init(config.cli);
    compileInner(&run, config, opt_src) catch |err| {
        _ = run.deinit();
        return err;
    };
    try checkLeaks(run.deinit(), config.uri);
}

/// Fails a case whose VM did not free all of its memory.
fn checkLeaks(leaks: usize, uri: []const u8) !void {
    if (leaks > 0) {
        std.debug.print("leaked {} blocks in {s}\n", .{leaks, uri});
        return error.Leaked;
    }
}

fn compileInner(run: *VMrunner, config: Config, opt_src: ?[]const u8) !void {
    defer {
        if (config.silent) {
            c.setSilent(false);
        }
        if (config.debug) {
            c.setVerbose(false);
            t.setLogLevel(.warn);
        }
    }

    if (config.silent) {
        c.setSilent(true);
    }
    if (config.debug) {
        c.setVerbose(true);
        t.setLogLevel(.debug);
    }

    var compile_c = c.defaultCompileConfig();
    compile_c.single_run = false;
    // .genAllDebugSyms = config.debug,

    var res_code: c.ResultCode = undefined;
    if (opt_src) |src| {
        res_code = c.vm_compile(run.vm, config.uri, src, compile_c);
    } else {
        res_code = c.vm_compile_path(run.vm, config.uri, compile_c);
    }
    if (res_code != c.Success) {
        errReport(run.vm, res_code);
        return error.CompileError;
    }
}

pub const EvalResult = struct {
    code: c.ResultCode,
    value: ?*c.Value,
    val_t: c.TypeId,

    pub fn getValueC(self: EvalResult) !*c.Value {
        if (self.code != c.Success) {
            return error.EvalError;
        }
        return self.value.?;
    }
};

pub fn eval(config: Config, src: ?[]const u8, optCb: ?*const fn (*VMrunner, EvalResult) anyerror!void) !void {
    var run = try VMrunner.init(config.cli);
    run.main_path = config.uri;
    run.eval(config, src, optCb) catch |err| {
        _ = finishEval(&run, config);
        return err;
    };
    try checkLeaks(finishEval(&run, config), config.uri);
}

fn finishEval(run: *VMrunner, config: Config) usize {
    if (config.debug) {
        c.setVerbose(true);
    }
    defer {
        if (config.debug) {
            c.setVerbose(false);
        }
    }
    return run.deinit();
}

pub fn errReport(vm: *c.VM, code: c.ResultCode) void {
    if (c.silent()) {
        return;
    }
    switch (code) {
        c.ErrorPanic => {
            const main_thread = c.vm_main_thread(vm);
            const summary = c.thread_panic_summary(main_thread);
            defer c.vm_freeb(vm, summary);
            std.debug.print("{s}", .{summary});
        },
        c.ErrorCompile => {
            const summary = c.vm_compile_error_summary(vm);
            defer c.vm_freeb(vm, summary);
            std.debug.print("{s}", .{summary});
        },
        c.ErrorUnknown => {
            std.debug.print("Unknown error.\n", .{});
        },
        else => {},
    }
}

pub fn evalPass(config: Config, src: ?[]const u8) !void {
    var final_config = config;
    final_config.silent = false;
    return eval(final_config, src, null);
}

fn expand_tmpl_macros(main_path: []const u8, tmpl: []const u8) ![]const u8 {
    var cur = try t.alloc.dupe(u8, tmpl);
    while (true) {
        if (std.mem.find(u8, cur, "@AbsPath(")) |idx| {
            if (std.mem.findScalarPos(u8, cur, idx, ')')) |endIdx| {
                // Allocating: an expected report with a long trace is longer than any fixed buffer.
                var aw = std.Io.Writer.Allocating.init(t.alloc);
                defer aw.deinit();
                const w = &aw.writer;

                _ = try w.writeAll(cur[0..idx]);
                const basePath = try std.Io.Dir.cwd().realPathFileAlloc(stdx.io(), ".", t.alloc);
                defer t.alloc.free(basePath);
                _ = try w.writeAll(basePath);
                try w.writeByte(std.Io.Dir.path.sep);

                const relPathStart = aw.written().len;
                _ = try w.writeAll(cur[idx+9..endIdx]);
                if (builtin.target.os.tag == .windows) {
                    _ = std.mem.replaceScalar(u8, aw.written()[relPathStart..], '/', '\\');
                }

                _ = try w.writeAll(cur[endIdx+1..]);
                t.alloc.free(cur);
                cur = try t.alloc.dupe(u8, aw.written());
                continue;
            }
        }
        if (std.mem.find(u8, cur, "@MainPath()")) |idx| {
            var aw = std.Io.Writer.Allocating.init(t.alloc);
            defer aw.deinit();
            const w = &aw.writer;

            _ = try w.writeAll(cur[0..idx]);
            _ = try w.writeAll(main_path);
            _ = try w.writeAll(cur[idx+11..]);
            t.alloc.free(cur);
            cur = try t.alloc.dupe(u8, aw.written());
            continue;
        }
        break;
    }
    return cur;
}
