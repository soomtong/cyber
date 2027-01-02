const std = @import("std");
const stdx = @import("stdx");
const zt = stdx.testing;
const builtin = @import("builtin");
const build_config = @import("build_config");
const os_mod = @import("std/os.zig");
const http_mod = @import("std/http.zig");
const pg_mod = @import("std/postgres.zig");
const mysql_mod = @import("std/mysql.zig");
const sqlite_mod = @import("std/sqlite.zig");
const archive_mod = @import("std/archive.zig");
const pool_mod = @import("std/pool.zig");
const test_mod = @import("std/test.zig");
const cache = @import("cache.zig");
const C = @import("capi.zig");
const log = std.log.scoped(.cli);
const http = @import("http.zig");
const NullId = std.math.maxInt(u32);
const vmc = @import("vmc");
const malloc = build_config.malloc;
const is_wasm = builtin.target.cpu.arch.isWasm();
const mi = @import("mimalloc");

pub const Src = @embedFile("std/cli.cy");

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "repl_read_line", zErrFunc(replReadLine) },
    .{ "repl_doc", zErrFunc(replDoc) },
    .{ "use_cli_modules", zErrFunc(useCliModules) },
};

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    for (funcs) |e| {
        C.mod_add_func(mod.?, e.@"0", e.@"1");
    }
    return C.to_bytes("");
}

const Config = struct {
    /// Whether url imports and cached assets should be reloaded.
    reload: bool = false,
    /// The directory of the URL cache. Null is the default of `cache.zig`.
    url_cache_dir: ?[]const u8 = null,
};

/// A standard module of the CLI. The source is embedded in the executable, so the CLI does not read `src/` from disk.
const StdMod = struct {
    /// Source of a module whose bind function does not return it.
    src: []const u8 = "",
    bind_fn: C.ModuleBindFn = null,
};

const StdEntry = struct { []const u8, StdMod };

/// Modules that any chunk can import by name (`use os`). The name is also the chunk uri, the same as in the library's
/// default loader (`compiler.default_loader`).
const named_std_mods = [_]StdEntry{
    .{ "core", .{ .bind_fn = C.mod_bind_core } },
    .{ "meta", .{ .bind_fn = C.mod_bind_meta } },
    .{ "math", .{ .bind_fn = C.mod_bind_math } },
    .{ "cy", .{ .bind_fn = C.mod_bind_cy } },
    .{ "c", .{ .bind_fn = C.mod_bind_c } },
    .{ "io", .{ .bind_fn = C.mod_bind_io } },
    .{ "test", .{ .bind_fn = C.mod_bind_test } },
    .{ "time", .{ .bind_fn = C.mod_bind_time } },
    .{ "json", .{ .bind_fn = C.mod_bind_json } },
    .{ "peg", .{ .bind_fn = C.mod_bind_peg } },
    .{ "regex", .{ .bind_fn = C.mod_bind_regex } },
    .{ "toon", .{ .bind_fn = C.mod_bind_toon } },
    .{ "path", .{ .bind_fn = C.mod_bind_path } },
    .{ "random", .{ .bind_fn = C.mod_bind_random } },
    .{ "retry", .{ .bind_fn = C.mod_bind_retry } },
    .{ "encoding", .{ .bind_fn = C.mod_bind_encoding } },
    .{ "hash", .{ .bind_fn = C.mod_bind_hash } },
    .{ "url", .{ .bind_fn = C.mod_bind_url } },
    .{ "term", .{ .bind_fn = C.mod_bind_term } },
    .{ "diff", .{ .bind_fn = C.mod_bind_diff } },
    .{ "log", .{ .bind_fn = C.mod_bind_log } },
    .{ "crypto", .{ .bind_fn = C.mod_bind_crypto } },
    .{ "glob", .{ .bind_fn = C.mod_bind_glob } },
    .{ "csv", .{ .bind_fn = C.mod_bind_csv } },
    .{ "binary", .{ .bind_fn = C.mod_bind_binary } },
    .{ "cbor", .{ .bind_fn = C.mod_bind_cbor } },
    .{ "numeric", .{ .bind_fn = C.mod_bind_numeric } },
    .{ "compress", .{ .bind_fn = C.mod_bind_compress } },
    .{ "tls", .{ .bind_fn = C.mod_bind_tls } },
    .{ "toml", .{ .bind_fn = C.mod_bind_toml } },
    .{ "xml", .{ .bind_fn = C.mod_bind_xml } },
    .{ "libc", .{ .src = @embedFile("std/libc.cy") } },
    .{ "os", .{ .src = os_mod.Src, .bind_fn = &os_mod.bind } },
    .{ "net", .{ .src = @embedFile("std/net.cy") } },
    .{ "http", .{ .src = http_mod.Src, .bind_fn = &http_mod.bind } },
    .{ "http_server", .{ .src = @embedFile("std/http_server.cy") } },
    .{ "coap", .{ .src = @embedFile("std/coap.cy") } },
    .{ "semver", .{ .src = @embedFile("std/semver.cy") } },
    .{ "mime", .{ .src = @embedFile("std/mime.cy") } },
    .{ "cron", .{ .src = @embedFile("std/cron.cy") } },
    .{ "dns", .{ .src = @embedFile("std/dns.cy") } },
    .{ "websocket", .{ .src = @embedFile("std/websocket.cy") } },
    .{ "pool", .{ .src = pool_mod.Src, .bind_fn = &pool_mod.bind } },
    .{ "redis", .{ .src = @embedFile("std/redis.cy") } },
    .{ "postgres", .{ .src = pg_mod.Src, .bind_fn = &pg_mod.bind } },
    .{ "mysql", .{ .src = mysql_mod.Src, .bind_fn = &mysql_mod.bind } },
    .{ "sqlite", .{ .src = sqlite_mod.Src, .bind_fn = &sqlite_mod.bind } },
    .{ "archive", .{ .src = archive_mod.Src, .bind_fn = &archive_mod.bind } },
    .{ "cli", .{ .src = Src, .bind_fn = &bind } },
};

