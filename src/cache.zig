//! The download cache for the modules, libraries and files that a script names by URL.
//!
//! It is the directory `~/.cyber/url` with two kinds of files:
//! - `<sha256 of the URL>.url.json` describes what the URL returned (`Meta`).
//! - `<sha256 of the content>.<ext>` is that content. `ext` has no dot, so it never names the other kind.
//!
//! No text of a URL gets into a path except an extension of letters and digits. So a URL cannot name a file outside
//! of the directory, and URLs that differ in any byte, such as `http://` and `https://`, never share an entry.
//!
//! The content is written before the `Meta` that names it, and each file is moved into place when it is complete.
//! A process that stops in between, or that runs at the same time, leaves an entry that is whole or absent.
//!
//! The files are only readable by their owner, since a URL can hold a password.
//!
//! The hash finds content that was damaged after the download. It is not a signature: who can write to the directory can change both.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const t = stdx.testing;
const platform = @import("platform.zig");
const http = @import("http.zig");
const Dir = std.Io.Dir;
const Sha256 = std.crypto.hash.sha2.Sha256;

const Hex = [Sha256.digest_length * 2]u8;

/// The content of `<sha256 of the URL>.url.json`.
const Meta = struct {
    url: []const u8,
    /// The hash of the content. It is also the name of the file.
    sha256: []const u8,
    size: u64,
    /// Unix time in seconds.
    fetched: i64,
};

pub const File = struct {
    path: []const u8,
    body: []const u8,
    /// Whether the content came from the cache and not from the network.
    cached: bool,

    pub fn deinit(self: File, alloc: std.mem.Allocator) void {
        alloc.free(self.path);
        alloc.free(self.body);
    }
};

pub const Options = struct {
    /// The directory of the cache. Null is `~/.cyber/url`.
    dir: ?[]const u8 = null,
    /// Downloads the URL even if it is in the cache.
    reload: bool = false,
};

/// Details of an error of `fetch`, for `errorMessage`.
pub const Diag = struct {
    /// Set with `error.BadStatus`.
    status: std.http.Status = .ok,
};

/// Returns the content of `url` from the cache, or downloads it and adds it to the cache.
/// The errors include `error.BadStatus` for a response other than 200 and `error.DamagedCache` for an entry whose
/// content does not have the hash that was recorded. `errorMessage` describes every error.
pub fn fetch(alloc: std.mem.Allocator, client: http.HttpClient, url: []const u8, opts: Options, diag: *Diag) !File {
    const uri = try std.Uri.parse(url);
    if (!isHttp(uri)) return error.UnsupportedUriScheme;
    if (!hasHost(uri)) return error.UriMissingHost;

    const dir = if (opts.dir) |dir| try alloc.dupe(u8, dir) else try defaultDir(alloc);
    defer alloc.free(dir);

    if (!opts.reload) {
        if (try read(alloc, dir, url)) |file| return file;
    }

    const res = try client.fetch(alloc, .GET, uri, .{});
    errdefer alloc.free(res.body);
    if (res.status != .ok) {
        diag.status = res.status;
        return error.BadStatus;
    }
    return .{ .path = try write(alloc, dir, url, res.body), .body = res.body, .cached = false };
}

/// Describes an error of `fetch`. The caller owns the result.
pub fn errorMessage(alloc: std.mem.Allocator, url: []const u8, err: anyerror, diag: Diag) ![]const u8 {
    switch (err) {
        error.UnknownHostName => {
            // It can also be the host of a redirect.
            return alloc.print("Cannot load `{s}`. The host was not found.", .{url});
        },
        error.BadStatus => {
            return alloc.print("Cannot load `{s}`. The response code is {}.", .{ url, diag.status });
        },
        error.DamagedCache => {
            return alloc.print("The cached copy of `{s}` is damaged. Run the script with `cyber -r` to download it again.", .{url});
        },
        error.UriMissingHost => return alloc.print("The URL `{s}` has no host.", .{url}),
        error.MissingHomeDir => {
            return alloc.print("Cannot load `{s}`. There is no home directory for the cache.", .{url});
        },
        else => return alloc.print("Cannot load `{s}`: {}.", .{ url, err }),
    }
}

pub fn hasHost(uri: std.Uri) bool {
    const host = uri.host orelse return false;
    return !host.isEmpty();
}

