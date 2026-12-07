const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const cli = @import("../cli.zig");
const zErrFunc = cli.zErrFunc;
const is_wasm = builtin.target.cpu.arch.isWasm();

pub const Src = @embedFile("http.cy");

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "_fetch", zErrFunc(fetch) },
};

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    for (funcs) |e| {
        C.mod_add_func(mod.?, e.@"0", e.@"1");
    }
    return C.to_bytes("");
}

/// Mirrored by `FetchRaw` in `http.cy`.
const FetchRaw = extern struct {
    status: i64,
    reason: C.str,
    headers: C.str,
    body: C.str,
    url: C.str,
    redirects: C.str,
    /// The bytes of the body that were written to the file of `download`.
    size: i64,
    fail: i64,
};

/// Mirrored by `fetch_error` in `http.cy`.
const Fail = enum(i64) {
    none = 0,
    invalid_url = 1,
    host_not_found = 2,
    refused = 3,
    reset = 4,
    unreachable_ = 5,
    timed_out = 6,
    tls = 7,
    redirects = 8,
    bad_response = 9,
    out_of_memory = 10,
    unknown = 11,
    unsupported = 12,
    // The file of `download`.
    not_found = 13,
    permission_denied = 14,
    no_space = 15,
    is_a_directory = 16,
    invalid_path = 17,
    // The VM asked the thread to stop (the end of the program, `cl_vm_interrupt`): `http.cy` calls again, and the
    // checkpoint of its loop stops the thread.
    interrupted = 18,
};

/// The response, in the allocator of the VM thread.
const Out = struct {
    status: i64 = 0,
    reason: []u8 = &.{},
    headers: []u8 = &.{},
    body: []u8 = &.{},
    /// The URL that gave the response, after the redirects.
    url: []u8 = &.{},
    /// `status\turl\tlocation` lines, one for each redirect that was followed.
    redirects: []u8 = &.{},
    size: i64 = 0,
    fail: Fail = .none,

    fn deinit(o: Out, alloc: std.mem.Allocator) void {
        alloc.free(o.reason);
        alloc.free(o.headers);
        alloc.free(o.body);
        alloc.free(o.url);
        alloc.free(o.redirects);
    }
};