/// Platform modules. Only a standard module can import them, by a path relative to its own uri
/// (`use macos 'os.macos.cy'`). They are imported behind `#[cond=meta.system() == ...]`, so each target embeds its own.
const platform_std_mods: []const StdEntry = switch (builtin.target.os.tag) {
    .macos => &.{
        .{ "os.macos.cy", .{ .src = @embedFile("std/os.macos.cy") } },
        .{ "libc.macos.cy", .{ .src = @embedFile("std/libc.macos.cy") } },
    },
    .linux => &.{
        .{ "os.linux.cy", .{ .src = @embedFile("std/os.linux.cy") } },
        .{ "libc.linux.cy", .{ .src = @embedFile("std/libc.linux.cy") } },
    },
    .windows => &.{
        .{ "os.windows.cy", .{ .src = @embedFile("std/os.windows.cy") } },
        .{ "windows/windows.cy", .{ .src = @embedFile("std/windows/windows.cy") } },
        .{ "windows/kernel32.cy", .{ .src = @embedFile("std/windows/kernel32.cy") } },
        .{ "windows/ws2_32.cy", .{ .src = @embedFile("std/windows/ws2_32.cy") } },
        .{ "windows/iphlpapi.cy", .{ .src = @embedFile("std/windows/iphlpapi.cy") } },
    },
    else => &.{},
};

const std_mods = std.StaticStringMap(StdMod).initComptime(named_std_mods ++ platform_std_mods);

/// The names of the modules that a script can import by name.
pub const std_mod_names = b: {
    var names: [named_std_mods.len][]const u8 = undefined;
    for (named_std_mods, 0..) |mod, i| names[i] = mod[0];
    break :b names;
};

pub const App = struct {
    alloc: std.mem.Allocator,
    config: Config,

    /// Interface used for imports and fetch.
    httpClient: http.HttpClient,
    stdHttpClient: if (!is_wasm) *http.StdHttpClient else void,

    /// Import name to chunk uri, for names that resolve without looking at the file system.
    mod_uris: std.StringHashMapUnmanaged([]const u8) = .empty,

    pub fn deinit(self: *App) void {
        self.mod_uris.deinit(self.alloc);
    }
};

pub fn init_cli(vm: *C.VM, alloc: std.mem.Allocator) !void {
    const app = try alloc.create(App);
    app.* = .{
        .config = .{},
        .alloc = alloc,
        .httpClient = undefined,
        .stdHttpClient = undefined,
    };

    for (named_std_mods) |mod| {
        try app.mod_uris.putNoClobber(alloc, mod[0], mod[0]);
    }

    if (!is_wasm) {
        app.stdHttpClient = try alloc.create(http.StdHttpClient);
        app.stdHttpClient.* = http.StdHttpClient.init(alloc);
        app.httpClient = app.stdHttpClient.iface();
    }
    C.vm_set_user_data(vm, app);

    C.vm_set_resolver(vm, resolver);
    C.vm_set_dl_resolver(vm, dl_resolver);
    C.vm_set_loader(vm, loader);
    C.vm_set_printer(vm, print);
    C.vm_set_eprinter(vm, err_);
    C.vm_set_logger(vm, logFn);
    C.set_logger(global_logger);
}

pub fn deinit_cli(vm: *C.VM) void {
    const app: *App = @ptrCast(@alignCast(C.vm_user_data(vm)));
    app.deinit();
    const alloc = app.alloc;

    if (!is_wasm) {
        app.httpClient.deinit();
        alloc.destroy(app.stdHttpClient);
    }

    alloc.destroy(app);
}

pub fn set_new_mock_http(vm: *C.VM) !*anyopaque {
    const app: *App = @ptrCast(@alignCast(C.vm_user_data(vm)));
    const client = try app.alloc.create(http.MockHttpClient);
    client.* = http.MockHttpClient.init(app.alloc);
    app.httpClient = client.iface();
    return client;
}

// Thread-safe.
fn logFn(_: ?*C.VM, str: C.Bytes) callconv(.c) void {
    std.debug.print("{s}\n", .{C.from_bytes(str)});
}

fn global_logger(str: C.Bytes) callconv(.c) void {
    std.debug.print("{s}\n", .{C.from_bytes(str)});
}

// Not thread-safe.
fn err_(_: ?*C.Thread, str: C.Bytes) callconv(.c) void {
    if (C.silent()) {
        return;
    }
    // A closed or full stderr has nowhere to report to: the text is dropped, as a C program's `fprintf(stderr)` does.
    std.Io.File.stderr().writeStreamingAll(stdx.io(), C.from_bytes(str)) catch {};
}

// Not thread-safe.
fn print(_: ?*C.Thread, str: C.Bytes) callconv(.c) void {
    // Temporarily redirect to error for tests to avoid hanging the Zig runner.
    if (builtin.is_test) {
        const slice = C.from_bytes(str);
        std.Io.File.stderr().writeStreamingAll(stdx.io(), slice) catch @panic("error");
        return;
    }

    const slice = C.from_bytes(str);
    std.Io.File.stdout().writeStreamingAll(stdx.io(), slice) catch |err| {
        if (err == error.BrokenPipe) stdoutClosed();
        @panic("error");
    };
}

/// Ends the program because the reader of stdout went away (`cyber app.cy | head -1`). It ends as it would by
/// `SIGPIPE`: quietly, with status 141 for the shell. The signal does not do this by itself once
/// `std.Io.Threaded.init` (the `http` module) turned it into an error.
fn stdoutClosed() noreturn {
    // wasi has no signals.
    if (builtin.os.tag != .windows and builtin.os.tag != .wasi) {
        const act: std.posix.Sigaction = .{
            .handler = .{ .handler = std.posix.SIG.DFL },
            .mask = std.posix.sigemptyset(),
            .flags = 0,
        };
        std.posix.sigaction(.PIPE, &act, null);
        if (builtin.link_libc) _ = std.c.raise(.PIPE);
    }
    std.process.exit(141);
}

