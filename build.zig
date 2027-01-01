const std = @import("std");
const Build = std.Build;
const builtin = @import("builtin");
const config_ = @import("src/config.zig");
const mimalloc_lib = @import("lib/mimalloc/lib.zig");
const tcc_lib = @import("lib/tcc/lib.zig");
const Translator = @import("translate_c").Translator;

// FIND: v0.5.18
const Version = "0.5.18";

var optMalloc: ?Allocator = undefined;
var selinux: bool = undefined;
var vmEngine: config_.Engine = undefined;
var testFilter: ?[]const u8 = undefined;
var trace: bool = undefined;
var no_inline: bool = undefined;
var log_mem: bool = undefined;
var no_cache: bool = undefined;
var test_shards: u32 = undefined;
var optFFI: ?bool = undefined;
var optStatic: ?bool = undefined;
var strip: bool = undefined;
var threads: bool = undefined;

var rtarget: std.Build.ResolvedTarget = undefined;
var target: std.Target = undefined;
var optimize: std.lang.Optimize = undefined;
var dev: bool = undefined;
var build_tag: ?[]const u8 = undefined;
var commit_tag: ?[]const u8 = undefined;
var isystem: []const []const u8 = undefined;

pub const Allocator = enum {
    zig,
    malloc,
    mimalloc,
};

