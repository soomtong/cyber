//! Binds the `tls` module: a TLS client session of Zig's TLS client that works on bytes, without a socket. The client
//! and the certificate parser are vendored in `zig_tls/`, with bounds checks in the DER parser. The program moves the bytes between the session and its connection, so that a fiber waits for the socket
//! as it does without TLS (`docs/decisions/project_tls.md`).
//!
//! - Records: the client reads its input through `In`, whose `stream` fails with `error.ReadFailed` when the bytes
//!   given so far end. `readIndirect` peeks a whole record before it takes any of it, so a read that fails in a record
//!   consumes nothing and is tried again when more bytes came.
//! - Handshake: `Client.init` runs it in one call, which cannot stop midway. So each attempt runs it from the start on
//!   all the bytes received so far, with the same entropy and time. The attempt is the same up to where the bytes end,
//!   so its output starts with what the earlier attempts gave; only the rest is new. An attempt that runs out of bytes
//!   asks for more.

const std = @import("std");
const builtin = @import("builtin");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const tls = std.crypto.tls;
const TlsClient = @import("zig_tls/Client.zig");
const Certificate = @import("zig_tls/Certificate.zig");
const Io = std.Io;

pub const Src = @embedFile("tls.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_tls", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "new_", zErrFunc(new) },
    .{ "free_", zErrFunc(free) },
    .{ "handshake_", zErrFunc(handshake) },
    .{ "decrypt_", zErrFunc(decrypt) },
    .{ "encrypt_", zErrFunc(encrypt) },
    .{ "end_", zErrFunc(endSession) },
};

/// The most bytes that a handshake may take. Each attempt reads them all again, so a server that never ends its
/// handshake would otherwise cost more and more.
const max_handshake_len = 256 * 1024;
/// A handshake takes a few attempts: one for each flight of the server that comes in parts.
const max_handshake_attempts = 64;

const gpa = std.heap.c_allocator;
const supported = !cy.isWasm;

/// Mirrored by `Verify` in `tls.cy`.
const Verify = enum(i64) {
    /// The chain up to a trusted root and the host name.
    full = 0,
    /// The chain up to a trusted root, any host name.
    ca = 1,
    /// Nothing: the traffic is private from onlookers but not from a server in the middle.
    none = 2,
};

/// Mirrored by `RawStep` in `tls.cy`.
const RawStep = extern struct {
    /// The bytes to send, or the plaintext that came, or the name of the error.
    out: cy.heap.Slice,
    /// 0: more bytes are needed (handshake) or all was taken; 1: the handshake ended; 2: the server closed the
    /// session; -1: an error, named in `out`.
    code: i64,
};

/// The system's roots, loaded once on first use.
var roots: Certificate.Bundle = .empty;
var roots_lock: Io.RwLock = .init;
var roots_loaded = false;

fn io() Io {
    return Io.Threaded.global_single_threaded.io();
}

const Session = struct {
    entropy: [TlsClient.Options.entropy_len]u8,
    now: Io.Timestamp,
    host: []u8,
    verify: Verify,
    /// Roots from a file given for this session, instead of the system's.
    own_roots: ?Certificate.Bundle,
    own_lock: Io.RwLock = .init,

    /// The bytes from the server, and how many of them the client took.
    src: std.ArrayList(u8) = .empty,
    pos: usize = 0,
    /// Set when the client asked for a byte past `src`.
    starved: bool = false,
    in: Io.Reader,
    in_buf: []u8,
    out: Io.Writer.Allocating,
    read_buf: []u8,
    write_buf: []u8,
    /// How many bytes of the handshake's output were given to send.
    sent: usize = 0,
    /// The end of the whole records in `src`. An attempt runs only when a record came whole, since the client cannot
    /// go further on part of one, and each attempt makes its keys again.
    whole: usize = 0,
    /// The attempts so far. Each one runs the handshake again from the start and makes its keys again, so a server that
    /// sends many small records would make the work grow with their square.
    attempts: u32 = 0,
    client: ?TlsClient = null,
    /// The alert of a server that ended the handshake. After it the client keeps one in `client.alert`.
    alert: tls.Alert = .{ .level = .fatal, .description = .close_notify },
    /// After an error the session takes nothing more: its state may be half changed.
    failed: bool = false,
    /// `end_` sent close_notify: the session takes nothing more either.
    closed: bool = false,

    fn options(s: *Session) TlsClient.Options {
        return .{
            .host = if (s.verify == .full) .{ .explicit = s.host } else .no_verification,
            .ca = switch (s.verify) {
                .none => .no_verification,
                else => if (s.own_roots) |*b|
                    .{ .bundle = .{ .gpa = gpa, .io = io(), .lock = &s.own_lock, .bundle = b } }
                else
                    .{ .bundle = .{ .gpa = gpa, .io = io(), .lock = &roots_lock, .bundle = &roots } },
            },
            .read_buffer = s.read_buf,
            .write_buffer = s.write_buf,
            .entropy = &s.entropy,
            .realtime_now = s.now,
            .alert = &s.alert,
            // RFC 6066 has no SNI for an address.
            .server_name = if (isAddress(s.host)) "" else s.host,
        };
    }

    fn deinit(s: *Session) void {
        s.src.deinit(gpa);
        s.out.deinit();
        gpa.free(s.in_buf);
        gpa.free(s.read_buf);
        gpa.free(s.write_buf);
        gpa.free(s.host);
        if (s.own_roots) |*b| b.deinit(gpa);
        gpa.destroy(s);
    }
};