pub fn loader(vm_: ?*C.VM, mod_: ?*C.Sym, spec_: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
    const vm = vm_.?;
    const spec = C.from_bytes(spec_);

    const app: *App = @ptrCast(@alignCast(C.vm_user_data(vm)));
    if (std_mods.get(spec)) |mod| {
        C.mod_lazy_bodies(mod_.?);
        var src = mod.src;
        if (mod.bind_fn) |bind_fn| {
            const bound_src = C.from_bytes(bind_fn(vm_, mod_));
            if (src.len == 0) {
                src = bound_src;
            }
        }
        res[0] = .{
            .src = C.to_bytes(src),
            .manage_src = false,
        };
        return true;
    }

    // Load from file or http.
    // The VM frees the source (`manage_src`), so it comes from the allocator of the VM that loads it. For a VM
    // made by `cli.new_vm()` that is not the allocator of the `App`.
    const src_alloc = C.vm_allocator(vm);
    var src: []const u8 = undefined;
    if (std.mem.startsWith(u8, spec, "http://") or std.mem.startsWith(u8, spec, "https://")) {
        const res_ = fetchUrl(app, src_alloc, spec) catch return false;
        switch (res_) {
            .file => |file| {
                src_alloc.free(file.path);
                src = file.body;
            },
            .err => |msg| {
                defer src_alloc.free(msg);
                C.reportApiError(@ptrCast(vm), C.to_bytes(msg));
                return false;
            },
        }
    } else {
        src = std.Io.Dir.cwd().readFileAlloc(stdx.io(), spec, src_alloc, .limited(1e9)) catch |e| {
            const msg = app.alloc.print("Cannot load `{s}`: {}.", .{ spec, e }) catch return false;
            defer app.alloc.free(msg);
            C.reportApiError(@ptrCast(vm), C.to_bytes(msg));
            return false;
        };
    }

    res[0] = .{
        .src = C.to_bytes(src),
        .manage_src = true,
    };
    return true;
}

/// Implements `cli.new_vm()`: gives a VM that a script made with `cy.VM()` what `init_cli` gives the main VM, so that
/// the new VM imports the same modules. `cy.VM()` itself stays isolated (the manual states that for `cy.eval`), and a
/// host that does not load the `cli` module does not have this function.
///
/// The child shares the `App` of the VM that calls this and does not own it: `deinit_cli` on the main VM frees the
/// `App`. A VM does not read its user data when it is destroyed, so the child may outlive the `App` as long as
/// nothing is evaluated in the child by then. The child only reads the `App` (`config.reload`, the http client,
/// `mod_uris`). The printers are those that `cy.VM()` copied from the parent.
fn useCliModules(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const child: *C.VM = @ptrCast(C.thread_param(t, ?*anyopaque) orelse return error.InvalidArgument);
    const parent = C.thread_vm(t);
    C.vm_set_user_data(child, C.vm_user_data(parent));
    C.vm_set_resolver(child, child_resolver);
    C.vm_set_dl_resolver(child, dl_resolver);
    C.vm_set_loader(child, loader);
    return C.RetOk;
}

/// The resolver of a VM made by `cli.new_vm()`. Its main chunk is source text that a script evaluates
/// (`vm.eval('eval', code)`, `vm.which(code)`), not a file, so the uri of the main chunk is taken as it is:
/// `resolver` would look for a file of that name. The `use` declarations of the chunks go to `resolver`.
fn child_resolver(vm: ?*C.VM, params: C.ResolverParams, res_uri_len: ?*usize) callconv(.c) bool {
    if (params.chunkId == NullId) {
        if (params.uri.len > params.bufLen) return false;
        @memcpy(params.buf[0..params.uri.len], C.from_bytes(params.uri));
        res_uri_len.?.* = params.uri.len;
        return true;
    }
    return resolver(vm, params, res_uri_len);
}

fn dl_resolver(vm: ?*C.VM, uri: C.Bytes, out: [*c]C.Bytes) callconv(.c) bool {
    if (std.mem.startsWith(u8, C.from_bytes(uri), "https://")) {
        // `C.vm_freeb` frees the path, so it comes from the allocator of the VM.
        const alloc = C.vm_allocator(vm.?);
        const app: *App = @ptrCast(@alignCast(C.vm_user_data(vm.?)));
        const res = fetchUrl(app, alloc, C.from_bytes(uri)) catch return false;
        switch (res) {
            .file => |file| {
                alloc.free(file.body);
                out[0] = C.to_bytes(file.path);
                return true;
            },
            .err => |msg| {
                defer alloc.free(msg);
                std.debug.print("{s}\n", .{msg});
                return false;
            },
        }
    }
    const final_uri = C.vm_allocb(vm.?, uri.len);
    @memcpy(final_uri, C.from_bytes(uri));
    out[0] = C.to_bytes(final_uri);
    return true;
}

fn resolver(vm_: ?*C.VM, params: C.ResolverParams, res_uri_len: ?*usize) callconv(.c) bool {
    const vm: *C.VM = @ptrCast(vm_);
    const uri = C.from_bytes(params.uri);

    const app: *App = @ptrCast(@alignCast(C.vm_user_data(vm)));

    var cur_uri: []const u8 = "";
    if (app.mod_uris.get(uri)) |abs_path| {
        const out = params.buf[0..params.bufLen];
        const res = std.mem.print(out, "{s}", .{abs_path}) catch @panic("error");
        res_uri_len.?.* = res.len;
        return true;
    } else {
        if (params.chunkId != NullId) {
            cur_uri = C.from_bytes(params.curUri);
        }
    }

    if (std_mods.has(cur_uri)) {
        // A standard module imports a platform module. Both are embedded, so the path is joined to the importer's
        // uri without looking at the file system.
        const out = params.buf[0..params.bufLen];
        const res = if (std.mem.lastIndexOfScalar(u8, cur_uri, '/')) |idx|
            std.mem.print(out, "{s}/{s}", .{ cur_uri[0..idx], uri }) catch @panic("error")
        else
            std.mem.print(out, "{s}", .{uri}) catch @panic("error");
        if (!std_mods.has(res)) {
            const msg = app.alloc.print("Standard module `{s}` does not have the module `{s}`.", .{ cur_uri, uri }) catch return false;
            defer app.alloc.free(msg);
            C.reportApiError(@ptrCast(vm), C.to_bytes(msg));
            return false;
        }
        res_uri_len.?.* = res.len;
        return true;
    }

    const r_uri = zResolve(vm, app.alloc, params.chunkId, params.buf[0..params.bufLen], cur_uri, uri) catch |e| {
        if (e == error.HandledError) {
            return false;
        } else {
            const msg = app.alloc.print("Failed to resolve the module `{s}`: `{}`.", .{ uri, e }) catch return false;
            defer app.alloc.free(msg);
            C.reportApiError(@ptrCast(vm), C.to_bytes(msg));
            return false;
        }
    };

    res_uri_len.?.* = r_uri.len;
    return true;
}