pub fn build(b: *std.Build) !void {
    rtarget = b.standardTargetOptions(.{});
    target = rtarget.result;
    optimize = b.standardOptimizeOption(.{});

    selinux = b.option(bool, "selinux", "Whether you are building on linux distro with selinux. e.g. Fedora.") orelse false;
    testFilter = non_empty(b.option([]const u8, "test-filter", "Run the tests whose name contains this text. A behavior case is named by its path."));
    vmEngine = b.option(config_.Engine, "vm", "Build with `zig` or `c` VM.") orelse .c;
    optMalloc = b.option(Allocator, "malloc", "Override default allocator: `malloc`, `mimalloc`, `zig`");
    optFFI = b.option(bool, "ffi", "Override default FFI: true, false");
    optStatic = b.option(bool, "static", "Override default lib build type: true=static, false=dynamic");
    trace = b.option(bool, "trace", "Enable tracing features.") orelse (optimize == .debug);
    no_inline = b.option(bool, "no-inline", "Do not inline calls in the bytecode, so that the tests run the MIR code of small functions.") orelse false;
    log_mem = b.option(bool, "log-mem", "Log memory traces.") orelse false;
    no_cache = b.option(bool, "no-cache", "Disable caching when running tests.") orelse false;
    test_shards = b.option(u32, "test-shards", "Processes that share the behavior tests and run at once. Default 4.") orelse 4;
    dev = b.option(bool, "dev", "Marks version as dev.") orelse true;
    build_tag = non_empty(b.option([]const u8, "build", "Build number for the version string. Falls back to the BUILD env var."));
    commit_tag = non_empty(b.option([]const u8, "commit", "Short commit hash for the version string. Falls back to the COMMIT env var."));
    isystem = b.option([]const []const u8, "isystem", "System includes.") orelse &.{};
    strip = b.option(bool, "strip", "Override strip.") orelse b: {
        if (optimize != .debug and !trace) {
            // Sometimes there are issues with strip for ReleaseFast + wasi.
            if (target.os.tag != .wasi) {
                break :b true;
            }
        }
        break :b false;
    };
    threads = b.option(bool, "threads", "Enable threads.") orelse b: {
        if (target.os.tag == .wasi) {
            break :b false;
        }
        break :b true;
    };

    var abs_root_path: []const u8 = undefined;
    if (target.os.tag == .wasi) {
        abs_root_path = "";
    } else {
        abs_root_path = try std.Io.Dir.cwd().realPathFileAlloc(b.graph.io, ".", b.allocator);
    }

    var opts = getDefaultOptions();
    opts.applyOverrides();

    const lib_mod = try create_lib_module(b, opts);
    const lib = try buildLib(b, lib_mod, opts);
    const lib_test = try add_lib_test(b, lib_mod);

    // TODO: Remove vmc dep from cli.
    const vmc = try create_vmc_mod(b, opts);

    // The CLI embeds its standard modules. Only the tests take `mod_root`, to name the test scripts in expected traces.
    const cli_config = CliConfig.default();
    const cli_mod = try create_cli_module(b, vmc, lib, cli_config);

    var cli_test_config = CliConfig.default().with_mod_root(abs_root_path);
    cli_test_config.ffi = opts.ffi;
    const cli_test_mod = try create_cli_module(b, vmc, lib, cli_test_config);
    const cli_test = try add_cli_test(b, cli_test_mod);

    const trace_test = try addTraceTest(b, opts, cli_test_config);

    const behavior_test = try addBehaviorTest(b, lib, vmc, cli_test_config, opts.ffi);

    {
        const step = b.step("cli", "Build main cli.");

        const exe = b.addExecutable(.{
            .name = "cyber",
            .root_module = cli_mod,
        });
        setMainStack(exe);
        setWin32Manifest(b, exe);
        exe.root_module.strip = strip;
        exe.root_module.addIncludePath(b.path("src"));

        // Allow dynamic libraries to be loaded by filename next to the executable.
        // The rpath must not contain an empty entry (a leading `:`), since glibc
        // treats it as the current working directory and would search it before
        // the system paths.
        if (target.os.tag == .linux) {
            exe.root_module.addRPath(.{ .cwd_relative = "$ORIGIN" });
        } else if (target.os.tag == .macos) {
            exe.root_module.addRPath(.{ .cwd_relative = "@loader_path" });
        }

        // Allow exported symbols in exe to be visible to dlopen.
        exe.rdynamic = true;

        // step.dependOn(&b.addInstallFileWithDir(
        //     exe.getEmittedAsm(), .prefix, "cyber.s",
        // ).step);

        step.dependOn(&b.addInstallArtifact(exe, .{}).step);
    }

    // The language server: a program of its own on top of the library, like the CLI.
    const lsp_mod = try create_lsp_module(b, vmc, lib, cli_config);
    {
        const step = b.step("lsp", "Build the language server.");

        const exe = b.addExecutable(.{
            .name = "cyber-lsp",
            .root_module = lsp_mod,
        });
        setMainStack(exe);
        setWin32Manifest(b, exe);
        exe.root_module.strip = strip;
        // A document can use a module that binds a dynamic library, like a script run by the CLI.
        if (target.os.tag == .linux) {
            exe.root_module.addRPath(.{ .cwd_relative = "$ORIGIN" });
        } else if (target.os.tag == .macos) {
            exe.root_module.addRPath(.{ .cwd_relative = "@loader_path" });
        }
        exe.rdynamic = true;

        step.dependOn(&b.addInstallArtifact(exe, .{}).step);
    }
    const lsp_test_cmd = b.step("lsp-test", "Run language server tests.");
    {
        const lsp_test = b.addTest(.{
            .name = "lsp_test",
            .root_module = try create_lsp_module(b, vmc, lib, cli_test_config),
            .filters = testFilters(b),
            .test_runner = unitTestRunner(b),
        });
        setMainStack(lsp_test);
        var run = b.addRunArtifact(lsp_test);
        run.has_side_effects = no_cache;
        lsp_test_cmd.dependOn(&run.step);
    }

    var standalone_lib_artifact: *std.Build.Step.InstallArtifact = undefined;
    {
        const step = b.step("lib", "Build as a library.");

        var standalone_opts = opts;
        // Default FFI to false for better compatibility (excludes libtcc which currently doesn't compile on MSVC).
        standalone_opts.ffi = false;
        standalone_opts.applyOverrides();

        const standalone_lib_mod = try create_lib_module(b, standalone_opts);
        const standalone_lib = try buildLib(b, standalone_lib_mod, opts);
        standalone_lib_artifact = b.addInstallArtifact(standalone_lib, .{});
        step.dependOn(&standalone_lib_artifact.step);

        // A package that depends on this one takes the library and `cyber.h` from the install step:
        // `b.dependency("cyber", .{ .static = true }).artifact("cyber")`.
        standalone_lib.installHeader(b.path("src/include/cyber.h"), "cyber.h");
        b.getInstallStep().dependOn(&standalone_lib_artifact.step);
    }

    {
        const main_step = b.step("build-test", "Build tests.");

        var install = b.addInstallArtifact(lib_test, .{});
        main_step.dependOn(&install.step);

        install = b.addInstallArtifact(cli_test, .{});
        main_step.dependOn(&install.step);

        install = b.addInstallArtifact(behavior_test, .{});
        main_step.dependOn(&install.step);

        install = b.addInstallArtifact(trace_test, .{});
        main_step.dependOn(&install.step);
    }

    // The cases are shared between `test_shards` processes that run at once (`testShard` in behavior_test.zig).
    const behavior_test_cmd = b.step("behavior-test", "Run behavior tests.");
    {
        const shards = @max(test_shards, 1);
        for (0..shards) |i| {
            var run = b.addRunArtifact(behavior_test);
            run.setName(b.fmt("run behavior_test {}/{}", .{ i + 1, shards }));
            run.setEnvironmentVariable("CYBER_TEST_SHARD", b.fmt("{}/{}", .{ i, shards }));
            // "Tests." selects its cases with the filter (`testCaseFilter` in behavior_test.zig).
            if (testFilter) |filter| run.setEnvironmentVariable("CYBER_TEST_FILTER", filter);
            runTestInParallel(run);
            behavior_test_cmd.dependOn(&run.step);
        }
    }

    const lib_test_cmd = b.step("lib-test", "Run lib tests.");
    {
        var run = b.addRunArtifact(lib_test);
        run.has_side_effects = no_cache;
        lib_test_cmd.dependOn(&run.step);
    }

    // Test the library as a standalone static library.
    const lib_standalone_test_cmd = b.step("lib-standalone-test", "Run lib tests.");
    {
        lib_standalone_test_cmd.dependOn(&standalone_lib_artifact.step);

        const lib_bin = standalone_lib_artifact.emitted_bin.?;
        var test1 = run_lib_standalone_test(b, "examples/libcyber/main.c", lib_bin);
        var test2 = run_lib_standalone_test(b, "examples/libcyber/bind_module.c", lib_bin);
        var test3 = run_lib_standalone_test(b, "examples/libcyber/host_tool.c", lib_bin);
        var test4 = run_lib_standalone_test(b, "examples/libcyber/host_await.c", lib_bin);
        for ([_]*std.Build.Step.Run{ test1, test2, test3, test4 }) |run| runTestInParallel(run);
        lib_standalone_test_cmd.dependOn(&test1.step);
        lib_standalone_test_cmd.dependOn(&test2.step);
        lib_standalone_test_cmd.dependOn(&test3.step);
        lib_standalone_test_cmd.dependOn(&test4.step);
    }

    const cli_test_cmd = b.step("cli-test", "Run cli tests.");
    {
        var run = b.addRunArtifact(cli_test);
        run.has_side_effects = no_cache;
        cli_test_cmd.dependOn(&run.step);
    }

    const trace_test_cmd = b.step("trace-test", "Run trace tests.");
    {
        const run = b.addRunArtifact(trace_test);
        runTestInParallel(run);
        trace_test_cmd.dependOn(&run.step);
    }

    {
        const main_step = b.step("test", "Run all tests.");
        main_step.dependOn(lib_test_cmd);
        main_step.dependOn(lib_standalone_test_cmd);
        main_step.dependOn(cli_test_cmd);
        // The language server is not built for wasm, and no release builds it for MSVC.
        if (target.abi != .msvc and !target.cpu.arch.isWasm()) {
            main_step.dependOn(lsp_test_cmd);
        }
        main_step.dependOn(trace_test_cmd);
        main_step.dependOn(behavior_test_cmd);
    }

    b.step("version", "Get the short version.").dependOn(&addPrintStep(b, Version).step);
}

