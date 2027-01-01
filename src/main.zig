const std = @import("std");
const win32 = @import("win32.zig");
const builtin = @import("builtin");
const build_config = @import("build_config");
const stdx = @import("stdx");
const app_debug = @import("app_debug.zig");
const c = @import("capi.zig");
const log = std.log.scoped(.main);
const cli = @import("cli.zig");
const os_mod = @import("std/os.zig");
const fmt = @import("fmt.zig");
const format_cli = @import("format_cli.zig");
const doc_cli = @import("doc_cli.zig");
const check_cli = @import("check_cli.zig");
const test_cli = @import("test_cli.zig");
const is_wasi = builtin.target.os.tag == .wasi;

test {
    std.testing.refAllDecls(cli);
    _ = doc_cli;
    _ = check_cli;
    if (!is_wasi) _ = test_cli;
}

var verbose = false;
var reload = false;
var backend: c.Backend = c.BackendVM;
var dumpStats = false; // Only for trace build.

const CP_UTF8 = 65001;
var prevWinConsoleOutputCP: u32 = undefined;

// Default VM.
var gvm: *c.VM = undefined;

pub fn main(init: std.process.Init.Minimal) !void {
    if (!is_wasi) {
        app_debug.attachSegfaultHandler(sig_handler);
    }
    // The manual is embedded in the CLI: `.doc` of a REPL that a script starts (`cli.repl()`) and `cli.repl_doc`
    // print it too, not only the REPL of `cyber` (N-271).
    cli.doc_hook = &replDoc;

    if (builtin.target.os.tag == .windows) {
        prevWinConsoleOutputCP = win32.GetConsoleOutputCP();
        _ = win32.SetConsoleOutputCP(CP_UTF8);
    }
    defer {
        if (builtin.target.os.tag == .windows) {
            _ = win32.SetConsoleOutputCP(prevWinConsoleOutputCP);
        }
    }

    const alloc = cli.getAllocator();
    defer cli.deinitAllocator();

    os_mod.process_args = init.args;
    var args_arena: std.heap.ArenaAllocator = .init(alloc);
    defer args_arena.deinit();
    const args = try init.args.toSlice(args_arena.allocator());

    var cmd = Command.repl;
    var arg0: ?[]const u8 = null;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (arg[0] == '-') {
            if (std.mem.eql(u8, arg, "-v")) {
                verbose = true;
            } else if (std.mem.eql(u8, arg, "-r")) {
                reload = true;
            } else if (std.mem.eql(u8, arg, "-vm")) {
                backend = c.BackendVM;
            } else if (std.mem.eql(u8, arg, "-jit")) {
                backend = c.BackendJIT;
            } else if (cmd == .repl and isEvalOption(arg)) {
                // `python -c`, `perl -e`, `node -e`: a one-line program. Unrecognized options are ignored, so without this
                // the code would be read as the path of the source file.
                std.debug.print("error: Cyber has no `{s}` option. Write the code to a file and run `cyber file.cy`.\n", .{arg});
                exit(2);
            } else if (isRemovedBackendOption(arg)) {
                // Unrecognized options are ignored, so say that these two are gone instead of running on the VM.
                std.debug.print("error: The C backend ({s}) was removed. Run without the option.\n", .{arg});
                exit(1);
            } else if (std.mem.eql(u8, arg, "-h")) {
                cmd = .help;
            } else if (std.mem.eql(u8, arg, "--help")) {
                cmd = .help;
            } else if (std.mem.eql(u8, arg, "--version")) {
                cmd = .version;
            } else {
                if (build_config.trace) {
                    if (std.mem.eql(u8, arg, "-stats")) {
                        dumpStats = true;
                        continue;
                    }
                }
                // Ignore unrecognized options so a script can use them.
            }
        } else {
            if (cmd == .repl) {
                if (std.mem.eql(u8, arg, "compile")) {
                    cmd = .compile;
                } else if (std.mem.eql(u8, arg, "fmt")) {
                    // The rest of the arguments belong to the formatter.
                    cmd = .fmt;
                    i += 1;
                    break;
                } else if (std.mem.eql(u8, arg, "check")) {
                    // The rest of the arguments belong to `cyber check`.
                    cmd = .check;
                    i += 1;
                    break;
                } else if (std.mem.eql(u8, arg, "test")) {
                    // The rest of the arguments belong to `cyber test`.
                    cmd = .@"test";
                    i += 1;
                    break;
                } else if (std.mem.eql(u8, arg, "doc")) {
                    // The rest of the arguments belong to `cyber doc`.
                    cmd = .doc;
                    i += 1;
                    break;
                } else if (std.mem.eql(u8, arg, "version")) {
                    cmd = .version;
                } else if (std.mem.eql(u8, arg, "help")) {
                    cmd = .help;
                } else {
                    cmd = .eval;
                    if (arg0 == null) {
                        arg0 = arg;
                        os_mod.argv_start = i;
                        break;
                    }
                }
            } else {
                if (arg0 == null) {
                    arg0 = arg;
                    break;
                }
            }
        }
    }

    switch (cmd) {
        .eval => {
            const path = arg0 orelse return error.MissingFilePath;
            try evalPath(alloc, path);
        },
        .compile => {
            const path = arg0 orelse return error.MissingFilePath;
            try compilePath(alloc, path);
        },
        .fmt => {
            const code = try format_cli.main(alloc, args[@min(i, args.len)..]);
            if (code != 0) {
                exit(code);
            }
        },
        .check => {
            const code = try check_cli.main(alloc, args[@min(i, args.len)..], stderrTakesColor(alloc));
            if (code != 0) {
                exit(code);
            }
        },
        .@"test" => {
            if (is_wasi) {
                // A test file runs in a process of its own, and WASI cannot start one.
                std.debug.print("error: `cyber test` is not supported on WASI. Run a test file with `cyber file_test.cy`.\n", .{});
                exit(1);
            }
            const code = try test_cli.main(alloc, args[@min(i, args.len)..]);
            if (code != 0) {
                exit(code);
            }
        },
        .doc => {
            const code = try doc_cli.main(alloc, args[@min(i, args.len)..], c.version());
            if (code != 0) {
                exit(code);
            }
        },
        .help => {
            help();
        },
        .version => {
            version();
        },
        .repl => {
            try repl(alloc);
        },
    }
}

