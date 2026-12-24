const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const cli = @import("../cli.zig");
const zErrFunc = cli.zErrFunc;
const is_wasm = builtin.target.cpu.arch.isWasm();
/// Zig's client with the proxy of a request (`http_client.zig`).
const Client = @import("http_client.zig");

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
    /// The number of bytes of the body: of `body`, or of what was written to the file of `download`.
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
    // `CONNECT` through the proxy did not get a 2xx.
    proxy = 19,
    // The proxy is not a URL of `http://host:port`.
    invalid_proxy = 20,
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

/// Sends a request and returns the response: `fn _fetch(method str, url str, headers str, body str, has_body int,
/// timeout_ns int, redirects int, path str, proxy_http str, proxy_https str, no_proxy str, proxy_local int) ->
/// FetchRaw`.
/// - `headers` holds `name: value` lines, and so does the `headers` of the result.
/// - A `timeout_ns` below 0 waits as long as it takes. The request runs on a task of `Io` that is canceled when the
///   time is up.
/// - With a `path`, the body of a 2xx response goes to that file (`download`).
/// - The proxies are those of `Proxies`.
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
    var proxy_http_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &proxy_http_s);
    var proxy_https_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &proxy_https_s);
    var no_proxy_s = C.thread_param(t, C.str);
    defer C.str_deinit(t, &no_proxy_s);
    const proxy_local = C.thread_int(t) != 0;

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

    // `http.cy` checked the names and the values. A header that the client also sends by itself replaces the one of
    // the client. The headers that carry credentials are not sent on to another host after a redirect.
    var extra: std.ArrayList(std.http.Header) = .empty;
    defer extra.deinit(alloc);
    var privileged: std.ArrayList(std.http.Header) = .empty;
    defer privileged.deinit(alloc);
    var std_headers: Client.Request.Headers = .{};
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
        .proxies = .{
            .http = C.str_bytes(proxy_http_s),
            .https = C.str_bytes(proxy_https_s),
            .no_proxy = C.str_bytes(no_proxy_s),
            .local = proxy_local,
        },
    };
    var out = watched(&g.threaded, args, if (timeout_ns < 0) null else @intCast(timeout_ns), t);
    defer out.deinit(gpa);
    // The VM asked to stop, but this thread does not stop at its checkpoint: a drop runs to its end, or a host took
    // the stop request back. This is an error, so that `http.cy` does not send the HTTP request again.
    if (out.fail == .interrupted and !C.thread_interrupted(t)) out.fail = .unknown;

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

/// The client of `http` and the `Io` that it runs on. A time limit needs a task that can be canceled, and `stdx.io()`
/// has no concurrency. So the request runs on a task of this `Threaded`, which interrupts the blocking calls of the
/// task when it is canceled. Made on first use and kept until the process ends.
const Global = struct {
    threaded: std.Io.Threaded,
    client: Client,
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
    client: *Client,
    alloc: std.mem.Allocator,
    method: std.http.Method,
    url: []const u8,
    headers: []const std.http.Header,
    privileged: []const std.http.Header,
    std_headers: Client.Request.Headers,
    body: ?[]const u8,
    redirects: u16,
    /// The file of `download`.
    path: ?[]const u8 = null,
    proxies: Proxies = .{},
};

/// The proxies of a request, which `http.cy` takes from `Options.proxy` or from the environment.
const Proxies = struct {
    /// The proxy of `http` URLs and that of `https` URLs, `''` for none.
    http: []const u8 = "",
    https: []const u8 = "",
    /// The hosts to reach without a proxy, as `NO_PROXY` has them.
    no_proxy: []const u8 = "",
    /// Whether `localhost` and the loopback addresses go to the proxy too. The proxies of the environment leave them
    /// out, as Go does: a test server on `127.0.0.1` is not reached through the proxy of the machine.
    local: bool = false,
};

/// Where `proxyFor` keeps the host name and the `Proxy-Authorization` of the proxy.
const ProxyBuf = struct {
    host: [std.Io.net.HostName.max_len]u8 = undefined,
    /// The proxy with `http://` before it.
    url: [2048]u8 = undefined,
    /// `Basic ` and the base64 of 255 bytes of user, `:`, and 255 bytes of password.
    auth: [6 + std.base64.standard.Encoder.calcSize(511)]u8 = undefined,
};