/// The main thread's stack of the executables that compile scripts. Sema recurses into nested expressions and
/// statements down to `sema.max_nest` levels, and in a Debug build a level of a call takes about 85 KiB (findings
/// N-21). On Linux the start code raises the stack rlimit to this size. A wasm stack is in linear memory and keeps
/// the default.
const main_stack_size = 64 * 1024 * 1024;

fn setMainStack(step: *std.Build.Step.Compile) void {
    if (step.rootModuleTarget().cpu.arch.isWasm()) return;
    step.stack_size = main_stack_size;
}

/// Embeds `src/cyber.manifest` in a Windows program: `longPathAware` lets it take paths over 260 characters where the
/// system allows them.
fn setWin32Manifest(b: *std.Build, step: *std.Build.Step.Compile) void {
    if (step.rootModuleTarget().os.tag != .windows) return;
    step.win32_manifest = b.path("src/cyber.manifest");
}

/// Makes a test step run at the same time as other steps. A run step that inherits stdio takes a global lock, so that
/// no other step runs or compiles in the meantime. With a check, the output is collected and shown when the step fails.
/// The scripts that a test reads are not inputs of the step, so it always runs.
fn runTestInParallel(run: *std.Build.Step.Run) void {
    run.expectExitCode(0);
    run.has_side_effects = true;
}

fn run_lib_standalone_test(b: *std.Build, path: []const u8, lib_bin: std.Build.LazyPath) *std.Build.Step.Run {
    const main_mod = b.createModule(.{
        .target = rtarget,
        .optimize = optimize,
    });
    main_mod.addIncludePath(b.path("src/include"));
    main_mod.addCSourceFile(.{
        .file = b.path(path),
    });
    const main = b.addExecutable(.{
        .name = "lib_standalone_test",
        .root_module = main_mod,
    });
    setMainStack(main);
    main.root_module.addObjectFile(lib_bin);
    main.root_module.link_libc = true;
    // The static lib does not carry its system libraries: `fiber_wait.zig` calls `WSAPoll`, and the roots of `tls`
    // (`zig_tls/Certificate/Bundle.zig`) come from the certificate store of `crypt32`.
    if (rtarget.result.os.tag == .windows) {
        main.root_module.linkSystemLibrary("ws2_32", .{});
        main.root_module.linkSystemLibrary("crypt32", .{});
    }

    var run = b.addRunArtifact(main);
    run.has_side_effects = no_cache;
    return run;
}

