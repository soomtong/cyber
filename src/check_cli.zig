//! `cyber check`. Compiles files without running them and prints their compile errors, so a script can be checked
//! before it runs, and an agent can check a file without the bytecode dump of `cyber compile`.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("capi.zig");
const cli = @import("cli.zig");
const format_cli = @import("format_cli.zig");

pub const usage =
    \\Usage: cyber check path...
    \\
    \\Compiles each file and the modules it imports, and prints the compile
    \\errors. The program is not run, but compile-time code is: `const`
    \\initializers, `#{...}` and `#` statements run, `meta.log` prints, and
    \\a `use` of an `https://` URL downloads the module into the cache.
    \\
    \\A directory is searched for `.cy` files, the same way as `cyber fmt`
    \\searches. Each file is compiled as a main file on its own. Nothing else
    \\is printed when every file compiles. Reading stdin is not supported:
    \\pass `/dev/stdin`.
    \\
    \\Exits with 1 if a file does not compile or cannot be read, or if a
    \\directory has no `.cy` file, and with 2 for a wrong argument.
    \\
    \\Options:
    \\  -h, --help
    \\
;

/// Runs `cyber check` with `args` and returns the process exit code. `color` colors the reported range of a compile
/// error.
pub fn main(alloc: std.mem.Allocator, args: []const []const u8, color: bool) !u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    defer paths.deinit(alloc);

    // Read every argument before checking anything, so a wrong option is not found after a long run.
    var help = false;
    var bad_arg: ?[]const u8 = null;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            help = true;
        } else if (arg.len > 0 and arg[0] == '-') {
            // `-` too: `cyber fmt` reads stdin for it, `check` does not.
            if (bad_arg == null) bad_arg = arg;
        } else {
            try paths.append(alloc, arg);
        }
    }
    if (help) {
        std.debug.print("{s}", .{usage});
        return 0;
    }
    if (bad_arg) |arg| {
        if (std.mem.eql(u8, arg, "-")) {
            std.debug.print("error: `cyber check` does not read stdin. Pass `/dev/stdin`.\n\n{s}", .{usage});
        } else {
            std.debug.print("error: unknown option `{s}`\n\n{s}", .{ arg, usage });
        }
        return 2;
    }
    if (paths.items.len == 0) {
        std.debug.print("error: no path to check\n\n{s}", .{usage});
        return 2;
    }

    // The Debug build prints the Zig error return trace of every compile error unless silent. The report of
    // `checkAndReport` does not depend on it.
    const prev_silent = C.silent();
    C.setSilent(true);
    defer C.setSilent(prev_silent);

    var files: Files = .{};
    defer files.deinit(alloc);
    var num_failed: u32 = 0;
    for (paths.items) |path| {
        try collectPath(alloc, path, &files, &num_failed);
    }
    for (files.list.items) |file| {
        try checkAndReport(alloc, file, color, &num_failed);
    }
    return if (num_failed > 0) 1 else 0;
}

/// The files to check in order, each once.
const Files = struct {
    list: std.ArrayList([]const u8) = .empty,
    /// The paths of `list` as `seenKey` gives them, owned.
    seen: std.StringHashMapUnmanaged(void) = .empty,

    fn deinit(self: *Files, alloc: std.mem.Allocator) void {
        for (self.list.items) |file| {
            alloc.free(file);
        }
        self.list.deinit(alloc);
        var keys = self.seen.keyIterator();
        while (keys.next()) |key| alloc.free(key.*);
        self.seen.deinit(alloc);
    }

    /// Takes `file`. A path that was added before is freed, so `cyber check src src/a.cy` checks `src/a.cy` once.
    fn add(self: *Files, alloc: std.mem.Allocator, file: []const u8) !void {
        errdefer alloc.free(file);
        try self.list.ensureUnusedCapacity(alloc, 1);
        const key = try seenKey(alloc, file);
        errdefer alloc.free(key);
        const entry = try self.seen.getOrPut(alloc, key);
        if (entry.found_existing) {
            alloc.free(key);
            alloc.free(file);
            return;
        }
        self.list.appendAssumeCapacity(file);
    }

    /// The key of `path` in `seen`: on Windows `path` with `/` for each `\`, elsewhere a copy. On Windows a searched
    /// directory given as `src\` gives `src\a.cy` for a file that an argument names as `src/a.cy`.
    fn seenKey(alloc: std.mem.Allocator, path: []const u8) ![]u8 {
        const key = try alloc.dupe(u8, path);
        if (builtin.os.tag == .windows) std.mem.replaceScalar(u8, key, '\\', '/');
        return key;
    }
};

