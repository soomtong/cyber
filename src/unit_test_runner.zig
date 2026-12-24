//! The test runner of lib-test, cli-test and lsp-test. It does what the terminal mode of Zig's default runner does:
//! each test gets its own testing allocator and Io, and a leak or a logged error fails the run. Unlike in the default
//! runner, the allocator records no stack trace unless `CYBER_TEST_STACK_FRAMES` asks for one
//! (docs/decisions/project_test_alloc_stack_traces.md).
//! behavior-test and trace-test use test_runner.zig, which also sets up the VM harness of test/setup.zig.
const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;

pub const std_options: std.Options = .{
    .logFn = log,
};

var log_err_count: usize = 0;

pub fn main(init: std.process.Init.Minimal) void {
    const frames = stackTraceFrames(init.environ);
    const tests = builtin.test_functions;
    var ok_count: usize = 0;
    var skip_count: usize = 0;
    var fail_count: usize = 0;
    var leak_count: usize = 0;
    for (tests, 0..) |test_fn, i| {
        testing.allocator_instance = .init(std.heap.page_allocator, .{
            .stack_trace_frames = frames,
            .canary = 0xc3a701ba,
            .check_write_after_free = true,
        });
        testing.io_instance = .init(testing.allocator, .{
            .argv0 = .init(init.args),
            .environ = init.environ,
        });
        testing.log_level = .warn;
        testing.environ = init.environ;

        std.debug.print("{d}/{d} {s}...", .{ i + 1, tests.len, test_fn.name });
        const res = test_fn.func();
        // The error return trace of a failed test is printed before the deinits, which could add frames to it.
        if (res) |_| {
            ok_count += 1;
            std.debug.print("OK\n", .{});
        } else |err| switch (err) {
            error.SkipZigTest => {
                skip_count += 1;
                std.debug.print("SKIP\n", .{});
            },
            else => {
                fail_count += 1;
                std.debug.print("FAIL ({t})\n", .{err});
                if (@errorReturnTrace()) |trace| {
                    std.debug.dumpErrorReturnTrace(trace);
                }
            },
        }
        testing.io_instance.deinit();
        const leaks = testing.allocator_instance.deinit();
        if (leaks != 0) {
            // The allocator printed each leaked block, and where it was allocated when `CYBER_TEST_STACK_FRAMES` is set.
            leak_count += 1;
            std.debug.print("{s} leaked {d} blocks\n", .{ test_fn.name, leaks });
        }
    }
    if (ok_count == tests.len) {
        std.debug.print("All {d} tests passed.\n", .{ok_count});
    } else {
        std.debug.print("{d} passed; {d} skipped; {d} failed.\n", .{ ok_count, skip_count, fail_count });
    }
    if (log_err_count != 0) std.debug.print("{d} errors were logged.\n", .{log_err_count});
    if (leak_count != 0) std.debug.print("{d} tests leaked memory.\n", .{leak_count});
    if (leak_count != 0 or log_err_count != 0 or fail_count != 0) std.process.exit(1);
}

/// Handles a log message as Zig's default runner does: an error log fails the run, and only messages up to
/// `testing.log_level` are printed.
pub fn log(
    comptime message_level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    if (@backingInt(message_level) <= @backingInt(std.log.Level.err)) {
        log_err_count +|= 1;
    }
    if (@backingInt(message_level) <= @backingInt(testing.log_level)) {
        std.debug.print("[" ++ @tagName(scope) ++ "] (" ++ @tagName(message_level) ++ "): " ++ format ++ "\n", args);
    }
}

/// Returns how many stack frames the testing allocator records for each allocation: `CYBER_TEST_STACK_FRAMES`, 0 by
/// default. The same as `stackTraceFrames` in test_runner.zig.
fn stackTraceFrames(environ: std.process.Environ) usize {
    if (builtin.cpu.arch.isWasm()) return 0;
    const val = environ.getAlloc(std.heap.page_allocator, "CYBER_TEST_STACK_FRAMES") catch return 0;
    defer std.heap.page_allocator.free(val);
    return std.fmt.parseInt(usize, val, 10) catch 0;
}
