//! `cyber test`. Finds the test files, runs each in a process of its own and sums up what the `test.run` of each
//! reported. A file that panics or does not compile fails alone, and the next file still runs.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const format_cli = @import("format_cli.zig");

pub const usage =
    \\Usage: cyber test [-filter text] [-bench] [--] [path...]
    \\
    \\Runs each test file in a process of its own, and prints the lines of
    \\its cases and the counts of all files. A directory, `.` by default, is
    \\searched for files named `*_test.cy`, as `cyber fmt` searches (hidden
    \\directories, `zig-out` and `node_modules` are left out). A file that is
    \\named is run whatever its name is.
    \\
    \\A test file gives its cases to `test.run`. The file fails when a case
    \\fails, when it uses `test.only`, or when it panics or does not compile
    \\outside a case.
    \\
    \\Exits with 1 if a file failed or no test file was found, and with 2
    \\for a wrong argument.
    \\
    \\Options:
    \\  -filter text  Run only the cases whose name contains `text`.
    \\  -bench        Run the benchmarks of `test.bench` too.
    \\  --            The arguments after it are paths, also those that start with `-`.
    \\  -h, --help
    \\
;

/// The line that `test.run` prints last when `CYTEST_CLI` is set: the counts of passed, failed, skipped, left out
/// by `only` and benchmark cases, and 1 when the file used `only`.
const marker = "@@cyber-test ";

const Counts = struct {
    passed: u64 = 0,
    failed: u64 = 0,
    skipped: u64 = 0,
    left_out: u64 = 0,
    benches: u64 = 0,
    only: bool = false,

    fn add(self: *Counts, other: Counts) void {
        self.passed += other.passed;
        self.failed += other.failed;
        self.skipped += other.skipped;
        self.left_out += other.left_out;
        self.benches += other.benches;
    }
};