fn link_cli_deps(b: *std.Build, cli: *std.Build.Module, vmc: *std.Build.Module, config: CliConfig) !void {
    cli.addIncludePath(b.path("src"));

    const build_config = try create_cli_config(b, config);
    cli.addImport("build_config", build_config);

    const linenoise = try createLinenoiseModule(b);
    cli.addImport("linenoise", linenoise);

    cli.addImport("vmc", vmc);
    cli.addImport("cyber_c", create_cyber_c_mod(b));

    // The `sqlite` module (`src/std/sqlite.zig`). wasm has no SQLite.
    if (!rtarget.result.cpu.arch.isWasm()) {
        cli.addCSourceFile(.{ .file = b.path("lib/sqlite/sqlite3.c"), .flags = &sqlite_flags });
    }

    const stdx = b.createModule(.{
        .root_source_file = b.path("src/stdx/stdx.zig"),
    });
    cli.addImport("stdx", stdx);

    if (config.malloc == .mimalloc) {
        const mimalloc = mimalloc_lib.createModule(b, rtarget, optimize);
        cli.addImport("mimalloc", mimalloc);
        try mimalloc_lib.buildAndLink(b, cli, .{
            .target = rtarget,
            .optimize = optimize,
        });
    }
}

/// How SQLite is built (https://sqlite.org/compile.html). Each connection is used by one thread at a time, so
/// `SQLITE_THREADSAFE=2` keeps the locks that the shared state needs and leaves out those of a connection. Extensions
/// are not loaded from files, and a string in double quotes is never an identifier.
const sqlite_flags = [_][]const u8{
    "-DSQLITE_THREADSAFE=2",
    "-DSQLITE_DQS=0",
    "-DSQLITE_DEFAULT_MEMSTATUS=0",
    "-DSQLITE_OMIT_LOAD_EXTENSION",
    "-DSQLITE_OMIT_DEPRECATED",
    "-DSQLITE_OMIT_SHARED_CACHE",
    "-DSQLITE_LIKE_DOESNT_MATCH_BLOBS",
    "-DSQLITE_USE_URI=1",
    "-DSQLITE_ENABLE_FTS5",
    "-DSQLITE_ENABLE_MATH_FUNCTIONS",
    "-DSQLITE_ENABLE_RTREE",
    "-fno-sanitize=undefined",
};

/// Translates a C header with the translate-c package, which replaces `b.addTranslateC`
/// (deprecated in Zig 0.17). `Translator.mod` imports the helpers that the translated code uses.
/// `default_init` keeps the zero defaults on struct fields that `b.addTranslateC` gave.
pub fn translateC(b: *std.Build, header: std.Build.LazyPath, rtarget_: std.Build.ResolvedTarget, optimize_: std.lang.Optimize) Translator {
    return .init(b.dependency("translate_c", .{}), .{
        .c_source_file = header,
        .target = rtarget_,
        .optimize = optimize_,
        .default_init = true,
    });
}

/// Returns the module with the Zig API to `cyber.h` for `capi.zig`. It replaces the `@cImport` there, which Zig 0.17
/// removed. The header is translated once per build graph, because the module has no per-config inputs.
fn create_cyber_c_mod(b: *std.Build) *std.Build.Module {
    if (cyber_c_mod) |mod| return mod;
    cyber_c_mod = translateC(b, b.path("src/include/cyber.h"), rtarget, optimize).mod;
    return cyber_c_mod.?;
}
var cyber_c_mod: ?*std.Build.Module = null;

/// Returns the module translated from `vm.h`. The header is translated once per `trace` flag, because the other macro
/// inputs are build-wide.
pub fn create_vmc_mod(b: *std.Build, opts: Options) !*std.Build.Module {
    if (vmc_mods[@intFromBool(opts.trace)]) |mod| return mod;
    const mod = try create_vmc_mod_uncached(b, opts);
    vmc_mods[@intFromBool(opts.trace)] = mod;
    return mod;
}
var vmc_mods: [2]?*std.Build.Module = .{ null, null };

fn create_vmc_mod_uncached(b: *std.Build, opts: Options) !*std.Build.Module {
    const vm_h = translateC(b, b.path("src/vm.h"), rtarget, optimize);
    const rt_safety = optimize == .debug or optimize == .safe;
    vm_h.defineCMacro("RT_SAFETY", if (rt_safety) "1" else "0");
    vm_h.defineCMacro("DEBUG", if (optimize == .debug) "1" else "0");
    vm_h.defineCMacro("TRACE", if (opts.trace) "1" else "0");
    vm_h.defineCMacro("IS_32BIT", if (is32Bit(opts.target)) "1" else "0");
    return vm_h.mod;
}