/// `fn _fetch(method str, url str, headers str, body str, has_body int, timeout_ns int, redirects int, path str)
/// -> FetchRaw`. With a `path`, the body of a 2xx response goes to that file (`download`).
/// `headers` holds `name: value` lines, and so does the `headers` of the result. A `timeout_ns` below 0 waits as
/// long as it takes. The request runs on a task of `Io` that is canceled when the time is up.
fn fetch(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, FetchRaw);
    var method_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &method_s);
    var url_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &url_s);
    var headers_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &headers_s);
    var body_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &body_s);
    const has_body = C.thread_int(t) != 0;
    const timeout_ns = C.thread_int(t);
    const redirects = C.thread_int(t);
    var path_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &path_s);

    if (comptime is_wasm) {
        ret.* = .{
            .status = 0,
            .reason = C.str_init(t, ""),
            .headers = C.str_init(t, ""),
            .body = C.str_init(t, ""),
            .url = C.str_init(t, ""),
            .redirects = C.str_init(t, ""),
            .size = 0,
            .fail = @intFromEnum(Fail.unsupported),
        };
        return C.RetOk;
    }

    const alloc = C.thread_allocator(t);
    const g = global();

    const method = std.meta.stringToEnum(std.http.Method, C.str_bytes(method_s)) orelse {
        return C.thread_ret_panic(t, "Unknown method.");
    };

    // `http.cy` checked the names and the values. The headers that the client sends by itself are replaced, and
    // those that carry credentials are not sent on to another host after a redirect.
    var extra: std.ArrayList(std.http.Header) = .empty;
    defer extra.deinit(alloc);
    var privileged: std.ArrayList(std.http.Header) = .empty;
    defer privileged.deinit(alloc);
    var std_headers: std.http.Client.Request.Headers = .{};
    var lines = std.mem.splitScalar(u8, C.str_bytes(headers_s), '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const name = line[0..colon];
        const value = std.mem.trimStart(u8, line[colon + 1 ..], " ");
        const header: std.http.Header = .{ .name = name, .value = value };
        if (std.ascii.eqlIgnoreCase(name, "host")) {
            std_headers.host = .{ .override = value };
        } else if (std.ascii.eqlIgnoreCase(name, "user-agent")) {
            std_headers.user_agent = .{ .override = value };
        } else if (std.ascii.eqlIgnoreCase(name, "accept-encoding")) {
            std_headers.accept_encoding = .{ .override = value };
        } else if (std.ascii.eqlIgnoreCase(name, "content-type")) {
            std_headers.content_type = .{ .override = value };
        } else if (std.ascii.eqlIgnoreCase(name, "authorization") or std.ascii.eqlIgnoreCase(name, "proxy-authorization") or
            std.ascii.eqlIgnoreCase(name, "cookie"))
        {
            // It replaces the one that the client makes of `user:pass@` in the URL.
            if (std.ascii.eqlIgnoreCase(name, "authorization")) std_headers.authorization = .omit;
            try privileged.append(alloc, header);
        } else {
            try extra.append(alloc, header);
        }
    }

    const args = Args{
        .client = &g.client,
        .alloc = gpa,
        .method = method,
        .url = C.str_bytes(url_s),
        .headers = extra.items,
        .privileged = privileged.items,
        .std_headers = std_headers,
        .body = if (has_body) C.str_bytes(body_s) else null,
        .redirects = @intCast(std.math.clamp(redirects, 0, std.math.maxInt(u16) - 1)),
        .path = if (C.str_bytes(path_s).len > 0) C.str_bytes(path_s) else null,
    };
    const out = watched(&g.threaded, args, if (timeout_ns < 0) null else @intCast(timeout_ns), t);
    defer out.deinit(gpa);

    ret.* = .{
        .status = out.status,
        .reason = C.str_init(t, out.reason),
        .headers = C.str_init(t, out.headers),
        .body = C.str_init(t, out.body),
        .url = C.str_init(t, out.url),
        .redirects = C.str_init(t, out.redirects),
        .size = out.size,
        .fail = @intFromEnum(out.fail),
    };
    return C.RetOk;
}

/// For the memory that a request task uses on another thread.
const gpa = std.heap.smp_allocator;

/// The client of `http` and the `Io` that it runs on. `stdx.io()` has no concurrency, and a time limit needs a
/// task that can be canceled: the request runs on a task of this `Threaded`, which interrupts its blocking calls
/// when it is canceled. Made on first use and kept until the process ends.
const Global = struct {
    threaded: std.Io.Threaded,
    client: std.http.Client,
};

var global_state: Global = undefined;
/// 0: not made, 1: being made, 2: ready.
var global_ready = std.atomic.Value(u8).init(0);

fn global() *Global {
    if (global_ready.load(.acquire) != 2) {
        if (global_ready.cmpxchgStrong(0, 1, .acquire, .acquire) == null) {
            global_state.threaded = std.Io.Threaded.init(gpa, .{});
            global_state.client = .{ .allocator = gpa, .io = global_state.threaded.io() };
            global_ready.store(2, .release);
        } else {
            while (global_ready.load(.acquire) != 2) std.atomic.spinLoopHint();
        }
    }
    return &global_state;
}

const Args = struct {
    client: *std.http.Client,
    alloc: std.mem.Allocator,
    method: std.http.Method,
    url: []const u8,
    headers: []const std.http.Header,
    privileged: []const std.http.Header,
    std_headers: std.http.Client.Request.Headers,
    body: ?[]const u8,
    redirects: u16,
    /// The file of `download`.
    path: ?[]const u8 = null,
};

const Race = union(enum) {
    done: Out,
    /// What ended the watch: `.timed_out` or `.interrupted`.
    watch: Fail,
};