fn zResolve(vm: *C.VM, alloc: std.mem.Allocator, chunkId: u32, buf: []u8, cur_uri: []const u8, spec: []const u8) ![]const u8 {
    _ = chunkId;
    if (std.mem.startsWith(u8, spec, "http://") or std.mem.startsWith(u8, spec, "https://")) {
        const uri = try std.Uri.parse(spec);
        if (!cache.hasHost(uri)) {
            const msg = try alloc.print("The URL `{s}` has no host.", .{spec});
            defer alloc.free(msg);
            C.reportApiError(@ptrCast(vm), C.to_bytes(msg));
            return error.HandledError;
        }
        const host = uri.host.?.percent_encoded;
        if (std.ascii.eqlIgnoreCase(uri.scheme, "http") and !http.isLoopback(host)) {
            const msg = try alloc.print(
                "Cannot import `{s}` over `http`, which does not protect the source from changes. Use `https`.",
                .{spec},
            );
            defer alloc.free(msg);
            C.reportApiError(@ptrCast(vm), C.to_bytes(msg));
            return error.HandledError;
        }
        if (std.mem.eql(u8, host, "github.com") or std.mem.eql(u8, host, "www.github.com")) {
            const path = uri.path.percent_encoded;
            if (std.mem.count(u8, path, "/") == 2 and path[path.len - 1] != '/') {
                var w: std.Io.Writer = .fixed(buf);
                try w.print("{s}://raw.githubusercontent.com{s}/master/mod.cy", .{ uri.scheme, path });
                if (C.verbose()) std.debug.print("Importing `{s}` from `{s}`.\n", .{ spec, w.buffered() });
                return w.buffered();
            }
        }
        // The caller reads the result from `buf` and only takes its length from here.
        if (spec.len > buf.len) return error.NameTooLong;
        @memcpy(buf[0..spec.len], spec);
        return buf[0..spec.len];
    }

    var pathBuf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&pathBuf);
    if (cur_uri.len > 0) b: {
        // Create path from the current script.
        // There should always be a parent directory since `curUri` should be absolute when dealing with file modules.
        const dir = std.Io.Dir.path.dirname(cur_uri) orelse {
            // Likely from an in-memory chunk uri such as `main` or `input` (repl).
            try w.writeAll(spec);
            break :b;
        };
        try w.print("{s}/{s}", .{ dir, spec });
    } else {
        try w.writeAll(spec);
    }
    const path = w.buffered();

    // Get canonical path.
    const absPath = realpath(std.Io.Dir.cwd(), path, buf) catch |e| {
        if (e == error.FileNotFound) {
            const msg = try alloc.print("The path `{s}` does not exist.", .{path});
            if (builtin.target.os.tag == .windows) {
                _ = std.mem.replaceScalar(u8, msg, '/', '\\');
            }
            defer alloc.free(msg);
            C.reportApiError(@ptrCast(vm), C.to_bytes(msg));
            return error.HandledError;
        } else {
            return e;
        }
    };
    return absPath;
}

fn realpath(cwd: std.Io.Dir, path: []const u8, out: []u8) ![]u8 {
    if (is_wasm and builtin.target.os.tag == .wasi) {
        return wasi_realpath(cwd, path, out);
    } else {
        const len = try cwd.realPathFile(stdx.io(), path, out);
        return out[0..len];
    }
}

// TODO: Emulate realpath.
fn wasi_realpath(cwd: std.Io.Dir, path: []const u8, out: []u8) ![]u8 {
    var w = std.Io.Writer.fixed(out);
    if (path.len == 0 or path[0] != '/') {
        var prestat: std.os.wasi.prestat_t = undefined;

        if (std.os.wasi.fd_prestat_get(cwd.handle, &prestat) != .SUCCESS) {
            return error.MissingCwd;
        }

        var buf: [1024]u8 = undefined;
        const len = prestat.u.dir.pr_name_len;
        if (len > buf.len) return error.NameTooLong;

        if (std.os.wasi.fd_prestat_dir_name(cwd.handle, @ptrCast(&buf[0]), len) != .SUCCESS) {
            return error.MissingCwd;
        }
        try w.writeAll(buf[0..len]);
        // The preopened directory and the path are joined with a separator. Without it `main.cy` in the
        // directory `.` became `.main.cy`, and `./main.cy` became `../main.cy`.
        if (len > 0 and buf[len - 1] != '/') {
            try w.writeByte('/');
        }
        var rel = path;
        while (std.mem.startsWith(u8, rel, "./")) {
            rel = rel[2..];
        }
        try w.writeAll(rel);
        return w.buffered();
    }
    try w.writeAll(path);
    return w.buffered();
}

pub const FetchResult = union(enum) {
    file: cache.File,
    /// The error message. The caller frees it.
    err: []const u8,
};

/// Gets the content of a URL from the cache, or downloads it. Every use of a URL in the CLI goes through here:
/// imports, `#c.bind_lib` and `os.cache_url`.
pub fn fetchUrl(app: *App, alloc: std.mem.Allocator, url: []const u8) !FetchResult {
    // `App.httpClient` is not set there.
    if (is_wasm) return .{ .err = try alloc.print("Cannot load `{s}`. This platform has no network access.", .{url}) };
    var diag: cache.Diag = .{};
    const opts: cache.Options = .{ .dir = app.config.url_cache_dir, .reload = app.config.reload };
    const file = cache.fetch(alloc, app.httpClient, url, opts, &diag) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return .{ .err = try cache.errorMessage(alloc, url, err, diag) };
    };
    if (C.verbose()) {
        const verb = if (file.cached) "Using cached" else "Fetched";
        std.debug.print("{s} `{s}` at `{s}`.\n", .{ verb, url, file.path });
    }
    return .{ .file = file };
}

pub const use_ln = builtin.target.os.tag != .windows and builtin.target.os.tag != .wasi;
const ln = @import("linenoise");

/// Prints the manual for the arguments of `cyber doc`. Set by the CLI `main`, which embeds the manual:
/// the library does not have it.
pub var doc_hook: ?*const fn (alloc: std.mem.Allocator, args: []const []const u8) anyerror!void = null;

/// The command `.doc` of the REPL. `query` is what `cyber doc` takes after `doc`, split at spaces.
pub fn replDoc(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const alloc = C.thread_allocator(t);
    const query = C.thread_param(t, C.str);

    const hook = doc_hook orelse {
        std.debug.print("The manual is not available here.\n", .{});
        return C.RetOk;
    };
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(alloc);
    var iter = std.mem.tokenizeAny(u8, C.str_bytes(query), " \t");
    while (iter.next()) |arg| try args.append(alloc, arg);
    try hook(alloc, args.items);
    return C.RetOk;
}

