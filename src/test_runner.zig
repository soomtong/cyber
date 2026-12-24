const std = @import("std");
const builtin = @import("builtin");

/// Template for a custom test runner.
pub fn main(init: std.process.Init.Minimal) !void {
    test_init(&init.args);
    const frames = stackTraceFrames(init.environ);

    var passed: usize = 0;
    for (builtin.test_functions) |t| {
        // Zig 0.17 leaves the testing allocator and Io to the test runner. Each test gets its own, so that a leak
        // fails the test that made it. Without stack traces unless asked (`stackTraceFrames`).
        std.testing.allocator_instance = .init(std.heap.page_allocator, .{ .stack_trace_frames = frames });
        std.testing.io_instance = .init(std.testing.allocator, .{});

        const res = t.func();
        std.testing.io_instance.deinit();
        const leaks = std.testing.allocator_instance.deinit();

        res catch |err| {
            std.debug.print("{s} fail: {}\n", .{t.name, err});
            if (@errorReturnTrace()) |trace| {
                std.debug.dumpErrorReturnTrace(trace);
            }
            continue;
        };
        if (leaks > 0) {
            // The allocator printed each leaked block, and where it was allocated when `CYBER_TEST_STACK_FRAMES` is set.
            std.debug.print("{s} fail: leaked {} blocks\n", .{t.name, leaks});
            continue;
        }
        passed += 1;
        std.debug.print("{s} passed\n", .{t.name});
    }

    if (passed < builtin.test_functions.len) {
        std.debug.print("Failed. {}/{} tests passed\n", .{passed, builtin.test_functions.len});
        return error.Failed;
    } else {
        std.debug.print("Ok. {} tests passed\n", .{passed});
    }
}

/// Returns how many stack frames a testing allocator records for each allocation: `CYBER_TEST_STACK_FRAMES`, 0 by
/// default. Recording them unwinds the stack for every allocation and took almost 90% of a Debug test run
/// (docs/decisions/project_test_alloc_stack_traces.md). Set the variable, e.g. to 7, to see where a leaked block was
/// allocated.
/// `unit_test_runner.zig` and `VMrunner.init` (test/setup.zig) read the same variable.
fn stackTraceFrames(environ: std.process.Environ) usize {
    if (builtin.cpu.arch.isWasm()) return 0;
    const val = environ.getAlloc(std.heap.page_allocator, "CYBER_TEST_STACK_FRAMES") catch return 0;
    defer std.heap.page_allocator.free(val);
    return std.fmt.parseInt(usize, val, 10) catch 0;
}

/// `args` points to a `std.process.Args`.
extern fn test_init(args: *const anyopaque) void;

extern fn zpanic(msg: [*]const u8, msg_len: usize, first_trace_addr: usize) noreturn;

pub fn panic(msg: []const u8, trace: ?*std.lang.StackTrace, ret_addr: ?usize) noreturn {
    _ = trace;
    _ = ret_addr;
    zpanic(msg.ptr, msg.len, @returnAddress());
}