/// Runs the request and a watch side by side: the watch ends at the time limit `ns`, or when the VM asks the
/// thread `t` to stop. The first to end wins, and the other is canceled.
fn watched(threaded: *std.Io.Threaded, args: Args, ns: ?u64, t: *C.Thread) Out {
    const io = threaded.io();
    var buf: [2]Race = undefined;
    var select = std.Io.Select(Race).init(io, &buf);
    select.concurrent(.done, request, .{args}) catch {
        // No thread to run it on: without the time limit, and the VM can not stop it.
        return request(args);
    };
    select.concurrent(.watch, watch, .{ io, ns, t }) catch {
        const first = select.await() catch Race{ .watch = .timed_out };
        while (select.cancel()) |rest| freeRace(rest, args.alloc);
        return switch (first) {
            .done => |o| o,
            .watch => |f| .{ .fail = f },
        };
    };
    const first = select.await() catch Race{ .watch = .timed_out };
    var late: ?Out = null;
    while (select.cancel()) |rest| {
        // The request can end between the time and its cancel. A `download` then renamed its file already: its
        // result stands, rather than a time out over a file that was replaced.
        if (first == .watch and first.watch == .timed_out and late == null and rest == .done and rest.done.fail == .none) {
            late = rest.done;
        } else {
            freeRace(rest, args.alloc);
        }
    }
    if (late) |o| return o;
    return switch (first) {
        .done => |o| o,
        .watch => |f| .{ .fail = f },
    };
}

fn freeRace(r: Race, alloc: std.mem.Allocator) void {
    switch (r) {
        .done => |o| o.deinit(alloc),
        .watch => {},
    }
}

/// How often the watch of a request looks at the stop request of the VM, in nanoseconds.
const watch_part_ns: u64 = 100 * std.time.ns_per_ms;

/// Sleeps until `ns` is up (`.timed_out`) or the VM asks `t` to stop (`.interrupted`), looking every 100 ms. A
/// cancel ends the sleep; what it returns then is not read.
fn watch(io: std.Io, ns: ?u64, t: *C.Thread) Fail {
    const end: ?std.Io.Timestamp = if (ns) |n| std.Io.Timestamp.now(io, .awake).addDuration(.fromNanoseconds(n)) else null;
    while (true) {
        if (C.thread_interrupted(t)) return .interrupted;
        var part: i96 = watch_part_ns;
        if (end) |e| {
            const left = std.Io.Timestamp.now(io, .awake).durationTo(e).toNanoseconds();
            if (left <= 0) return .timed_out;
            part = @min(part, left);
        }
        io.sleep(.fromNanoseconds(part), .awake) catch return .timed_out;
    }
}

fn request(args: Args) Out {
    return requestInner(args) catch |err| .{ .fail = failFor(err) };
}