pub const Options = struct {
    selinux: bool,
    trace: bool,
    log_mem: bool,
    target: std.Target,
    optimize: std.lang.Optimize,
    static: bool,
    cyc: bool,
    ffi: bool,
    cli: bool,

    fn applyOverrides(self: *Options) void {
        if (optFFI) |ffi| {
            self.ffi = ffi;
        }
        if (optStatic) |static| {
            self.static = static;
        }
    }
};

fn getDefaultOptions() Options {
    return .{
        .selinux = selinux,
        .trace = trace,
        .log_mem = log_mem,
        .target = target,
        .optimize = optimize,
        .cyc = true,
        .static = true,
        // A static musl binary cannot dlopen itself (`ElfDynLib` only loads ET_DYN files), so `use c`
        // bindings go through the no-FFI path there.
        .ffi = !target.cpu.arch.isWasm() and !target.abi.isMusl(),
        .cli = !target.cpu.arch.isWasm(),
    };
}

const TestConfig = struct {
    ffi: bool,
    /// The `-Dtest-filter` of the cases of behavior_test.zig "Tests." when the executable has no environment to read
    /// it from (wasm, run by hand with wasmtime). Elsewhere it is read at run time (`CYBER_TEST_FILTER`), so that a new
    /// filter does not build the executable again.
    case_filter: ?[]const u8 = null,
};

fn create_test_config(b: *std.Build, config: TestConfig) !*std.Build.Module {
    const options = b.addOptions();
    options.addOption(bool, "ffi", config.ffi);
    options.addOption(?[]const u8, "case_filter", config.case_filter);
    return options.createModule();
}

const CliConfig = struct {
    mod_root: ?[]const u8,
    trace: bool,
    malloc: Allocator,
    /// Whether the library has FFI. Only the tests read it.
    ffi: bool = true,

    fn default() CliConfig {
        var malloc_: Allocator = undefined;
        if (target.cpu.arch.isWasm()) {
            malloc_ = .zig;
        } else if (target.abi == .msvc) {
            // Zig 0.17 translate-c rejects the `__declspec` attributes in mimalloc.h for MSVC targets.
            malloc_ = .malloc;
        } else {
            if (optimize != .debug) {
                malloc_ = .mimalloc;
            } else {
                malloc_ = .zig;
            }
        }
        if (optMalloc) |malloc| {
            malloc_ = malloc;
        }
        return .{
            .mod_root = null,
            .trace = trace,
            .malloc = malloc_,
        };
    }

    fn with_mod_root(self: *const CliConfig, mod_root: ?[]const u8) CliConfig {
        var new = self.*;
        new.mod_root = mod_root;
        return new;
    }
};

fn create_cli_config(b: *std.Build, opts: CliConfig) !*std.Build.Module {
    const options = b.addOptions();
    options.addOption(?[]const u8, "mod_root", opts.mod_root);
    options.addOption(bool, "trace", opts.trace);
    options.addOption(Allocator, "malloc", opts.malloc);
    options.addOption(bool, "ffi", opts.ffi);
    // The tests of the compiler sources that a CLI program imports (`debug.zig` through the parser) read this.
    options.addOption(bool, "is32Bit", is32Bit(rtarget.result));
    return options.createModule();
}

fn create_lib_config(b: *std.Build, opts: Options) !*std.Build.Module {
    // `-Dbuild` and `-Dcommit` are part of the configure cache key. The env vars are not tracked
    // by the configure cache (Zig 0.17.1+), so a configuration that read them is not cached.
    const env_build = b.graph.environ_map.get("BUILD");
    const env_commit = b.graph.environ_map.get("COMMIT");
    if ((build_tag == null and env_build != null) or (commit_tag == null and env_commit != null)) {
        if (@hasDecl(std.Build.Graph, "poisonCache")) {
            b.graph.poisonCache();
        }
    }
    const buildTag = build_tag orelse env_build orelse "0";
    const commitTag = commit_tag orelse env_commit orelse "local";
    const options = b.addOptions();
    options.addOption(bool, "dev", dev);
    if (dev) {
        options.addOption([]const u8, "version", b.fmt("{s}-DEV", .{Version}));
        options.addOption([]const u8, "full_version", b.fmt("Cyber {s}-DEV build-{s}-{s}", .{ Version, buildTag, commitTag }));
    } else {
        options.addOption([]const u8, "version", Version);
        options.addOption([]const u8, "full_version", b.fmt("Cyber {s} build-{s}-{s}", .{ Version, buildTag, commitTag }));
    }
    options.addOption([]const u8, "build", buildTag);
    options.addOption([]const u8, "commit", commitTag);
    options.addOption(config_.Engine, "vmEngine", vmEngine);
    options.addOption(bool, "trace", opts.trace);
    options.addOption(bool, "log_mem", opts.log_mem);
    options.addOption(bool, "no_inline", no_inline);
    options.addOption(bool, "is32Bit", is32Bit(opts.target));
    options.addOption(bool, "cyc", opts.cyc);
    options.addOption(bool, "ffi", opts.ffi);
    options.addOption(bool, "cli", opts.cli);
    options.addOption(bool, "threads", threads);
    return options.createModule();
}