/// Runs `cyber test` with `args` and returns the process exit code.
pub fn main(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    defer paths.deinit(alloc);

    var filter: ?[]const u8 = null;
    var bench = false;
    var only_paths = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (only_paths) {
            try paths.append(alloc, arg);
        } else if (std.mem.eql(u8, arg, "--")) {
            // The arguments after `--` are paths, also those that start with `-`.
            only_paths = true;
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            std.debug.print("{s}", .{usage});
            return 0;
        } else if (std.mem.eql(u8, arg, "-bench")) {
            bench = true;
        } else if (std.mem.eql(u8, arg, "-filter")) {
            if (i + 1 >= args.len) {
                std.debug.print("error: `-filter` needs a text\n\n{s}", .{usage});
                return 2;
            }
            i += 1;
            filter = args[i];
        } else if (std.mem.startsWith(u8, arg, "-filter=")) {
            filter = arg["-filter=".len..];
        } else if (arg.len > 0 and arg[0] == '-') {
            std.debug.print("error: unknown option `{s}`\n\n{s}", .{ arg, usage });
            return 2;
        } else {
            try paths.append(alloc, arg);
        }
    }
    if (paths.items.len == 0) {
        try paths.append(alloc, ".");
    }

    var files: std.ArrayList([]const u8) = .empty;
    defer {
        for (files.items) |file| alloc.free(file);
        files.deinit(alloc);
    }
    var num_failed: u32 = 0;
    for (paths.items) |path| {
        try collectPath(alloc, path, &files, &num_failed);
    }
    if (files.items.len == 0) {
        if (num_failed == 0) {
            std.debug.print("error: no `*_test.cy` file found\n", .{});
        }
        return 1;
    }

    const io = stdx.io();
    const exe = try std.process.executablePathAlloc(io, alloc);
    defer alloc.free(exe);

    const environ: std.process.Environ = .{ .block = stdx.processEnvironBlock() };
    var env = try environ.createMap(alloc);
    defer env.deinit();
    // `test.run` prints its counts on a line with this token, which the output of a case cannot know.
    const now = std.Io.Clock.awake.now(io);
    var token_buf: [32]u8 = undefined;
    const token = try std.fmt.bufPrint(&token_buf, "{x}", .{@as(u64, @truncate(@as(u96, @bitCast(now.nanoseconds)) ^ @intFromPtr(&token_buf)))});
    try env.put("CYTEST_CLI", token);
    if (filter) |text| {
        try env.put("CYTEST_FILTER", text);
    } else {
        _ = env.swapRemove("CYTEST_FILTER");
    }
    if (bench) {
        try env.put("CYTEST_BENCH", "1");
    } else {
        _ = env.swapRemove("CYTEST_BENCH");
    }

    var total: Counts = .{};
    var failed_files: std.ArrayList([]const u8) = .empty;
    defer failed_files.deinit(alloc);
    var num_run: usize = 0;
    const start = std.Io.Clock.awake.now(io);
    for (files.items) |file| {
        const res = try runFile(alloc, exe, file, &env, filter == null, token);
        if (res.counts) |counts| {
            total.add(counts);
        }
        if (!res.ok) {
            try failed_files.append(alloc, file);
        }
        if (res.printed) num_run += 1;
    }
    const took = start.durationTo(std.Io.Clock.awake.now(io));

    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    const w = &out.writer;
    try w.print("\n{} passed, {} failed", .{ total.passed, total.failed });
    if (total.skipped > 0) try w.print(", {} skipped", .{total.skipped});
    if (total.left_out > 0) try w.print(", {} left out by `only`", .{total.left_out});
    if (total.benches > 0) try w.print(", {} benchmark{s}", .{ total.benches, if (total.benches == 1) "" else "s" });
    try w.print(" in {} file{s} ({d:.2} s)\n", .{ files.items.len, if (files.items.len == 1) "" else "s", @as(f64, @floatFromInt(took.nanoseconds)) / std.time.ns_per_s });
    if (filter) |text| {
        if (total.passed + total.failed + total.skipped + total.benches == 0 and failed_files.items.len == 0) {
            try w.print("No case has `{s}` in its name.\n", .{text});
        }
    }
    if (failed_files.items.len > 0) {
        try w.print("Failed files:\n", .{});
        for (failed_files.items) |file| try w.print("  {s}\n", .{file});
    }
    try std.Io.File.stdout().writeStreamingAll(io, out.written());
    return if (failed_files.items.len > 0 or num_failed > 0) 1 else 0;
}

/// Adds a named file, or the `*_test.cy` files below a directory in sorted order. A path that cannot be read is
/// reported and counted in `num_failed`.
fn collectPath(alloc: std.mem.Allocator, path: []const u8, files: *std.ArrayList([]const u8), num_failed: *u32) !void {
    const io = stdx.io();
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch |err| {
        format_cli.reportPathError(path, err, num_failed);
        return;
    };
    if (stat.kind != .directory) {
        try addFile(alloc, files, try alloc.dupe(u8, path));
        return;
    }
    var found: std.ArrayList([]const u8) = .empty;
    defer {
        for (found.items) |file| alloc.free(file);
        found.deinit(alloc);
    }
    try format_cli.collectFiles(alloc, path, &found, num_failed);
    std.mem.sort([]const u8, found.items, {}, format_cli.lessThan);
    for (found.items) |*file| {
        if (!std.mem.endsWith(u8, file.*, "_test.cy")) continue;
        const owned = file.*;
        // Taken: the deferred free sees an empty slice.
        file.* = &.{};
        try addFile(alloc, files, owned);
    }
}

/// Takes `file` and adds it unless it is there, so that `cyber test a_test.cy .` runs it once.
fn addFile(alloc: std.mem.Allocator, files: *std.ArrayList([]const u8), file: []const u8) !void {
    errdefer alloc.free(file);
    for (files.items) |prev| {
        if (samePath(prev, file)) {
            alloc.free(file);
            return;
        }
    }
    try files.append(alloc, file);
}

