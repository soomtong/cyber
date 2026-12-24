const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

const Request = std.http.Client.Request;
const StdResponse = std.http.Client.Response;
const Headers = std.http.Client.Request.Headers;

/// A server on a loopback port that answers every connection with the same bytes.
const TestServer = struct {
    server: std.Io.net.Server,
    thread: std.Thread,

    const io = std.testing.io;

    fn init(self: *TestServer, response: []const u8, num_conns: usize) !void {
        const addr: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
        self.server = try addr.listen(io, .{});
        errdefer self.server.deinit(io);
        self.thread = try std.Thread.spawn(.{}, run, .{ self, response, num_conns });
    }

    fn deinit(self: *TestServer) void {
        self.thread.join();
        self.server.deinit(io);
    }

    fn run(self: *TestServer, response: []const u8, num_conns: usize) void {
        for (0..num_conns) |_| {
            serve(self, response) catch |err| std.debug.print("test server: {}\n", .{err});
        }
    }

    fn serve(self: *TestServer, response: []const u8) !void {
        const stream = try self.server.accept(io);
        defer stream.close(io);
        var in: [4096]u8 = undefined;
        var reader = stream.reader(io, &in);
        while ((try reader.interface.takeDelimiterInclusive('\n')).len > 2) {}
        var writer = stream.writer(io, &.{});
        try writer.interface.writeAll(response);
    }
};

test "http: the client refuses a response that is cut and a redirect loop." {
    // The server runs on a thread of its own. The runner of the behavior tests counts `error.SkipZigTest` as a failure.
    if (builtin.single_threaded) return;
    const t = stdx.testing;
    const Case = struct { []const u8, usize, anyerror![]const u8 };
    const cases = [_]Case{
        .{ "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello", 1, "hello" },
        .{ "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n", 1, "" },
        .{ "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nhello", 1, "hello" },
        .{ "HTTP/1.1 200 OK\r\nContent-Length: 50\r\n\r\nhello", 1, error.IncompleteResponse },
        // The chunks win over the length.
        .{ "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 9\r\n\r\n5\r\nhello\r\n0\r\n\r\n", 1, "hello" },
        .{ "HTTP/1.1 302 Found\r\nLocation: http://a.example/x\r\nContent-Length: 0\r\n\r\n", 1, error.RedirectToPlainHttp },
        .{ "HTTP/1.1 302 Found\r\nLocation: /next\r\nContent-Length: 0\r\n\r\n", max_redirects + 1, error.TooManyHttpRedirects },
        .{ "HTTP/1.1 302 Found\r\nContent-Length: 0\r\n\r\n", 1, error.HttpRedirectLocationMissing },
    };
    for (cases) |case| {
        var server: TestServer = undefined;
        try server.init(case[0], case[1]);
        defer server.deinit();
        var client = StdHttpClient.init(t.alloc);
        defer client.iface().deinit();

        const url = try t.alloc.print("http://127.0.0.1:{}/x", .{server.server.socket.address.getPort()});
        defer t.alloc.free(url);
        const res = client.iface().fetch(t.alloc, .GET, try std.Uri.parse(url), .{});
        if (case[2]) |body| {
            const ok = try res;
            defer t.alloc.free(ok.body);
            try t.eqStr(body, ok.body);
        } else |err| {
            try t.expect_error(err, res);
        }
    }
}

const MockError = enum {
    UnknownHostName,
};