fn requestInner(args: Args) !Out {
    const alloc = args.alloc;
    if (args.path) |path| try checkPath(path);
    var uri = std.Uri.parse(args.url) catch return .{ .fail = .invalid_url };
    if (uri.host == null) return .{ .fail = .invalid_url };
    const first_uri = uri;

    // The redirects are followed here: the client of Zig 0.17 keeps `privileged_headers` but never sends them.
    // Each `Location` is kept in `aux`, which the URI that it resolves to points into.
    const aux_all = try alloc.alloc(u8, 64 * 1024);
    defer alloc.free(aux_all);
    var aux: []u8 = aux_all;
    var method = args.method;
    var std_headers = args.std_headers;
    var with_credentials = true;
    var hops: u16 = 0;
    var sent: std.ArrayList(std.http.Header) = .empty;
    defer sent.deinit(alloc);
    var redirects: std.ArrayList(u8) = .empty;
    defer redirects.deinit(alloc);

    while (true) {
        sent.clearRetainingCapacity();
        try sent.appendSlice(alloc, args.headers);
        if (with_credentials) try sent.appendSlice(alloc, args.privileged);
        var req = try args.client.request(method, uri, .{
            .redirect_behavior = .unhandled,
            .headers = std_headers,
            .extra_headers = sent.items,
            .keep_alive = false,
        });
        defer req.deinit();
        req.accept_encoding[@intFromEnum(std.http.ContentEncoding.zstd)] = true;

        if (args.body) |body| {
            req.transfer_encoding = .{ .content_length = body.len };
            var bw = try req.sendBodyUnflushed(&.{});
            try bw.writer.writeAll(body);
            try bw.end();
            try req.connection.?.flush();
        } else {
            try req.sendBodiless();
        }

        var response = try req.receiveHead(&.{});
        const code = @intFromEnum(response.head.status);
        const is_redirect = code == 301 or code == 302 or code == 303 or code == 307 or code == 308;
        // A request with a body is not sent again, so its redirects come back as they are.
        if (is_redirect and args.body == null and args.redirects > 0) {
            if (response.head.location) |location| {
                if (hops == args.redirects) return error.TooManyHttpRedirects;
                if (location.len > aux.len) return error.HttpRedirectLocationOversize;
                // The URI keeps the bytes of `Location` as they are: a space or a line break would end the request
                // line of the next request early and start a header of its own.
                for (location) |b| {
                    if (b <= 0x20 or b == 0x7f) return error.HttpRedirectLocationInvalid;
                }
                @memcpy(aux[0..location.len], location);
                const next = uri.resolveInPlace(location.len, &aux) catch return error.HttpRedirectLocationInvalid;
                try redirects.print(alloc, "{d}\t", .{code});
                try writeUrl(alloc, &redirects, uri);
                try redirects.append(alloc, '\t');
                try writeUrl(alloc, &redirects, next);
                try redirects.append(alloc, '\n');
                if (!std.ascii.eqlIgnoreCase(next.scheme, "http") and !std.ascii.eqlIgnoreCase(next.scheme, "https"))
                    return error.UnsupportedUriScheme;
                // Credentials go only where the first request went: the same scheme, host and port.
                if (!sameOrigin(first_uri, next)) with_credentials = false;
                // A `Host` of the caller names the server of the first URL.
                if (!sameOrigin(uri, next)) std_headers.host = .default;
                // 303, and 301 and 302 after a `POST` (as browsers, curl and Zig do), go on with `GET`.
                if ((code == 303 and method != .HEAD) or ((code == 301 or code == 302) and method == .POST)) {
                    method = .GET;
                    std_headers.content_type = .omit;
                }
                uri = next;
                hops += 1;
                continue;
            }
        }
        var out = try readResponse(args, method, &response);
        errdefer out.deinit(alloc);
        var url: std.ArrayList(u8) = .empty;
        errdefer url.deinit(alloc);
        try writeUrl(alloc, &url, uri);
        out.redirects = try redirects.toOwnedSlice(alloc);
        out.url = try url.toOwnedSlice(alloc);
        return out;
    }
}

/// Writes `uri` without the user and the password, which are not to be shown, and with the bytes from 0x80 up
/// (which a `Location` may hold as they are) percent-encoded: the result is ASCII without control characters.
fn writeUrl(alloc: std.mem.Allocator, list: *std.ArrayList(u8), uri: std.Uri) !void {
    var tmp: std.Io.Writer.Allocating = .init(alloc);
    defer tmp.deinit();
    uri.writeToStream(&tmp.writer, .{ .scheme = true, .authority = true, .path = true, .query = true, .fragment = true }) catch
        return error.OutOfMemory;
    for (tmp.written()) |b| {
        if (b >= 0x80) {
            try list.print(alloc, "%{X:0>2}", .{b});
        } else {
            try list.append(alloc, b);
        }
    }
}

fn sameOrigin(a: std.Uri, b: std.Uri) bool {
    if (!std.ascii.eqlIgnoreCase(a.scheme, b.scheme)) return false;
    var buf_a: [std.Io.net.HostName.max_len]u8 = undefined;
    var buf_b: [std.Io.net.HostName.max_len]u8 = undefined;
    const host_a = std.Io.net.HostName.fromUri(a, &buf_a) catch return false;
    const host_b = std.Io.net.HostName.fromUri(b, &buf_b) catch return false;
    if (!std.ascii.eqlIgnoreCase(host_a.bytes, host_b.bytes)) return false;
    const default_port: u16 = if (std.ascii.eqlIgnoreCase(a.scheme, "https")) 443 else 80;
    return (a.port orelse default_port) == (b.port orelse default_port);
}

