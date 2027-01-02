//! The module pages of this directory, which `cyber doc --std` prints. `build.zig` imports this file, since the pages
//! are outside `src`. `src/tools/check_std_docs.py` fails while a module is missing here.

pub const Page = struct { name: []const u8, text: []const u8 };

/// The list of the modules.
pub const index = @embedFile("README.md");

pub const pages = [_]Page{
    .{ .name = "binary", .text = @embedFile("binary.md") },
    .{ .name = "cbor", .text = @embedFile("cbor.md") },
    .{ .name = "cli", .text = @embedFile("cli.md") },
    .{ .name = "coap", .text = @embedFile("coap.md") },
    .{ .name = "semver", .text = @embedFile("semver.md") },
    .{ .name = "mime", .text = @embedFile("mime.md") },
    .{ .name = "cron", .text = @embedFile("cron.md") },
    .{ .name = "dns", .text = @embedFile("dns.md") },
    .{ .name = "websocket", .text = @embedFile("websocket.md") },
    .{ .name = "crypto", .text = @embedFile("crypto.md") },
    .{ .name = "diff", .text = @embedFile("diff.md") },
    .{ .name = "log", .text = @embedFile("log.md") },
    .{ .name = "compress", .text = @embedFile("compress.md") },
    .{ .name = "archive", .text = @embedFile("archive.md") },
    .{ .name = "csv", .text = @embedFile("csv.md") },
    .{ .name = "encoding", .text = @embedFile("encoding.md") },
    .{ .name = "glob", .text = @embedFile("glob.md") },
    .{ .name = "hash", .text = @embedFile("hash.md") },
    .{ .name = "http", .text = @embedFile("http.md") },
    .{ .name = "http_server", .text = @embedFile("http_server.md") },
    .{ .name = "io", .text = @embedFile("io.md") },
    .{ .name = "json", .text = @embedFile("json.md") },
    .{ .name = "math", .text = @embedFile("math.md") },
    .{ .name = "net", .text = @embedFile("net.md") },
    .{ .name = "numeric", .text = @embedFile("numeric.md") },
    .{ .name = "os", .text = @embedFile("os.md") },
    .{ .name = "path", .text = @embedFile("path.md") },
    .{ .name = "peg", .text = @embedFile("peg.md") },
    .{ .name = "random", .text = @embedFile("random.md") },
    .{ .name = "postgres", .text = @embedFile("postgres.md") },
    .{ .name = "mysql", .text = @embedFile("mysql.md") },
    .{ .name = "sqlite", .text = @embedFile("sqlite.md") },
    .{ .name = "pool", .text = @embedFile("pool.md") },
    .{ .name = "redis", .text = @embedFile("redis.md") },
    .{ .name = "regex", .text = @embedFile("regex.md") },
    .{ .name = "retry", .text = @embedFile("retry.md") },
    .{ .name = "term", .text = @embedFile("term.md") },
    .{ .name = "test", .text = @embedFile("test.md") },
    .{ .name = "time", .text = @embedFile("time.md") },
    .{ .name = "tls", .text = @embedFile("tls.md") },
    .{ .name = "toml", .text = @embedFile("toml.md") },
    .{ .name = "toon", .text = @embedFile("toon.md") },
    .{ .name = "url", .text = @embedFile("url.md") },
    .{ .name = "xml", .text = @embedFile("xml.md") },
};