/// Interface to http client.
pub const HttpClient = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    const VTable = struct {
        // Using `anyerror` because of dependency loop issue with zig master.
        request: *const fn (ptr: *anyopaque, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Request,
        readAll: *const fn (ptr: *anyopaque, req: *Request, buf: []u8) anyerror!usize,
        deinit: *const fn (ptr: *anyopaque) void,
        deinitRequest: *const fn (ptr: *anyopaque, req: *Request) void,
        startRequest: *const fn (ptr: *anyopaque, req: *Request) anyerror!void,
        waitRequest: *const fn (ptr: *anyopaque, req: *Request) anyerror!void,
        fetch: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Response,
    };

    pub fn fetch(self: HttpClient, alloc: std.mem.Allocator, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Response {
        return self.vtable.fetch(self.ptr, alloc, method, uri, headers);
    }

    pub fn request(self: HttpClient, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Request {
        return self.vtable.request(self.ptr, method, uri, headers);
    }

    pub fn deinit(self: HttpClient) void {
        return self.vtable.deinit(self.ptr);
    }

    pub fn deinitRequest(self: HttpClient, req: *Request) void {
        return self.vtable.deinitRequest(self.ptr, req);
    }

    pub fn startRequest(self: HttpClient, req: *Request) anyerror!void {
        try self.vtable.startRequest(self.ptr, req);
    }

    pub fn waitRequest(self: HttpClient, req: *Request) anyerror!void {
        try self.vtable.waitRequest(self.ptr, req);
    }

    pub fn readAll(self: HttpClient, req: *Request, buf: []u8) anyerror!usize {
        return self.vtable.readAll(self.ptr, req, buf);
    }
};

const max_redirects = 3;

/// The longest body that `fetch` accepts, in bytes.
pub const max_body_size = 1e9;

/// Whether `host` names this computer. A name other than `localhost` is not looked up. `[::1]` is missing because the
/// client does not take an IPv6 address.
pub fn isLoopback(host: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(host, "localhost")) return true;
    const ip = std.Io.net.IpAddress.parseIp4(host, 0) catch return false;
    return ip.ip4.bytes[0] == 127;
}

test "http: isLoopback." {
    const t = stdx.testing;
    for ([_][]const u8{ "localhost", "LOCALHOST", "127.0.0.1", "127.8.9.1" }) |host| {
        try t.eq(true, isLoopback(host));
    }
    const others = [_][]const u8{ "", "127.0.0.1.example", "localhost.example", "localhost%2eexample", "10.0.0.1", "0.0.0.0", "127.1" };
    for (others) |host| {
        try t.eq(false, isLoopback(host));
    }
}

/// Resolves the `Location` of a redirect against the URI that was requested. The result can point into `buf`, which
/// is advanced past the part that is used.
fn redirectTarget(base: std.Uri, location: []const u8, buf: *[]u8) !std.Uri {
    if (location.len > buf.len) return error.HttpRedirectLocationOversize;
    @memcpy(buf.*[0..location.len], location);
    const uri = base.resolveInPlace(location.len, buf) catch |err| switch (err) {
        error.NoSpaceLeft => return error.HttpRedirectLocationOversize,
        else => return error.HttpRedirectLocationInvalid,
    };
    const host = uri.host orelse return error.HttpRedirectLocationInvalid;
    if (host.isEmpty()) return error.HttpRedirectLocationInvalid;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "https")) {
        // The caller chose a protected connection or this computer. The server cannot undo that.
        const base_https = std.ascii.eqlIgnoreCase(base.scheme, "https");
        const leaves_host = isLoopback(base.host.?.percent_encoded) and !isLoopback(host.percent_encoded);
        if (base_https or leaves_host) return error.RedirectToPlainHttp;
    }
    return uri;
}

test "http: a redirect does not leave https or this computer." {
    const t = stdx.testing;
    var mem: [1024]u8 = undefined;
    var buf: []u8 = &mem;
    const secure = try std.Uri.parse("https://a.example/dir/x.cy");
    const plain = try std.Uri.parse("http://a.example/dir/x.cy");
    const local = try std.Uri.parse("http://127.0.0.1:8080/x.cy");

    try t.expect_error(error.RedirectToPlainHttp, redirectTarget(secure, "http://a.example/dir/x.cy", &buf));
    try t.expect_error(error.RedirectToPlainHttp, redirectTarget(local, "http://a.example/x.cy", &buf));
    try t.eqStr("a.example", (try redirectTarget(local, "https://a.example/x.cy", &buf)).host.?.percent_encoded);
    try t.eqStr("http", (try redirectTarget(local, "http://localhost/x.cy", &buf)).scheme);
    try t.expect_error(error.RedirectToPlainHttp, redirectTarget(secure, "HTTP://b.example/", &buf));
    try t.eqStr("https", (try redirectTarget(secure, "/y.cy", &buf)).scheme);
    try t.eqStr("https", (try redirectTarget(secure, "//b.example/y.cy", &buf)).scheme);
    try t.eqStr("https", (try redirectTarget(plain, "https://a.example/x.cy", &buf)).scheme);
    try t.eqStr("http", (try redirectTarget(plain, "y.cy", &buf)).scheme);
    try t.expect_error(error.HttpRedirectLocationInvalid, redirectTarget(plain, "http:///x", &buf));
    buf = buf[0..4];
    try t.expect_error(error.HttpRedirectLocationOversize, redirectTarget(plain, "/long-path", &buf));
}