/// Whether two paths name one file as written: `./a` is `a`, and on Windows `\` is `/`.
fn samePath(a: []const u8, b: []const u8) bool {
    const x = trimDot(a);
    const y = trimDot(b);
    if (x.len != y.len) return false;
    for (x, y) |p, q| {
        if (p == q) continue;
        if (builtin.os.tag == .windows and (p == '\\' or p == '/') and (q == '\\' or q == '/')) continue;
        return false;
    }
    return true;
}

fn trimDot(path: []const u8) []const u8 {
    var rest = path;
    while (rest.len > 2 and rest[0] == '.' and (rest[1] == '/' or (builtin.os.tag == .windows and rest[1] == '\\'))) {
        rest = rest[2..];
    }
    return rest;
}

const FileResult = struct {
    /// The file exited with 0.
    ok: bool,
    /// The counts of its `test.run`, or null when it did not report them.
    counts: ?Counts,
    /// Something was printed for the file.
    printed: bool,
};

/// The longest line that is kept whole. A longer one is passed on in pieces, and is not taken for the counts.
const max_line = 64 * 1024;

/// Runs `file` in a new process of `exe`. Its standard output is passed on with two spaces before each line, under a
/// line with the path. Its standard error is not read, so a panic or a compile error is printed where it happens, and
/// the path is printed before the file runs. With a filter (`eager_header` false) it is printed before the first line
/// instead, so a file without a case that the filter takes prints nothing when it passes. Its standard input is empty:
/// a file that reads it does not wait at the terminal.
fn runFile(alloc: std.mem.Allocator, exe: []const u8, file: []const u8, env: *const std.process.Environ.Map, eager_header: bool, token: []const u8) !FileResult {
    const io = stdx.io();
    var out: Output = .{ .file = file, .token = token };
    defer out.buf.deinit(alloc);
    if (eager_header) {
        try out.header(alloc);
        // Written now, so that a compile error or a panic on standard error comes after the path.
        try out.flush(alloc);
    }

    // A name without a directory could be taken for a command of `cyber` (`fmt`, `check`, `test`).
    const arg = if (std.fs.path.isAbsolute(file) or std.mem.startsWith(u8, file, "./") or std.mem.startsWith(u8, file, "../"))
        try alloc.dupe(u8, file)
    else
        try std.mem.concat(alloc, u8, &.{ "." ++ std.fs.path.sep_str, file });
    defer alloc.free(arg);

    var child = std.process.spawn(io, .{
        .argv = &.{ exe, arg },
        .environ_map = env,
        .stdin = .ignore,
        .stdout = .pipe,
        .create_no_window = true,
    }) catch |err| {
        if (!out.header_done) try out.header(alloc);
        try out.flush(alloc);
        std.debug.print("  error: cannot run the file: {t}\n", .{err});
        return .{ .ok = false, .counts = null, .printed = true };
    };

    var pending: std.ArrayList(u8) = .empty;
    defer pending.deinit(alloc);
    var buf: [4096]u8 = undefined;
    while (true) {
        var bufs = [_][]u8{&buf};
        const n = child.stdout.?.readStreaming(io, &bufs) catch |err| switch (err) {
            error.EndOfStream => 0,
            else => return err,
        };
        if (n == 0) break;
        // Only the new bytes are searched for a line break.
        var search = pending.items.len;
        try pending.appendSlice(alloc, buf[0..n]);
        var start: usize = 0;
        while (std.mem.indexOfScalarPos(u8, pending.items, search, '\n')) |end| {
            try out.line(alloc, pending.items[start .. end + 1]);
            start = end + 1;
            search = start;
        }
        if (pending.items.len - start > max_line) {
            try out.piece(alloc, pending.items[start..]);
            start = pending.items.len;
        }
        // Keep the unfinished line.
        const rest = pending.items.len - start;
        std.mem.copyForwards(u8, pending.items[0..rest], pending.items[start..]);
        pending.shrinkRetainingCapacity(rest);
        try out.flush(alloc);
    }
    if (pending.items.len > 0) {
        try pending.append(alloc, '\n');
        try out.line(alloc, pending.items);
    }
    try out.flush(alloc);
    const term = child.wait(io) catch |err| {
        std.debug.print("  error: cannot wait for the file: {t}\n", .{err});
        return .{ .ok = false, .counts = out.counts, .printed = out.header_done };
    };
    const ok = term.success();
    if (!ok) {
        if (!out.header_done) try out.header(alloc);
        if (out.counts) |c| {
            if (c.only and c.failed == 0) {
                try out.buf.appendSlice(alloc, "  FAIL: the file uses `test.only`. Make its cases `test.it` again.\n");
            }
        } else {
            var msg: std.Io.Writer.Allocating = .init(alloc);
            defer msg.deinit();
            try msg.writer.print("  FAIL: the file {f} before `test.run` counted its cases.\n", .{term});
            try out.buf.appendSlice(alloc, msg.written());
        }
    } else if (out.counts == null and eager_header) {
        // A file of top-level assertions, without `test.run`, passes as a whole.
        try out.buf.appendSlice(alloc, "  ok (the file has no `test.run`)\n");
    }
    try out.flush(alloc);
    return .{ .ok = ok, .counts = out.counts, .printed = out.header_done };
}