fn readResponse(args: Args, method: std.http.Method, response: *std.http.Client.Response) !Out {
    const alloc = args.alloc;
    // The head is gone once the body is read.
    var headers: std.ArrayList(u8) = .empty;
    errdefer headers.deinit(alloc);
    var it = response.head.iterateHeaders();
    while (it.next()) |h| {
        try headers.print(alloc, "{s}: {s}\n", .{ h.name, h.value });
    }
    // A control character in the reason would reach a terminal that shows it.
    for (response.head.reason) |b| {
        if ((b < 0x20 and b != '\t') or b == 0x7f) return error.HttpReasonInvalid;
    }
    const reason = try alloc.dupe(u8, response.head.reason);
    errdefer alloc.free(reason);
    const status: i64 = @intFromEnum(response.head.status);
    // The client ends the body where the connection ends, also before `Content-Length`.
    // A response to `HEAD`, a 1xx, 204 and 304 have no body whatever `Content-Length` says.
    const no_body = method == .HEAD or status < 200 or status == 204 or status == 304;
    const expect_len: ?u64 = if (response.head.content_encoding == .identity and !no_body)
        response.head.content_length
    else
        null;

    const decompress_buffer: []u8 = switch (response.head.content_encoding) {
        .identity => &.{},
        .zstd => try alloc.alloc(u8, std.compress.zstd.default_window_len + std.compress.zstd.block_size_max),
        .deflate, .gzip => try alloc.alloc(u8, std.compress.flate.max_window_len),
        .compress => return error.UnsupportedCompressionMethod,
    };
    defer alloc.free(decompress_buffer);

    var body: std.Io.Writer.Allocating = .init(alloc);
    errdefer body.deinit();
    // zstd peeks an FSE table of up to 2048 bytes of its input at once, and fails with `InputBufferUndersize` when
    // this buffer is smaller than the rest of the block. A body without `Content-Length` and chunks reads from the
    // connection's buffer and does not use this one.
    var transfer_buffer: [2048]u8 = undefined;
    var decompress: std.http.Decompress = undefined;
    const reader = response.readerDecompressing(&transfer_buffer, &decompress, decompress_buffer);
    var size: i64 = 0;
    if (args.path != null and status >= 200 and status < 300 and !no_body) {
        size = try streamToFile(args.client.io, args.path.?, reader, response, expect_len);
    } else {
        _ = reader.streamRemaining(&body.writer) catch |err| switch (err) {
            // The reader keeps the error of the connection, or of the unpacking.
            error.ReadFailed => return response.bodyErr() orelse error.HttpBodyUnreadable,
            else => |e| return e,
        };
        if (expect_len) |n| {
            if (body.written().len != n) return error.HttpBodyTruncated;
        }
        size = @intCast(body.written().len);
    }
    const headers_out = try headers.toOwnedSlice(alloc);
    errdefer alloc.free(headers_out);
    return .{
        .status = status,
        .reason = reason,
        .headers = headers_out,
        .body = try body.toOwnedSlice(),
        .size = size,
    };
}

/// The errors of the file of `download`, apart from those of the network (`failFor`).
const FileError = error{ DlNotFound, DlPermissionDenied, DlNoSpace, DlIsADirectory, DlInvalidPath, DlFileFailed };

fn fileError(err: anyerror) FileError {
    return switch (err) {
        error.FileNotFound, error.NotDir => error.DlNotFound,
        error.AccessDenied, error.PermissionDenied, error.ReadOnlyFileSystem => error.DlPermissionDenied,
        error.NoSpaceLeft, error.DiskQuota, error.FileTooBig => error.DlNoSpace,
        error.IsDir => error.DlIsADirectory,
        error.NameTooLong, error.BadPathName, error.SymLinkLoop => error.DlInvalidPath,
        else => error.DlFileFailed,
    };
}

/// Fails before the request when `path` can not take the download: a directory, or something that is not a regular
/// file (a device such as `/dev/null`, a pipe, a symbolic link), which the rename at the end would replace.
fn checkPath(path: []const u8) FileError!void {
    const io = stdx.io();
    const st = std.Io.Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return fileError(err),
    };
    switch (st.kind) {
        .file => {},
        .directory => return error.DlIsADirectory,
        else => return error.DlInvalidPath,
    }
}