fn non_empty(opt: ?[]const u8) ?[]const u8 {
    const s = opt orelse return null;
    if (s.len == 0) return null;
    return s;
}

/// The filters of a test executable for `-Dtest-filter`. Without the option every test is built.
fn testFilters(b: *std.Build) []const []const u8 {
    const filter = testFilter orelse return &.{};
    return b.dupeStrings(&.{filter});
}

/// Returns the filters of the behavior test executable. A test is built when its name contains one of them. "Tests."
/// of behavior_test.zig holds every `.cy` case and "Compile." every example, so both are always built. They select
/// their paths at run time with `CYBER_TEST_FILTER`.
fn behaviorTestFilters(b: *std.Build) []const []const u8 {
    const filter = testFilter orelse return &.{};
    return b.dupeStrings(&.{ filter, "test.Tests.", "test.Compile." });
}

/// The runner of the tests that need no VM harness: Zig's default runner, without a stack trace for each allocation
/// (docs/decisions/project_test_alloc_stack_traces.md).
fn unitTestRunner(b: *std.Build) std.Build.Step.Compile.TestRunner {
    return .{ .path = b.path("src/unit_test_runner.zig"), .mode = .simple };
}

fn add_cli_test(b: *std.Build, cli: *std.Build.Module) !*std.Build.Step.Compile {
    const step = b.addTest(.{
        .name = "cli_test",
        .root_module = cli,
        .filters = testFilters(b),
        .test_runner = unitTestRunner(b),
    });
    setMainStack(step);
    return step;
}

fn add_lib_test(b: *std.Build, lib: *std.Build.Module) !*std.Build.Step.Compile {
    const step = b.addTest(.{
        .name = "lib_test",
        .root_module = lib,
        .filters = testFilters(b),
        .test_runner = unitTestRunner(b),
    });
    setMainStack(step);
    return step;
}

fn addBehaviorTest(b: *std.Build, lib: *std.Build.Step.Compile, vmc: *std.Build.Module, config: CliConfig, ffi: bool) !*std.Build.Step.Compile {
    const root = b.createModule(.{
        .root_source_file = b.path("src/behavior_test.zig"),
        .target = rtarget,
        .optimize = optimize,
    });
    const step = b.addTest(.{
        .name = "behavior_test",
        .root_module = root,
        .filters = behaviorTestFilters(b),
        .test_runner = .{
            .path = b.path("src/test_runner.zig"),
            .mode = .simple,
        },
    });
    setMainStack(step);

    // For linux FFI test.
    step.rdynamic = true;

    try link_cli_deps(b, root, vmc, config);
    step.root_module.linkLibrary(lib);

    const test_config = try create_test_config(b, .{
        .ffi = ffi,
        .case_filter = if (rtarget.result.cpu.arch.isWasm()) testFilter else null,
    });
    step.root_module.addImport("test_config", test_config);
    return step;
}

// Trace test builds its own lib because it requires the trace flag.
fn addTraceTest(b: *std.Build, lib_config_: Options, cli_config_: CliConfig) !*std.Build.Step.Compile {
    var lib_config = lib_config_;
    lib_config.trace = true;
    var cli_config = cli_config_;
    cli_config.trace = true;

    const root = b.createModule(.{
        .root_source_file = b.path("src/trace_test.zig"),
        .target = rtarget,
        .optimize = optimize,
    });

    const vmc = try create_vmc_mod(b, lib_config);
    try link_cli_deps(b, root, vmc, cli_config);

    const lib_mod = try create_lib_module(b, lib_config);
    const lib = try buildLib(b, lib_mod, lib_config);
    root.linkLibrary(lib);

    const step = b.addTest(.{
        .name = "trace_test",
        .root_module = root,
        .filters = testFilters(b),
        .test_runner = .{
            .path = b.path("src/test_runner.zig"),
            .mode = .simple,
        },
    });
    setMainStack(step);
    step.root_module.addIncludePath(b.path("src"));

    const test_config = try create_test_config(b, .{
        .ffi = lib_config.ffi,
    });
    step.root_module.addImport("test_config", test_config);

    return step;
}

fn is32Bit(target_: std.Target) bool {
    switch (target_.cpu.arch) {
        .wasm32, .x86 => return true,
        else => return false,
    }
}