fn exit(code: u8) noreturn {
    if (builtin.target.os.tag == .windows) {
        _ = win32.SetConsoleOutputCP(prevWinConsoleOutputCP);
    }
    std.process.exit(code);
}

const Command = enum {
    eval,
    compile,
    fmt,
    check,
    @"test",
    doc,
    help,
    version,
    repl,
};

/// Whether compile error summaries written to stderr should color the reported range: only when stderr is
/// a terminal that takes ANSI escape codes. `NO_COLOR` turns it off, `CLICOLOR_FORCE` turns it on for a pipe.
fn stderrTakesColor(alloc: std.mem.Allocator) bool {
    const mode = std.Io.Terminal.Mode.detect(stdx.io(), std.Io.File.stderr(), envIsSet(alloc, "NO_COLOR"), envIsSet(alloc, "CLICOLOR_FORCE")) catch return false;
    return mode == .escape_codes;
}

fn isEvalOption(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "-e") or std.mem.eql(u8, arg, "-c");
}

test "CLI: -e and -c ask for a file." {
    try std.testing.expect(isEvalOption("-e"));
    try std.testing.expect(isEvalOption("-c"));
    try std.testing.expect(!isEvalOption("-r"));
}

/// Whether `arg` is an option of a removed backend. The CLI reports it instead of ignoring it.
fn isRemovedBackendOption(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "-tcc") or std.mem.eql(u8, arg, "-cc");
}

test "CLI: -tcc and -cc are reported as removed." {
    try std.testing.expect(isRemovedBackendOption("-tcc"));
    try std.testing.expect(isRemovedBackendOption("-cc"));
    try std.testing.expect(!isRemovedBackendOption("-vm"));
    try std.testing.expect(!isRemovedBackendOption("-c"));
}

/// Whether the environment variable `key` is present and not empty.
fn envIsSet(alloc: std.mem.Allocator, key: []const u8) bool {
    const val = stdx.getEnvVarOwned(alloc, key) catch return false;
    defer alloc.free(val);
    return val.len > 0;
}

fn compilePath(alloc: std.mem.Allocator, path: []const u8) !void {
    c.setVerbose(verbose);

    const vm = c.vm_initx(alloc);
    defer c.vm_deinit(vm);
    gvm = vm;
    try cli.init_cli(vm, alloc);
    c.vm_set_error_color(vm, stderrTakesColor(alloc));
    defer cli.deinit_cli(vm);

    var config = c.defaultCompileConfig();
    config.single_run = builtin.mode == .fast;
    config.backend = backend;
    const res = c.vm_compile_path(vm, path, config);
    if (res != c.Success) {
        switch (res) {
            c.ErrorCompile => {
                if (!c.silent()) {
                    const report = c.vm_compile_error_summary(vm);
                    defer c.vm_freeb(vm, report);
                    std.debug.print("{s}", .{report});
                }
                exit(1);
            },
            else => {
                std.debug.panic("unexpected {}\n", .{res});
            },
        }
    }
    c.vm_dump_bytecode(vm);
}