fn isHttp(uri: std.Uri) bool {
    return std.ascii.eqlIgnoreCase(uri.scheme, "http") or std.ascii.eqlIgnoreCase(uri.scheme, "https");
}

fn defaultDir(alloc: std.mem.Allocator) ![]const u8 {
    const home = (try platform.getPath(alloc, .home)) orelse return error.MissingHomeDir;
    defer alloc.free(home);
    return Dir.path.join(alloc, &.{ home, ".cyber", "url" });
}

/// Returns null if `url` is not in the cache.
fn read(alloc: std.mem.Allocator, dir: []const u8, url: []const u8) !?File {
    const io = stdx.io();
    const meta_path = try metaPath(alloc, dir, url);
    defer alloc.free(meta_path);
    const src = Dir.cwd().readFileAlloc(io, meta_path, alloc, .limited(http.max_body_size)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer alloc.free(src);

    // Not parsed as a `Meta`: the typed parser of `std.json` needs `f128` functions, and with them an arm64 macOS build
    // gets the slower `memset` and `memcpy` of Zig instead of those of the system (src/tools/check_system_mem.sh).
    const parsed = std.json.parseFromSlice(std.json.Value, alloc, src, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.DamagedCache,
    };
    defer parsed.deinit();
    const meta_url = stringField(parsed.value, "url") orelse return error.DamagedCache;
    const sha256 = stringField(parsed.value, "sha256") orelse return error.DamagedCache;
    // The hash becomes a file name.
    if (!isHex(sha256) or !std.mem.eql(u8, meta_url, url)) return error.DamagedCache;

    const path = try contentPath(alloc, dir, sha256, url);
    errdefer alloc.free(path);
    const body = Dir.cwd().readFileAlloc(io, path, alloc, .limited(http.max_body_size)) catch |err| switch (err) {
        error.FileNotFound => {
            alloc.free(path);
            return null;
        },
        else => return err,
    };
    errdefer alloc.free(body);
    if (!std.mem.eql(u8, &hash(body), sha256)) return error.DamagedCache;
    return .{ .path = path, .body = body, .cached = true };
}

/// Returns null if `val` is not an object with a string in the field `name`.
fn stringField(val: std.json.Value, name: []const u8) ?[]const u8 {
    if (val != .object) return null;
    const field = val.object.get(name) orelse return null;
    return if (field == .string) field.string else null;
}

/// Adds `body` as the content of `url` and returns the path of the content.
fn write(alloc: std.mem.Allocator, dir: []const u8, url: []const u8, body: []const u8) ![]const u8 {
    const io = stdx.io();
    try Dir.cwd().createDirPath(io, dir);

    const sha256 = hash(body);
    const path = try contentPath(alloc, dir, &sha256, url);
    errdefer alloc.free(path);
    // A file with this content stays: Windows does not replace a library that is loaded.
    if (!try hasContent(alloc, path, &sha256)) {
        writeFile(path, body) catch |err| {
            // Another process can have written and loaded it since.
            if (!try hasContent(alloc, path, &sha256)) return err;
        };
    }

    const meta = try std.json.Stringify.valueAlloc(alloc, Meta{
        .url = url,
        .sha256 = &sha256,
        .size = body.len,
        .fetched = std.Io.Timestamp.now(io, .real).toSeconds(),
    }, .{});
    defer alloc.free(meta);
    const meta_path = try metaPath(alloc, dir, url);
    defer alloc.free(meta_path);
    try writeFile(meta_path, meta);
    return path;
}

fn hasContent(alloc: std.mem.Allocator, path: []const u8, sha256: *const Hex) !bool {
    const body = Dir.cwd().readFileAlloc(stdx.io(), path, alloc, .limited(http.max_body_size)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    defer alloc.free(body);
    return std.mem.eql(u8, &hash(body), sha256);
}

const permissions: std.Io.File.Permissions = switch (builtin.os.tag) {
    .windows, .wasi => .default_file,
    else => .fromMode(0o600),
};

/// Writes a temporary file next to `path` and moves it there.
fn writeFile(path: []const u8, bytes: []const u8) !void {
    const io = stdx.io();
    var file = try Dir.cwd().createFileAtomic(io, path, .{ .replace = true, .permissions = permissions });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, bytes);
    try file.replace(io);
}

fn metaPath(alloc: std.mem.Allocator, dir: []const u8, url: []const u8) ![]const u8 {
    return alloc.print("{s}{c}{s}.url.json", .{ dir, Dir.path.sep, &hash(url) });
}

fn contentPath(alloc: std.mem.Allocator, dir: []const u8, sha256: []const u8, url: []const u8) ![]const u8 {
    return alloc.print("{s}{c}{s}{s}", .{ dir, Dir.path.sep, sha256, extension(url) });
}

/// Returns the extension of the path of `url` with its dot, or "" if it is not 1 to 8 letters and digits.
/// It is kept because the loader of Windows looks at it, and a script can too.
fn extension(url: []const u8) []const u8 {
    const uri = std.Uri.parse(url) catch return "";
    const path = uri.path.percent_encoded;
    const name = path[if (std.mem.lastIndexOfScalar(u8, path, '/')) |i| i + 1 else 0..];
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return "";
    const ext = name[dot + 1 ..];
    if (ext.len == 0 or ext.len > 8) return "";
    for (ext) |ch| {
        if (!std.ascii.isAlphanumeric(ch)) return "";
    }
    return name[dot..];
}

fn hash(bytes: []const u8) Hex {
    var digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

fn isHex(str: []const u8) bool {
    if (str.len != @sizeOf(Hex)) return false;
    for (str) |ch| {
        if (!std.ascii.isDigit(ch) and !(ch >= 'a' and ch <= 'f')) return false;
    }
    return true;
}

const TestCache = struct {
    /// Wasi has no `realPathFileAlloc`. A test returns early there: the runner of the behavior tests counts
    /// `error.SkipZigTest` as a failure.
    const supported = builtin.os.tag != .wasi;

    tmp: std.testing.TmpDir,
    dir: []const u8,
    client: http.MockHttpClient,

    fn init(self: *TestCache) !void {
        self.tmp = std.testing.tmpDir(.{ .iterate = true });
        const root = try self.tmp.dir.realPathFileAlloc(stdx.io(), ".", t.alloc);
        defer t.alloc.free(root);
        self.dir = try Dir.path.join(t.alloc, &.{ root, "home", "url" });
        self.client = .init(t.alloc);
    }

    fn deinit(self: *TestCache) void {
        t.alloc.free(self.dir);
        self.tmp.cleanup();
    }

    fn get(self: *TestCache, url: []const u8, reload: bool) !File {
        var diag: Diag = .{};
        return fetch(t.alloc, self.client.iface(), url, .{ .dir = self.dir, .reload = reload }, &diag);
    }

    fn expect(self: *TestCache, url: []const u8, body: []const u8, cached: bool) !void {
        const file = try self.get(url, false);
        defer file.deinit(t.alloc);
        try t.eqStr(file.body, body);
        try t.eq(cached, file.cached);
    }

    fn overwrite(self: *TestCache, path: []const u8, bytes: []const u8) !void {
        _ = self;
        try Dir.cwd().writeFile(stdx.io(), .{ .sub_path = path, .data = bytes });
    }
};

test "cache: a URL cannot name a path outside of the cache." {
    if (!TestCache.supported) return;
    var c: TestCache = undefined;
    try c.init();
    defer c.deinit();

    const urls = [_][]const u8{
        "http://a.example/../../../escaped.cy",
        "http://a.example/%2e%2e/%2e%2e/escaped.cy",
        "http://a.example/..\\..\\escaped.cy",
        "http://a.example/x.cy?a=/../../../escaped.cy",
        "http://a.example/x.cy#/../../../escaped.cy",
        "http://a.example/x./../..",
        "http://entries/a:b*c?d.cy",
    };
    for (urls) |url| {
        const file = try c.get(url, false);
        defer file.deinit(t.alloc);
        try t.eqStr(Dir.path.dirname(file.path).?, c.dir);
        try c.expect(url, c.client.retBody, true);
    }
    // The cache directory is the only thing that was made.
    var iter = c.tmp.dir.iterate();
    try t.eqStr((try iter.next(stdx.io())).?.name, "home");
    try t.eq(true, (try iter.next(stdx.io())) == null);
}

test "cache: URLs that differ do not share an entry." {
    if (!TestCache.supported) return;
    var c: TestCache = undefined;
    try c.init();
    defer c.deinit();

    c.client.retBody = "plain";
    try c.expect("http://a.example/x.cy", "plain", false);
    c.client.retBody = "secure";
    try c.expect("https://a.example/x.cy", "secure", false);
    try c.expect("http://a.example/x.cy", "plain", true);
    c.client.retBody = "query";
    try c.expect("https://a.example/x.cy?v=2", "query", false);
    try c.expect("https://a.example/x.cy", "secure", true);
}

test "cache: content never replaces the description of a URL." {
    if (!TestCache.supported) return;
    var c: TestCache = undefined;
    try c.init();
    defer c.deinit();

    // The hash of the body is the hash of a URL, and the extension is that of a description.
    const victim = "https://a.example/x.cy";
    const self = "https://a.example/echo.json";
    try c.expect(victim, "Hello.", false);
    c.client.retBody = victim;
    try c.expect("https://b.example/x.json", victim, false);
    try c.expect(victim, "Hello.", true);
    c.client.retBody = self;
    try c.expect(self, self, false);
    try c.expect(self, self, true);
}

test "cache: a damaged entry is an error until it is downloaded again." {
    if (!TestCache.supported) return;
    var c: TestCache = undefined;
    try c.init();
    defer c.deinit();
    const url = "https://a.example/x.cy";

    const file = try c.get(url, false);
    defer file.deinit(t.alloc);
    try c.overwrite(file.path, "Hel");
    try t.expect_error(error.DamagedCache, c.get(url, false));

    (try c.get(url, true)).deinit(t.alloc);
    try c.expect(url, "Hello.", true);

    // A description that was changed. The hash in it is a file name, so it cannot be a path.
    const meta_path = try metaPath(t.alloc, c.dir, url);
    defer t.alloc.free(meta_path);
    const metas = [_][]const u8{
        "{",
        "[]",
        \\{"url":"https://a.example/x.cy"}
        ,
        \\{"url":"https://a.example/x.cy","sha256":1}
        ,
        \\{"url":"https://a.example/x.cy","sha256":"../../../../etc/passwd","size":1,"fetched":1}
        ,
        \\{"url":"https://b.example/x.cy","sha256":"2d8bd7d9bb5f85ba643f0110d50cb506a1fe439e769a22503193ea6046bb87f7","size":6,"fetched":1}
        ,
    };
    for (metas) |meta| {
        try c.overwrite(meta_path, meta);
        try t.expect_error(error.DamagedCache, c.get(url, false));
    }

    // Without one of its files the entry is absent.
    (try c.get(url, true)).deinit(t.alloc);
    try Dir.cwd().deleteFile(stdx.io(), file.path);
    try c.expect(url, "Hello.", false);
    try Dir.cwd().deleteFile(stdx.io(), meta_path);
    try c.expect(url, "Hello.", false);
}

test "cache: a failed download adds nothing." {
    if (!TestCache.supported) return;
    var c: TestCache = undefined;
    try c.init();
    defer c.deinit();
    const url = "https://a.example/x.cy";

    c.client.retStatusCode = .not_found;
    var diag: Diag = .{};
    try t.expect_error(error.BadStatus, fetch(t.alloc, c.client.iface(), url, .{ .dir = c.dir }, &diag));
    const msg = try errorMessage(t.alloc, url, error.BadStatus, diag);
    defer t.alloc.free(msg);
    try t.eqStr(msg, "Cannot load `https://a.example/x.cy`. The response code is .not_found.");

    c.client.retStatusCode = null;
    try c.expect(url, "Hello.", false);

    try t.expect_error(error.UriMissingHost, c.get("https:///x.cy", false));
    try t.expect_error(error.UnsupportedUriScheme, c.get("file:///etc/passwd", false));
}

test "cache: the extension of a URL." {
    try t.eqStr(extension("https://a.example/lib/x.dll?v=1.2"), ".dll");
    try t.eqStr(extension("https://a.example/x.tar.gz"), ".gz");
    try t.eqStr(extension("https://a.example/v1.2/x"), "");
    try t.eqStr(extension("https://a.example"), "");
    try t.eqStr(extension("https://a.example/x."), "");
    try t.eqStr(extension("https://a.example/x.c%2fd"), "");
    try t.eqStr(extension("https://a.example/x.abcdefghi"), "");
}