/// What `runFile` prints for a file, gathered in `buf` and written at each `flush`.
const Output = struct {
    file: []const u8,
    token: []const u8,
    buf: std.ArrayList(u8) = .empty,
    header_done: bool = false,
    /// The next byte starts a line, which gets the indent.
    line_start: bool = true,
    /// The sum of the counts of every `test.run` of the file.
    counts: ?Counts = null,

    fn header(self: *Output, alloc: std.mem.Allocator) !void {
        try self.buf.appendSlice(alloc, self.file);
        try self.buf.append(alloc, '\n');
        self.header_done = true;
    }

    /// A whole line with its `\n`: the counts of a `test.run`, or a line to pass on.
    fn line(self: *Output, alloc: std.mem.Allocator, text: []const u8) !void {
        if (self.line_start and std.mem.startsWith(u8, text, marker)) {
            const rest = std.mem.trimEnd(u8, text[marker.len..], "\r\n");
            if (std.mem.startsWith(u8, rest, self.token) and rest.len > self.token.len and rest[self.token.len] == ' ') {
                if (parseCounts(rest[self.token.len + 1 ..])) |c| {
                    if (self.counts) |*sum| {
                        sum.add(c);
                        sum.only = sum.only or c.only;
                    } else {
                        self.counts = c;
                    }
                    return;
                }
            }
        }
        try self.piece(alloc, text);
    }

    fn piece(self: *Output, alloc: std.mem.Allocator, text: []const u8) !void {
        if (text.len == 0) return;
        if (!self.header_done) try self.header(alloc);
        if (self.line_start) try self.buf.appendSlice(alloc, "  ");
        try self.buf.appendSlice(alloc, text);
        self.line_start = text[text.len - 1] == '\n';
    }

    fn flush(self: *Output, alloc: std.mem.Allocator) !void {
        _ = alloc;
        if (self.buf.items.len == 0) return;
        try std.Io.File.stdout().writeStreamingAll(stdx.io(), self.buf.items);
        self.buf.clearRetainingCapacity();
    }
};

fn parseCounts(text: []const u8) ?Counts {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    var nums: [6]u64 = undefined;
    for (&nums) |*num| {
        num.* = std.fmt.parseInt(u64, it.next() orelse return null, 10) catch return null;
    }
    if (it.next() != null) return null;
    return .{
        .passed = nums[0],
        .failed = nums[1],
        .skipped = nums[2],
        .left_out = nums[3],
        .benches = nums[4],
        .only = nums[5] != 0,
    };
}

const t = std.testing;

test "test_cli: the counts line is parsed." {
    const c = parseCounts("3 1 2 0 1 0").?;
    try t.expectEqual(@as(u64, 3), c.passed);
    try t.expectEqual(@as(u64, 1), c.failed);
    try t.expect(!c.only);
    try t.expect(parseCounts("3 1 2") == null);
    try t.expect(parseCounts("3 1 2 0 1 0 9") == null);
}