pub fn replReadLine(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.str);

    const alloc = C.thread_allocator(t);

    const prefix = C.thread_param(t, C.str);
    const prefix_dup = try alloc.dupeSentinel(u8, C.str_bytes(prefix), 0);
    defer alloc.free(prefix_dup);
    if (use_ln) {
        const line = LnReadLine.read(undefined, prefix_dup) catch |err| {
            if (err == error.EndOfStream) return repl_end_of_input(t, ret);
            return err;
        };
        defer LnReadLine.free(undefined, line);
        ret.* = C.str_init(t, line);
    } else {
        var read_line = FallbackReadLine{
            .alloc = alloc,
        };
        const line = FallbackReadLine.read(&read_line, prefix_dup) catch |err| {
            if (err == error.EndOfStream) return repl_end_of_input(t, ret);
            return err;
        };
        defer FallbackReadLine.free(&read_line, line);
        ret.* = C.str_init(t, line);
    }
    return C.RetOk;
}

/// End of input (Ctrl-D, or a piped stdin that ran out) ends the REPL like `.exit`.
fn repl_end_of_input(t: *C.Thread, ret: *C.str) C.Ret {
    ret.* = C.str_init(t, ".exit");
    return C.RetOk;
}

pub const LnReadLine = struct {
    pub fn read(ptr: *anyopaque, prefix: [:0]const u8) anyerror![]const u8 {
        _ = ptr;
        const linez = ln.linenoise(prefix);
        if (linez == null) {
            return error.EndOfStream;
        }
        _ = ln.linenoiseHistoryAdd(linez);
        return std.mem.sliceTo(linez, 0);
    }

    pub fn free(ptr: *anyopaque, line: []const u8) void {
        _ = ptr;
        ln.linenoiseFree(@constCast(line.ptr));
    }
};

pub const FallbackReadLine = struct {
    alloc: std.mem.Allocator,

    pub fn read(ptr: *anyopaque, prefix: [:0]const u8) anyerror![]const u8 {
        const self: *@This() = @ptrCast(@alignCast(ptr));
        const stdin = std.Io.File.stdin();
        // As linenoise does, the prompt goes only to a terminal: input from a pipe gets none.
        if (stdin.isTty(stdx.io()) catch false) {
            try std.Io.File.stdout().writeStreamingAll(stdx.io(), prefix);
        }
        // Read one line, one byte at a time, so no input past the newline is consumed.
        var line: std.ArrayList(u8) = .empty;
        errdefer line.deinit(self.alloc);
        while (true) {
            var byte: [1]u8 = undefined;
            const n = stdin.readStreaming(stdx.io(), &.{&byte}) catch |err| {
                if (err == error.EndOfStream) {
                    if (line.items.len == 0) return error.EndOfStream;
                    break;
                }
                return err;
            };
            if (n == 0) continue;
            if (byte[0] == '\n') break;
            try line.append(self.alloc, byte[0]);
        }
        if (line.items.len > 0 and line.items[line.items.len - 1] == '\r') {
            line.items.len -= 1;
        }
        return line.toOwnedSlice(self.alloc);
    }

    pub fn free(ptr: *anyopaque, line: []const u8) void {
        const self: *@This() = @ptrCast(@alignCast(ptr));
        self.alloc.free(line);
    }
};