inline fn thisDir() []const u8 {
    return comptime std.Io.Dir.path.dirname(@src().file) orelse ".";
}

/// Prints `str` to stdout. Zig 0.17 has no custom build steps, so a small host program does the printing.
fn addPrintStep(b: *std.Build, str: []const u8) *std.Build.Step.Run {
    const src = b.addWriteFiles().add("print.zig", b.fmt(
        \\const std = @import("std");
        \\pub fn main(init: std.process.Init) !void {{
        \\    try std.Io.File.stdout().writeStreamingAll(init.io, "{f}");
        \\}}
    , .{std.zig.fmtString(str)}));
    const exe = b.addExecutable(.{
        .name = "print",
        .root_module = b.createModule(.{
            .root_source_file = src,
            .target = b.graph.host,
        }),
    });
    const run = b.addRunArtifact(exe);
    run.stdio = .inherit;
    return run;
}

pub fn buildCVM(b: *std.Build, opts: Options) !*std.Build.Step.Compile {
    const module = b.createModule(.{
        .target = rtarget,
        .optimize = optimize,
    });
    const lib = b.addObject(.{
        .name = "vm",
        .root_module = module,
    });
    lib.root_module.link_libc = true;
    lib.root_module.strip = strip;

    var cflags = try std.ArrayList([]const u8).initCapacity(b.allocator, 0);
    const rt_safety = optimize == .debug or optimize == .safe;
    if (rt_safety) {
        try cflags.append(b.allocator, "-DRT_SAFETY=1");
    } else {
        try cflags.append(b.allocator, "-DRT_SAFETY=0");
    }
    if (optimize == .debug) {
        try cflags.append(b.allocator, "-DDEBUG=1");
    } else {
        try cflags.append(b.allocator, "-DDEBUG=0");
    }
    try cflags.append(b.allocator, "-DCGOTO=1");
    if (opts.trace) {
        try cflags.append(b.allocator, "-DTRACE=1");
    } else {
        try cflags.append(b.allocator, "-DTRACE=0");
    }
    if (opts.log_mem) {
        try cflags.append(b.allocator, "-DLOG_MEM=1");
    } else {
        try cflags.append(b.allocator, "-DLOG_MEM=0");
    }
    if (is32Bit(opts.target)) {
        try cflags.append(b.allocator, "-DIS_32BIT=1");
    } else {
        try cflags.append(b.allocator, "-DIS_32BIT=0");
    }

    // Disable traps for arithmetic/bitshift overflows.
    // Note that changing this alone doesn't clear the build cache.
    lib.root_module.sanitize_c = .off;

    lib.root_module.addIncludePath(b.path("src"));
    lib.root_module.addCSourceFile(.{ .file = b.path("src/vm.c"), .flags = cflags.items });
    for (isystem) |path| {
        lib.root_module.addSystemIncludePath(.{ .cwd_relative = path });
    }
    return lib;
}

fn create_cli_module(b: *std.Build, vmc: *std.Build.Module, lib: *std.Build.Step.Compile, config: CliConfig) !*std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = rtarget,
        .optimize = optimize,
    });
    try link_cli_deps(b, mod, vmc, config);
    // `cyber doc` prints these. They are outside `src`, so they are imported as modules.
    mod.addAnonymousImport("docs_md", .{ .root_source_file = b.path("docs/docs.md") });
    mod.addAnonymousImport("agents_md", .{ .root_source_file = b.path("docs/agent-guide.md") });
    mod.addAnonymousImport("agent_skill_md", .{ .root_source_file = b.path("docs/agent-skill.md") });
    mod.addAnonymousImport("agent_recipes_md", .{ .root_source_file = b.path("docs/agent-recipes.md") });
    mod.addAnonymousImport("std_docs", .{ .root_source_file = b.path("docs/std/pages.zig") });
    // `cyber doc --api` reads the module API from `docs/api.json`, embedded without its whitespace.
    mod.addAnonymousImport("api_json", .{ .root_source_file = compactJson(b, b.path("docs/api.json")) });
    mod.linkLibrary(lib);
    return mod;
}

/// `docs/api.json` without the whitespace between its tokens (`src/tools/compact_json.zig`).
fn compactJson(b: *std.Build, src: std.Build.LazyPath) std.Build.LazyPath {
    const exe = b.addExecutable(.{
        .name = "compact_json",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tools/compact_json.zig"),
            .target = b.graph.host,
        }),
    });
    const run = b.addRunArtifact(exe);
    run.addFileArg(src);
    return run.addOutputFileArg("api.json");
}

fn create_lsp_module(b: *std.Build, vmc: *std.Build.Module, lib: *std.Build.Step.Compile, config: CliConfig) !*std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = b.path("src/lsp_main.zig"),
        .target = rtarget,
        .optimize = optimize,
    });
    try link_cli_deps(b, mod, vmc, config);
    mod.linkLibrary(lib);
    return mod;
}