/// The proxy for a request to `uri`, or null to connect to its server.
fn proxyFor(proxies: Proxies, uri: std.Uri, buf: *ProxyBuf) !?Client.RequestProxy {
    const text = if (std.ascii.eqlIgnoreCase(uri.scheme, "https")) proxies.https else proxies.http;
    if (text.len == 0) return null;
    var host_buf: [std.Io.net.HostName.max_len]u8 = undefined;
    // `example.com.` is `example.com`.
    const host = std.mem.trimEnd(u8, (std.Io.net.HostName.fromUri(uri, &host_buf) catch return null).bytes, ".");
    if (!proxies.local and isLocal(host)) return null;
    if (noProxy(proxies.no_proxy, host, uri.port orelse (if (std.ascii.eqlIgnoreCase(uri.scheme, "https")) @as(u16, 443) else 80)))
        return null;

    // `host:port` is `http://host:port`, as curl and Python take it.
    const full = if (std.mem.find(u8, text, "://") != null) text else blk: {
        if (text.len > buf.url.len - 7) return error.ProxyInvalid;
        @memcpy(buf.url[0..7], "http://");
        @memcpy(buf.url[7..][0..text.len], text);
        break :blk buf.url[0 .. 7 + text.len];
    };
    const proxy_uri = std.Uri.parse(full) catch return error.ProxyInvalid;
    // A proxy with TLS (`https://`) and SOCKS are not supported yet.
    if (!std.ascii.eqlIgnoreCase(proxy_uri.scheme, "http")) return error.ProxyUnsupported;
    const proxy_host = std.Io.net.HostName.fromUri(proxy_uri, &buf.host) catch return error.ProxyInvalid;
    var auth: ?[]const u8 = null;
    if (proxy_uri.user != null or proxy_uri.password != null) {
        // The user and the password as they are, without their percent-encoding.
        var raw: [511]u8 = undefined;
        var w: std.Io.Writer = .fixed(&raw);
        const user: std.Uri.Component = proxy_uri.user orelse .empty;
        const password: std.Uri.Component = proxy_uri.password orelse .empty;
        user.formatRaw(&w) catch return error.ProxyInvalid;
        w.writeByte(':') catch return error.ProxyInvalid;
        password.formatRaw(&w) catch return error.ProxyInvalid;
        const enc = std.base64.standard.Encoder;
        @memcpy(buf.auth[0..6], "Basic ");
        auth = buf.auth[0 .. 6 + enc.encode(buf.auth[6..], w.buffered()).len];
    }
    return .{ .host = proxy_host, .port = proxy_uri.port orelse 80, .authorization = auth };
}

/// Whether `host` is `localhost`, a name under it, or a loopback address.
fn isLocal(host: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(host, "localhost") or std.ascii.endsWithIgnoreCase(host, ".localhost")) return true;
    if (std.mem.eql(u8, host, "::1") or std.mem.eql(u8, host, "[::1]")) return true;
    const ip = std.Io.net.Ip4Address.parse(host, 0) catch return false;
    return ip.bytes[0] == 127;
}

/// Whether `NO_PROXY` (`list`) keeps `host:port` from the proxy. Its entries are split by commas:
/// - `*` takes all hosts.
/// - A domain takes itself and the names under it (`example.com` and `.example.com` both take `www.example.com`).
/// - An IPv4 address or block (`10.0.0.0/8`) takes its addresses.
///
/// An entry with `:port` takes only that port. Names are compared without case, and an address is compared only with
/// an address or a block.
fn noProxy(list: []const u8, host: []const u8, port: u16) bool {
    const host_ip: ?std.Io.net.Ip4Address = std.Io.net.Ip4Address.parse(host, 0) catch null;
    var it = std.mem.splitScalar(u8, list, ',');
    while (it.next()) |raw| {
        var entry = std.mem.trim(u8, raw, " \t");
        if (entry.len == 0) continue;
        if (std.mem.eql(u8, entry, "*")) return true;
        // `host:port`: an IPv6 entry has more than one colon and no port.
        if (std.mem.findScalarLast(u8, entry, ':')) |colon| {
            if (std.mem.countScalar(u8, entry, ':') == 1) {
                const p = std.fmt.parseInt(u16, entry[colon + 1 ..], 10) catch continue;
                if (p != port) continue;
                entry = entry[0..colon];
                // `:80` names no host: skipped, as curl does.
                if (entry.len == 0) continue;
            }
        }
        if (std.mem.findScalar(u8, entry, '/')) |slash| {
            const net = std.Io.net.Ip4Address.parse(entry[0..slash], 0) catch continue;
            const bits = std.fmt.parseInt(u6, entry[slash + 1 ..], 10) catch continue;
            if (bits > 32) continue;
            const ip = host_ip orelse continue;
            const mask: u32 = if (bits == 0) 0 else ~@as(u32, 0) << @intCast(32 - @as(u32, bits));
            if (std.mem.readInt(u32, &ip.bytes, .big) & mask == std.mem.readInt(u32, &net.bytes, .big) & mask) return true;
            continue;
        }
        if (entry[0] == '*' and entry.len > 1 and entry[1] == '.') entry = entry[1..];
        if (entry[0] == '.') entry = entry[1..];
        entry = std.mem.trimEnd(u8, entry, ".");
        if (entry.len == 0) continue;
        if (std.ascii.eqlIgnoreCase(host, entry)) return true;
        // `0.0.1` is not a domain of `10.0.0.1`.
        if (host_ip != null) continue;
        if (host.len > entry.len and host[host.len - entry.len - 1] == '.' and
            std.ascii.endsWithIgnoreCase(host, entry)) return true;
    }
    return false;
}

