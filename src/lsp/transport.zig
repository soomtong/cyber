//! The base protocol: messages framed by a `Content-Length` header, read from stdin and written to stdout.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

pub const max_message_size = 1 << 26;

pub const Frame = struct {
    body_start: usize,
    body_end: usize,
};

pub const FrameError = error{
    /// The header has no usable `Content-Length`. The stream cannot be read any further.
    BadHeader,
    MessageTooLarge,
};

/// Finds the first message in `buf`. Returns null if it is not complete yet.
pub fn parseFrame(buf: []const u8) FrameError!?Frame {
    const header_end = std.mem.find(u8, buf, "\r\n\r\n") orelse {
        if (buf.len > 4096) return error.BadHeader;
        return null;
    };
    var len: ?usize = null;
    var lines = std.mem.splitSequence(u8, buf[0..header_end], "\r\n");
    while (lines.next()) |line| {
        const colon = std.mem.findScalar(u8, line, ':') orelse return error.BadHeader;
        const name = std.mem.trim(u8, line[0..colon], " \t");
        if (std.ascii.eqlIgnoreCase(name, "Content-Length")) {
            const value = std.mem.trim(u8, line[colon + 1 ..], " \t");
            // Digits only: `parseInt` also takes a sign and `_` between digits.
            if (value.len == 0) return error.BadHeader;
            for (value) |ch| {
                if (!std.ascii.isDigit(ch)) return error.BadHeader;
            }
            len = std.fmt.parseInt(usize, value, 10) catch return error.MessageTooLarge;
        }
    }
    const body_len = len orelse return error.BadHeader;
    if (body_len > max_message_size) return error.MessageTooLarge;
    const body_start = header_end + 4;
    if (buf.len < body_start + body_len) return null;
    return .{ .body_start = body_start, .body_end = body_start + body_len };
}

pub const Event = union(enum) {
    /// Valid until the next call to `next`.
    message: []const u8,
    /// Nothing arrived within the timeout.
    idle,
    /// The client closed the stream.
    eof,
};

pub const Reader = struct {
    alloc: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    /// Bytes at the start of `buf` that belong to the message returned last.
    consumed: usize = 0,

    pub fn init(alloc: std.mem.Allocator) Reader {
        return .{ .alloc = alloc };
    }

    pub fn deinit(self: *Reader) void {
        self.buf.deinit(self.alloc);
    }

    /// Waits for the next message. With `timeout_ms` it returns `.idle` if the client sends nothing for that long:
    /// the server then does the work it put off. On a platform without a wait with a timeout (Windows), `.idle` is
    /// returned at once when no complete message is buffered.
    pub fn next(self: *Reader, timeout_ms: ?u32) !Event {
        if (self.consumed > 0) {
            const rest = self.buf.items.len - self.consumed;
            std.mem.copyForwards(u8, self.buf.items[0..rest], self.buf.items[self.consumed..]);
            self.buf.shrinkRetainingCapacity(rest);
            self.consumed = 0;
        }
        const io = stdx.io();
        const stdin = std.Io.File.stdin();
        // What the client has sent already is read before a message is returned, so that the server can see a
        // `$/cancelRequest` that follows a request (`cancelled`). Later the buffer must not move: the message that is
        // returned is a slice of it.
        var drained: usize = 0;
        while (drained < max_drain and waitReadable(stdin, 0)) {
            var chunk: [16 * 1024]u8 = undefined;
            const n = stdin.readStreaming(io, &.{&chunk}) catch break;
            if (n == 0) break;
            try self.buf.appendSlice(self.alloc, chunk[0..n]);
            drained += n;
        }
        while (true) {
            if (try parseFrame(self.buf.items)) |frame| {
                self.consumed = frame.body_end;
                return .{ .message = self.buf.items[frame.body_start..frame.body_end] };
            }
            if (timeout_ms) |ms| {
                if (!waitReadable(stdin, ms)) return .idle;
            }
            var chunk: [16 * 1024]u8 = undefined;
            const n = stdin.readStreaming(io, &.{&chunk}) catch |err| switch (err) {
                error.EndOfStream => return .eof,
                else => return err,
            };
            if (n == 0) return .eof;
            try self.buf.appendSlice(self.alloc, chunk[0..n]);
        }
    }

    /// The ids of the requests that the client cancelled in the messages that are buffered behind the one returned
    /// last, as the JSON text of each id (`7`, `"a"`). The client cancels a request whose answer it no longer needs: the
    /// completion of a prefix that grew, the tokens of a text that changed.
    pub fn cancelled(self: *Reader, arena: std.mem.Allocator) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        var rest = self.buf.items[self.consumed..];
        while (true) {
            const frame = (parseFrame(rest) catch break) orelse break;
            const body = rest[frame.body_start..frame.body_end];
            rest = rest[frame.body_end..];
            if (std.mem.find(u8, body, "$/cancelRequest") == null) continue;
            const root = std.json.parseFromSliceLeaky(std.json.Value, arena, body, .{}) catch continue;
            if (root != .object) continue;
            const method = root.object.get("method") orelse continue;
            if (method != .string or !std.mem.eql(u8, method.string, "$/cancelRequest")) continue;
            const params = root.object.get("params") orelse continue;
            if (params != .object) continue;
            const id = params.object.get("id") orelse continue;
            try out.append(arena, try std.json.Stringify.valueAlloc(arena, id, .{}));
        }
        return out.items;
    }
};

/// The most that `Reader.next` reads ahead of the message it returns.
const max_drain = 1 << 20;

extern "kernel32" fn PeekNamedPipe(
    handle: std.os.windows.HANDLE,
    buffer: ?*anyopaque,
    buffer_size: u32,
    bytes_read: ?*u32,
    total_avail: ?*u32,
    bytes_left: ?*u32,
) callconv(.winapi) c_int;
extern "kernel32" fn Sleep(ms: u32) callconv(.winapi) void;