fn create_lib_module(b: *std.Build, opts: Options) !*std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = b.path("src/lib.zig"),
        .target = rtarget,
        .optimize = optimize,
    });

    mod.strip = strip;

    const build_config = try create_lib_config(b, opts);
    const stdx = b.createModule(.{
        .root_source_file = b.path("src/stdx/stdx.zig"),
    });

    mod.addIncludePath(b.path("src"));
    mod.addImport("build_config", build_config);
    mod.addImport("stdx", stdx);

    const vmc = try create_vmc_mod(b, opts);
    mod.addImport("vmc", vmc);
    mod.addImport("cyber_c", create_cyber_c_mod(b));

    mod.link_libc = true;

    if (vmEngine == .c) {
        const lib = try buildCVM(b, opts);
        if (opts.target.cpu.arch.isWasm()) {
            lib.root_module.stack_protector = false;
        }
        mod.addObject(lib);
    }

    if (opts.ffi) {
        const tcc = tcc_lib.createModule(b, rtarget, optimize);
        tcc_lib.addImport(mod, "tcc", tcc);
        try tcc_lib.buildAndLink(b, mod, .{
            .selinux = selinux,
            .target = rtarget,
            .optimize = optimize,
        });
    } else {
        mod.addAnonymousImport("tcc", .{
            .root_source_file = b.path("src/tcc_stub.zig"),
        });
        // Disable stack protector since the compiler isn't linking __stack_chk_guard/__stack_chk_fail.
        mod.stack_protector = false;
    }

    return mod;
}

fn buildLib(b: *std.Build, lib_mod: *std.Build.Module, opts: Options) !*std.Build.Step.Compile {
    const lib = b.addLibrary(.{
        .linkage = if (opts.static) .static else .dynamic,
        .name = "cyber",
        .root_module = lib_mod,
    });

    if (target.cpu.arch.isWasm()) {
        // Export table so non-exported functions can still be invoked from:
        // `instance.exports.__indirect_function_table`
        lib.export_table = true;
    }

    // The VM polls the sockets of fibers with `WSAPoll` (`fiber_wait.zig`), also without the CLI. The `tls` module
    // reads its roots from the certificate store (`crypt32`), also in the library.
    if (target.os.tag == .windows) {
        lib.root_module.linkSystemLibrary("ws2_32", .{});
        lib.root_module.linkSystemLibrary("crypt32", .{});
    }

    if (opts.cli) {
        if (target.os.tag == .windows) {
            lib.root_module.linkSystemLibrary("ole32", .{});

            if (target.abi == .msvc) {
                lib.root_module.linkSystemLibrary("advapi32", .{});
                lib.root_module.linkSystemLibrary("shell32", .{});
            }
        }
    }

    // Allow exported symbols to be visible to dlopen.
    // Also needed to export symbols in wasm lib.
    lib.rdynamic = true;

    for (isystem) |path| {
        lib.root_module.addSystemIncludePath(.{ .cwd_relative = path });
    }

    return lib;
}

pub fn createLinenoiseModule(b: *std.Build) !*std.Build.Module {
    if (target.os.tag != .windows and target.os.tag != .wasi) {
        const mod = translateC(b, b.path("lib/linenoise/linenoise.h"), rtarget, optimize).mod;
        mod.addIncludePath(b.path("lib/linenoise"));
        try buildAndLinkLinenoise(b, mod);
        return mod;
    } else {
        const mod = b.createModule(.{
            .root_source_file = b.path("src/ln_stub.zig"),
            .target = rtarget,
            .optimize = optimize,
        });
        mod.addAnonymousImport("linenoise", .{
            .root_source_file = b.path("src/ln_stub.zig"),
        });
        return mod;
    }
}

pub fn buildAndLinkLinenoise(b: *std.Build, mod: *std.Build.Module) !void {
    const root = b.createModule(.{
        .target = rtarget,
        .optimize = optimize,
    });
    const lib = b.addLibrary(.{
        .linkage = .static,
        .name = "linenoise",
        .root_module = root,
    });
    lib.root_module.link_libc = true;
    // lib.disable_sanitize_c = true;

    const c_flags = try std.ArrayList([]const u8).initCapacity(b.allocator, 0);

    var sources = try std.ArrayList([]const u8).initCapacity(b.allocator, 0);
    sources.appendSlice(b.allocator, &.{
        "lib/linenoise/linenoise.c",
    }) catch @panic("error");
    for (sources.items) |src| {
        lib.root_module.addCSourceFile(.{
            .file = b.path(src),
            .flags = c_flags.items,
        });
    }
    mod.linkLibrary(lib);
}