/// Runs the request on a task of `threaded` while this thread waits for it in parts of 100 ms. Between the parts this
/// thread looks at the time limit `ns` and at whether the VM asks the thread `t` to stop. Either cancels the request.
///
/// The wait is on an event that the request sets, not on a second task, so a request that ends by itself cancels
/// nothing. A canceled task can leave a signal on its worker thread that breaks a `connect` of another request there
/// (Zig's `posixConnect` takes `EISCONN` after `EINTR` for a bug).
fn watched(threaded: *std.Io.Threaded, args: Args, ns: ?u64, t: *C.Thread) Out {
    const io = threaded.io();
    var done: std.Io.Event = .unset;
    var future = io.concurrent(requestThenSet, .{ args, &done, io }) catch {
        // There is no thread to run it on. It runs here, without the time limit, and the VM cannot stop it.
        return request(args);
    };
    const end: ?std.Io.Timestamp = if (ns) |n| std.Io.Timestamp.now(io, .awake).addDuration(.fromNanoseconds(n)) else null;
    while (true) {
        if (C.thread_interrupted(t)) {
            future.cancel(io).deinit(args.alloc);
            return .{ .fail = .interrupted };
        }
        var part: i96 = watch_part_ns;
        if (end) |e| {
            const left = std.Io.Timestamp.now(io, .awake).durationTo(e).toNanoseconds();
            if (left <= 0) {
                // The request can end between the time limit and its cancel. A `download` has then renamed its file
                // already, so its result stands: a timeout would hide that the file was replaced.
                const late = future.cancel(io);
                if (late.fail == .none) return late;
                late.deinit(args.alloc);
                return .{ .fail = .timed_out };
            }
            part = @min(part, left);
        }
        done.waitTimeout(io, .{ .duration = .{ .raw = .fromNanoseconds(part), .clock = .awake } }) catch continue;
        return future.await(io);
    }
}

fn requestThenSet(args: Args, done: *std.Io.Event, io: std.Io) Out {
    const out = request(args);
    done.set(io);
    return out;
}

/// How often `watched` looks at the time limit and at the stop request of the VM, in nanoseconds.
const watch_part_ns: i96 = 100 * std.time.ns_per_ms;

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
    // Each `Location` is kept in `aux`, because the URI that it resolves to points there.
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
        var proxy_buf: ProxyBuf = .{};
        const proxy = try proxyFor(args.proxies, uri, &proxy_buf);
        var req = try args.client.request(method, uri, .{
            .proxy = proxy,
            .redirect_behavior = .unhandled,
            .headers = std_headers,
            .extra_headers = sent.items,
            .keep_alive = false,
        });
        defer req.deinit();
        // The connection never goes back to the pool. `keep_alive = false` closes it only after the head of the
        // response arrived. A connection whose request broke off before that (a time limit midway through sending the
        // body) would take the next request to that host, or to the same proxy for another host, after the bytes of the
        // first.
        req.connection.?.closing = true;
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

/// Appends `uri` to `list` without the user and the password, which are not to be shown. The bytes from 0x80 up, which
/// a `Location` may hold as they are, are percent-encoded: the result is ASCII without control characters.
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

fn readResponse(args: Args, method: std.http.Method, response: *Client.Response) !Out {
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
    // The client ends the body where the connection ends, even when that is before `Content-Length`.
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
    // this buffer is smaller than the rest of the block. A body with neither `Content-Length` nor chunks reads from
    // the connection's buffer and does not use this one.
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

/// Fails before the request when `path` cannot take the download: it is a directory, or something else that is not a
/// regular file (a device such as `/dev/null`, a pipe, a symbolic link), which the rename at the end would replace.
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

/// Writes the body to a new file with a name of its own beside `path`, and renames the file to `path` once it is whole.
/// Returns the size of the body. A failure removes the new file. The file calls use the blocking `Io` of the VM. A time
/// limit cancels the request at its next network read, and the removal is protected from that cancel.
fn streamToFile(task_io: std.Io, path: []const u8, reader: *std.Io.Reader, response: *Client.Response, expect_len: ?u64) !i64 {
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
        // On the heap: the request runs on a task of `Io.Threaded` (`watched`).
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
    if (eq(u8, name, "ProxyTunnelRefused")) return .proxy;
    if (eq(u8, name, "ProxyInvalid")) return .invalid_proxy;
    if (eq(u8, name, "ProxyUnsupported")) return .unsupported;
    if (eq(u8, name, "UnsupportedUriScheme") or eq(u8, name, "UriMissingHost") or eq(u8, name, "InvalidFormat") or
        eq(u8, name, "InvalidPort") or eq(u8, name, "UnexpectedCharacter") or eq(u8, name, "UriHostTooLong")) return .invalid_url;
    if (std.mem.startsWith(u8, name, "Http") or eq(u8, name, "UnsupportedCompressionMethod") or eq(u8, name, "EndOfStream") or
        eq(u8, name, "ReadFailed") or eq(u8, name, "InvalidContentLength") or eq(u8, name, "RedirectRequiresResend")) return .bad_response;
    return .unknown;
}