pub const StdHttpClient = struct {
    client: std.http.Client,

    pub fn init(alloc: std.mem.Allocator) StdHttpClient {
        return StdHttpClient{
            .client = .{
                .allocator = alloc,
                .io = stdx.io(),
            },
        };
    }
    
    pub fn iface(self: *StdHttpClient) HttpClient {
        return HttpClient{
            .ptr = self,
            .vtable = &.{
                .fetch = fetch,
                .request = request,
                .deinit = deinit,
                .deinitRequest = deinitRequest,
                .startRequest = startRequest,
                .waitRequest = waitRequest,
                .readAll = readAll,
            },
        };
    }

    fn fetch(ptr: *anyopaque, alloc: std.mem.Allocator, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Response {
        const self: *StdHttpClient = @ptrCast(@alignCast(ptr));
        const client = &self.client;
        // The client follows a redirect from https to http. This loop does not, so it handles the redirects itself.
        const redirect_buf = try alloc.alloc(u8, 8 * 1024);
        defer alloc.free(redirect_buf);
        var aux_buf = redirect_buf;
        var cur_uri = uri;
        var redirects: usize = 0;
        while (true) {
            var req = try client.request(method, cur_uri, .{ .redirect_behavior = .unhandled, .headers = headers });
            defer req.deinit();
            try req.sendBodiless();
            var res = try req.receiveHead(&.{});

            if (res.head.status.class() == .redirect and res.head.status != .not_modified) {
                if (redirects == max_redirects) return error.TooManyHttpRedirects;
                redirects += 1;
                const location = res.head.location orelse return error.HttpRedirectLocationMissing;
                cur_uri = try redirectTarget(cur_uri, location, &aux_buf);
                // The rest of the response is not read, so the connection cannot be used again.
                req.connection.?.closing = true;
                continue;
            }

            // The callers do not use the body of another status. A status such as 204 has none, and reading it would
            // wait until the server closes the connection.
            if (res.head.status != .ok) {
                req.connection.?.closing = true;
                return .{ .status = res.head.status, .body = &.{} };
            }

            const decompress_buf: []u8 = switch (res.head.content_encoding) {
                .identity => &.{},
                .zstd => try alloc.alloc(u8, std.compress.zstd.default_window_len),
                .deflate, .gzip => try alloc.alloc(u8, std.compress.flate.max_window_len),
                .compress => return error.UnsupportedCompressionMethod,
            };
            defer alloc.free(decompress_buf);
            // The reader of the client takes a connection that closes too early for the end of the body. A decoder
            // finds that by itself.
            const has_len = res.head.content_encoding == .identity and res.head.transfer_encoding == .none;
            const len = if (has_len) res.head.content_length else null;
            var transfer_buf: [64]u8 = undefined;
            var decompress: std.http.Decompress = undefined;
            const reader = res.readerDecompressing(&transfer_buf, &decompress, decompress_buf);

            const body = reader.allocRemaining(alloc, .limited(max_body_size)) catch |err| switch (err) {
                error.ReadFailed => return res.bodyErr() orelse err,
                else => return err,
            };
            if (len != null and len.? != body.len) {
                alloc.free(body);
                return error.IncompleteResponse;
            }
            return .{ .status = .ok, .body = body };
        }
    }

    fn request(ptr: *anyopaque, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Request {
        _ = ptr;
        _ = method;
        _ = uri;
        _ = headers;
        return error.TODO;  
    }

    fn deinit(ptr: *anyopaque) void {
        const self: *StdHttpClient = @ptrCast(@alignCast(ptr));
        self.client.deinit();
    }

    fn deinitRequest(_: *anyopaque, req: *Request) void {
        req.deinit();
    }

    fn startRequest(_: *anyopaque, req: *Request) anyerror!void {
        _ = req;
    
        return error.TODO;  
        // try req.start();
    }

    fn waitRequest(_: *anyopaque, req: *Request) anyerror!void {
        _ = req;
    
        return error.TODO;  
        // try req.wait();
    }

    fn readAll(_: *anyopaque, req: *Request, buf: []u8) anyerror!usize {
        _ = req;
        _ = buf;
    
        return error.TODO;  
        // return req.reader().readAll(buf);
    }
};

pub const MockHttpClient = struct {
    // A consistent enum is used to avoid error union mismatches between test and lib artifacts.
    retReqError: ?MockError = null,
    retStatusCode: ?std.http.Status = null,
    retBody: []const u8 = "Hello.",
    retBodyIdx: usize = undefined,
    // client: std.http.Client,

    pub fn init(alloc: std.mem.Allocator) MockHttpClient {
        _ = alloc;
        return .{};
        // return .{ .client = .{ .allocator = alloc } };
    }
    
    pub fn iface(self: *MockHttpClient) HttpClient {
        return HttpClient{
            .ptr = self,
            .vtable = &.{
                .fetch = fetch,
                .request = request,
                .deinit = deinit,
                .deinitRequest = deinitRequest,
                .startRequest = startRequest,
                .waitRequest = waitRequest,
                .readAll = readAll,
            },
        };
    }

    fn fetch(ptr: *anyopaque, alloc: std.mem.Allocator, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Response {
        _ = method;
        _ = uri;
        _ = headers;
        const self: *MockHttpClient = @ptrCast(@alignCast(ptr));
        if (self.retReqError) |err| {
            switch (err) {
                .UnknownHostName => return error.UnknownHostName,
            }
        }

        return Response{
            .status = self.retStatusCode orelse .ok,
            .body = try alloc.dupe(u8, self.retBody),
        };
    }

    fn request(ptr: *anyopaque, method: std.http.Method, uri: std.Uri, headers: Headers) anyerror!Request {
        _ = ptr;
        _ = method;
        _ = uri;
        _ = headers;
    
        // const self = cy.ptrAlignCast(*MockHttpClient, ptr);
        // if (self.retReqError) |err| {
        //     return err;
        // } else {
        //     self.retBodyIdx = 0;
        //     const options: std.http.Client.Options = .{};
        //     var req = Request{
        //         .uri = uri,
        //         .client = &self.client,
        //         .connection = undefined,
        //         .redirects_left = undefined,
        //         .headers = headers,
        //         .method = method,
        //         .handle_redirects = undefined,
        //         .arena = undefined,
        //         .response = .{
        //             .status = undefined,
        //             .reason = undefined,
        //             .version = undefined,
        //             .headers = Headers{ .allocator = self.client.allocator, .owned = false },
        //             .parser = switch (options.header_strategy) {
        //                 .dynamic => |max| std.http.protocol.HeadersParser.initDynamic(max),
        //                 .static => |buf| std.http.protocol.HeadersParser.initStatic(buf),
        //             },
        //         },
        //     };
        //     req.response.compression = .none;
        //     req.response.parser.done = true;
        //     req.response.parser.state = .finished;

        //     req.arena = std.heap.ArenaAllocator.init(undefined);
        //     return req;
        // }
        return error.TODO;
    }

    fn deinit(ptr: *anyopaque) void {
        _ = ptr;
    }

    fn deinitRequest(_: *anyopaque, req: *Request) void {
        _ = req;
    }

    fn startRequest(_: *anyopaque, req: *Request) anyerror!void {
        _ = req;
    }

    fn waitRequest(ptr: *anyopaque, req: *Request) anyerror!void {
        _ = ptr;
        _ = req;
    
        // const self: *MockHttpClient = @ptrCast(@alignCast(ptr));
        // if (self.retStatusCode) |code| {
        //     req.response.status = code;
        // } else {
        //     req.response.status = .ok;
        // }
        return error.TODO;
    }

    fn readAll(ptr: *anyopaque, _: *Request, buf: []u8) anyerror!usize {
        _ = ptr;
        _ = buf;
    
        // const self: *MockHttpClient = @ptrCast(@alignCast(ptr));
        // if (self.retBodyIdx < self.retBody.len) {
        //     const n = @min(buf.len, self.retBody.len - self.retBodyIdx);
        //     std.mem.copy(u8, buf, self.retBody[self.retBodyIdx..self.retBodyIdx+n]);
        //     self.retBodyIdx += n;
        //     return n;
        // } else {
        //     return 0;
        // }
        return error.TODO;
    }
};

pub const Response = struct {
    status: std.http.Status,
    body: []const u8,
};