test "cl_vm_interrupt stops a running os.cmd and its programs." {
    if (is_wasm or builtin.os.tag == .windows) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    try init_cli(vm, zt.alloc);
    defer deinit_cli(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const S = struct {
        var done = std.atomic.Value(bool).init(false);
        // A request that comes while the eval compiles is cleared when the eval starts to run, so the request is
        // repeated until the eval ends.
        fn interrupter(vm_: *C.VM) void {
            while (!done.load(.acquire)) {
                std.Io.sleep(stdx.io(), .fromMilliseconds(100), .awake) catch {};
                C.vm_interrupt(vm_);
            }
        }
        // Waits until the script wrote the pid to `path`. When a loaded machine runs the eval slowly, an interrupt
        // before that would stop `os.write_file` part way.
        fn interrupterAfterFile(vm_: *C.VM, path: []const u8) void {
            while (!done.load(.acquire)) {
                std.Io.sleep(stdx.io(), .fromMilliseconds(50), .awake) catch {};
                const text = std.Io.Dir.cwd().readFileAlloc(stdx.io(), path, zt.alloc, .limited(64)) catch continue;
                defer zt.alloc.free(text);
                if (text.len == 0) continue;
                break;
            }
            interrupter(vm_);
        }
    };

    // The programs would run for 30 seconds. The interrupt stops them and the eval, which never sees an error of
    // the command: `os.cy` loops to the checkpoint.
    const start = std.Io.Clock.Timestamp.now(stdx.io(), .awake);
    const thread = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    var res: C.EvalResult = undefined;
    // The CLI loader takes the uri of the main source for a path.
    const config = C.defaultEvalConfig();
    const code = C.vm_evalx(vm, "./src/test/main.cy",
        \\use os
        \\_ = os.cmd({'sleep', '30'}).pipe(os.cmd({'cat'})).read()
        \\panic('not stopped')
    , config, &res);
    S.done.store(true, .release);
    thread.join();
    try zt.eq(C.ErrorInterrupt, code);
    try zt.eq(true, start.untilNow(stdx.io()).raw.toMilliseconds() < 10000);

    // The interrupt comes while the script reads from a `Process`. The cleanup of the swept value stops and reaps the
    // program.
    // This test also runs in the shards of the behavior test, at the same time: the file is named by the process.
    const pid_path = try std.fmt.allocPrint(zt.alloc, "src/test/assets/proc_pid_{}.txt", .{std.c.getpid()});
    defer zt.alloc.free(pid_path);
    const src2 = try std.fmt.allocPrint(zt.alloc,
        \\use os
        \\p := os.cmd({{'sh', '-c', 'echo $$; exec sleep 30'}}).start()!
        \\pid := p.read_line()!.?
        \\os.write_file('{s}', pid)!
        \\_ = p.read_line()
        \\panic('not stopped')
    , .{pid_path});
    defer zt.alloc.free(src2);
    S.done.store(false, .release);
    const thread2 = try std.Thread.spawn(.{}, S.interrupterAfterFile, .{ vm, pid_path });
    const code2 = C.vm_evalx(vm, "./src/test/main.cy", src2, config, &res);
    S.done.store(true, .release);
    thread2.join();
    try zt.eq(C.ErrorInterrupt, code2);
    {
        const pid_text = try std.Io.Dir.cwd().readFileAlloc(stdx.io(), pid_path, zt.alloc, .limited(64));
        defer zt.alloc.free(pid_text);
        std.Io.Dir.cwd().deleteFile(stdx.io(), pid_path) catch {};
        const pid = try std.fmt.parseInt(std.posix.pid_t, std.mem.trim(u8, pid_text, " \n"), 10);
        try zt.eq(error.ProcessNotFound, std.posix.kill(pid, @enumFromInt(0)));
    }

    // `os.exec` too.
    S.done.store(false, .release);
    const thread3 = try std.Thread.spawn(.{}, S.interrupter, .{vm});
    const code3 = C.vm_evalx(vm, "./src/test/main.cy",
        \\use os
        \\_ = os.exec({'sleep', '30'})
        \\panic('not stopped')
    , config, &res);
    S.done.store(true, .release);
    thread3.join();
    try zt.eq(C.ErrorInterrupt, code3);
    try zt.eq(true, start.untilNow(stdx.io()).raw.toMilliseconds() < 20000);

    // The next eval runs a command as usual.
    try zt.eq(C.Success, C.vm_evalx(vm, "./src/test/main.cy",
        \\use os
        \\use t 'test'
        \\t.eq('ok\n', os.cmd({'echo', 'ok'}).read()!)
    , config, &res));
}

test "Every body of the standard modules compiles." {
    // A script parses and checks only the bodies that it reaches (`Chunk.lazy_bodies`, `ParseOptions.defer_bodies`).
    // Error recovery parses and checks them all, so a body that no test reaches still has to parse and compile.
    if (is_wasm) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    try init_cli(vm, zt.alloc);
    defer deinit_cli(vm);
    C.vm_set_error_recovery(vm, true);

    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(zt.alloc);
    for (named_std_mods) |mod| {
        // `libc` binds the C library of a Unix (`os` uses `kernel32` on Windows). There its types are void and
        // the module does not load (`const DefaultDirMode mode_t`), as `behavior_test.zig` skips `modules/libc.cy`.
        if (builtin.os.tag == .windows and std.mem.eql(u8, mod[0], "libc")) continue;
        try src.print(zt.alloc, "use {s}\n", .{mod[0]});
    }
    // The instances that scripts use most, with the methods that they make checked: the trait methods and the
    // methods that the instances look up themselves, each with the other overloads of its name. Error recovery
    // checks an instance only when it is reached, like a run (`docs/decisions/project_lazy_instance_bodies.md`), so
    // such a method that no test calls is checked here.
    try src.appendSlice(zt.alloc,
        \\type Pt:
        \\    x int
        \\    name str
        \\_ = Map[str, int]{}
        \\_ = Map[int, Pt]{}
        \\_ = Set[str]{}
        \\_ = ^ArrayStore[str]{}
        \\_ = ^ArrayStore[Pt]{}
        \\_ = []str{}
        \\_ = []Pt{}
        \\_ = []int{}
        \\_ = []byte{}
        \\_ = Array[int]{}
        \\_ = Array[str]{}
        \\o := ?str(none)
        \\_ = o
        \\fn f() -> !int:
        \\    return 1
        \\_ = f
        \\
    );
    C.vm_set_check_instances(vm, true);
    var res: C.EvalResult = undefined;
    const code = C.vm_evalx(vm, "./src/test/main.cy", src.items, C.defaultEvalConfig(), &res);
    if (code != C.Success) {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        std.debug.print("{s}\n", .{summary});
    }
    try zt.eq(C.Success, code);
}

test "A file that a panic sweeps is closed." {
    if (is_wasm or builtin.os.tag == .windows) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    try init_cli(vm, zt.alloc);
    defer deinit_cli(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    // The behavior test runs this test in its shards at the same time: the file is named by the process.
    const fd_path = try std.fmt.allocPrint(zt.alloc, "src/test/assets/file_fd_{}.txt", .{std.c.getpid()});
    defer zt.alloc.free(fd_path);
    const src = try std.fmt.allocPrint(zt.alloc,
        \\use os
        \\f := os.open_file('README.md')!
        \\d := os.open_dir('src')!
        \\os.write_file('{s}', '%{{f.fd}} %{{d.fd}}')!
        \\panic('boom')
    , .{fd_path});
    defer zt.alloc.free(src);
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "./src/test/main.cy", src, C.defaultEvalConfig(), &res));

    const text = try std.Io.Dir.cwd().readFileAlloc(stdx.io(), fd_path, zt.alloc, .limited(64));
    defer zt.alloc.free(text);
    std.Io.Dir.cwd().deleteFile(stdx.io(), fd_path) catch {};
    var it = std.mem.tokenizeScalar(u8, std.mem.trim(u8, text, " \n"), ' ');
    while (it.next()) |word| {
        const fd = try std.fmt.parseInt(std.c.fd_t, word, 10);
        // `F_GETFD` fails with `EBADF` for a descriptor that is not open.
        try zt.eq(-1, std.c.fcntl(fd, std.c.F.GETFD));
    }
}

test "A panic of the main thread closes the file in a result that was not awaited, once." {
    if (is_wasm or builtin.os.tag == .windows) return;
    const vm = C.vm_initx(zt.alloc);
    var deinited = false;
    defer if (!deinited) C.vm_deinit(vm);
    try init_cli(vm, zt.alloc);
    defer if (!deinited) deinit_cli(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    const fd_path = try std.fmt.allocPrint(zt.alloc, "src/test/assets/result_fd_{}.txt", .{std.c.getpid()});
    defer zt.alloc.free(fd_path);
    // `wait_any` waits for the end of the thread and does not take its result.
    const src = try std.fmt.allocPrint(zt.alloc,
        \\use os
        \\fn open(fd_path str) -> os.File:
        \\    f := os.open_file('README.md') !else panic('open')
        \\    os.write_file(fd_path, '%{{f.fd}}') !else panic('write')
        \\    return move f
        \\fut := spawn open('{s}')
        \\_ = Future.wait_any({{fut}})
        \\panic('boom')
    , .{fd_path});
    defer zt.alloc.free(src);
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "./src/test/main.cy", src, C.defaultEvalConfig(), &res));

    const text = try std.Io.Dir.cwd().readFileAlloc(stdx.io(), fd_path, zt.alloc, .limited(64));
    defer zt.alloc.free(text);
    std.Io.Dir.cwd().deleteFile(stdx.io(), fd_path) catch {};
    const fd = try std.fmt.parseInt(std.c.fd_t, std.mem.trim(u8, text, " \n"), 10);
    try zt.eq(-1, std.c.fcntl(fd, std.c.F.GETFD));
    // Another file gets the number. Before, the end of the VM ran the `@deinit` of the result, which closed it.
    const other = std.c.dup2(2, fd);
    try zt.eq(fd, other);
    defer _ = std.c.close(other);
    deinited = true;
    deinit_cli(vm);
    C.vm_deinit(vm);
    try zt.expect(std.c.fcntl(other, std.c.F.GETFD) != -1);
}