/// The name of an alert. Its enum is open: a server may send a number that has no name.
fn alertName(buf: []u8, alert: tls.Alert) []const u8 {
    if (std.enums.tagName(tls.Alert.Description, alert.description)) |name|
        return std.fmt.bufPrint(buf, "TlsAlert({s})", .{name}) catch "TlsAlert";
    return std.fmt.bufPrint(buf, "TlsAlert({d})", .{@intFromEnum(alert.description)}) catch "TlsAlert";
}

fn isAddress(host: []const u8) bool {
    if (std.mem.indexOfScalar(u8, host, ':') != null) return true;
    for (host) |b| if (!std.ascii.isDigit(b) and b != '.') return false;
    return host.len > 0;
}

fn inStream(r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
    const s: *Session = @alignCast(@fieldParentPtr("in", r));
    const avail = s.src.items[s.pos..];
    if (avail.len == 0) {
        s.starved = true;
        return error.ReadFailed;
    }
    const n = try w.write(limit.slice(avail));
    s.pos += n;
    return n;
}

fn sessionOf(handle: i64) *Session {
    return @ptrFromInt(@as(usize, @intCast(handle)));
}

fn newBytes(t: *cy.Thread, bytes: []const u8) !cy.heap.Slice {
    if (bytes.len == 0) {
        var res: cy.heap.Slice = undefined;
        const words: *[4]u64 = @ptrCast(&res);
        words.* = .{ 0, 0, 0, 1 << 63 };
        return res;
    }
    const res = try t.heap.init_slice_undef(t.c.vm.sema.raw_buffer_byte_t.id(), bytes.len, 1);
    @memcpy(res.items(u8), bytes);
    return res;
}

fn fail(t: *cy.Thread, s: *Session, ret: *RawStep, err: anyerror) !C.Ret {
    // A call before the handshake changed nothing.
    if (err != error.TlsNotConnected) s.failed = true;
    var buf: [96]u8 = undefined;
    const name = if (err == error.TlsAlert)
        alertName(&buf, if (s.client) |c| c.alert orelse s.alert else s.alert)
    else
        @errorName(err);
    ret.* = .{ .out = try newBytes(t, name), .code = -1 };
    return C.RetOk;
}