/// The command `.doc` of the REPL prints what `cyber doc` prints.
fn replDoc(alloc: std.mem.Allocator, args: []const []const u8) anyerror!void {
    _ = try doc_cli.main(alloc, args, c.version());
}

fn repl(alloc: std.mem.Allocator) !void {
    c.setVerbose(verbose);

    const vm: *c.VM = c.vm_initx(alloc);
    defer c.vm_deinit(vm);
    gvm = vm;

    try cli.init_cli(vm, alloc);
    c.vm_set_error_color(vm, stderrTakesColor(alloc));
    defer cli.deinit_cli(vm);

    const a: *cli.App = @ptrCast(@alignCast(c.vm_user_data(vm)));
    a.config.reload = reload;
    // The REPL bootstrap is an in-memory chunk, not a file, so the resolver must not `realpath` its uri.
    try a.mod_uris.putNoClobber(alloc, "main", "main");

    var config = c.defaultEvalConfig();
    config.single_run = builtin.mode == .fast;
    config.backend = c.BackendVM;

    const src =
        \\use cli
        \\
        \\cli.repl()
        \\
        ;
    var eval_res: c.EvalResult = undefined;
    const res = c.vm_evalx(vm, "main", src, config, &eval_res);
    if (res != c.Success) {
        const thread = c.vm_main_thread(vm);
        switch (res) {
            c.Await => reportAbandonedAwait(vm),
            c.ErrorPanic => {
                if (!c.silent()) {
                    const report = c.thread_panic_summary(thread);
                    defer c.vm_freeb(vm, report);
                    std.debug.print("{s}", .{report});
                }
            },
            c.ErrorCompile => {
                if (!c.silent()) {
                    const report = c.vm_compile_error_summary(vm);
                    defer c.vm_freeb(vm, report);
                    std.debug.print("{s}", .{report});
                }
            },
            else => {
                std.debug.print("unexpected {}\n", .{res});
            },
        }
        if (builtin.mode == .debug) {
            return error.EvalError;
        } else {
            exit(1);
        }
    }

    if (verbose) {
        // std.debug.print("\n==VM Info==\n", .{});
        // try vm.dumpInfo();
    }
    const main_thread = c.vm_main_thread(vm);
    if (build_config.trace and dumpStats) {
        c.thread_dump_stats(main_thread);
    }
    if (c.TRACE()) {
        const grc = c.thread_rc(main_thread);
        if (grc != 0) {
            std.debug.print("unreleased refcount: {}\n", .{grc});
            c.thread_dump_live_objects(main_thread);
        }
    }
}

/// Resumes an eval that awaits a future (`first` is its result) at each next timer, until it ends or no timer is
/// left. Returns the last result code. The CLI is not a host that completes futures, but a timer (a scope deadline, a
/// sleeping fiber) can complete the future or cancel its fiber. Without timers nothing completes the future: the
/// caller then drops the eval and reports it like a panic at the `await` (`reportAbandonedAwait`).
fn resumeAtTimers(vm: *c.VM, first: c.ResultCode, eval_res: *c.EvalResult) c.ResultCode {
    var res = first;
    while (res == c.Await) {
        const ns = c.vm_next_timer(vm);
        if (ns < 0) break;
        // Fibers that wait for sockets go on when one is ready, before the time.
        if (ns > 0) c.vm_wait(vm, ns);
        res = c.vm_resume(vm, eval_res);
    }
    return res;
}

/// Drops the suspended eval and prints the panic report that names its `await`.
fn reportAbandonedAwait(vm: *c.VM) void {
    c.vm_abandon(vm);
    if (!c.silent()) {
        const report = c.thread_panic_summary(c.vm_main_thread(vm));
        defer c.vm_freeb(vm, report);
        std.debug.print("{s}", .{report});
    }
}