test "A stop in a C callback returns zeroes to C and stops the eval when the C call returns." {
    // FFI is on by default where it is supported (`build.zig`); the cli has no option for it.
    if (is_wasm or builtin.target.abi.isMusl() or builtin.os.tag == .windows) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    try init_cli(vm, zt.alloc);
    defer deinit_cli(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    // The stop cannot unwind through the C frame of `test_callback`. The callback returns 0 to C, and the stop
    // stays requested: the VM below stops when the C function returns, before it uses the result.
    const lib = if (builtin.os.tag == .macos) "src/test/ffi/test_lib.dylib" else "src/test/ffi/test_lib.so";
    const src = try std.fmt.allocPrint(zt.alloc,
        \\use c
        \\use os
        \\#c.bind_lib('{s}')
        \\type Callback = #[extern] fn(a int, b int) -> int
        \\#[extern]
        \\fn test_callback(a int, b int, cb Callback) -> int
        \\#[extern]
        \\fn spin(a int, b int) -> int:
        \\    n := 0
        \\    while true:
        \\        n += 1
        \\    return n
        \\r := test_callback(1, 2, spin)
        \\panic('not stopped: %{{r}}')
    , .{lib});
    defer zt.alloc.free(src);
    C.vm_set_fuel(vm, 100000);
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorInterrupt, C.vm_evalx(vm, "./src/test/main.cy", src, C.defaultEvalConfig(), &res));

    // A fiber that the callback resumed is running when the fuel runs out, under frames that do not fit the
    // fiber's stack: the stop leaves the fiber before the VM below the C call goes on.
    const src2 = try std.fmt.allocPrint(zt.alloc,
        \\use c
        \\#c.bind_lib('{s}')
        \\type Callback = #[extern] fn(a int, b int) -> int
        \\#[extern]
        \\fn test_callback(a int, b int, cb Callback) -> int
        \\fn spin():
        \\    n := 0
        \\    while true:
        \\        n += 1
        \\#[extern]
        \\fn cb(a int, b int) -> int:
        \\    f := fiber spin()
        \\    _ = f.resume()
        \\    return a
        \\fn rec(n int) -> int:
        \\    xs := [4]int{{n, 2, 3, 4}}
        \\    if n == 0:
        \\        r := test_callback(1, 2, cb)
        \\        panic('not stopped: %{{r}}')
        \\    return rec(n - 1) + xs[1]
        \\_ = rec(60)
    , .{lib});
    defer zt.alloc.free(src2);
    try zt.eq(C.ErrorInterrupt, C.vm_evalx(vm, "./src/test/main.cy", src2, C.defaultEvalConfig(), &res));

    // The VM takes the next eval.
    C.vm_set_fuel(vm, 0);
    try zt.eq(C.Success, C.vm_evalx(vm, "./src/test/main.cy", "x := 1 + 2", C.defaultEvalConfig(), &res));
}

test "Stack traces." {
    if (!is_wasm) {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);

        try init_cli(vm, zt.alloc);
        defer deinit_cli(vm);

        // panic from global init in another module.
        var res: C.EvalResult = undefined;
        const config = C.defaultEvalConfig();
        const code = C.vm_evalx(vm, "./src/test/main.cy",
            \\use a 'modules/test_mods/init_panic_error.cy'
            \\use t 'test'
            \\t.eq(a.foo, 123)
        , config, &res);

        try zt.eq(C.ErrorPanic, code);
        const thread = C.vm_main_thread(vm);
        {
            const report = C.thread_panic_summary(thread);
            defer C.vm_freeb(vm, report);

            const root = build_config.mod_root.?;
            const sep = if (builtin.target.os.tag == .windows) "\\" else "/";
            const exp = try zt.alloc.print(
                \\panic: boom
                \\
                \\{s}{s}src{s}test{s}modules{s}test_mods{s}init_panic_error.cy:1:18 @init:
                \\global foo int = panic('boom')
                \\                 ^
                \\{s}{s}src{s}test{s}main.cy: @program_init
                \\{s}{s}src{s}test{s}main.cy: main
                \\
            , .{ root, sep, sep, sep, sep, sep, root, sep, sep, sep, root, sep, sep, sep });
            defer zt.alloc.free(exp);
            try zt.eqStr(exp, report);
        }

        const trace = C.thread_panic_trace(thread);
        try zt.eq(trace.frames_len, 3);
        try eqStackFrame(trace.frames[0], .{
            .name = C.to_bytes("@init"),
            .chunk = 3,
            .line = 0,
            .col = 17,
            .line_pos = 0,
        });
        try eqStackFrame(trace.frames[1], .{
            .name = C.to_bytes("@program_init"),
            .chunk = 0,
            .line = 0,
            .col = 0,
            .line_pos = NullId,
        });
        try eqStackFrame(trace.frames[2], .{
            .name = C.to_bytes("main"),
            .chunk = 0,
            .line = 0,
            .col = 0,
            .line_pos = NullId,
        });
    }
}

fn eqStackFrame(act: C.StackFrame, exp: C.StackFrame) !void {
    try zt.eqStr(C.from_bytes(act.name), C.from_bytes(exp.name));
    try zt.eq(exp.chunk, act.chunk);
    try zt.eq(exp.line, act.line);
    try zt.eq(exp.col, act.col);
    try zt.eq(exp.line_pos, act.line_pos);
}

fn expectImportError(vm: *C.VM, url: []const u8, exp: []const u8) !void {
    const src = try std.fmt.allocPrint(zt.alloc, "use a '{s}'\nb := a", .{url});
    defer zt.alloc.free(src);
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "./src/test/main.cy", src, C.defaultEvalConfig(), &res));
    const summary = C.vm_compile_error_summary(vm);
    defer C.vm_freeb(vm, summary);
    if (std.mem.indexOf(u8, summary, exp) == null) {
        std.debug.print("expected: {s}\nfound: {s}\n", .{ exp, summary });
        return error.UnexpectedMessage;
    }
}