/// Whether `file` has bytes to read, waiting for them up to `timeout_ms`.
fn waitReadable(file: std.Io.File, timeout_ms: u32) bool {
    switch (builtin.os.tag) {
        .windows => {
            // An editor starts the server with a pipe as stdin, and a pipe can be asked how much it holds. There is
            // no wait with a timeout for it, so it is asked every few milliseconds. For anything else (a console,
            // a file) the answer is no: the caller then does not wait, as before.
            var waited: u32 = 0;
            while (true) {
                var avail: u32 = 0;
                if (PeekNamedPipe(file.handle, null, 0, null, &avail, null) == 0) {
                    // A pipe that the client closed has to be read for the end of the stream to be seen.
                    return std.os.windows.GetLastError() == .BROKEN_PIPE;
                }
                if (avail > 0) return true;
                if (waited >= timeout_ms) return false;
                const step = @min(5, timeout_ms - waited);
                Sleep(step);
                waited += step;
            }
        },
        .wasi, .freestanding => return false,
        else => {
            var fds = [_]std.posix.pollfd{.{
                .fd = file.handle,
                .events = std.posix.POLL.IN,
                .revents = 0,
            }};
            // If the wait itself fails the read decides. Not when only asking (no timeout): the read could block
            // while a whole message is buffered.
            const n = std.posix.poll(&fds, @intCast(timeout_ms)) catch return timeout_ms != 0;
            return n > 0;
        },
    }
}

pub fn writeMessage(body: []const u8) !void {
    const io = stdx.io();
    const stdout = std.Io.File.stdout();
    var header_buf: [64]u8 = undefined;
    const header = std.fmt.bufPrint(&header_buf, "Content-Length: {}\r\n\r\n", .{body.len}) catch unreachable;
    try stdout.writeStreamingAll(io, header);
    try stdout.writeStreamingAll(io, body);
}

/// Writes stdout. The sink of `sendAll` in the server.
pub const Stdout = struct {
    pub fn write(_: Stdout, body: []const u8) !void {
        return writeMessage(body);
    }
};

/// Writes the queued messages in order with `sink.write` and frees each one. When a write fails, the error is returned
/// and the messages not sent yet are dropped, because the client cannot be reached any more. `out` is empty afterwards
/// in both cases.
pub fn sendAll(alloc: std.mem.Allocator, out: *std.ArrayList([]u8), sink: anytype) !void {
    defer {
        for (out.items) |body| alloc.free(body);
        out.clearRetainingCapacity();
    }
    for (out.items) |body| try sink.write(body);
}

test "A failed write frees every queued message once and empties the queue." {
    const t = std.testing;
    const alloc = t.allocator;
    var out: std.ArrayList([]u8) = .empty;
    defer {
        for (out.items) |body| alloc.free(body);
        out.deinit(alloc);
    }
    for ([_][]const u8{ "a", "b", "c" }) |text| {
        try out.append(alloc, try alloc.dupe(u8, text));
    }
    const Failing = struct {
        written: usize = 0,
        fn write(self: *@This(), _: []const u8) !void {
            if (self.written == 1) return error.BrokenPipe;
            self.written += 1;
        }
    };
    var sink: Failing = .{};
    try t.expectError(error.BrokenPipe, sendAll(alloc, &out, &sink));
    try t.expectEqual(@as(usize, 1), sink.written);
    try t.expectEqual(@as(usize, 0), out.items.len);

    // The queue is usable after it.
    try out.append(alloc, try alloc.dupe(u8, "d"));
    sink = .{};
    try sendAll(alloc, &out, &sink);
    try t.expectEqual(@as(usize, 1), sink.written);
    try t.expectEqual(@as(usize, 0), out.items.len);
}

test "A frame is complete when its body has arrived." {
    const t = std.testing;
    try t.expectEqual(@as(?Frame, null), try parseFrame(""));
    try t.expectEqual(@as(?Frame, null), try parseFrame("Content-Length: 2\r\n"));
    try t.expectEqual(@as(?Frame, null), try parseFrame("Content-Length: 2\r\n\r\n{"));

    const two = "Content-Length: 2\r\n\r\n{}Content-Length: 4\r\n\r\nnull";
    const first = (try parseFrame(two)).?;
    try t.expectEqualStrings("{}", two[first.body_start..first.body_end]);
    const second = (try parseFrame(two[first.body_end..])).?;
    try t.expectEqualStrings("null", two[first.body_end..][second.body_start..second.body_end]);

    // Other headers are skipped and the name has no case.
    const typed = "Content-Type: application/vscode-jsonrpc; charset=utf-8\r\ncontent-length:  2 \r\n\r\n[]";
    const frame = (try parseFrame(typed)).?;
    try t.expectEqualStrings("[]", typed[frame.body_start..frame.body_end]);

    try t.expectError(error.BadHeader, parseFrame("Content-Type: x\r\n\r\n{}"));
    try t.expectError(error.BadHeader, parseFrame("Content-Length: two\r\n\r\n{}"));
    try t.expectError(error.BadHeader, parseFrame("Content-Length: +2\r\n\r\n{}"));
    try t.expectError(error.BadHeader, parseFrame("Content-Length: 1_0\r\n\r\n{}"));
    try t.expectError(error.BadHeader, parseFrame("Content-Length:\r\n\r\n{}"));
    try t.expectError(error.BadHeader, parseFrame("no header\r\n\r\n{}"));
    try t.expectError(error.MessageTooLarge, parseFrame("Content-Length: 99999999999\r\n\r\n"));
}