fn evalPath(alloc: std.mem.Allocator, path: []const u8) !void {
    c.setVerbose(verbose);

    const vm: *c.VM = c.vm_initx(alloc);
    defer c.vm_deinit(vm);
    gvm = vm;

    try cli.init_cli(vm, alloc);
    c.vm_set_error_color(vm, stderrTakesColor(alloc));
    defer cli.deinit_cli(vm);

    const a: *cli.App = @ptrCast(@alignCast(c.vm_user_data(vm)));
    a.config.reload = reload;

    var config = c.defaultEvalConfig();
    config.single_run = builtin.mode == .fast;
    config.backend = backend;

    var eval_res: c.EvalResult = undefined;
    const res = resumeAtTimers(vm, c.vm_eval_path(vm, path, config, &eval_res), &eval_res);
    if (res != c.Success) {
        switch (res) {
            c.Await => reportAbandonedAwait(vm),
            c.ErrorPanic => {
                if (!c.silent()) {
                    const thread = c.vm_main_thread(vm);
                    const report = c.thread_panic_summary(thread);
                    defer c.vm_freeb(vm, report);
                    std.debug.print("{s}", .{report});
                }
            },
            c.ErrorCompile => {
                if (!c.silent()) {
                    const report = c.vm_compile_error_summary(vm);
                    defer c.vm_freeb(vm, report);
                    std.debug.print("{s}", .{report});
                }
            },
            else => {
                std.debug.print("unexpected {}\n", .{res});
            },
        }
        if (builtin.mode == .debug) {
            return error.EvalError;
        } else {
            exit(1);
        }
    }

    if (verbose) {
        if (eval_res.res_t != c.TypeVoid) {
            const val_s = c.value_desc(vm, eval_res.res_t, eval_res.res);
            defer c.vm_freeb(vm, val_s);
            std.debug.print("\nmain return: {s}", .{val_s});
        }
        // std.debug.print("\n==VM Info==\n", .{});
        // try c.vm_dump_info() vm.dumpInfo();
    }
    const main_thread = c.vm_main_thread(vm);
    if (build_config.trace and dumpStats) {
        c.thread_dump_stats(main_thread);
    }
    if (c.TRACE()) {
        // What `main` returned is still owned by the VM. It is not a leak.
        c.vm_release_result(vm);
        const grc = c.thread_rc(main_thread);
        if (grc != 0) {
            std.debug.print("unreleased refcount: {}\n", .{grc});
            c.thread_dump_live_objects(main_thread);
        }
    }
}

/// Writes to stdout, so `cyber --version` and `cyber help` can be piped or captured.
fn printOut(comptime format: []const u8, args: anytype) void {
    const out = std.fmt.allocPrint(std.heap.page_allocator, format, args) catch return;
    defer std.heap.page_allocator.free(out);
    std.Io.File.stdout().writeStreamingAll(stdx.io(), out) catch {};
}

fn help() void {
    printOut(
        \\Cyber {s}
        \\
        \\Usage: cyber [command?] [options] [source]
        \\
        \\Commands:
        \\  cyber                   Run the REPL.
        \\  cyber [source]          Compile and run.
        \\  cyber compile [source]  Compile and dump the code.
        \\  cyber check path...     Compile without running and print the errors. See `cyber check --help`.
        \\  cyber fmt [path...]     Reformat source files in place. See `cyber fmt --help`.
        \\  cyber test [path...]    Run the `*_test.cy` files, each in a process of its own. See `cyber test --help`.
        \\  cyber doc [topic]       Print the manual. `cyber doc --for-agents` prints a guide for agents,
        \\                          `cyber doc --skill <dir>` writes it as an agent skill.
        \\  cyber help              Print usage.
        \\  cyber version           Print version number. Also `cyber --version`.
        \\
        \\Backend options:
        \\  -vm     Compile to bytecode. (Default)
        \\          Fast build, slow perf.
        \\
        \\General options:
        \\  -r      Refetch url imports and cached assets.
        \\  -v      Verbose.
        \\                            
        \\`cyber compile` options:
        \\
    , .{c.version()});
}

fn version() void {
    printOut("{s}\n", .{c.full_version()});
}

pub fn panic(msg: []const u8, trace: ?*std.lang.StackTrace, ret_addr: ?usize) noreturn {
    _ = trace;
    _ = ret_addr;
    app_debug.defaultPanic(msg, @returnAddress(), panic_handler);
}

fn panic_handler() !void {
    try app_debug.vm_panic_handler(gvm);
}

fn sig_handler(sig: app_debug.Sig, info: *const std.posix.siginfo_t, ctx_ptr: ?*anyopaque) callconv(.c) void {
    app_debug.handleSegfaultPosix(sig, info, ctx_ptr, sig_handler_inner);
}

fn sig_handler_inner() callconv(.c) void {
    app_debug.vm_segv_handler(gvm) catch |err| {
        std.debug.panic("failed during segfault: {}", .{err});
    };
}