/// `fn new_(host [&]byte, verify int, has_roots bool, roots [&]byte) -> int`: a session for `host`. With `has_roots`,
/// `roots` is PEM text of the roots to trust instead of the system's. Returns 0 when the roots do not load or cannot
/// be kept to (the error is not kept).
fn new(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const host = t.param(cy.heap.Span).items(u8);
    const verify: Verify = @enumFromInt(t.param(i64));
    const has_roots = t.param(bool);
    const pem = t.param(cy.heap.Span).items(u8);
    // On Windows a chain that the roots given do not sign goes to the system's trust, which would also replace the
    // roots of the session (`tryDownloadRootCert`). Roots of its own would then pin nothing.
    if (!supported or (has_roots and verify != .none and builtin.os.tag == .windows)) {
        ret.* = 0;
        return C.RetOk;
    }
    const s = try gpa.create(Session);
    errdefer gpa.destroy(s);
    const host_copy = try gpa.dupe(u8, host);
    errdefer gpa.free(host_copy);
    const in_buf = try gpa.alloc(u8, TlsClient.min_buffer_len);
    errdefer gpa.free(in_buf);
    const read_buf = try gpa.alloc(u8, TlsClient.min_buffer_len);
    errdefer gpa.free(read_buf);
    const write_buf = try gpa.alloc(u8, TlsClient.min_buffer_len);
    errdefer gpa.free(write_buf);
    s.* = .{
        .entropy = undefined,
        .now = Io.Clock.real.now(io()),
        .host = host_copy,
        .verify = verify,
        .own_roots = null,
        .in = .{
            .vtable = &.{ .stream = inStream },
            .buffer = &.{},
            .seek = 0,
            .end = 0,
        },
        .in_buf = in_buf,
        .out = .init(gpa),
        .read_buf = read_buf,
        .write_buf = write_buf,
    };
    s.in.buffer = s.in_buf;
    io().random(&s.entropy);
    if (verify != .none) {
        if (has_roots) {
            var b: Certificate.Bundle = .empty;
            addPem(&b, pem, s.now.toSeconds()) catch {
                b.deinit(gpa);
                s.deinit();
                ret.* = 0;
                return C.RetOk;
            };
            s.own_roots = b;
        } else {
            try roots_lock.lock(io());
            defer roots_lock.unlock(io());
            // A load that failed is tried again by the next session, instead of failing every check after it.
            if (!roots_loaded) {
                if (roots.rescan(gpa, io(), s.now)) {
                    roots_loaded = true;
                } else |_| {}
            }
        }
    }
    ret.* = @intCast(@intFromPtr(s));
    return C.RetOk;
}

/// Adds the certificates of PEM text to `b`.
fn addPem(b: *Certificate.Bundle, pem: []const u8, now_sec: i64) !void {
    const begin = "-----BEGIN CERTIFICATE-----";
    const end = "-----END CERTIFICATE-----";
    var found = false;
    var rest = pem;
    while (std.mem.indexOf(u8, rest, begin)) |a| {
        const body_start = a + begin.len;
        const z = std.mem.indexOfPos(u8, rest, body_start, end) orelse return error.MissingEndCertificateMarker;
        const body = std.mem.trim(u8, rest[body_start..z], " \t\r\n");
        const decoder = std.base64.standard.decoderWithIgnore(" \t\r\n");
        try b.bytes.ensureUnusedCapacity(gpa, body.len / 4 * 3 + 3);
        const at: u32 = @intCast(b.bytes.items.len);
        const n = try decoder.decode(b.bytes.allocatedSlice()[at..], body);
        b.bytes.items.len += n;
        const before = b.map.count();
        try b.parseCert(gpa, at, now_sec);
        // `parseCert` drops an expired certificate, or one of a kind it does not know, without an error.
        if (b.map.count() > before) found = true;
        rest = rest[z + end.len ..];
    }
    if (!found) return error.NoCertificate;
}

/// `fn free_(handle int)`.
fn free(t: *cy.Thread) anyerror!C.Ret {
    const handle = t.param(i64);
    if (handle != 0) sessionOf(handle).deinit();
    return C.RetOk;
}

/// `fn handshake_(handle int, input [&]byte) -> RawStep`: adds `input` from the server and tries the handshake again.
/// `out` is what to send now; `code` is 1 when the handshake ended and 0 when it needs more bytes.
fn handshake(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(RawStep);
    const s = sessionOf(t.param(i64));
    const input = t.param(cy.heap.Span).items(u8);
    if (s.failed) return fail(t, s, ret, if (s.closed) error.TlsSessionClosed else error.TlsSessionFailed);
    // A new attempt after the end would start the keys again from 0 and use their nonces twice.
    if (s.client != null) {
        ret.* = .{ .out = try newBytes(t, ""), .code = 1 };
        return C.RetOk;
    }
    if (s.src.items.len + input.len > max_handshake_len) return fail(t, s, ret, error.TlsHandshakeTooLong);
    try s.src.appendSlice(gpa, input);
    const whole = s.whole;
    var tls_like = true;
    while (s.whole + 5 <= s.src.items.len) {
        const head = s.src.items[s.whole..][0..5];
        const len = std.mem.readInt(u16, head[3..5], .big);
        // A head that is not of TLS goes to the client at once, which fails on it.
        if (head[0] < 20 or head[0] > 23 or head[1] != 3 or len > (1 << 14) + 256) {
            tls_like = false;
            break;
        }
        // An empty record moves the handshake no further (the client would skip it), and TLS forbids it there.
        if (len == 0) return fail(t, s, ret, error.TlsUnexpectedMessage);
        if (s.whole + 5 + len > s.src.items.len) break;
        s.whole += 5 + len;
    }
    if (tls_like and s.sent > 0 and s.whole == whole) {
        ret.* = .{ .out = try newBytes(t, ""), .code = 0 };
        return C.RetOk;
    }
    s.attempts += 1;
    if (s.attempts > max_handshake_attempts) return fail(t, s, ret, error.TlsHandshakeTooLong);
    s.pos = 0;
    s.in.seek = 0;
    s.in.end = 0;
    s.starved = false;
    s.out.clearRetainingCapacity();
    const done = if (TlsClient.init(&s.in, &s.out.writer, s.options())) |c| blk: {
        s.client = c;
        break :blk true;
    } else |err| blk: {
        if (!s.starved) return fail(t, s, ret, err);
        break :blk false;
    };
    const written = s.out.written();
    if (written.len < s.sent) return fail(t, s, ret, error.TlsHandshakeNotRepeatable);
    ret.* = .{ .out = try newBytes(t, written[s.sent..]), .code = if (done) 1 else 0 };
    s.sent = written.len;
    s.out.clearRetainingCapacity();
    return C.RetOk;
}