test "Import URL." {
    if (is_wasm) return;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    try init_cli(vm, zt.alloc);
    defer deinit_cli(vm);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(stdx.io(), ".", zt.alloc);
    defer zt.alloc.free(dir);

    // The real client is put back for `deinit_cli`.
    const app: *App = @ptrCast(@alignCast(C.vm_user_data(vm)));
    const std_client = app.httpClient;
    defer app.httpClient = std_client;
    var client = http.MockHttpClient.init(zt.alloc);
    app.httpClient = client.iface();
    app.config.url_cache_dir = dir;

    client.retBody = "fn foo() -> int: return 7";
    var res: C.EvalResult = undefined;
    const src = "use a 'https://a.example/ok.cy'\nuse t 'test'\nt.eq(7, a.foo())";
    try zt.eq(C.Success, C.vm_evalx(vm, "./src/test/main.cy", src, C.defaultEvalConfig(), &res));

    client.retReqError = .UnknownHostName;
    try expectImportError(vm, "https://no-such-host.example/", "Cannot load `https://no-such-host.example/`. The host was not found.");
    client.retReqError = null;
    client.retStatusCode = .not_found;
    try expectImportError(vm, "https://a.example/x.cy", "Cannot load `https://a.example/x.cy`. The response code is .not_found.");
    try expectImportError(vm, "http://127.0.0.1/x.cy", "Cannot load `http://127.0.0.1/x.cy`. The response code is .not_found.");
    try expectImportError(vm, "http://a.example/x.cy", "Cannot import `http://a.example/x.cy` over `http`");
    try expectImportError(vm, "https:///x.cy", "The URL `https:///x.cy` has no host.");
    // Only GitHub itself is mapped to the raw files.
    try expectImportError(vm, "https://github.com/a/b", "Cannot load `https://raw.githubusercontent.com/a/b/master/mod.cy`.");
    try expectImportError(vm, "https://notgithub.com/a/b", "Cannot load `https://notgithub.com/a/b`.");
}

pub fn tracev(comptime format: []const u8, args: anytype) void {
    if (build_config.trace and C.verbose()) {
        std.debug.print(format, args);
    }
}

pub fn zErrFunc(comptime f: fn (t: *C.Thread) anyerror!C.Ret) C.BindFunc {
    const S = struct {
        pub fn genFunc(t: *C.Thread) callconv(.c) C.Ret {
            return @call(.always_inline, f, .{t}) catch |err| {
                return @call(.never_inline, prepPanicZError, .{ t, err, @errorReturnTrace() });
            };
        }
    };
    return .{
        .kind = C.BindFuncVm,
        .ptr = @ptrCast(@constCast(&S.genFunc)),
    };
}


pub fn prepPanicZError(t: *C.Thread, err: anyerror, optTrace: ?*std.lang.StackTrace) C.Ret {
    if (C.verbose()) {
        std.debug.print("{}", .{err});
        if (optTrace) |trace_| {
            std.debug.dumpErrorReturnTrace(trace_);
        }
    }
    return C.thread_ret_panic(t, @errorName(err));
}

// Backed by the page allocator so freed memory is never reused: SafeAllocator
// relies on that to catch writes after free. The default CLI build uses this
// only in Debug (`-Dmalloc=zig` selects it in other modes).
var gpa: std.heap.SafeAllocator = .init(std.heap.page_allocator, .{
    .stack_trace_frames = if (builtin.mode == .debug) 12 else 0,
});
var miAlloc: mi.Allocator = undefined;
var trace_allocator: TraceAllocator = undefined;
var initedAllocator = false;

fn initAllocator() void {
    defer initedAllocator = true;
    switch (malloc) {
        .zig, .malloc => return,
        .mimalloc => {
            miAlloc.init();
        },
    }
}

pub fn getAllocator() std.mem.Allocator {
    if (!initedAllocator) {
        initAllocator();
    }
    switch (malloc) {
        .mimalloc => {
            return miAlloc.allocator();
        },
        .malloc => {
            return std.heap.c_allocator;
        },
        .zig => {
            if (builtin.is_test) {
                if (build_config.trace) {
                    trace_allocator.alloc_ = zt.alloc;
                    return trace_allocator.allocator();
                } else {
                    return zt.alloc;
                }
            }
            if (is_wasm) {
                return std.heap.wasm_allocator;
            } else {
                return gpa.allocator();
            }
        },
    }
}

pub fn deinitAllocator() void {
    switch (malloc) {
        .mimalloc => {
            miAlloc.deinit();
            initedAllocator = false;
        },
        .malloc => {
            return;
        },
        .zig => {
            if (is_wasm) {
                return;
            } else {
                _ = gpa.deinit();
                initedAllocator = false;
            }
        },
    }
}

// Uses a backing allocator and zeros the freed memory to surface UB more consistently.
pub const TraceAllocator = struct {
    alloc_: std.mem.Allocator,

    const vtable = std.mem.Allocator.VTable{
        .alloc = alloc,
        .resize = resize,
        .free = free,
        .remap = remap,
    };

    pub fn allocator(self: *TraceAllocator) std.mem.Allocator {
        return std.mem.Allocator{
            .ptr = self,
            .vtable = &vtable,
        };
    }

    fn alloc(ptr: *anyopaque, len: usize, log2_align: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *TraceAllocator = @ptrCast(@alignCast(ptr));
        return self.alloc_.rawAlloc(len, log2_align, ret_addr);
    }

    fn resize(ptr: *anyopaque, buf: []u8, log2_align: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *TraceAllocator = @ptrCast(@alignCast(ptr));
        return self.alloc_.rawResize(buf, log2_align, new_len, ret_addr);
    }

    fn remap(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *TraceAllocator = @ptrCast(@alignCast(ptr));
        return self.alloc_.rawRemap(memory, alignment, new_len, ret_addr);
    }

    fn free(ptr: *anyopaque, buf: []u8, log2_align: std.mem.Alignment, ret_addr: usize) void {
        const self: *TraceAllocator = @ptrCast(@alignCast(ptr));
        @memset(buf, 0);
        return self.alloc_.rawFree(buf, log2_align, ret_addr);
    }
};