/// Writes the body to a new file of a name of its own beside `path`, and renames it to `path` once it is whole. A
/// failure removes it. The file calls use the blocking `Io` of the VM; a time limit cancels the request at its next
/// network read, and the removal is protected from that cancel.
fn streamToFile(task_io: std.Io, path: []const u8, reader: *std.Io.Reader, response: *std.http.Client.Response, expect_len: ?u64) !i64 {
    const io = stdx.io();
    // `.cyber-<16 hex>.part`: made with `exclusive`, so it is never one that another download or a link holds.
    var rnd: [8]u8 = undefined;
    io.random(&rnd);
    const dir_name = std.fs.path.dirname(path) orelse ".";
    const part = try std.fmt.allocPrint(gpa, "{s}{c}.cyber-{x}.part", .{ dir_name, std.fs.path.sep, rnd });
    defer gpa.free(part);
    const dir = std.Io.Dir.cwd();
    const file = dir.createFile(io, part, .{ .exclusive = true }) catch |err| return fileError(err);
    var done = false;
    defer if (!done) {
        const prev = task_io.swapCancelProtection(.blocked);
        defer _ = task_io.swapCancelProtection(prev);
        dir.deleteFile(io, part) catch {};
    };
    {
        defer file.close(io);
        // On the heap: a request with a time limit runs on a task of `Io.Threaded`.
        const buf = try gpa.alloc(u8, 64 * 1024);
        defer gpa.free(buf);
        var w = file.writer(io, buf);
        const n = reader.streamRemaining(&w.interface) catch |err| switch (err) {
            error.ReadFailed => return response.bodyErr() orelse error.HttpBodyUnreadable,
            error.WriteFailed => return fileError(w.err orelse error.WriteFailed),
        };
        w.interface.flush() catch return fileError(w.err orelse error.WriteFailed);
        if (expect_len) |len| {
            if (n != len) return error.HttpBodyTruncated;
        }
        dir.rename(part, dir, path, io) catch |err| return fileError(err);
        done = true;
        return @intCast(n);
    }
}

fn failFor(err: anyerror) Fail {
    const name = @errorName(err);
    const eq = std.mem.eql;
    if (eq(u8, name, "OutOfMemory")) return .out_of_memory;
    // The file of `download` (`fileError`).
    if (eq(u8, name, "DlNotFound")) return .not_found;
    if (eq(u8, name, "DlPermissionDenied")) return .permission_denied;
    if (eq(u8, name, "DlNoSpace")) return .no_space;
    if (eq(u8, name, "DlIsADirectory")) return .is_a_directory;
    if (eq(u8, name, "DlInvalidPath")) return .invalid_path;
    if (eq(u8, name, "DlFileFailed")) return .unknown;
    if (eq(u8, name, "Canceled") or eq(u8, name, "Timeout") or eq(u8, name, "ConnectionTimedOut")) return .timed_out;
    if (eq(u8, name, "ConnectionRefused")) return .refused;
    if (eq(u8, name, "ConnectionResetByPeer") or eq(u8, name, "ConnectionAborted") or eq(u8, name, "BrokenPipe")) return .reset;
    if (eq(u8, name, "NetworkUnreachable") or eq(u8, name, "HostUnreachable") or eq(u8, name, "NetworkDown")) return .unreachable_;
    if (eq(u8, name, "UnknownHostName") or eq(u8, name, "NameServerFailure") or eq(u8, name, "HostLacksNetworkAddresses") or
        eq(u8, name, "TemporaryNameServerFailure") or eq(u8, name, "NoAddressReturned")) return .host_not_found;
    if (eq(u8, name, "InvalidHostName") or eq(u8, name, "NameTooLong")) return .invalid_url;
    if (std.mem.startsWith(u8, name, "Tls") or std.mem.startsWith(u8, name, "Certificate")) return .tls;
    if (eq(u8, name, "TooManyHttpRedirects")) return .redirects;
    if (eq(u8, name, "UnsupportedUriScheme") or eq(u8, name, "UriMissingHost") or eq(u8, name, "InvalidFormat") or
        eq(u8, name, "InvalidPort") or eq(u8, name, "UnexpectedCharacter") or eq(u8, name, "UriHostTooLong")) return .invalid_url;
    if (std.mem.startsWith(u8, name, "Http") or eq(u8, name, "UnsupportedCompressionMethod") or eq(u8, name, "EndOfStream") or
        eq(u8, name, "ReadFailed") or eq(u8, name, "InvalidContentLength") or eq(u8, name, "RedirectRequiresResend")) return .bad_response;
    return .unknown;
}