/// `fn decrypt_(handle int, input [&]byte) -> RawStep`: adds `input` from the server and returns the plaintext of the
/// whole records so far. `code` is 2 when the server closed the session.
fn decrypt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(RawStep);
    const s = sessionOf(t.param(i64));
    const input = t.param(cy.heap.Span).items(u8);
    if (s.failed) return fail(t, s, ret, if (s.closed) error.TlsSessionClosed else error.TlsSessionFailed);
    const c = &(s.client orelse return fail(t, s, ret, error.TlsNotConnected));
    // The bytes before `pos` are in the buffer of `in` or done with, so they go before the new ones come.
    if (s.pos > 0) {
        const rest = s.src.items.len - s.pos;
        std.mem.copyForwards(u8, s.src.items[0..rest], s.src.items[s.pos..]);
        s.src.shrinkRetainingCapacity(rest);
        s.pos = 0;
    }
    try s.src.appendSlice(gpa, input);
    var plain: std.ArrayList(u8) = .empty;
    defer plain.deinit(gpa);
    var code: i64 = 0;
    while (true) {
        s.starved = false;
        c.reader.fillMore() catch |err| switch (err) {
            error.ReadFailed => {
                if (s.starved) break;
                return fail(t, s, ret, c.read_err orelse err);
            },
            error.EndOfStream => {
                code = 2;
                break;
            },
        };
        try plain.appendSlice(gpa, c.reader.buffered());
        c.reader.tossBuffered();
    }
    try plain.appendSlice(gpa, c.reader.buffered());
    c.reader.tossBuffered();
    ret.* = .{ .out = try newBytes(t, plain.items), .code = code };
    return C.RetOk;
}

/// `fn encrypt_(handle int, data [&]byte) -> RawStep`: the records of `data` to send.
fn encrypt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(RawStep);
    const s = sessionOf(t.param(i64));
    const data = t.param(cy.heap.Span).items(u8);
    if (s.failed) return fail(t, s, ret, if (s.closed) error.TlsSessionClosed else error.TlsSessionFailed);
    const c = &(s.client orelse return fail(t, s, ret, error.TlsNotConnected));
    c.writer.writeAll(data) catch |err| return fail(t, s, ret, err);
    c.writer.flush() catch |err| return fail(t, s, ret, err);
    ret.* = .{ .out = try newBytes(t, s.out.written()), .code = 0 };
    s.out.clearRetainingCapacity();
    return C.RetOk;
}

/// `fn end_(handle int) -> RawStep`: the close_notify alert to send before the socket closes.
fn endSession(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(RawStep);
    const s = sessionOf(t.param(i64));
    if (s.failed) return fail(t, s, ret, if (s.closed) error.TlsSessionClosed else error.TlsSessionFailed);
    const c = &(s.client orelse return fail(t, s, ret, error.TlsNotConnected));
    c.end() catch |err| return fail(t, s, ret, err);
    ret.* = .{ .out = try newBytes(t, s.out.written()), .code = 0 };
    s.out.clearRetainingCapacity();
    s.failed = true;
    s.closed = true;
    return C.RetOk;
}