/// Adds a file, or every `.cy` file below a directory in sorted order. A path that cannot be read, and a directory
/// without a `.cy` file (likely a wrong path), are reported and counted as failed.
fn collectPath(alloc: std.mem.Allocator, path: []const u8, files: *Files, num_failed: *u32) !void {
    const io = stdx.io();
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch |err| {
        format_cli.reportPathError(path, err, num_failed);
        return;
    };
    if (stat.kind != .directory) {
        // A named file is checked whatever its extension is: a script can have none.
        return files.add(alloc, try alloc.dupe(u8, path));
    }

    var found: std.ArrayList([]const u8) = .empty;
    defer {
        for (found.items) |file| {
            alloc.free(file);
        }
        found.deinit(alloc);
    }
    try format_cli.collectFiles(alloc, path, &found, num_failed);
    if (found.items.len == 0) {
        std.debug.print("{s}: error: no `.cy` file in the directory\n", .{path});
        num_failed.* += 1;
        return;
    }
    std.mem.sort([]const u8, found.items, {}, format_cli.lessThan);
    for (found.items) |*file| {
        // `add` takes the path, so the deferred free above sees an empty slice for it.
        const owned = file.*;
        file.* = &.{};
        try files.add(alloc, owned);
    }
}

fn checkAndReport(alloc: std.mem.Allocator, path: []const u8, color: bool, num_failed: *u32) !void {
    const report = (try checkFile(alloc, path, color)) orelse return;
    defer alloc.free(report);
    num_failed.* += 1;
    std.debug.print("{s}", .{report});
}

/// Compiles `path` in a new VM. Returns null when it compiles, otherwise the compile error summary, which the caller
/// frees with `alloc`. A new VM per file keeps the modules and the errors of one file out of the next.
pub fn checkFile(alloc: std.mem.Allocator, path: []const u8, color: bool) !?[]u8 {
    const vm = C.vm_initx(alloc);
    defer C.vm_deinit(vm);
    try cli.init_cli(vm, alloc);
    defer cli.deinit_cli(vm);
    C.vm_set_error_color(vm, color);

    const res = C.vm_compile_path(vm, path, C.defaultCompileConfig());
    switch (res) {
        C.Success => return null,
        C.ErrorCompile => {
            const summary = C.vm_compile_error_summary(vm);
            defer C.vm_freeb(vm, summary);
            return try alloc.dupe(u8, summary);
        },
        else => {
            std.debug.panic("unexpected {}\n", .{res});
        },
    }
}

const t = std.testing;

test "check: a compile error is reported with the path and the line." {
    // The Debug build prints the error return trace of a compile error unless silent.
    C.setSilent(true);
    defer C.setSilent(false);
    const report = (try checkFile(t.allocator, "src/test/assets/check/bad/bad.cy", false)).?;
    defer t.allocator.free(report);
    try t.expect(std.mem.indexOf(u8, report, "The variable `x` is already declared in the block.") != null);
    try t.expect(std.mem.indexOf(u8, report, "bad.cy:3:1:") != null);
}

/// Compares paths with either separator on Windows.
fn expectPath(expected: []const u8, path: []const u8) !void {
    const key = try Files.seenKey(t.allocator, path);
    defer t.allocator.free(key);
    try t.expectEqualStrings(expected, key);
}

test "check: a directory is searched in order, a path is checked once, and a wrong path fails." {
    var files: Files = .{};
    defer files.deinit(t.allocator);
    var num_failed: u32 = 0;
    try collectPath(t.allocator, "src/test/assets/check", &files, &num_failed);
    try collectPath(t.allocator, "src/test/assets/check/ok.cy", &files, &num_failed);
    try t.expectEqual(@as(u32, 0), num_failed);
    try t.expectEqual(@as(usize, 3), files.list.items.len);
    try expectPath("src/test/assets/check/bad/bad.cy", files.list.items[0]);
    try expectPath("src/test/assets/check/mod.cy", files.list.items[1]);
    try expectPath("src/test/assets/check/ok.cy", files.list.items[2]);

    // A missing path, and a directory without a `.cy` file.
    try collectPath(t.allocator, "src/test/assets/check/missing.cy", &files, &num_failed);
    try collectPath(t.allocator, "src/test/assets/dir", &files, &num_failed);
    try t.expectEqual(@as(u32, 2), num_failed);
    try t.expectEqual(@as(usize, 3), files.list.items.len);
}

test "check: arguments are read before anything is checked." {
    try t.expectEqual(@as(u8, 2), try main(t.allocator, &.{}, false));
    // A wrong option after a path stops before the path is checked.
    try t.expectEqual(@as(u8, 2), try main(t.allocator, &.{ "src/test/assets/check/ok.cy", "--bogus" }, false));
    try t.expectEqual(@as(u8, 2), try main(t.allocator, &.{"-"}, false));
    try t.expectEqual(@as(u8, 0), try main(t.allocator, &.{ "--bogus", "--help" }, false));
}

test "check: a directory with a file that does not compile exits with 1." {
    // `ok.cy` (with its import of `mod.cy`) and `mod.cy` compile, `bad/bad.cy` does not. The report goes to stderr.
    // Each compile takes seconds in a Debug build, so the tests compile few files.
    try t.expectEqual(@as(u8, 1), try main(t.allocator, &.{"src/test/assets/check"}, false));
    // `main` turns silent on while it checks and back off after.
    try t.expect(!C.silent());
}
