//! Sessions with the server, message by message.

const std = @import("std");
const builtin = @import("builtin");
const t = std.testing;
const cli = @import("../cli.zig");
const lsp = @import("server.zig");

const Value = std.json.Value;

const Session = struct {
    server: lsp.Server,
    arena: std.heap.ArenaAllocator,

    /// `self` must not move after this.
    fn init(self: *Session) !void {
        self.arena = .init(t.allocator);
        try self.server.init(cli.getAllocator());
    }

    fn deinit(self: *Session) void {
        self.server.deinit();
        self.arena.deinit();
    }

    /// Sends one message and returns what the server queued, parsed. The values live as long as the session.
    fn send(self: *Session, body: []const u8) ![]Value {
        try self.server.handle(body);
        return self.take();
    }

    /// Lets the server check the changed documents, like after a pause of the client.
    fn flush(self: *Session) ![]Value {
        try self.server.flush();
        return self.take();
    }

    fn take(self: *Session) ![]Value {
        const arena = self.arena.allocator();
        const out = try arena.alloc(Value, self.server.out.items.len);
        for (self.server.out.items, 0..) |body, i| {
            defer self.server.alloc.free(body);
            out[i] = try std.json.parseFromSliceLeaky(Value, arena, try arena.dupe(u8, body), .{});
        }
        self.server.out.clearRetainingCapacity();
        return out;
    }

    fn initialize(self: *Session, encodings: []const u8) !void {
        const body = try std.fmt.allocPrint(self.arena.allocator(),
            \\{{"jsonrpc":"2.0","id":0,"method":"initialize","params":{{"capabilities":{{
            \\"general":{{"positionEncodings":{s}}},
            \\"textDocument":{{"publishDiagnostics":{{"relatedInformation":true}}}}}}}}}}
        , .{encodings});
        _ = try self.send(body);
        _ = try self.send(
            \\{"jsonrpc":"2.0","method":"initialized","params":{}}
        );
    }

    fn open(self: *Session, uri: []const u8, version: i64, text: []const u8) !void {
        try self.textMessage("textDocument/didOpen", uri, version, text, false);
    }

    fn change(self: *Session, uri: []const u8, version: i64, text: []const u8) !void {
        try self.textMessage("textDocument/didChange", uri, version, text, true);
    }

    /// Opens a document whose path another open document already has. The server answers at once: the
    /// diagnostics of the document that it replaces are cleared.
    fn openReplacing(self: *Session, uri: []const u8, version: i64, text: []const u8) ![]Value {
        const arena = self.arena.allocator();
        const body = try std.fmt.allocPrint(arena,
            \\{{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{{"textDocument":{{"uri":"{s}","languageId":"cyber",
            \\"version":{},"text":{s}}}}}}}
        , .{ uri, version, try std.json.Stringify.valueAlloc(arena, text, .{}) });
        return self.send(body);
    }

    fn textMessage(self: *Session, method: []const u8, uri: []const u8, version: i64, text: []const u8, change_: bool) !void {
        const arena = self.arena.allocator();
        const quoted = try std.json.Stringify.valueAlloc(arena, text, .{});
        const body = if (change_)
            try std.fmt.allocPrint(arena,
                \\{{"jsonrpc":"2.0","method":"{s}","params":{{"textDocument":{{"uri":"{s}","version":{}}},
                \\"contentChanges":[{{"text":{s}}}]}}}}
            , .{ method, uri, version, quoted })
        else
            try std.fmt.allocPrint(arena,
                \\{{"jsonrpc":"2.0","method":"{s}","params":{{"textDocument":{{"uri":"{s}","languageId":"cyber",
                \\"version":{},"text":{s}}}}}}}
            , .{ method, uri, version, quoted });
        const out = try self.send(body);
        // A change is only recorded. The check waits for `flush`.
        try t.expectEqual(@as(usize, 0), out.len);
        try t.expect(self.server.hasPending());
    }

    fn requestAt(self: *Session, method: []const u8, uri: []const u8, line: u32, character: u32) !Value {
        const body = try std.fmt.allocPrint(self.arena.allocator(),
            \\{{"jsonrpc":"2.0","id":8,"method":"{s}","params":{{"textDocument":{{"uri":"{s}"}},
            \\"position":{{"line":{},"character":{}}}}}}}
        , .{ method, uri, line, character });
        const out = try self.send(body);
        try t.expectEqual(@as(usize, 1), out.len);
        try t.expectEqual(@as(i64, 8), get(out[0], &.{"id"}).?.integer);
        return out[0];
    }

    /// A request at a position with more members of `params`, given as JSON that starts with a comma.
    fn requestWith(self: *Session, method: []const u8, uri: []const u8, line: u32, character: u32, more: []const u8) !Value {
        const body = try std.fmt.allocPrint(self.arena.allocator(),
            \\{{"jsonrpc":"2.0","id":9,"method":"{s}","params":{{"textDocument":{{"uri":"{s}"}},
            \\"position":{{"line":{},"character":{}}}{s}}}}}
        , .{ method, uri, line, character, more });
        const out = try self.send(body);
        try t.expectEqual(@as(usize, 1), out.len);
        return out[0];
    }

    fn request(self: *Session, method: []const u8, uri: []const u8) !Value {
        const body = try std.fmt.allocPrint(self.arena.allocator(),
            \\{{"jsonrpc":"2.0","id":7,"method":"{s}","params":{{"textDocument":{{"uri":"{s}"}}}}}}
        , .{ method, uri });
        const out = try self.send(body);
        try t.expectEqual(@as(usize, 1), out.len);
        try t.expectEqual(@as(i64, 7), get(out[0], &.{"id"}).?.integer);
        return out[0];
    }
};

fn get(v: Value, path: []const []const u8) ?Value {
    return lsp.getPath(v, path);
}

fn str(v: Value, path: []const []const u8) []const u8 {
    return get(v, path).?.string;
}

fn int(v: Value, path: []const []const u8) i64 {
    return get(v, path).?.integer;
}

fn items(v: Value, path: []const []const u8) []Value {
    return get(v, path).?.array.items;
}

fn expectRange(v: Value, start_line: i64, start_char: i64, end_line: i64, end_char: i64) !void {
    try t.expectEqual(start_line, int(v, &.{ "start", "line" }));
    try t.expectEqual(start_char, int(v, &.{ "start", "character" }));
    try t.expectEqual(end_line, int(v, &.{ "end", "line" }));
    try t.expectEqual(end_char, int(v, &.{ "end", "character" }));
}

const main_uri = "file:///cyber-lsp-test/main.cy";

test "The server follows the lifecycle of the protocol." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();

    // What is not JSON gets an error without an id.
    var out = try s.send("{nope");
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqual(@as(i64, -32700), int(out[0], &.{ "error", "code" }));
    try t.expect(get(out[0], &.{"id"}).? == .null);

    // Before `initialize` a request is refused and a notification is dropped.
    out = try s.send(
        \\{"jsonrpc":"2.0","id":1,"method":"textDocument/documentSymbol","params":{"textDocument":{"uri":"x"}}}
    );
    try t.expectEqual(@as(i64, -32002), int(out[0], &.{ "error", "code" }));
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"x","version":1,"text":""}}}
    );
    try t.expectEqual(@as(usize, 0), out.len);
    try t.expect(!s.server.hasPending());

    // Positions are UTF-16 code units unless the client offers `utf-8`.
    out = try s.send(
        \\{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"capabilities":{}}}
    );
    try t.expectEqualStrings("a", str(out[0], &.{"id"}));
    try t.expectEqualStrings("utf-16", str(out[0], &.{ "result", "capabilities", "positionEncoding" }));
    try t.expectEqual(@as(i64, 2), int(out[0], &.{ "result", "capabilities", "textDocumentSync", "change" }));
    try t.expect(get(out[0], &.{ "result", "capabilities", "selectionRangeProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "typeDefinitionProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "implementationProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "semanticTokensProvider", "range" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "documentLinkProvider" }) != null);
    try t.expect(get(out[0], &.{ "result", "capabilities", "documentFormattingProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "documentRangeFormattingProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "documentSymbolProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "foldingRangeProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "hoverProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "definitionProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "referencesProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "documentHighlightProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "renameProvider", "prepareProvider" }).?.bool);
    try t.expectEqualStrings(".", items(out[0], &.{ "result", "capabilities", "completionProvider", "triggerCharacters" })[0].string);
    try t.expect(get(out[0], &.{ "result", "capabilities", "workspaceSymbolProvider" }).?.bool);
    try t.expect(get(out[0], &.{ "result", "capabilities", "semanticTokensProvider", "full" }).?.bool);
    try t.expectEqualStrings("namespace", items(out[0], &.{ "result", "capabilities", "semanticTokensProvider", "legend", "tokenTypes" })[0].string);
    try t.expectEqual(@as(usize, 2), items(out[0], &.{ "result", "capabilities", "signatureHelpProvider", "triggerCharacters" }).len);
    try t.expectEqualStrings("cyber-lsp", str(out[0], &.{ "result", "serverInfo", "name" }));

    out = try s.send(
        \\{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"capabilities":{"general":{"positionEncodings":["utf-16","utf-8"]}}}}
    );
    try t.expectEqualStrings("utf-8", str(out[0], &.{ "result", "capabilities", "positionEncoding" }));

    // A request that the server does not know gets an error, a notification is skipped, a reply is ignored.
    out = try s.send(
        \\{"jsonrpc":"2.0","id":3,"method":"textDocument/moniker","params":{}}
    );
    try t.expectEqual(@as(i64, -32601), int(out[0], &.{ "error", "code" }));
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"$/setTrace","params":{"value":"off"}}
    );
    try t.expectEqual(@as(usize, 0), out.len);
    out = try s.send(
        \\{"jsonrpc":"2.0","id":9,"result":null}
    );
    try t.expectEqual(@as(usize, 0), out.len);

    // A request for a document that is not open has invalid parameters.
    out = try s.send(
        \\{"jsonrpc":"2.0","id":4,"method":"textDocument/formatting","params":{"textDocument":{"uri":"file:///none.cy"}}}
    );
    try t.expectEqual(@as(i64, -32602), int(out[0], &.{ "error", "code" }));

    out = try s.send(
        \\{"jsonrpc":"2.0","id":5,"method":"shutdown"}
    );
    try t.expect(get(out[0], &.{"result"}).? == .null);
    out = try s.send(
        \\{"jsonrpc":"2.0","id":6,"method":"textDocument/formatting","params":{"textDocument":{"uri":"x"}}}
    );
    try t.expectEqual(@as(i64, -32600), int(out[0], &.{ "error", "code" }));
    try t.expect(!s.server.exit);
    _ = try s.send(
        \\{"jsonrpc":"2.0","method":"exit"}
    );
    try t.expect(s.server.exit and s.server.shutdown);
}

test "Compile errors are published as diagnostics." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    // The document does not have to exist on disk. Columns are UTF-16 code units: `한글` is two of them.
    try s.open(main_uri, 1, "x := '한글' + nope\n");
    var out = try s.flush();
    try t.expect(!s.server.hasPending());
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqualStrings("textDocument/publishDiagnostics", str(out[0], &.{"method"}));
    try t.expectEqualStrings(main_uri, str(out[0], &.{ "params", "uri" }));
    try t.expectEqual(@as(i64, 1), int(out[0], &.{ "params", "version" }));
    var diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 1), diags.len);
    try t.expectEqualStrings("Undeclared variable `nope`.", str(diags[0], &.{"message"}));
    try t.expectEqualStrings("cyber", str(diags[0], &.{"source"}));
    try t.expectEqual(@as(i64, 1), int(diags[0], &.{"severity"}));
    try expectRange(get(diags[0], &.{"range"}).?, 0, 12, 0, 16);
    try t.expect(get(diags[0], &.{"relatedInformation"}) == null);

    // Nothing changed, nothing to check.
    out = try s.flush();
    try t.expectEqual(@as(usize, 0), out.len);

    // A context note is related information. The range of the error covers the declaration.
    try s.change(main_uri, 2, "type A:\n  a int\n\ntype A:\n  b int\n");
    out = try s.flush();
    diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 1), diags.len);
    try expectRange(get(diags[0], &.{"range"}).?, 3, 0, 4, 7);
    var related = items(diags[0], &.{"relatedInformation"});
    try t.expectEqual(@as(usize, 1), related.len);
    try t.expectEqualStrings("First declared at:", str(related[0], &.{"message"}));
    try t.expectEqualStrings(main_uri, str(related[0], &.{ "location", "uri" }));
    try expectRange(get(related[0], &.{ "location", "range" }).?, 0, 0, 1, 7);

    // The call that expanded a template has no message of its own.
    try s.change(main_uri, 3, "type Foo[T Any]:\n  a T.nope\n\nfn main():\n  f := Foo[int]{a: 1}\n");
    out = try s.flush();
    diags = items(out[0], &.{ "params", "diagnostics" });
    try expectRange(get(diags[0], &.{"range"}).?, 1, 6, 1, 10);
    related = items(diags[0], &.{"relatedInformation"});
    try t.expectEqualStrings("Template expanded here.", str(related[0], &.{"message"}));
    try expectRange(get(related[0], &.{ "location", "range" }).?, 4, 7, 4, 15);

    // A syntax error, and then a source without errors: the diagnostics are replaced by an empty list.
    try s.change(main_uri, 4, "a := 1\nb := a +\n");
    out = try s.flush();
    diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqualStrings("Expected an operand on the right.", str(diags[0], &.{"message"}));
    try expectRange(get(diags[0], &.{"range"}).?, 2, 0, 2, 0);

    try s.change(main_uri, 5, "use os\na := os.args().len()\nprint(a)\n");
    out = try s.flush();
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqual(@as(i64, 5), int(out[0], &.{ "params", "version" }));
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);

    // Several changes before the pause are one check, of the last text.
    try s.change(main_uri, 6, "print(a)\n");
    try s.change(main_uri, 7, "print(b)\n");
    out = try s.flush();
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqual(@as(i64, 7), int(out[0], &.{ "params", "version" }));
    try t.expectEqualStrings("Undeclared variable `b`.", str(items(out[0], &.{ "params", "diagnostics" })[0], &.{"message"}));

    // Closing the document takes its diagnostics away.
    out = try s.send("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didClose\",\"params\":{\"textDocument\":{\"uri\":\"" ++ main_uri ++ "\"}}}");
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqualStrings(main_uri, str(out[0], &.{ "params", "uri" }));
    try t.expect(get(out[0], &.{ "params", "version" }) == null);
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);
    try t.expect(!s.server.hasPending());
}

test "Error sets are checked again on each change." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    // A typo in the name compared with an error of a set, a union and an `E!T`.
    const head =
        \\type FsError error:
        \\    case NotFound
        \\type ParseError error:
        \\    case Syntax
        \\type LoadError = FsError || ParseError
        \\fn read(p str) -> LoadError!str:
        \\    return p
        \\
    ;
    const src = head ++
        \\_ = read('a') !else |err|:
        \\    if err == error.NotFoud:
        \\        pass
        \\    panic('x')
        \\
    ;
    try s.open(main_uri, 1, src);
    var out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 1), diags.len);
    try t.expect(std.mem.startsWith(u8, str(diags[0], &.{"message"}), "`error.NotFoud` is not in the error set `LoadError`"));

    // The same sets in the next check, and the outline lists them.
    try s.change(main_uri, 2, head ++ "print(read('a') !else 'b')\n");
    out = try s.flush();
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);
    const reply = try s.request("textDocument/documentSymbol", main_uri);
    try t.expect(items(reply, &.{"result"}).len >= 3);
    const hover = try s.requestAt("textDocument/hover", main_uri, 5, 3);
    try t.expectEqualStrings("```cyber\nfn read(p str) -> LoadError!str\n```", str(hover, &.{ "result", "contents", "value" }));
}

test "A document that the compiler used to abort on is a diagnostic." {
    // F-112: this document ended the server process.
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    try s.open(main_uri, 1, "#print('hello')\nprint(1)\n");
    var out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 1), diags.len);
    // The error is inside `core`, which has no document. The diagnostic is at the call in the document.
    try t.expectEqualStrings("In `core`: `type.info` does not support the type `EvalStr`.", str(diags[0], &.{"message"}));
    try expectRange(get(diags[0], &.{"range"}).?, 0, 1, 0, 15);
    for (items(diags[0], &.{"relatedInformation"})) |info| {
        try t.expectEqualStrings(main_uri, str(info, &.{ "location", "uri" }));
    }
    try t.expectEqual(@as(usize, 1), out.len);

    // The server goes on.
    try s.change(main_uri, 2, "print(1)\n");
    out = try s.flush();
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);
}

test "Every body with an error gets a diagnostic." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    try s.open(main_uri, 1,
        \\fn a() -> int:
        \\    return nope1
        \\
        \\fn b() -> int:
        \\    return nope2
        \\
        \\print(a() + nope3)
        \\
    );
    var out = try s.flush();
    try t.expectEqual(@as(usize, 1), out.len);
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 3), diags.len);
    try t.expectEqualStrings("Undeclared variable `nope3`.", str(diags[0], &.{"message"}));
    try expectRange(get(diags[0], &.{"range"}).?, 6, 12, 6, 17);
    try t.expectEqualStrings("Undeclared variable `nope1`.", str(diags[1], &.{"message"}));
    try expectRange(get(diags[1], &.{"range"}).?, 1, 11, 1, 16);
    try t.expectEqualStrings("Undeclared variable `nope2`.", str(diags[2], &.{"message"}));
    try expectRange(get(diags[2], &.{"range"}).?, 4, 11, 4, 16);

    // Fixing one of them leaves the others.
    try s.change(main_uri, 2,
        \\fn a() -> int:
        \\    return 1
        \\
        \\fn b() -> int:
        \\    return nope2
        \\
        \\print(a())
        \\
    );
    out = try s.flush();
    try t.expectEqual(@as(usize, 1), items(out[0], &.{ "params", "diagnostics" }).len);
}

test "A declaration that fails does not make its names undeclared." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    // The names of `x, y := ...` are not reported after the error in its value, like those of `x := ...`.
    try s.open(main_uri, 1,
        \\fn a() -> int:
        \\    x, y := nope1, 2
        \\    return x + y
        \\
        \\fn b() -> int:
        \\    z := nope2
        \\    return z
        \\
    );
    const out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 2), diags.len);
    try t.expectEqualStrings("Undeclared variable `nope1`.", str(diags[0], &.{"message"}));
    try t.expectEqualStrings("Undeclared variable `nope2`.", str(diags[1], &.{"message"}));
}

test "Every syntax error gets a diagnostic." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    // A source with a syntax error is not checked further, so `nope` gets no diagnostic.
    try s.open(main_uri, 1,
        \\fn a() -> int:
        \\    x := )
        \\    return nope
        \\
        \\fn b(:
        \\    pass
        \\
        \\y := 1 + ]
        \\
    );
    var out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 3), diags.len);
    try expectRange(get(diags[0], &.{"range"}).?, 1, 9, 1, 10);
    try t.expectEqual(@as(i64, 4), get(diags[1], &.{ "range", "start", "line" }).?.integer);
    try t.expectEqual(@as(i64, 7), get(diags[2], &.{ "range", "start", "line" }).?.integer);

    // A line of only spaces does not lend its indent to the line after it: `fn foo` starts a statement.
    try s.change(main_uri, 2, "x := )\n    \nfn foo():\n    y := )\n\nz := 1\n");
    out = try s.flush();
    const blank = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 2), blank.len);
    try t.expectEqual(@as(i64, 0), get(blank[0], &.{ "range", "start", "line" }).?.integer);
    try t.expectEqual(@as(i64, 3), get(blank[1], &.{ "range", "start", "line" }).?.integer);

    // Tokens after a statement, or a line indented deeper, do not end the body: the errors after them are found (N-157).
    try s.change(main_uri, 3,
        \\fn f(x int) -> int:
        \\    if x > 1:
        \\        z := x 1
        \\        y := )
        \\    z := x 1
        \\    return )
        \\
        \\fn g():
        \\    a := 1
        \\      b := 2
        \\    c := )
        \\
    );
    out = try s.flush();
    const rest = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 6), rest.len);
    for (rest, [_]i64{ 2, 3, 4, 5, 9, 10 }) |d, line| {
        try t.expectEqual(line, get(d, &.{ "range", "start", "line" }).?.integer);
    }

    // An `else` after the body with the error, and errors before it in the same function, which are not reported twice.
    try s.change(main_uri, 4,
        \\fn f(x int) -> int:
        \\    a := )
        \\    if x > 1:
        \\        z := x 1
        \\    else:
        \\        y := )
        \\    foo(1,
        \\
        \\fn g():
        \\    z := 1 1
        \\    y := )
        \\
    );
    out = try s.flush();
    const again = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 6), again.len);
    for (again, [_]i64{ 1, 3, 5, 8, 9, 10 }) |d, line| {
        try t.expectEqual(line, get(d, &.{ "range", "start", "line" }).?.integer);
    }

    // What is around a body can take the tokens after it: a list, a multiple assignment, the cases of a `switch`.
    try s.change(main_uri, 5,
        \\fn ap(n int, f fn(int) -> int) -> int:
        \\    return f(n)
        \\fn m():
        \\    print(ap(2, fn(x int) -> int:
        \\        y := x
        \\        return y + 1))
        \\    print(ap(2, fn(x int) -> int:
        \\        return x + 1
        \\            ))
        \\    r := ap('x%{1}'.len(), fn(x int) -> int:
        \\        return x + r2())
        \\    print(r)
        \\fn r2() -> int:
        \\    return 1
        \\fn o() -> ?int:
        \\    return 5
        \\fn k(x int) -> int:
        \\    for 0..2 |i|:
        \\        a, b := o() ?else:
        \\            continue, 2
        \\        print(a + b)
        \\    switch x:
        \\        case 1:
        \\          return 1
        \\        case 2:
        \\       return 2
        \\        else:
        \\       return 3
        \\m()
        \\print(k(2))
        \\
    );
    out = try s.flush();
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);

    // Fixing them brings the errors of the checks after parsing.
    try s.change(main_uri, 7,
        \\fn a() -> int:
        \\    return nope
        \\
    );
    out = try s.flush();
    const after = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 1), after.len);
    try t.expectEqualStrings("Undeclared variable `nope`.", str(after[0], &.{"message"}));
}

test "Positions are bytes for a client that offers utf-8." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[\"utf-8\",\"utf-16\"]");

    try s.open(main_uri, 1, "x := '한글' + nope\n");
    const out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try expectRange(get(diags[0], &.{"range"}).?, 0, 16, 0, 20);
}

test "Formatting returns one edit for the whole document." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    const src = "-- 한글\nfn add(a int,b int)->int:\n  return a+b";
    try s.open(main_uri, 1, src);
    var reply = try s.request("textDocument/formatting", main_uri);
    const edits = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 1), edits.len);
    // The end of the last line, in UTF-16 code units.
    try expectRange(get(edits[0], &.{"range"}).?, 0, 0, 2, 12);
    const formatted = "-- 한글\nfn add(a int, b int) -> int:\n    return a + b\n";
    try t.expectEqualStrings(formatted, str(edits[0], &.{"newText"}));

    // A formatted document has no edits.
    try s.change(main_uri, 2, formatted);
    reply = try s.request("textDocument/formatting", main_uri);
    try t.expectEqual(@as(usize, 0), items(reply, &.{"result"}).len);

    // A document with a syntax error is not touched.
    try s.change(main_uri, 3, "fn add(a int:\n");
    reply = try s.request("textDocument/formatting", main_uri);
    try t.expect(get(reply, &.{"result"}).? == .null);

    // Range formatting changes the lines of the range only. A range that ends at the start of a line leaves it out.
    try s.change(main_uri, 4, "fn add(a int,b int)->int:\n  return a+b\nprint(add(1,2))\n");
    reply = try s.requestWith("textDocument/rangeFormatting", main_uri, 0, 0, ",\"range\":{\"start\":{\"line\":1,\"character\":0},\"end\":{\"line\":2,\"character\":0}}");
    var range_edits = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 1), range_edits.len);
    try expectRange(get(range_edits[0], &.{"range"}).?, 1, 0, 1, 12);
    try t.expectEqualStrings("    return a + b", str(range_edits[0], &.{"newText"}));
    reply = try s.requestWith("textDocument/rangeFormatting", main_uri, 0, 0, ",\"range\":{\"start\":{\"line\":0,\"character\":3},\"end\":{\"line\":2,\"character\":4}}");
    range_edits = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 3), range_edits.len);
    try t.expectEqualStrings("print(add(1, 2))", str(range_edits[2], &.{"newText"}));

    // The blank lines at the end go, as with `formatting`: one line break is left after the last line.
    try s.change(main_uri, 5, "x=1\n\n\n");
    reply = try s.request("textDocument/formatting", main_uri);
    try t.expectEqualStrings("x = 1\n", str(items(reply, &.{"result"})[0], &.{"newText"}));
    reply = try s.requestWith("textDocument/rangeFormatting", main_uri, 0, 0, ",\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":3,\"character\":0}}");
    range_edits = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 3), range_edits.len);
    try expectRange(get(range_edits[0], &.{"range"}).?, 0, 0, 0, 3);
    try t.expectEqualStrings("x = 1", str(range_edits[0], &.{"newText"}));
    try expectRange(get(range_edits[1], &.{"range"}).?, 1, 0, 2, 0);
    try t.expectEqualStrings("", str(range_edits[1], &.{"newText"}));
    try expectRange(get(range_edits[2], &.{"range"}).?, 2, 0, 3, 0);
    try t.expectEqualStrings("", str(range_edits[2], &.{"newText"}));

    // A last line without a line break gets one, as with `formatting`.
    try s.change(main_uri, 6, "x=1\ny=2");
    reply = try s.requestWith("textDocument/rangeFormatting", main_uri, 0, 0, ",\"range\":{\"start\":{\"line\":1,\"character\":0},\"end\":{\"line\":1,\"character\":3}}");
    range_edits = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 1), range_edits.len);
    try expectRange(get(range_edits[0], &.{"range"}).?, 1, 0, 1, 3);
    try t.expectEqualStrings("y = 2\n", str(range_edits[0], &.{"newText"}));
}

test "The outline and the folding ranges of a document." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    try s.open(main_uri, 1,
        \\type Vec2:
        \\    x float
        \\    y float
        \\
        \\fn (&Vec2) sum() -> float:
        \\    return self.x + self.y
        \\
        \\fn add(a int, b int) -> int: -- 한글
        \\    return a + b
        \\
    );
    var reply = try s.request("textDocument/documentSymbol", main_uri);
    const syms = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 3), syms.len);
    try t.expectEqualStrings("Vec2", str(syms[0], &.{"name"}));
    try t.expectEqual(@as(i64, 23), int(syms[0], &.{"kind"}));
    try expectRange(get(syms[0], &.{"range"}).?, 0, 0, 2, 11);
    try expectRange(get(syms[0], &.{"selectionRange"}).?, 0, 5, 0, 9);
    const fields = items(syms[0], &.{"children"});
    try t.expectEqual(@as(usize, 2), fields.len);
    try t.expectEqualStrings("y", str(fields[1], &.{"name"}));
    try t.expectEqual(@as(i64, 8), int(fields[1], &.{"kind"}));
    try t.expectEqualStrings("Vec2.sum", str(syms[1], &.{"name"}));
    try t.expectEqual(@as(i64, 6), int(syms[1], &.{"kind"}));
    try t.expectEqualStrings("add", str(syms[2], &.{"name"}));
    try t.expectEqual(@as(i64, 12), int(syms[2], &.{"kind"}));
    try expectRange(get(syms[2], &.{"range"}).?, 7, 0, 8, 16);
    try expectRange(get(syms[2], &.{"selectionRange"}).?, 7, 3, 7, 6);

    reply = try s.request("textDocument/foldingRange", main_uri);
    const folds = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 3), folds.len);
    try t.expectEqual(@as(i64, 0), int(folds[0], &.{"startLine"}));
    try t.expectEqual(@as(i64, 2), int(folds[0], &.{"endLine"}));
    try t.expectEqual(@as(i64, 7), int(folds[2], &.{"startLine"}));
    try t.expectEqual(@as(i64, 8), int(folds[2], &.{"endLine"}));

    // A declaration that does not parse is left out of the outline. Folding does not need the parser.
    try s.change(main_uri, 2, "fn add(a int:\n    return a\n");
    reply = try s.request("textDocument/documentSymbol", main_uri);
    try t.expectEqual(@as(usize, 0), items(reply, &.{"result"}).len);
    reply = try s.request("textDocument/foldingRange", main_uri);
    try t.expectEqual(@as(usize, 1), items(reply, &.{"result"}).len);
}

test "Hover describes a name and go to definition finds its declaration." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "b.cy", .data = "-- 한글\nfn twice(a int) -> int:\n    return a * 2\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));
    const b_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "b.cy", .{dir}));

    try s.open(a_uri, 1,
        \\use b './b.cy'
        \\
        \\fn add(a int, b_ int) -> int:
        \\    return a + b_
        \\
        \\n := add(1, 2)
        \\print('한글' + str(add(n, 2)))
        \\print(b.twice(n))
        \\print(n + nope)
        \\
    );
    // The request comes before the pause in which the document is checked: the server compiles for it.
    var reply = try s.requestAt("textDocument/hover", a_uri, 5, 0);
    try t.expectEqualStrings("markdown", str(reply, &.{ "result", "contents", "kind" }));
    try t.expectEqualStrings("```cyber\nn int\n```", str(reply, &.{ "result", "contents", "value" }));
    try expectRange(get(reply, &.{ "result", "range" }).?, 5, 0, 5, 1);

    // Columns are UTF-16 code units: the two Korean characters before `add` are two of them.
    reply = try s.requestAt("textDocument/hover", a_uri, 6, 18);
    try t.expectEqualStrings("```cyber\nfn add(a int, b_ int) -> int\n```", str(reply, &.{ "result", "contents", "value" }));
    try expectRange(get(reply, &.{ "result", "range" }).?, 6, 17, 6, 20);

    // A function of this document, a local, and a function of a module on disk.
    reply = try s.requestAt("textDocument/definition", a_uri, 6, 18);
    try t.expectEqualStrings(a_uri, str(reply, &.{ "result", "uri" }));
    try expectRange(get(reply, &.{ "result", "range" }).?, 2, 0, 3, 17);

    reply = try s.requestAt("textDocument/definition", a_uri, 7, 14);
    try t.expectEqualStrings(a_uri, str(reply, &.{ "result", "uri" }));
    try expectRange(get(reply, &.{ "result", "range" }).?, 5, 0, 5, 1);

    reply = try s.requestAt("textDocument/hover", a_uri, 7, 9);
    try t.expectEqualStrings("```cyber\nfn twice(a int) -> int\n```", str(reply, &.{ "result", "contents", "value" }));
    reply = try s.requestAt("textDocument/definition", a_uri, 7, 9);
    try t.expectEqualStrings(b_uri, str(reply, &.{ "result", "uri" }));
    try expectRange(get(reply, &.{ "result", "range" }).?, 1, 0, 2, 16);

    // A function of a standard module is described, but there is no document to go to.
    reply = try s.requestAt("textDocument/hover", a_uri, 7, 1);
    try t.expectEqualStrings("```cyber\nfn print(x %T)\n```", str(reply, &.{ "result", "contents", "value" }));
    reply = try s.requestAt("textDocument/definition", a_uri, 7, 1);
    try t.expect(get(reply, &.{"result"}).? == .null);

    // Nothing at a keyword, and nothing at the name that does not resolve. The rest of the line still answers.
    reply = try s.requestAt("textDocument/hover", a_uri, 2, 0);
    try t.expect(get(reply, &.{"result"}).? == .null);
    reply = try s.requestAt("textDocument/hover", a_uri, 8, 11);
    try t.expect(get(reply, &.{"result"}).? == .null);
    reply = try s.requestAt("textDocument/hover", a_uri, 8, 6);
    try t.expectEqualStrings("```cyber\nn int\n```", str(reply, &.{ "result", "contents", "value" }));

    // The diagnostics are still published after the pause, and a request after a change sees the new text.
    var out = try s.flush();
    try t.expectEqualStrings("Undeclared variable `nope`.", str(items(out[0], &.{ "params", "diagnostics" })[0], &.{"message"}));
    try s.change(a_uri, 2, "x := 1.5\nprint(x)\n");
    reply = try s.requestAt("textDocument/hover", a_uri, 1, 6);
    try t.expectEqualStrings("```cyber\nx float\n```", str(reply, &.{ "result", "contents", "value" }));
    out = try s.flush();
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);

    // A position is required.
    const bad = try s.request("textDocument/hover", a_uri);
    try t.expectEqual(@as(i64, -32602), int(bad, &.{ "error", "code" }));
}

test "Hover and go to definition at the element of a for loop that changes elements in place." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    // The parser rewrites `|&&x|` into a loop over the indexes. The names keep the positions of the source.
    try s.open(main_uri, 1,
        \\fn main():
        \\    xs := {1, 2, 3}
        \\    for xs |&&x|:
        \\        x.* += 1
        \\    print(xs[0])
        \\
    );
    var reply = try s.requestAt("textDocument/hover", main_uri, 2, 14);
    try t.expectEqualStrings("```cyber\nx &&int\n```", str(reply, &.{ "result", "contents", "value" }));
    try expectRange(get(reply, &.{ "result", "range" }).?, 2, 14, 2, 15);
    reply = try s.requestAt("textDocument/hover", main_uri, 3, 8);
    try t.expectEqualStrings("```cyber\nx &&int\n```", str(reply, &.{ "result", "contents", "value" }));
    reply = try s.requestAt("textDocument/definition", main_uri, 3, 8);
    try expectRange(get(reply, &.{ "result", "range" }).?, 2, 14, 2, 15);
    reply = try s.requestAt("textDocument/hover", main_uri, 2, 8);
    try t.expectEqualStrings("```cyber\nxs []int\n```", str(reply, &.{ "result", "contents", "value" }));

    // The highlights are the names of the source, without the ones that the rewrite adds.
    reply = try s.requestAt("textDocument/documentHighlight", main_uri, 3, 8);
    var locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 2), locs.len);
    try expectRange(get(locs[0], &.{"range"}).?, 2, 14, 2, 15);
    try expectRange(get(locs[1], &.{"range"}).?, 3, 8, 3, 9);
    reply = try s.requestAt("textDocument/documentHighlight", main_uri, 1, 4);
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 3), locs.len);
    try expectRange(get(locs[0], &.{"range"}).?, 1, 4, 1, 6);
    try expectRange(get(locs[1], &.{"range"}).?, 2, 8, 2, 10);
    try expectRange(get(locs[2], &.{"range"}).?, 4, 10, 4, 12);

    reply = try s.requestWith("textDocument/rename", main_uri, 3, 8, ",\"newName\":\"e\"");
    const edits = items(reply, &.{ "result", "changes", main_uri });
    try t.expectEqual(@as(usize, 2), edits.len);
    try expectRange(get(edits[0], &.{"range"}).?, 2, 14, 2, 15);
    try expectRange(get(edits[1], &.{"range"}).?, 3, 8, 3, 9);

    const out = try s.flush();
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);
}

test "References, highlights and the rename of a local." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    try s.open(main_uri, 1,
        \\fn add(a int, b int) -> int:
        \\    total := a + b
        \\    return total + a
        \\
        \\print('한글' + str(add(1, 2)))
        \\print(add(3, 4))
        \\
    );

    // The calls and the name in the declaration, asked at a call.
    var reply = try s.requestWith("textDocument/references", main_uri, 5, 7, ",\"context\":{\"includeDeclaration\":true}");
    var locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 3), locs.len);
    try t.expectEqualStrings(main_uri, str(locs[0], &.{"uri"}));
    try expectRange(get(locs[0], &.{"range"}).?, 0, 3, 0, 6);
    // After two Korean characters: UTF-16 code units.
    try expectRange(get(locs[1], &.{"range"}).?, 4, 17, 4, 20);
    try expectRange(get(locs[2], &.{"range"}).?, 5, 6, 5, 9);

    // Without the declaration.
    reply = try s.requestWith("textDocument/references", main_uri, 5, 7, ",\"context\":{\"includeDeclaration\":false}");
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 2), locs.len);
    try expectRange(get(locs[0], &.{"range"}).?, 4, 17, 4, 20);

    // The highlights of a parameter: the declaration and two uses.
    reply = try s.requestAt("textDocument/documentHighlight", main_uri, 1, 13);
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 3), locs.len);
    try expectRange(get(locs[0], &.{"range"}).?, 0, 7, 0, 8);
    try expectRange(get(locs[1], &.{"range"}).?, 1, 13, 1, 14);
    try expectRange(get(locs[2], &.{"range"}).?, 2, 19, 2, 20);
    // A literal has no highlights.
    reply = try s.requestAt("textDocument/documentHighlight", main_uri, 5, 10);
    try t.expectEqual(@as(usize, 0), items(reply, &.{"result"}).len);

    // A local can be renamed. The edits are all in this document.
    reply = try s.requestAt("textDocument/prepareRename", main_uri, 2, 12);
    try expectRange(get(reply, &.{"result"}).?, 2, 11, 2, 16);
    reply = try s.requestWith("textDocument/rename", main_uri, 2, 12, ",\"newName\":\"sum_\"");
    const edits = items(reply, &.{ "result", "changes", main_uri });
    try t.expectEqual(@as(usize, 2), edits.len);
    try expectRange(get(edits[0], &.{"range"}).?, 1, 4, 1, 9);
    try expectRange(get(edits[1], &.{"range"}).?, 2, 11, 2, 16);
    try t.expectEqualStrings("sum_", str(edits[1], &.{"newText"}));

    // A function of the document: its declaration and its calls.
    reply = try s.requestAt("textDocument/prepareRename", main_uri, 5, 7);
    try expectRange(get(reply, &.{"result"}).?, 5, 6, 5, 9);
    reply = try s.requestWith("textDocument/rename", main_uri, 5, 7, ",\"newName\":\"plus\"");
    const fn_edits = items(reply, &.{ "result", "changes", main_uri });
    try t.expectEqual(@as(usize, 3), fn_edits.len);
    try expectRange(get(fn_edits[0], &.{"range"}).?, 0, 3, 0, 6);
    try expectRange(get(fn_edits[1], &.{"range"}).?, 4, 17, 4, 20);
    try expectRange(get(fn_edits[2], &.{"range"}).?, 5, 6, 5, 9);

    // A function of a standard module is not renamed.
    reply = try s.requestAt("textDocument/prepareRename", main_uri, 5, 1);
    try t.expectEqual(@as(i64, -32803), int(reply, &.{ "error", "code" }));
    reply = try s.requestWith("textDocument/rename", main_uri, 5, 1, ",\"newName\":\"show\"");
    try t.expectEqualStrings("`print` is declared in the standard module `core`, which cannot be changed.", str(reply, &.{ "error", "message" }));
    // A literal has nothing to rename.
    reply = try s.requestAt("textDocument/prepareRename", main_uri, 5, 10);
    try t.expect(get(reply, &.{"result"}).? == .null);

    // A new name has to be an identifier, and there has to be something to rename.
    reply = try s.requestWith("textDocument/rename", main_uri, 2, 12, ",\"newName\":\"my total\"");
    try t.expectEqualStrings("The new name is not an identifier.", str(reply, &.{ "error", "message" }));
    reply = try s.requestWith("textDocument/rename", main_uri, 3, 0, ",\"newName\":\"x\"");
    try t.expectEqualStrings("There is nothing to rename here.", str(reply, &.{ "error", "message" }));
    reply = try s.requestAt("textDocument/rename", main_uri, 2, 12);
    try t.expectEqual(@as(i64, -32602), int(reply, &.{ "error", "code" }));
}

fn findItem(list: []Value, label: []const u8) ?Value {
    for (list) |item| {
        if (std.mem.eql(u8, str(item, &.{"label"}), label)) return item;
    }
    return null;
}

test "Completion lists members and names for source that is being typed." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    const head =
        \\use math
        \\
        \\type Vec2:
        \\    x float
        \\    y float
        \\
        \\fn (&Vec2) scale(by float) -> Vec2:
        \\    return Vec2{x: self.x * by, y: self.y * by}
        \\
        \\fn add(first int, second int) -> int:
        \\    total := first + second
        \\    return total
        \\
        \\v := Vec2{x: 1.0, y: 2.0}
        \\
    ;
    const S = struct {
        /// Opens `head` plus `last` as the document and asks for completions at the end of `last`.
        fn complete(session: *Session, version: i64, comptime last: []const u8) ![]Value {
            try session.change(main_uri, version, head ++ last);
            const line: u32 = @intCast(std.mem.count(u8, head ++ last, "\n"));
            const col: u32 = @intCast(last.len - (if (std.mem.findScalarLast(u8, last, '\n')) |nl| nl + 1 else 0));
            const reply = try session.requestAt("textDocument/completion", main_uri, line, col);
            try t.expect(!get(reply, &.{ "result", "isIncomplete" }).?.bool);
            return items(reply, &.{ "result", "items" });
        }
    };
    try s.open(main_uri, 1, head);

    // The members of a value, while the line ends in the `.`: the document does not parse as it is.
    var list = try S.complete(&s, 2, "w := v.");
    try t.expectEqualStrings("x float", str(findItem(list, "x").?, &.{"detail"}));
    try t.expectEqual(@as(i64, 5), int(findItem(list, "x").?, &.{"kind"}));
    try t.expectEqualStrings("fn (&Vec2) scale(by float) -> Vec2", str(findItem(list, "scale").?, &.{"detail"}));
    try t.expectEqual(@as(i64, 2), int(findItem(list, "scale").?, &.{"kind"}));
    try t.expect(findItem(list, "add") == null);

    // With a part of the member typed, the whole list is still sent: the client filters.
    list = try S.complete(&s, 3, "w := v.sc");
    try t.expect(findItem(list, "scale") != null);
    try t.expect(findItem(list, "x") != null);

    // Inside a call that is not closed, and after a call.
    list = try S.complete(&s, 4, "print(add(1, 2) + v.");
    try t.expect(findItem(list, "y") != null);
    list = try S.complete(&s, 5, "w := v.scale(2.0).");
    try t.expect(findItem(list, "scale") != null);

    // In the header of a block, which never parses without its body.
    list = try S.complete(&s, 6, "if v.");
    try t.expect(findItem(list, "x") != null);

    // A module and a type.
    list = try S.complete(&s, 7, "w := math.");
    try t.expectEqualStrings("fn sqrt(a float) -> float", str(findItem(list, "sqrt").?, &.{"detail"}));
    try t.expectEqual(@as(i64, 3), int(findItem(list, "sqrt").?, &.{"kind"}));
    try t.expect(findItem(list, "x") == null);

    // The names in scope: locals of the main block, declarations, the module and builtins.
    list = try S.complete(&s, 8, "w := ");
    try t.expectEqualStrings("v Vec2", str(findItem(list, "v").?, &.{"detail"}));
    try t.expectEqual(@as(i64, 6), int(findItem(list, "v").?, &.{"kind"}));
    try t.expectEqualStrings("fn add(first int, second int) -> int", str(findItem(list, "add").?, &.{"detail"}));
    try t.expectEqual(@as(i64, 22), int(findItem(list, "Vec2").?, &.{"kind"}));
    try t.expectEqual(@as(i64, 9), int(findItem(list, "math").?, &.{"kind"}));
    try t.expect(findItem(list, "print") != null);
    try t.expect(findItem(list, "total") == null);
    try t.expect(findItem(list, "cy_lsp_placeholder_") == null);
    list = try S.complete(&s, 9, "print(ad");
    try t.expect(findItem(list, "add") != null);

    // Inside a function: its parameters and locals.
    list = try S.complete(&s, 10, "fn more(count int) -> int:\n    step := 2\n    return ");
    try t.expectEqualStrings("count int", str(findItem(list, "count").?, &.{"detail"}));
    try t.expectEqualStrings("step int", str(findItem(list, "step").?, &.{"detail"}));
    try t.expect(findItem(list, "v") == null);
    try t.expect(findItem(list, "add") != null);

    // Nothing after a number. The reply is an empty list.
    list = try S.complete(&s, 11, "w := 12");
    try t.expectEqual(@as(usize, 0), list.len);

    // The patched source is not the document: the diagnostics are those of the text as it is. It compiles,
    // and only the unused names (`math`, `v`, `w`) are warned about.
    const out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 3), diags.len);
    for (diags) |diag| try t.expectEqual(@as(i64, 2), int(diag, &.{"severity"}));

    // A chain continued on a deeper line: the receiver is on a line before, past a blank line, a comment line
    // and the comment at the end of its line.
    list = try S.complete(&s, 12, "w := v   -- the vector\n\n    -- next\n    .");
    try t.expect(findItem(list, "scale") != null);
    try t.expect(findItem(list, "x") != null);
    list = try S.complete(&s, 13, "w := v\n    .scale(2.0)\n    .sc");
    try t.expect(findItem(list, "y") != null);
}

test "Completion orders the names by what the place takes." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    const head =
        \\use math
        \\
        \\type Shade:
        \\    name str
        \\
        \\fn paint(shade Shade) -> str:
        \\    return shade.name
        \\
        \\fn prefix() -> str:
        \\    return ''
        \\
        \\price := 1
        \\s := 'abc'
        \\print(s)
        \\
    ;
    const S = struct {
        fn complete(session: *Session, version: i64, comptime last: []const u8) ![]Value {
            const src = head ++ last;
            try session.change(main_uri, version, src);
            const line: u32 = @intCast(std.mem.count(u8, src, "\n"));
            const col: u32 = @intCast(src.len - std.mem.findScalarLast(u8, src, '\n').? - 1);
            const reply = try session.requestAt("textDocument/completion", main_uri, line, col);
            return items(reply, &.{ "result", "items" });
        }

        /// Checks that the client would list `names` in this order.
        fn expectOrder(list: []Value, comptime names: []const []const u8) !void {
            for (names[0 .. names.len - 1], names[1..]) |name, next| {
                const a = str(findItem(list, name) orelse return error.NotListed, &.{"sortText"});
                const b = str(findItem(list, next) orelse return error.NotListed, &.{"sortText"});
                try t.expectEqual(a.len, b.len);
                if (std.mem.order(u8, a, b) != .lt) {
                    std.debug.print("{s} ({s}) is not before {s} ({s})\n", .{ name, a, next, b });
                    return error.WrongOrder;
                }
            }
        }
    };
    try s.open(main_uri, 1, head);

    // The type of a parameter: a common builtin, the type of the source, a builtin that no script uses, no type.
    var list = try S.complete(&s, 2, "fn foo(s s");
    try S.expectOrder(list, &.{ "str", "Shade", "ScopeState", "paint" });
    // An operand: a local, what the source declares, a builtin.
    list = try S.complete(&s, 3, "x := p");
    try S.expectOrder(list, &.{ "price", "prefix", "print" });
    // A statement: `print` is the usual one. A local before a function of the source.
    list = try S.complete(&s, 4, "p");
    try S.expectOrder(list, &.{ "print", "price", "prefix" });
    // A member.
    list = try S.complete(&s, 5, "x := s.l");
    try S.expectOrder(list, &.{ "len", "lines", "last_index" });

    // A value has the methods of its type, the type has the functions without a receiver.
    try t.expect(findItem(list, "from_utf8") == null);
    list = try S.complete(&s, 6, "x := str.f");
    try t.expect(findItem(list, "from_utf8") != null);

    // Where a type is taken, the types of a module are before its functions.
    list = try S.complete(&s, 14, "use time\nfn wait(d time.D");
    try S.expectOrder(list, &.{ "Duration", "date" });
    // The type of a receiver.
    list = try S.complete(&s, 15, "fn (sink S");
    try S.expectOrder(list, &.{ "Shade", "print" });

    // A case of a C union is read from the value.
    list = try S.complete(&s, 7, "type U cunion:\n    case whole int\n    case part float\n\nu := U.whole(1)\nx := u.p");
    try t.expect(findItem(list, "part") != null);
    // The end of a range is a name in scope.
    list = try S.complete(&s, 8, "x := s[0..p");
    try t.expect(findItem(list, "price") != null);
    // `use` in a type names a type.
    list = try S.complete(&s, 9, "type Title(use s");
    try S.expectOrder(list, &.{ "str", "Shade", "print" });

    // After `use`, the standard modules and nothing else.
    list = try S.complete(&s, 10, "use r");
    try t.expect(findItem(list, "regex") != null);
    try t.expectEqual(@as(i64, 9), int(findItem(list, "regex").?, &.{"kind"}));
    try t.expect(findItem(list, "print") == null);

    // Nothing in a comment and in a string, but in the `%{...}` of one.
    list = try S.complete(&s, 11, "-- s.l");
    try t.expectEqual(@as(usize, 0), list.len);
    list = try S.complete(&s, 12, "x := 'pri");
    try t.expectEqual(@as(usize, 0), list.len);
    list = try S.complete(&s, 13, "x := '%{pri");
    try t.expect(findItem(list, "price") != null);
}

test "Completion lists the members of embedded types." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    const src =
        \\type Base:
        \\    a int
        \\
        \\fn (&Base) twice() -> int:
        \\    return self.a * 2
        \\
        \\type Mid:
        \\    k int
        \\    b use Base
        \\
        \\type H:
        \\    m use Mid
        \\
        \\h := H{m: Mid{k: 1, b: Base{a: 2}}}
        \\w := h.
    ;
    try s.open(main_uri, 1, src);
    const line: u32 = @intCast(std.mem.count(u8, src, "\n"));
    const reply = try s.requestAt("textDocument/completion", main_uri, line, 7);
    const list = items(reply, &.{ "result", "items" });
    // Its own member, then those of `Mid` and of `Base` that `Mid` embeds.
    try t.expect(findItem(list, "m") != null);
    try t.expect(findItem(list, "k") != null);
    try t.expect(findItem(list, "b") != null);
    try t.expect(findItem(list, "a") != null);
    try t.expectEqualStrings("fn (&Base) twice() -> int", str(findItem(list, "twice").?, &.{"detail"}));
}

test "Completion lists the methods of a template instance." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    const src =
        \\type Box[T Any]:
        \\    val T
        \\
        \\fn (&Box[]) fetch() -> T:
        \\    return self.val
        \\
        \\type H:
        \\    b use Box[int]
        \\
        \\h := H{b: Box[int]{val: 1}}
        \\xs := []int{1}
        \\w := xs.
    ;
    try s.open(main_uri, 1, src);
    const line: u32 = @intCast(std.mem.count(u8, src, "\n"));
    // The methods are declared in the template's module, `Slice` for `[]int`.
    var list = items(try s.requestAt("textDocument/completion", main_uri, line, 8), &.{ "result", "items" });
    try t.expect(findItem(list, "append") != null);
    try t.expect(findItem(list, "len") != null);
    try t.expect(findItem(list, "T") == null);

    // Through an embedded instance.
    try s.change(main_uri, 2, src[0 .. src.len - "xs.".len] ++ "h.");
    list = items(try s.requestAt("textDocument/completion", main_uri, line, 7), &.{ "result", "items" });
    try t.expectEqualStrings("fn (&Box[]) fetch() -> T", str(findItem(list, "fetch").?, &.{"detail"}));
    try t.expectEqual(@as(i64, 2), int(findItem(list, "fetch").?, &.{"kind"}));
    try t.expect(findItem(list, "val") != null);
}

test "Signature help shows the function that is being called." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    const head =
        \\type Vec2:
        \\    x float
        \\
        \\fn (&Vec2) scale(by float, times int) -> float:
        \\    return self.x * by
        \\
        \\fn add(first int, second int) -> int:
        \\    return first + second
        \\
        \\v := Vec2{x: 1.0}
        \\
    ;
    const S = struct {
        fn help(session: *Session, version: i64, comptime last: []const u8) !Value {
            try session.change(main_uri, version, head ++ last);
            const line: u32 = @intCast(std.mem.count(u8, head, "\n"));
            return session.requestAt("textDocument/signatureHelp", main_uri, line, @intCast(last.len));
        }
    };
    try s.open(main_uri, 1, head);

    // Right after the bracket, and after a comma: neither parses as it is.
    var reply = try S.help(&s, 2, "n := add(");
    var sigs = items(reply, &.{ "result", "signatures" });
    try t.expectEqual(@as(usize, 1), sigs.len);
    try t.expectEqualStrings("fn add(first int, second int) -> int", str(sigs[0], &.{"label"}));
    var sig_params = items(sigs[0], &.{"parameters"});
    try t.expectEqual(@as(usize, 2), sig_params.len);
    try t.expectEqualStrings("first int", str(sig_params[0], &.{"label"}));
    try t.expectEqualStrings("second int", str(sig_params[1], &.{"label"}));
    try t.expectEqual(@as(i64, 0), int(reply, &.{ "result", "activeParameter" }));

    reply = try S.help(&s, 3, "n := add(1, ");
    try t.expectEqual(@as(i64, 1), int(reply, &.{ "result", "activeParameter" }));
    try t.expectEqualStrings("fn add(first int, second int) -> int", str(items(reply, &.{ "result", "signatures" })[0], &.{"label"}));

    // A call that is complete, with the cursor in its second argument.
    reply = try S.help(&s, 4, "n := add(1, 2");
    try t.expectEqual(@as(i64, 1), int(reply, &.{ "result", "activeParameter" }));

    // A method: the receiver is not one of the arguments.
    reply = try S.help(&s, 5, "f := v.scale(2.0, ");
    sigs = items(reply, &.{ "result", "signatures" });
    try t.expectEqualStrings("fn (&Vec2) scale(by float, times int) -> float", str(sigs[0], &.{"label"}));
    sig_params = items(sigs[0], &.{"parameters"});
    try t.expectEqual(@as(usize, 2), sig_params.len);
    try t.expectEqualStrings("times int", str(sig_params[1], &.{"label"}));
    try t.expectEqual(@as(i64, 1), int(reply, &.{ "result", "activeParameter" }));

    // The strings before the cursor hold brackets and commas, and the call has to be closed to compile.
    reply = try S.help(&s, 5, "n := add('a, b', ')', ");
    try t.expectEqual(@as(i64, 2), int(reply, &.{ "result", "activeParameter" }));
    reply = try S.help(&s, 5, "n := add('%{v.x}', ");
    try t.expectEqual(@as(i64, 1), int(reply, &.{ "result", "activeParameter" }));

    // The inner call of a nested one.
    reply = try S.help(&s, 6, "n := add(1, add(");
    try t.expectEqual(@as(i64, 0), int(reply, &.{ "result", "activeParameter" }));

    // Not in a call, and a call of something that is not a function of a source.
    reply = try S.help(&s, 7, "n := 1 + ");
    try t.expect(get(reply, &.{"result"}).? == .null);
    reply = try S.help(&s, 8, "n := nope(");
    try t.expect(get(reply, &.{"result"}).? == .null);
}

test "Workspace symbols and references across the sources of the workspace." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "lib.cy", .data = "type Point:\n    x int\n\nfn twice(a int) -> int:\n    return a * 2\n\nfn unused() -> int:\n    return twice(1)\n" });
    try tmp.dir.writeFile(t.io, .{ .sub_path = "other.cy", .data = "use lib './lib.cy'\n\nfn twice_more(a int) -> int:\n    return lib.twice(lib.twice(a))\n" });
    // A source that has the word but declares another function of that name, and a source that does not compile.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "own.cy", .data = "fn twice(a int) -> int:\n    return a + a\nprint(twice(2))\n" });
    try tmp.dir.writeFile(t.io, .{ .sub_path = "broken.cy", .data = "fn twice(a int -> int:\n" });
    // A module that declares a function and does not use it itself.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "util.cy", .data = "fn helper(a int) -> int:\n    return a + 1\n" });
    try tmp.dir.writeFile(t.io, .{ .sub_path = "use_util.cy", .data = "use util './util.cy'\nprint(util.helper(1))\n" });
    try tmp.dir.createDirPath(t.io, "sub");
    try tmp.dir.writeFile(t.io, .{ .sub_path = "sub/deep.cy", .data = "use lib '../lib.cy'\nprint(lib.twice(3))\n" });
    try tmp.dir.createDirPath(t.io, ".hidden");
    try tmp.dir.writeFile(t.io, .{ .sub_path = ".hidden/skipped.cy", .data = "fn twice_hidden() -> int:\n    return 1\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const uriOf = struct {
        fn f(a: std.mem.Allocator, d: []const u8, comptime rel: []const u8) ![]u8 {
            return lsp.pathToUri(a, try std.fmt.allocPrint(a, "{s}" ++ sep ++ rel, .{d}));
        }
    }.f;
    const root_uri = try lsp.pathToUri(arena, dir);
    const a_uri = try uriOf(arena, dir, "a.cy");
    const lib_uri = try uriOf(arena, dir, "lib.cy");
    const other_uri = try uriOf(arena, dir, "other.cy");
    const deep_uri = try uriOf(arena, dir, "sub" ++ sep ++ "deep.cy");

    _ = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":0,"method":"initialize","params":{{"capabilities":{{}},
        \\"workspaceFolders":[{{"uri":"{s}","name":"ws"}}]}}}}
    , .{root_uri}));

    // `a.cy` only exists in the editor. It is part of the workspace like the files.
    try s.open(a_uri, 1, "use lib './lib.cy'\n\nfn local_fn() -> int:\n    return lib.twice(4)\n");

    // Symbols: the query matches letters in order, without regard to case. Hidden directories are skipped,
    // a source that does not parse has no symbols, and the locals of main blocks are left out.
    var out = try s.send(
        \\{"jsonrpc":"2.0","id":1,"method":"workspace/symbol","params":{"query":"twi"}}
    );
    var found = items(out[0], &.{"result"});
    var names: std.ArrayList([]const u8) = .empty;
    for (found) |sym| {
        try names.append(arena, try std.fmt.allocPrint(arena, "{s}@{s}", .{ str(sym, &.{"name"}), std.Io.Dir.path.basename(str(sym, &.{ "location", "uri" })) }));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.order(u8, x, y) == .lt;
        }
    }.lessThan);
    try t.expectEqual(@as(usize, 3), names.items.len);
    try t.expectEqualStrings("twice@lib.cy", names.items[0]);
    try t.expectEqualStrings("twice@own.cy", names.items[1]);
    try t.expectEqualStrings("twice_more@other.cy", names.items[2]);

    out = try s.send(
        \\{"jsonrpc":"2.0","id":2,"method":"workspace/symbol","params":{"query":"LOCAL"}}
    );
    found = items(out[0], &.{"result"});
    try t.expectEqual(@as(usize, 1), found.len);
    try t.expectEqualStrings("local_fn", str(found[0], &.{"name"}));
    try t.expectEqualStrings(a_uri, str(found[0], &.{ "location", "uri" }));
    try t.expectEqual(@as(i64, 12), int(found[0], &.{"kind"}));
    try expectRange(get(found[0], &.{ "location", "range" }).?, 2, 3, 2, 11);

    // A field has its type as the container.
    out = try s.send(
        \\{"jsonrpc":"2.0","id":3,"method":"workspace/symbol","params":{"query":"x"}}
    );
    found = items(out[0], &.{"result"});
    try t.expectEqual(@as(usize, 1), found.len);
    try t.expectEqualStrings("Point", str(found[0], &.{"containerName"}));

    // References of `lib.twice`, asked at a call in the open document: the call here, the declaration and
    // the call in `lib.cy`, the calls in the files that use the module. Not the `twice` of `own.cy`.
    var reply = try s.requestWith("textDocument/references", a_uri, 3, 16, ",\"context\":{\"includeDeclaration\":true}");
    var locs = items(reply, &.{"result"});
    var counts = std.StringHashMap(usize).init(arena);
    for (locs) |loc| {
        const entry = try counts.getOrPutValue(str(loc, &.{"uri"}), 0);
        entry.value_ptr.* += 1;
    }
    try t.expectEqual(@as(usize, 6), locs.len);
    try t.expectEqual(@as(usize, 1), counts.get(a_uri).?);
    try t.expectEqual(@as(usize, 2), counts.get(lib_uri).?);
    try t.expectEqual(@as(usize, 2), counts.get(other_uri).?);
    try t.expectEqual(@as(usize, 1), counts.get(deep_uri).?);
    try t.expectEqual(@as(usize, 4), counts.count());
    // The document that was asked comes first.
    try t.expectEqualStrings(a_uri, str(locs[0], &.{"uri"}));
    try expectRange(get(locs[0], &.{"range"}).?, 3, 15, 3, 20);
    for (locs) |loc| {
        if (!std.mem.eql(u8, str(loc, &.{"uri"}), lib_uri)) continue;
        // The name in the declaration, then the call in `unused`.
        try expectRange(get(loc, &.{"range"}).?, 3, 3, 3, 8);
        break;
    }

    // Without the declaration.
    reply = try s.requestWith("textDocument/references", a_uri, 3, 16, ",\"context\":{\"includeDeclaration\":false}");
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 5), locs.len);
    for (locs) |loc| {
        if (!std.mem.eql(u8, str(loc, &.{"uri"}), lib_uri)) continue;
        try expectRange(get(loc, &.{"range"}).?, 7, 11, 7, 16);
    }

    // A source that is open is searched as it is in the editor, not as it is on disk.
    try s.open(other_uri, 1, "use lib './lib.cy'\nprint(lib.twice(1))\n");
    reply = try s.requestWith("textDocument/references", a_uri, 3, 16, ",\"context\":{\"includeDeclaration\":false}");
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 4), locs.len);

    // Asked at the declaration itself, in the document that declares it.
    try s.open(lib_uri, 1, "type Point:\n    x int\n\nfn twice(a int) -> int:\n    return a * 2\n\nfn unused() -> int:\n    return twice(1)\n");
    reply = try s.requestWith("textDocument/references", lib_uri, 3, 5, ",\"context\":{\"includeDeclaration\":true}");
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 5), locs.len);
    try t.expectEqualStrings(lib_uri, str(locs[0], &.{"uri"}));
    try expectRange(get(locs[0], &.{"range"}).?, 3, 3, 3, 8);
    reply = try s.requestAt("textDocument/hover", lib_uri, 3, 5);
    try t.expectEqualStrings("```cyber\nfn twice(a int) -> int\n```", str(reply, &.{ "result", "contents", "value" }));

    // The declaration is found in a source that only declares the function.
    const use_util_uri = try uriOf(arena, dir, "use_util.cy");
    try s.open(use_util_uri, 1, "use util './util.cy'\nprint(util.helper(1))\n");
    reply = try s.requestWith("textDocument/references", use_util_uri, 1, 12, ",\"context\":{\"includeDeclaration\":true}");
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 2), locs.len);
    try t.expectEqualStrings(use_util_uri, str(locs[0], &.{"uri"}));
    try t.expectEqualStrings(try uriOf(arena, dir, "util.cy"), str(locs[1], &.{"uri"}));
    try expectRange(get(locs[1], &.{"range"}).?, 0, 3, 0, 9);
    reply = try s.requestWith("textDocument/references", use_util_uri, 1, 12, ",\"context\":{\"includeDeclaration\":false}");
    try t.expectEqual(@as(usize, 1), items(reply, &.{"result"}).len);

    // A parameter stays in its document. The requests do not disturb the diagnostics that follow.
    reply = try s.requestWith("textDocument/references", lib_uri, 4, 11, ",\"context\":{\"includeDeclaration\":true}");
    try t.expectEqual(@as(usize, 2), items(reply, &.{"result"}).len);
    out = try s.flush();
    for (out) |msg| {
        try t.expectEqual(@as(usize, 0), items(msg, &.{ "params", "diagnostics" }).len);
    }
}

test "Rename of a declaration across the sources of the workspace." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    // The declaration is on the first line: the start of the source is also where the module `lib` is.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "lib.cy", .data = "fn twice(a int) -> int:\n    return a * 2\n\nfn quad(a int) -> int:\n    return twice(twice(a))\n" });
    // Another function of the same name, and the name in a comment and a string.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "own.cy", .data = "-- twice\nfn twice(a int) -> int:\n    return a + a\nprint('twice' + str(twice(2)))\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const root_uri = try lsp.pathToUri(arena, dir);
    const lib_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "lib.cy", .{dir}));
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));
    _ = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":0,"method":"initialize","params":{{"capabilities":{{}},
        \\"workspaceFolders":[{{"uri":"{s}","name":"ws"}}]}}}}
    , .{root_uri}));
    try s.open(a_uri, 1, "use lib './lib.cy'\nprint(lib.twice(4))\n");

    // The calls here and in `lib.cy` and the declaration. Not the module name, not `own.cy`.
    var reply = try s.requestAt("textDocument/prepareRename", a_uri, 1, 11);
    try expectRange(get(reply, &.{"result"}).?, 1, 10, 1, 15);
    reply = try s.requestWith("textDocument/rename", a_uri, 1, 11, ",\"newName\":\"double\"");
    const changes = get(reply, &.{ "result", "changes" }).?.object;
    try t.expectEqual(@as(usize, 2), changes.count());
    const here = items(reply, &.{ "result", "changes", a_uri });
    try t.expectEqual(@as(usize, 1), here.len);
    try expectRange(get(here[0], &.{"range"}).?, 1, 10, 1, 15);
    const there = items(reply, &.{ "result", "changes", lib_uri });
    try t.expectEqual(@as(usize, 3), there.len);
    try expectRange(get(there[0], &.{"range"}).?, 0, 3, 0, 8);
    try expectRange(get(there[1], &.{"range"}).?, 4, 11, 4, 16);
    try expectRange(get(there[2], &.{"range"}).?, 4, 17, 4, 22);
    try t.expectEqualStrings("double", str(there[0], &.{"newText"}));

    // The module name is not renamed.
    reply = try s.requestWith("textDocument/rename", a_uri, 1, 7, ",\"newName\":\"m\"");
    try t.expectEqualStrings("`lib` names a module. Rename it in its `use` and where it is used by hand.", str(reply, &.{ "error", "message" }));

    // A source with a compile error could use it after the error.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "broken.cy", .data = "use lib './lib.cy'\nprint(nope)\nprint(lib.twice(1))\n" });
    reply = try s.requestWith("textDocument/rename", a_uri, 1, 11, ",\"newName\":\"double\"");
    try t.expectEqualStrings("`broken.cy` has a compile error, so not every use of `twice` in it is known. Fix it first.", str(reply, &.{ "error", "message" }));
    try tmp.dir.deleteFile(t.io, "broken.cy");

    // A template body without an instance is not resolved.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "gen.cy", .data = "use lib './lib.cy'\nfn gen[T Any](x T) -> int:\n    return lib.twice(1)\n" });
    reply = try s.requestWith("textDocument/rename", a_uri, 1, 11, ",\"newName\":\"double\"");
    try t.expectEqualStrings("`twice` is written at gen.cy:3 where the compiler did not resolve it (a branch of `#if` that was not taken, or a template that is not used), so it is not known what it names. Rename it by hand.", str(reply, &.{ "error", "message" }));
    try tmp.dir.deleteFile(t.io, "gen.cy");

    // A case of the same name in another source is resolved there.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "ops.cy", .data = "type Op enum:\n    case twice\n    case half\n\nprint(Op.twice)\n" });
    reply = try s.requestWith("textDocument/rename", a_uri, 1, 11, ",\"newName\":\"double\"");
    try t.expectEqual(@as(usize, 2), get(reply, &.{ "result", "changes" }).?.object.count());
    try tmp.dir.deleteFile(t.io, "ops.cy");

    // The new name is that of another function in the module of the declaration: `lib.cy` would declare `quad` twice.
    reply = try s.requestWith("textDocument/rename", a_uri, 1, 11, ",\"newName\":\"quad\"");
    try t.expectEqualStrings("Renaming `twice` to `quad` would change what a name refers to at lib.cy:1. Choose another name.", str(reply, &.{ "error", "message" }));

    // A keyword cannot be a name.
    reply = try s.requestWith("textDocument/rename", a_uri, 1, 11, ",\"newName\":\"return\"");
    try t.expectEqualStrings("`return` is a keyword.", str(reply, &.{ "error", "message" }));

    // The overloads are one symbol: the names in both declarations are renamed with the calls.
    const area_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "area.cy", .{dir}));
    try s.open(area_uri, 1, "fn area(w int, h int) -> int:\n    return w * h\n\nfn area(r float, n float) -> float:\n    return r * n\n\nprint(area(7, 3))\nprint(area(1.5, 2.5))\n");
    for ([_]u32{ 0, 3 }) |line| {
        reply = try s.requestWith("textDocument/rename", area_uri, line, 4, ",\"newName\":\"size\"");
        const edits = items(reply, &.{ "result", "changes", area_uri });
        try t.expectEqual(@as(usize, 4), edits.len);
        try expectRange(get(edits[0], &.{"range"}).?, 0, 3, 0, 7);
        try expectRange(get(edits[1], &.{"range"}).?, 3, 3, 3, 7);
        try expectRange(get(edits[2], &.{"range"}).?, 6, 6, 6, 10);
        try expectRange(get(edits[3], &.{"range"}).?, 7, 6, 7, 10);
    }
}

test "A rename that would change what a name refers to is refused." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1,
        \\fn add(a int, b int) -> int:
        \\    total := a + b
        \\    return total + a
        \\
        \\fn sub(a int, b int) -> int:
        \\    return a - b
        \\
        \\x := 1
        \\y := 2
        \\print(add(x, y) + sub(y, x))
        \\
    );

    // `total` renamed to `a` would meet the parameter `a`: `return a + a` would no longer add `total`.
    var reply = try s.requestWith("textDocument/rename", main_uri, 2, 12, ",\"newName\":\"a\"");
    try t.expectEqual(@as(i64, -32803), int(reply, &.{ "error", "code" }));
    try t.expectEqualStrings("Renaming `total` to `a` would change what a name refers to at main.cy:2. Choose another name.", str(reply, &.{ "error", "message" }));
    // The parameter `a` renamed to `b`: the two parameters would have one name.
    reply = try s.requestWith("textDocument/rename", main_uri, 0, 7, ",\"newName\":\"b\"");
    try t.expect(get(reply, &.{"error"}) != null);
    // A local of the main block renamed to the name of another local: the uses of `y` would refer to the renamed `x`.
    reply = try s.requestWith("textDocument/rename", main_uri, 7, 0, ",\"newName\":\"y\"");
    try t.expect(get(reply, &.{"error"}) != null);
    // A function renamed to the name of another function with the same parameters.
    reply = try s.requestWith("textDocument/rename", main_uri, 9, 7, ",\"newName\":\"sub\"");
    try t.expectEqualStrings("Renaming `add` to `sub` would change what a name refers to at main.cy:1. Choose another name.", str(reply, &.{ "error", "message" }));

    // A name that meets nothing is renamed as before.
    reply = try s.requestWith("textDocument/rename", main_uri, 2, 12, ",\"newName\":\"sum_\"");
    try t.expectEqual(@as(usize, 2), items(reply, &.{ "result", "changes", main_uri }).len);
    reply = try s.requestWith("textDocument/rename", main_uri, 7, 0, ",\"newName\":\"first\"");
    try t.expectEqual(@as(usize, 3), items(reply, &.{ "result", "changes", main_uri }).len);
    reply = try s.requestWith("textDocument/rename", main_uri, 9, 7, ",\"newName\":\"plus\"");
    try t.expectEqual(@as(usize, 2), items(reply, &.{ "result", "changes", main_uri }).len);

    // A clash that the compiler accepts: in the inner block `t := 10` shadows the outer `t`, so `return t + b`
    // would become `return t + t` with no diagnostic at all.
    try s.change(main_uri, 2,
        \\fn f(a int) -> int:
        \\    t := a * 2
        \\    if t > 3:
        \\        b := 10
        \\        return t + b
        \\    return t
        \\
        \\print(f(4))
        \\
    );
    reply = try s.requestWith("textDocument/rename", main_uri, 3, 8, ",\"newName\":\"t\"");
    try t.expectEqualStrings("Renaming `b` to `t` would change what a name refers to at main.cy:5. Choose another name.", str(reply, &.{ "error", "message" }));
    reply = try s.requestWith("textDocument/rename", main_uri, 3, 8, ",\"newName\":\"extra\"");
    try t.expectEqual(@as(usize, 2), items(reply, &.{ "result", "changes", main_uri }).len);
    try s.change(main_uri, 3,
        \\fn add(a int, b int) -> int:
        \\    total := a + b
        \\    return total + a
        \\
        \\print(add(1, 2))
        \\
    );

    // The check compiles other text: the document's own requests still see the document.
    reply = try s.requestAt("textDocument/hover", main_uri, 2, 12);
    try t.expect(std.mem.indexOf(u8, str(reply, &.{ "result", "contents", "value" }), "total") != null);
}

test "Rename leaves the names of an alias as they are." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "lib.cy", .data = "fn twice(n int) -> int:\n    return n * 2\n\ntype Foo:\n    n int\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const root_uri = try lsp.pathToUri(arena, dir);
    const lib_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "lib.cy", .{dir}));
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));
    _ = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":0,"method":"initialize","params":{{"capabilities":{{}},
        \\"workspaceFolders":[{{"uri":"{s}","name":"ws"}}]}}}}
    , .{root_uri}));
    try s.open(a_uri, 1, "use lib './lib.cy'\nuse tw = lib.twice\ntype Alias = lib.Foo\nprint(tw(2))\nprint(lib.twice(3))\na := Alias{n: 1}\nb := lib.Foo{n: 2}\nprint(a.n + b.n)\n");
    // `twice` at its call: the name in the alias declaration and the call are renamed. `tw(2)` keeps its name.
    var reply = try s.requestWith("textDocument/rename", a_uri, 4, 11, ",\"newName\":\"double\"");
    var here = items(reply, &.{ "result", "changes", a_uri });
    try t.expectEqual(@as(usize, 2), here.len);
    try expectRange(get(here[0], &.{"range"}).?, 1, 13, 1, 18);
    try expectRange(get(here[1], &.{"range"}).?, 4, 10, 4, 15);
    var there = items(reply, &.{ "result", "changes", lib_uri });
    try t.expectEqual(@as(usize, 1), there.len);
    try expectRange(get(there[0], &.{"range"}).?, 0, 3, 0, 8);

    // `Foo` at `lib.Foo{n: 2}`: `Alias{n: 1}` keeps its name.
    reply = try s.requestWith("textDocument/rename", a_uri, 6, 9, ",\"newName\":\"Bar\"");
    here = items(reply, &.{ "result", "changes", a_uri });
    try t.expectEqual(@as(usize, 2), here.len);
    try expectRange(get(here[0], &.{"range"}).?, 2, 17, 2, 20);
    try expectRange(get(here[1], &.{"range"}).?, 6, 9, 6, 12);
    there = items(reply, &.{ "result", "changes", lib_uri });
    try t.expectEqual(@as(usize, 1), there.len);
    try expectRange(get(there[0], &.{"range"}).?, 3, 5, 3, 8);

    // An alias is not renamed, at a use or at its declaration: its uses are recorded as uses of its target.
    // `prepareRename` says so before the client asks for a name.
    const refusals = [_]struct { line: u32, char: u32, msg: []const u8 }{
        .{ .line = 3, .char = 6, .msg = "`tw` is an alias of `fn twice(n int) -> int`. Rename it in its declaration and where it is used by hand." },
        .{ .line = 5, .char = 5, .msg = "`Alias` is an alias of `type Foo`. Rename it in its declaration and where it is used by hand." },
        .{ .line = 2, .char = 5, .msg = "`Alias` is a type alias, whose uses are not told apart from those of its target. Rename it in its declaration and where it is used by hand." },
    };
    for (refusals) |r| {
        reply = try s.requestAt("textDocument/prepareRename", a_uri, r.line, r.char);
        try t.expectEqualStrings(r.msg, str(reply, &.{ "error", "message" }));
        reply = try s.requestWith("textDocument/rename", a_uri, r.line, r.char, ",\"newName\":\"zz\"");
        try t.expectEqualStrings(r.msg, str(reply, &.{ "error", "message" }));
    }
}

test "Call hierarchy: the callers and the callees of a function across the workspace." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "lib.cy", .data = "fn twice(a int) -> int:\n    return a * 2\n\nfn quad(a int) -> int:\n    return twice(twice(a))\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const root_uri = try lsp.pathToUri(arena, dir);
    const lib_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "lib.cy", .{dir}));
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));
    const init_reply = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":0,"method":"initialize","params":{{"capabilities":{{}},
        \\"workspaceFolders":[{{"uri":"{s}","name":"ws"}}]}}}}
    , .{root_uri}));
    try t.expect(get(init_reply[0], &.{ "result", "capabilities", "callHierarchyProvider" }).?.bool);
    try s.open(a_uri, 1, "use lib './lib.cy'\n\nfn run() -> int:\n    return lib.quad(1) + lib.twice(2)\n\nprint(lib.twice(4))\n");

    // At a call: the function in `lib.cy`.
    var reply = try s.requestAt("textDocument/prepareCallHierarchy", a_uri, 5, 11);
    const twice_item = items(reply, &.{"result"})[0];
    try t.expectEqualStrings("twice", str(twice_item, &.{"name"}));
    try t.expectEqual(@as(i64, 12), int(twice_item, &.{"kind"}));
    try t.expectEqualStrings(lib_uri, str(twice_item, &.{"uri"}));
    try expectRange(get(twice_item, &.{"selectionRange"}).?, 0, 3, 0, 8);

    // Not a function.
    reply = try s.requestAt("textDocument/prepareCallHierarchy", a_uri, 0, 5);
    try t.expect(get(reply, &.{"result"}).? == .null);
    // A function of a standard module.
    reply = try s.requestAt("textDocument/prepareCallHierarchy", a_uri, 5, 1);
    try t.expect(get(reply, &.{"result"}).? == .null);

    const item_json = try std.json.Stringify.valueAlloc(arena, twice_item, .{});
    const out = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":3,"method":"callHierarchy/incomingCalls","params":{{"item":{s}}}}}
    , .{item_json}));
    // `run` and the top level of `a.cy`, `quad` in `lib.cy`.
    const incoming = items(out[0], &.{"result"});
    try t.expectEqual(@as(usize, 3), incoming.len);
    try t.expectEqualStrings("run", str(incoming[0], &.{ "from", "name" }));
    try t.expectEqual(@as(usize, 1), items(incoming[0], &.{"fromRanges"}).len);
    try expectRange(items(incoming[0], &.{"fromRanges"})[0], 3, 29, 3, 34);
    try t.expectEqualStrings("a.cy", str(incoming[1], &.{ "from", "name" }));
    try t.expectEqual(@as(i64, 1), int(incoming[1], &.{ "from", "kind" }));
    try expectRange(items(incoming[1], &.{"fromRanges"})[0], 5, 10, 5, 15);
    try t.expectEqualStrings("quad", str(incoming[2], &.{ "from", "name" }));
    try t.expectEqualStrings(lib_uri, str(incoming[2], &.{ "from", "uri" }));
    try t.expectEqual(@as(usize, 2), items(incoming[2], &.{"fromRanges"}).len);

    // The callees of `run`.
    var calls = try outgoingCalls(&s, get(incoming[0], &.{"from"}).?);
    try t.expectEqual(@as(usize, 2), calls.len);
    try t.expectEqualStrings("quad", str(calls[0], &.{ "to", "name" }));
    try t.expectEqualStrings(lib_uri, str(calls[0], &.{ "to", "uri" }));
    try expectRange(items(calls[0], &.{"fromRanges"})[0], 3, 15, 3, 19);
    try t.expectEqualStrings("twice", str(calls[1], &.{ "to", "name" }));
    // Those of the top level leave out `run` and the standard `print`.
    calls = try outgoingCalls(&s, get(incoming[1], &.{"from"}).?);
    try t.expectEqual(@as(usize, 1), calls.len);
    try t.expectEqualStrings("twice", str(calls[0], &.{ "to", "name" }));
    // `quad` calls one function twice.
    calls = try outgoingCalls(&s, get(incoming[2], &.{"from"}).?);
    try t.expectEqual(@as(usize, 1), calls.len);
    try t.expectEqual(@as(usize, 2), items(calls[0], &.{"fromRanges"}).len);
}

fn outgoingCalls(s: *Session, item: Value) ![]Value {
    const arena = s.arena.allocator();
    const json = try std.json.Stringify.valueAlloc(arena, item, .{});
    const out = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":4,"method":"callHierarchy/outgoingCalls","params":{{"item":{s}}}}}
    , .{json}));
    return items(out[0], &.{"result"});
}

const SemanticToken = struct {
    line: i64,
    char: i64,
    len: i64,
    type: i64,
    modifiers: i64,
};

/// The tokens of a `semanticTokens/full` reply with absolute positions.
fn decodeTokens(arena: std.mem.Allocator, reply: Value) ![]SemanticToken {
    const data = items(reply, &.{ "result", "data" });
    try t.expectEqual(@as(usize, 0), data.len % 5);
    const out = try arena.alloc(SemanticToken, data.len / 5);
    var line: i64 = 0;
    var char: i64 = 0;
    for (out, 0..) |*token, i| {
        const d = data[i * 5 ..][0..5];
        if (d[0].integer != 0) char = 0;
        line += d[0].integer;
        char += d[1].integer;
        token.* = .{ .line = line, .char = char, .len = d[2].integer, .type = d[3].integer, .modifiers = d[4].integer };
    }
    return out;
}

fn tokenAt(tokens: []SemanticToken, line: i64, char: i64) ?SemanticToken {
    for (tokens) |token| {
        if (token.line == line and token.char == char) return token;
    }
    return null;
}

test "Semantic tokens name what the compiler resolved." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();

    try s.open(main_uri, 1,
        \\use math
        \\
        \\type Vec2:
        \\    x float
        \\
        \\fn (&Vec2) len() -> float:
        \\    return math.sqrt(self.x)
        \\
        \\const limit = 10
        \\
        \\v := Vec2{x: 1.0}
        \\print('한글' + str(v.len() + float(limit)))
        \\
    );
    var reply = try s.request("textDocument/semanticTokens/full", main_uri);
    var tokens = try decodeTokens(arena, reply);
    // The legend: namespace 0, type 1, enumMember 2, function 3, method 4, property 5, variable 6. Modifier 1 is readonly.
    const expected = [_]SemanticToken{
        .{ .line = 6, .char = 11, .len = 4, .type = 0, .modifiers = 0 }, // math
        .{ .line = 6, .char = 16, .len = 4, .type = 3, .modifiers = 0 }, // sqrt
        .{ .line = 6, .char = 21, .len = 4, .type = 6, .modifiers = 0 }, // self
        .{ .line = 6, .char = 26, .len = 1, .type = 5, .modifiers = 0 }, // x
        .{ .line = 10, .char = 0, .len = 1, .type = 6, .modifiers = 0 }, // v
        .{ .line = 10, .char = 5, .len = 4, .type = 1, .modifiers = 0 }, // Vec2
        .{ .line = 11, .char = 0, .len = 5, .type = 3, .modifiers = 0 }, // print
        // After two Korean characters: UTF-16 code units.
        .{ .line = 11, .char = 17, .len = 1, .type = 6, .modifiers = 0 }, // v
        .{ .line = 11, .char = 19, .len = 3, .type = 4, .modifiers = 0 }, // len
        .{ .line = 11, .char = 27, .len = 5, .type = 1, .modifiers = 0 }, // float
        .{ .line = 11, .char = 33, .len = 5, .type = 6, .modifiers = 1 }, // limit
    };
    for (expected) |exp| {
        const token = tokenAt(tokens, exp.line, exp.char) orelse {
            std.debug.print("no token at {}:{}\n", .{ exp.line, exp.char });
            return error.TestExpectedEqual;
        };
        try t.expectEqual(exp, token);
    }
    // Sorted, no overlaps, and nothing for keywords and literals.
    for (tokens[1..], 0..) |token, i| {
        const prev = tokens[i];
        try t.expect(token.line > prev.line or (token.line == prev.line and token.char >= prev.char + prev.len));
    }
    try t.expect(tokenAt(tokens, 0, 0) == null);
    try t.expect(tokenAt(tokens, 10, 14) == null);

    // A name after the first error of its body was not reached and has no token. The names before it have one.
    try s.change(main_uri, 2, "a := 1\nb := a + nope\nc := a\n");
    reply = try s.request("textDocument/semanticTokens/full", main_uri);
    tokens = try decodeTokens(arena, reply);
    try t.expect(tokenAt(tokens, 0, 0) != null);
    try t.expect(tokenAt(tokens, 1, 5) != null);
    try t.expect(tokenAt(tokens, 2, 5) == null);

    // A document that does not parse has none.
    try s.change(main_uri, 3, "a := (1\n");
    reply = try s.request("textDocument/semanticTokens/full", main_uri);
    try t.expectEqual(@as(usize, 0), items(reply, &.{ "result", "data" }).len);
}

test "Messages that are not well formed do not crash the server or get a stray reply." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    // An id is a number or a string. Anything else is not echoed back.
    var nested: std.ArrayList(u8) = .empty;
    defer nested.deinit(t.allocator);
    try nested.appendSlice(t.allocator, "{\"jsonrpc\":\"2.0\",\"id\":");
    try nested.appendNTimes(t.allocator, '[', 300);
    try nested.appendNTimes(t.allocator, ']', 300);
    try nested.appendSlice(t.allocator, ",\"method\":\"textDocument/hover\",\"params\":{}}");
    var out = try s.send(nested.items);
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqual(@as(i64, -32600), int(out[0], &.{ "error", "code" }));
    try t.expect(get(out[0], &.{"id"}).? == .null);
    out = try s.send(
        \\{"jsonrpc":"2.0","id":{"a":1},"method":"shutdown"}
    );
    try t.expectEqual(@as(i64, -32600), int(out[0], &.{ "error", "code" }));
    try t.expect(!s.server.shutdown);

    // A request without an id has nobody to reply to.
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"textDocument/hover","params":{"textDocument":{"uri":"x"},"position":{"line":0,"character":0}}}
    );
    try t.expectEqual(@as(usize, 0), out.len);
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"workspace/symbol","params":{"query":""}}
    );
    try t.expectEqual(@as(usize, 0), out.len);

    // A document cannot take the place of a standard module by calling itself `core`.
    try s.open("core", 1, "x := nope\n");
    out = try s.flush();
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqualStrings("core", str(out[0], &.{ "params", "uri" }));
    try t.expectEqualStrings("Undeclared variable `nope`.", str(items(out[0], &.{ "params", "diagnostics" })[0], &.{"message"}));
    try s.open(main_uri, 1, "print(1)\n");
    out = try s.flush();
    for (out) |msg| {
        if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), main_uri)) {
            try t.expectEqual(@as(usize, 0), items(msg, &.{ "params", "diagnostics" }).len);
        }
    }

    // Two uris for one path are one document: the later one replaces the earlier one, whose diagnostics are cleared.
    const other_uri = "file:///cyber-lsp-test/main%2Ecy";
    out = try s.openReplacing(other_uri, 1, "print(nope)\n");
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqualStrings(main_uri, str(out[0], &.{ "params", "uri" }));
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);
    try t.expect(s.server.docs.get(main_uri) == null);
    try t.expect(s.server.docs.get(other_uri) != null);
    try t.expectEqual(@as(u32, 2), s.server.docs.count());
}

test "Half-typed source never crashes the server." {
    // Every prefix of a source is what the server sees while the source is typed (final review, 2026-11-13:
    // `fn f(a` and `return ,` crashed the parser).
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    const src =
        \\use math
        \\
        \\type Vec2:
        \\    x float
        \\    -y float = 0.0
        \\
        \\fn (&Vec2) len() -> float:
        \\    return math.sqrt(self.x * self.x)
        \\
        \\type Color enum:
        \\    case red
        \\
        \\fn add[T Any](a T, b T) -> T:
        \\    if a == b:
        \\        return a
        \\    for 0..3 |i|:
        \\        print('%{i}')
        \\    return a + b
        \\
        \\v := Vec2{x: 1.0}
        \\f := fn(n int) => n + 1
        \\print(v.len() + float(add[int](1, f(2))))
        \\
    ;
    try s.open(main_uri, 0, "");
    _ = try s.flush();
    var version: i64 = 0;
    var i: usize = 1;
    while (i <= src.len) : (i += 1) {
        version += 1;
        try s.server.handle(try std.fmt.allocPrint(s.arena.allocator(),
            \\{{"jsonrpc":"2.0","method":"textDocument/didChange","params":{{"textDocument":{{"uri":"{s}","version":{}}},
            \\"contentChanges":[{{"text":{s}}}]}}}}
        , .{ main_uri, version, try std.json.Stringify.valueAlloc(s.arena.allocator(), src[0..i], .{}) }));
        // The outline parses every prefix. Compiling is slower: every sixth prefix and every end of a line.
        _ = try s.request("textDocument/documentSymbol", main_uri);
        if (i % 6 == 0 or src[i - 1] == '\n') {
            _ = try s.flush();
            const line: u32 = @intCast(std.mem.count(u8, src[0..i], "\n"));
            const col: u32 = @intCast(i - (if (std.mem.findScalarLast(u8, src[0..i], '\n')) |nl| nl + 1 else 0));
            // A completion compiles up to three patched copies.
            if (i % 12 == 0) _ = try s.requestAt("textDocument/completion", main_uri, line, col);
        }
    }
    // The whole source has no errors.
    const out = try s.flush();
    _ = out;
    const reply = try s.request("textDocument/documentSymbol", main_uri);
    try t.expectEqual(@as(usize, 6), items(reply, &.{"result"}).len);
}

test "Closing a module rechecks the documents that use it, and a link names the same document as its file." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(t.io, "real");
    try tmp.dir.writeFile(t.io, .{ .sub_path = "real/lib.cy", .data = "fn twice(a int) -> int:\n    return a * nope\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const main_real = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "real" ++ sep ++ "main.cy", .{dir}));
    const lib_real = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "real" ++ sep ++ "lib.cy", .{dir}));

    // The module on disk has an error. In the editor it is fixed.
    try s.open(main_real, 1, "use lib './lib.cy'\nprint(lib.twice(2))\n");
    try s.open(lib_real, 1, "fn twice(a int) -> int:\n    return a * 2\n");
    var out = try s.flush();
    for (out) |msg| {
        try t.expectEqual(@as(usize, 0), items(msg, &.{ "params", "diagnostics" }).len);
    }

    // Closing the module discards the editor's text. The document that uses it reads the file again.
    out = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","method":"textDocument/didClose","params":{{"textDocument":{{"uri":"{s}"}}}}}}
    , .{lib_real}));
    try t.expect(s.server.hasPending());
    out = try s.flush();
    var main_has_error = false;
    for (out) |msg| {
        if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), main_real)) {
            main_has_error = items(msg, &.{ "params", "diagnostics" }).len == 1;
        }
    }
    try t.expect(main_has_error);

    if (builtin.os.tag == .windows) return;
    // The same files through a symbolic link to their directory: the compiler resolves the module to the real
    // file, and the document opened through the link is that file.
    try tmp.dir.symLink(t.io, "real", "link", .{ .is_directory = true });
    const main_link = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "link" ++ sep ++ "main.cy", .{dir}));
    const lib_link = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "link" ++ sep ++ "lib.cy", .{dir}));
    try s.open(lib_link, 1, "fn twice(a int) -> int:\n    return a * 2\n");
    out = try s.flush();
    for (out) |msg| {
        try t.expectEqual(@as(usize, 0), items(msg, &.{ "params", "diagnostics" }).len);
    }
    // Go to definition answers with the uri that the editor knows the module by.
    const reply = try s.requestAt("textDocument/definition", main_real, 1, 11);
    try t.expectEqualStrings(lib_link, str(reply, &.{ "result", "uri" }));
    // Opening the main document through the link replaces the one opened by its real path.
    out = try s.openReplacing(main_link, 1, "use lib './lib.cy'\nprint(lib.twice(3))\n");
    try t.expectEqualStrings(main_real, str(out[0], &.{ "params", "uri" }));
    try t.expect(s.server.docs.get(main_real) == null);
    out = try s.flush();
    for (out) |msg| {
        try t.expectEqual(@as(usize, 0), items(msg, &.{ "params", "diagnostics" }).len);
    }
}

test "A module is read from the editor when it is open, otherwise from the disk." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "b.cy", .data = "fn twice(a int) -> int:\n  return a * nope\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));
    const b_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "b.cy", .{dir}));

    // `a.cy` only exists in the editor. The error is in the module on disk: the module gets the diagnostic and
    // the document one that points to it.
    try s.open(a_uri, 1, "use b './b.cy'\nprint(b.twice(2))\n");
    var out = try s.flush();
    try t.expectEqual(@as(usize, 2), out.len);
    try t.expectEqualStrings(a_uri, str(out[0], &.{ "params", "uri" }));
    var diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 1), diags.len);
    try t.expect(std.mem.endsWith(u8, str(diags[0], &.{"message"}), "b.cy`: Undeclared variable `nope`."));
    try expectRange(get(diags[0], &.{"range"}).?, 0, 0, 0, 0);
    const related = items(diags[0], &.{"relatedInformation"});
    try t.expectEqualStrings(b_uri, str(related[0], &.{ "location", "uri" }));
    try expectRange(get(related[0], &.{ "location", "range" }).?, 1, 13, 1, 17);
    try t.expectEqualStrings(b_uri, str(out[1], &.{ "params", "uri" }));
    try t.expect(get(out[1], &.{ "params", "version" }) == null);
    diags = items(out[1], &.{ "params", "diagnostics" });
    try t.expectEqualStrings("Undeclared variable `nope`.", str(diags[0], &.{"message"}));
    try expectRange(get(diags[0], &.{"range"}).?, 1, 13, 1, 17);

    // The module is opened and fixed in the editor, not on disk. Both documents are checked again, and each
    // gets its diagnostics from its own check.
    try s.open(b_uri, 1, "fn twice(a int) -> int:\n  return a * 2\n");
    out = try s.flush();
    var a_clean = false;
    var b_clean = false;
    for (out) |msg| {
        try t.expectEqual(@as(usize, 0), items(msg, &.{ "params", "diagnostics" }).len);
        if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), a_uri)) a_clean = true;
        if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), b_uri)) b_clean = true;
    }
    try t.expect(a_clean and b_clean);

    // An error in the open module shows in the module, and in the document as a pointer only.
    try s.change(b_uri, 2, "fn twice(a int) -> int:\n  return a * zip\n");
    out = try s.flush();
    try t.expectEqual(@as(usize, 2), out.len);
    for (out) |msg| {
        diags = items(msg, &.{ "params", "diagnostics" });
        try t.expectEqual(@as(usize, 1), diags.len);
        if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), b_uri)) {
            try t.expectEqual(@as(i64, 2), int(msg, &.{ "params", "version" }));
            try t.expectEqualStrings("Undeclared variable `zip`.", str(diags[0], &.{"message"}));
        } else {
            try t.expect(std.mem.endsWith(u8, str(diags[0], &.{"message"}), "b.cy`: Undeclared variable `zip`."));
        }
    }

    // A module that does not exist is an error of the `use`.
    try s.change(a_uri, 2, "use c './missing.cy'\n");
    out = try s.flush();
    for (out) |msg| {
        if (!std.mem.eql(u8, str(msg, &.{ "params", "uri" }), a_uri)) continue;
        diags = items(msg, &.{ "params", "diagnostics" });
        try t.expect(std.mem.endsWith(u8, str(diags[0], &.{"message"}), "does not exist."));
        // The range is the path of the `use`.
        try expectRange(get(diags[0], &.{"range"}).?, 0, 6, 0, 20);
    }
}

/// The number of diagnostics that the last message for `uri` in `out` published, or null without one.
fn lastDiagCount(out: []const Value, uri: []const u8) ?usize {
    var count: ?usize = null;
    for (out) |msg| {
        if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), uri)) count = items(msg, &.{ "params", "diagnostics" }).len;
    }
    return count;
}

test "Opening or closing a module with an error keeps its diagnostics." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "mod.cy", .data = "x := undefined_name\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const main_doc = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "main.cy", .{dir}));
    const mod_doc = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "mod.cy", .{dir}));
    const main_text = "use m 'mod.cy'\n";
    const mod_text = "x := undefined_name\n";
    const close_fmt =
        \\{{"jsonrpc":"2.0","method":"textDocument/didClose","params":{{"textDocument":{{"uri":"{s}"}}}}}}
    ;

    // The module gets its error from the check of the document that uses it.
    try s.open(main_doc, 1, main_text);
    var out = try s.flush();
    try t.expectEqual(@as(?usize, 1), lastDiagCount(out, main_doc));
    try t.expectEqual(@as(?usize, 1), lastDiagCount(out, mod_doc));

    // Once it is open, the module gets the error from its own check. The check of the document that comes after must
    // not clear it. The order of the checks in one flush is the order of a hash map, so here they go one by one.
    try s.open(mod_doc, 1, mod_text);
    s.server.docs.get(main_doc).?.dirty = false;
    out = try s.flush();
    try t.expectEqual(@as(?usize, 1), lastDiagCount(out, mod_doc));
    try t.expectEqual(@as(i64, 1), int(out[out.len - 1], &.{ "params", "version" }));
    s.server.docs.get(main_doc).?.dirty = true;
    out = try s.flush();
    try t.expectEqual(@as(?usize, 1), lastDiagCount(out, main_doc));
    try t.expectEqual(@as(?usize, null), lastDiagCount(out, mod_doc));

    // Closing the module clears its diagnostics, and the next check of the document gives the error back.
    out = try s.send(try std.fmt.allocPrint(arena, close_fmt, .{mod_doc}));
    try t.expectEqual(@as(?usize, 0), lastDiagCount(out, mod_doc));
    out = try s.flush();
    try t.expectEqual(@as(?usize, 1), lastDiagCount(out, main_doc));
    try t.expectEqual(@as(?usize, 1), lastDiagCount(out, mod_doc));

    // The module is opened again and the document is closed before a check: the document still names the
    // module from its last check, and its close leaves the open module alone.
    try s.open(mod_doc, 2, mod_text);
    out = try s.send(try std.fmt.allocPrint(arena, close_fmt, .{main_doc}));
    try t.expectEqual(@as(?usize, 0), lastDiagCount(out, main_doc));
    try t.expectEqual(@as(?usize, null), lastDiagCount(out, mod_doc));
    out = try s.flush();
    try t.expectEqual(@as(?usize, 1), lastDiagCount(out, mod_doc));
}

test "Hints of the compiler: unused names, scope exits, inlay hints, quick fixes and doc comments." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();

    try s.open(main_uri, 1,
        \\use math
        \\use os
        \\
        \\--| Doubles a number.
        \\fn twice(n int) -> int:
        \\    return n * 2
        \\
        \\fn step(n int):
        \\    suspend
        \\
        \\fn work() -> !int:
        \\    scope |s|:
        \\        s.start(step, {1})
        \\        return 1
        \\    return 0
        \\
        \\spare := twice(2)
        \\total := twice(1) + 1
        \\print(total)
        \\print(os.args().len())
        \\
    );
    var out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 3), diags.len);
    // A module that is never named: a warning that the client fades.
    try t.expectEqualStrings("The module `math` is never used.", str(diags[0], &.{"message"}));
    try t.expectEqual(@as(i64, 2), int(diags[0], &.{"severity"}));
    try t.expectEqualStrings("unused-use", str(diags[0], &.{"code"}));
    try t.expectEqual(@as(i64, 1), items(diags[0], &.{"tags"})[0].integer);
    try expectRange(get(diags[0], &.{"range"}).?, 0, 0, 0, 8);
    // `return` in the block waits for its fibers: information on the keyword.
    try t.expectEqual(@as(i64, 3), int(diags[1], &.{"severity"}));
    try t.expectEqualStrings("scope-exit", str(diags[1], &.{"code"}));
    try expectRange(get(diags[1], &.{"range"}).?, 13, 8, 13, 14);
    try t.expectEqualStrings("`spare` is never used. Prefix it with `_` to keep it.", str(diags[2], &.{"message"}));
    try expectRange(get(diags[2], &.{"range"}).?, 16, 0, 16, 5);

    // The quick fixes for the diagnostics that the client sends back.
    const diags_json = try std.json.Stringify.valueAlloc(arena, get(out[0], &.{ "params", "diagnostics" }).?, .{});
    var body = try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":10,"method":"textDocument/codeAction","params":{{"textDocument":{{"uri":"{s}"}},
        \\"range":{{"start":{{"line":0,"character":0}},"end":{{"line":0,"character":0}}}},"context":{{"diagnostics":{s}}}}}}}
    , .{ main_uri, diags_json });
    out = try s.send(body);
    var actions = items(out[0], &.{"result"});
    try t.expectEqual(@as(usize, 2), actions.len);
    try t.expectEqualStrings("Remove `use math`", str(actions[0], &.{"title"}));
    try t.expectEqualStrings("quickfix", str(actions[0], &.{"kind"}));
    var edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 0, 0, 1, 0);
    try t.expectEqualStrings("", str(edit, &.{"newText"}));
    try t.expectEqualStrings("Prefix `spare` with `_`", str(actions[1], &.{"title"}));
    edit = items(actions[1], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 16, 0, 16, 0);
    try t.expectEqualStrings("_", str(edit, &.{"newText"}));

    // Inlay hints: the parameter names of `s.start`, the inferred types, and the statement that waits.
    body = try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":11,"method":"textDocument/inlayHint","params":{{"textDocument":{{"uri":"{s}"}},
        \\"range":{{"start":{{"line":0,"character":0}},"end":{{"line":30,"character":0}}}}}}}}
    , .{main_uri});
    out = try s.send(body);
    const hints = items(out[0], &.{"result"});
    try t.expectEqual(@as(usize, 5), hints.len);
    try t.expectEqualStrings("func:", str(hints[0], &.{"label"}));
    try t.expectEqualStrings("args:", str(hints[1], &.{"label"}));
    try t.expectEqual(@as(i64, 12), int(hints[1], &.{ "position", "line" }));
    try t.expectEqual(@as(i64, 22), int(hints[1], &.{ "position", "character" }));
    try t.expectEqualStrings("waits for fibers", str(hints[2], &.{"label"}));
    try t.expectEqual(@as(i64, 13), int(hints[2], &.{ "position", "line" }));
    try t.expectEqual(@as(i64, 16), int(hints[2], &.{ "position", "character" }));
    try t.expectEqualStrings("int", str(hints[3], &.{"label"}));
    try t.expectEqual(@as(i64, 1), int(hints[3], &.{"kind"}));
    try t.expectEqual(@as(i64, 16), int(hints[3], &.{ "position", "line" }));
    try t.expectEqual(@as(i64, 5), int(hints[3], &.{ "position", "character" }));
    try t.expectEqual(@as(i64, 17), int(hints[4], &.{ "position", "line" }));

    // Hover shows the doc comment above the declaration.
    const hover = try s.requestAt("textDocument/hover", main_uri, 16, 10);
    try t.expectEqualStrings("```cyber\nfn twice(n int) -> int\n```\n\nDoubles a number.", str(hover, &.{ "result", "contents", "value" }));

    // A compile error that names the right name gets a fix that writes it.
    try s.change(main_uri, 2, "use math\nprint(math.isNaN(1.0))\n");
    out = try s.flush();
    const err_json = try std.json.Stringify.valueAlloc(arena, get(out[0], &.{ "params", "diagnostics" }).?, .{});
    body = try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":12,"method":"textDocument/codeAction","params":{{"textDocument":{{"uri":"{s}"}},
        \\"range":{{"start":{{"line":1,"character":0}},"end":{{"line":1,"character":0}}}},"context":{{"diagnostics":{s}}}}}}}
    , .{ main_uri, err_json });
    out = try s.send(body);
    actions = items(out[0], &.{"result"});
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Change to `is_nan`", str(actions[0], &.{"title"}));
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 1, 11, 1, 16);
    try t.expectEqualStrings("is_nan", str(edit, &.{"newText"}));
}

test "A pattern literal that does not compile is an error." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");

    try s.open(main_uri, 1,
        \\use regex
        \\use peg
        \\
        \\ok := regex.compile('a+b')
        \\bad := regex.compile('xa(?=b)')
        \\escaped := regex.compile('\t(?=b)')
        \\grammar := peg.compile('s <- "a"+ t')
        \\_ = ok
        \\_ = bad
        \\_ = escaped
        \\_ = grammar
        \\
    );
    const out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 3), diags.len);
    // The pattern is checked like the run would: the error points at its byte in the literal.
    try t.expectEqual(@as(i64, 1), int(diags[0], &.{"severity"}));
    try t.expectEqualStrings("pattern-literal", str(diags[0], &.{"code"}));
    try t.expect(std.mem.startsWith(u8, str(diags[0], &.{"message"}), "`regex.compile` will fail: Look-ahead"));
    try expectRange(get(diags[0], &.{"range"}).?, 4, 24, 4, 25);
    // With an escape, the offset into the value is not the offset into the text: the whole literal.
    try expectRange(get(diags[1], &.{"range"}).?, 5, 25, 5, 34);
    try t.expect(std.mem.startsWith(u8, str(diags[2], &.{"message"}), "`peg.compile` will fail: "));
}

test "Inlay hints name the parameters at the arguments of a call." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();

    try s.open(main_uri, 1,
        \\fn area(width int, height int) -> int:
        \\    return width * height
        \\
        \\fn area(radius float, turns float) -> float:
        \\    return radius * turns
        \\
        \\height := 2
        \\print(area(7, height))
        \\print(area(1.5, 2.5))
        \\
        \\fn worker(a int, b int):
        \\    pass
        \\
        \\fn gen[T Any](x T) -> T:
        \\    return area(x, x)
        \\
        \\f := fiber worker(1, 2)
        \\print(gen[int](3))
        \\print(gen[float](1.5))
        \\
        \\fn lists(v int) -> int:
        \\    xs := []int{1}
        \\    ys := xs.inserted(0, v)
        \\    xs = xs.inserted(0, v)
        \\    zs := xs.inserted(0, v)
        \\    return ys.len() + zs.len()
        \\
        \\type Bag struct:
        \\    xs []int
        \\
        \\fn (&&Bag) put(v int):
        \\    self.xs = self.xs.inserted(0, v)
        \\    ws := self.xs.inserted(0, v)
        \\
        \\fn bags(v int):
        \\    b := Bag{xs: []int{1}}
        \\    b.xs = b.xs.inserted(0, v)
        \\    b.put(1)
        \\
    );
    _ = try s.flush();
    const body = try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":11,"method":"textDocument/inlayHint","params":{{"textDocument":{{"uri":"{s}"}},
        \\"range":{{"start":{{"line":0,"character":0}},"end":{{"line":60,"character":0}}}}}}}}
    , .{main_uri});
    const out = try s.send(body);
    // The names of the parameters, not the inferred types.
    var hints_list: std.ArrayList(Value) = .empty;
    for (items(out[0], &.{"result"})) |hint| {
        if (int(hint, &.{"kind"}) == 2) try hints_list.append(arena, hint);
    }
    const hints = hints_list.items;
    // `fiber worker(1, 2)` calls `@new_fiber`, whose parameters are not written. `area(x, x)` in the template calls
    // a different overload in each instance.
    // The argument `height` says its parameter already. The float overload has names of its own.
    try t.expectEqual(@as(usize, 15), hints.len);
    try t.expectEqualStrings("width:", str(hints[0], &.{"label"}));
    try t.expectEqual(@as(i64, 2), int(hints[0], &.{"kind"}));
    try t.expectEqual(@as(i64, 7), int(hints[0], &.{ "position", "line" }));
    try t.expectEqual(@as(i64, 11), int(hints[0], &.{ "position", "character" }));
    try t.expect(get(hints[0], &.{"paddingRight"}).?.bool);
    try t.expectEqualStrings("radius:", str(hints[1], &.{"label"}));
    try t.expectEqualStrings("turns:", str(hints[2], &.{"label"}));
    try t.expectEqual(@as(i64, 16), int(hints[2], &.{ "position", "character" }));
    // A method of a slice that returns a new list reuses the buffer at the last use of its receiver: it is checked as
    // the in-place method and a call of `own_buffer`. The hints are still the ones of the method that is written. In
    // order: not the last use, `xs = xs.inserted(..)`, the last use, a member in a method, not reused, a member of a
    // local.
    const slice_hints = [_][2]i64{ .{ 22, 22 }, .{ 23, 21 }, .{ 24, 22 }, .{ 31, 31 }, .{ 32, 27 }, .{ 36, 25 } };
    for (slice_hints, 0..) |pos, i| {
        const idx = hints[3 + i * 2];
        const val = hints[4 + i * 2];
        try t.expectEqualStrings("idx:", str(idx, &.{"label"}));
        try t.expectEqual(pos[0], int(idx, &.{ "position", "line" }));
        try t.expectEqual(pos[1], int(idx, &.{ "position", "character" }));
        try t.expectEqualStrings("val:", str(val, &.{"label"}));
        try t.expectEqual(pos[0], int(val, &.{ "position", "line" }));
        try t.expectEqual(pos[1] + 3, int(val, &.{ "position", "character" }));
    }
}

/// The code actions for the diagnostics of `text`.
fn codeActionsOf(s: *Session, version: i64, text: []const u8) ![]const Value {
    const arena = s.arena.allocator();
    try s.change(main_uri, version, text);
    var out = try s.flush();
    const diags_json = try std.json.Stringify.valueAlloc(arena, get(out[0], &.{ "params", "diagnostics" }).?, .{});
    const body = try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":{},"method":"textDocument/codeAction","params":{{"textDocument":{{"uri":"{s}"}},
        \\"range":{{"start":{{"line":0,"character":0}},"end":{{"line":0,"character":0}}}},"context":{{"diagnostics":{s}}}}}}}
    , .{ 100 + version, main_uri, diags_json });
    out = try s.send(body);
    return items(out[0], &.{"result"});
}

test "The fix of a compile error is the edit that the compiler sends with it." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1, "print(1)\n");
    _ = try s.flush();

    // `xs = xs.append(v)`: the assignment becomes the call.
    var actions = try codeActionsOf(&s, 2, "xs := []int{1}\nxs = xs.append(2)\nprint(xs)\n");
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Change to `xs.append(2)`", str(actions[0], &.{"title"}));
    var edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 1, 0, 1, 17);
    try t.expectEqualStrings("xs.append(2)", str(edit, &.{"newText"}));

    // Another variable on the left: the call as a statement would leave it unchanged, so there is no fix.
    actions = try codeActionsOf(&s, 3, "xs := []int{1}\nvar ys []int = {}\nys = xs.append(2)\nprint(ys)\n");
    try t.expectEqual(@as(usize, 0), actions.len);

    // A function that was renamed in its module.
    actions = try codeActionsOf(&s, 4, "use os\nprint(os.read_file_str('a')!)\n");
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Change to `read_file`", str(actions[0], &.{"title"}));
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 1, 9, 1, 22);

    // A function that moved to another module has no edit of one name.
    actions = try codeActionsOf(&s, 5, "use os\nprint(os.dirname('a/b'))\n");
    try t.expectEqual(@as(usize, 0), actions.len);

    // A method that is read like a field gets its call, once.
    actions = try codeActionsOf(&s, 6, "xs := []int{1}\nprint(xs.len)\n");
    try t.expectEqual(@as(usize, 1), actions.len);
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try t.expectEqualStrings("len()", str(edit, &.{"newText"}));
    try expectRange(get(edit, &.{"range"}).?, 1, 9, 1, 12);
    actions = try codeActionsOf(&s, 7, "xs := []int{1}\nprint(xs.length())\n");
    try t.expectEqual(@as(usize, 1), actions.len);
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try t.expectEqualStrings("len", str(edit, &.{"newText"}));

    // A slice const becomes a fixed array of its length.
    actions = try codeActionsOf(&s, 8, "const names = []str{'a', 'b'}\nprint(names[0])\n");
    try t.expectEqual(@as(usize, 1), actions.len);
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try t.expectEqualStrings("[2]", str(edit, &.{"newText"}));
    try expectRange(get(edit, &.{"range"}).?, 0, 14, 0, 16);
}

test "A switch that misses cases gets the edit that adds them, and a typo of an error name gets the name." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1, "print(1)\n");
    _ = try s.flush();

    // An enum: a block case for each missing case, with the indent of the last case and of its body.
    var actions = try codeActionsOf(&s, 2,
        \\type Fruit enum:
        \\    case apple
        \\    case kiwi
        \\    case pear
        \\
        \\fn name(f Fruit) -> str:
        \\    switch f:
        \\        case .apple:
        \\            return 'apple'
        \\
        \\print(name(.kiwi))
        \\
    );
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Add the missing cases", str(actions[0], &.{"title"}));
    var edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 8, 26, 8, 26);
    try t.expectEqualStrings("\n        case .kiwi:\n            panic('TODO')\n        case .pear:\n            panic('TODO')", str(edit, &.{"newText"}));

    // An error set in a `switch` expression: an expression case, written as a dot literal.
    actions = try codeActionsOf(&s, 3,
        \\type FsError error:
        \\    case NotFound
        \\    case Denied
        \\
        \\fn say(err FsError) -> str:
        \\    return switch err:
        \\        case .NotFound => 'missing'
        \\
        \\print(say(.Denied))
        \\
    );
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Add the missing case", str(actions[0], &.{"title"}));
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 6, 35, 6, 35);
    try t.expectEqualStrings("\n        case .Denied => panic('TODO')", str(edit, &.{"newText"}));

    // A typo of a name of the set, as it was written.
    actions = try codeActionsOf(&s, 4,
        \\type FsError error:
        \\    case NotFound
        \\
        \\var e FsError = .NotFund
        \\print(e == error.NotFond)
        \\
    );
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Change to `.NotFound`", str(actions[0], &.{"title"}));
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 3, 16, 3, 24);
    actions = try codeActionsOf(&s, 5,
        \\type FsError error:
        \\    case NotFound
        \\
        \\var e FsError = .NotFound
        \\print(e == error.NotFond)
        \\
    );
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Change to `error.NotFound`", str(actions[0], &.{"title"}));
    edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 4, 11, 4, 24);
}

test "The else of a switch on an error set that takes names is a hint whose fix names them." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1, "print(1)\n");
    _ = try s.flush();

    const actions = try codeActionsOf(&s, 2,
        \\type FsError error:
        \\    case NotFound
        \\    case Denied
        \\    case Busy
        \\
        \\fn say(err FsError) -> str:
        \\    switch err:
        \\        case .NotFound:
        \\            return 'missing'
        \\        else:
        \\            return 'other'
        \\
        \\print(say(.Busy))
        \\
    );
    try t.expectEqual(@as(usize, 1), actions.len);
    try t.expectEqualStrings("Name the cases that `else` takes", str(actions[0], &.{"title"}));
    const diag = items(actions[0], &.{"diagnostics"})[0];
    try t.expectEqual(@as(i64, 4), int(diag, &.{"severity"}));
    try t.expectEqualStrings("switch-else", str(diag, &.{"code"}));
    const edit = items(actions[0], &.{ "edit", "changes", main_uri })[0];
    try expectRange(get(edit, &.{"range"}).?, 9, 8, 9, 12);
    // The names in the order of the set, which need not be the order of the declaration.
    const text = str(edit, &.{"newText"});
    try t.expect(std.mem.startsWith(u8, text, "case ."));
    try t.expect(std.mem.indexOf(u8, text, ".Denied") != null and std.mem.indexOf(u8, text, ".Busy") != null);
    try t.expect(std.mem.indexOf(u8, text, ".NotFound") == null);
}

test "The else of a switch that takes more than three names of an error set gets no hint." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1, "print(1)\n");
    _ = try s.flush();

    // `case .NotFound` and `else` for a large set is the usual way.
    const actions = try codeActionsOf(&s, 2,
        \\type FsError error:
        \\    case NotFound
        \\    case Denied
        \\    case Busy
        \\    case Exists
        \\    case TooBig
        \\
        \\fn say(err FsError) -> str:
        \\    switch err:
        \\        case .NotFound:
        \\            return 'missing'
        \\        else:
        \\            return 'other'
        \\
        \\print(say(.Busy))
        \\
    );
    try t.expectEqual(@as(usize, 0), actions.len);
}

test "A change with a range replaces that range of the text." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1, "a := 1\nprint(a + nope)\n");
    var out = try s.flush();
    try t.expectEqual(@as(usize, 1), items(out[0], &.{ "params", "diagnostics" }).len);

    // Two changes in one message. The second is in positions of the text after the first: `nope` becomes `a`, then
    // the `1` of the first line becomes `'한'`.
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///cyber-lsp-test/main.cy","version":2},
        \\"contentChanges":[{"range":{"start":{"line":1,"character":10},"end":{"line":1,"character":14}},"text":"a"},
        \\{"range":{"start":{"line":0,"character":5},"end":{"line":0,"character":6}},"text":"'한'"}]}}
    );
    try t.expectEqual(@as(usize, 0), out.len);
    out = try s.flush();
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqual(@as(i64, 2), int(out[0], &.{ "params", "version" }));
    try t.expectEqual(@as(usize, 0), items(out[0], &.{ "params", "diagnostics" }).len);
    const reply = try s.requestAt("textDocument/hover", main_uri, 1, 6);
    try t.expectEqualStrings("```cyber\na str\n```", str(reply, &.{ "result", "contents", "value" }));

    // A change without a range is the whole text, and a range change after it applies to that.
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///cyber-lsp-test/main.cy","version":3},
        \\"contentChanges":[{"text":"b := 2\n"},{"range":{"start":{"line":1,"character":0},"end":{"line":1,"character":0}},"text":"print(b + c)\n"}]}}
    );
    out = try s.flush();
    const diags = items(out[0], &.{ "params", "diagnostics" });
    try t.expectEqual(@as(usize, 1), diags.len);
    try expectRange(get(diags[0], &.{"range"}).?, 1, 10, 1, 11);

    // A range in a document that is not open, and a range that ends before it starts.
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///none.cy","version":1},
        \\"contentChanges":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"text":"x"}]}}
    );
    try t.expectEqual(@as(usize, 0), out.len);
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file:///cyber-lsp-test/main.cy","version":4},
        \\"contentChanges":[{"range":{"start":{"line":0,"character":3},"end":{"line":0,"character":1}},"text":"x"}]}}
    );
    try t.expectEqual(@as(usize, 0), out.len);
}

test "Go to type definition and go to implementation." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1,
        \\type Shape trait:
        \\    fn area() -> int
        \\
        \\type Square:
        \\    with Shape
        \\    side int
        \\
        \\fn (&Square) area() -> int:
        \\    return self.side * self.side
        \\
        \\type Rect:
        \\    with Shape
        \\    w int
        \\    h int
        \\    inner ?Square
        \\
        \\fn (&Rect) area() -> int:
        \\    return self.w * self.h
        \\
        \\fn first(r &Rect) -> int:
        \\    sq := Square{side: 2}
        \\    n := sq.side
        \\    return n + r.w
        \\
        \\var shape ^Dyn[Shape] = ^Square{side: 2}
        \\print(shape.area())
        \\
    );
    // A local goes to its type, and so does a parameter that borrows.
    var reply = try s.requestAt("textDocument/typeDefinition", main_uri, 21, 9);
    var locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 1), locs.len);
    try t.expectEqualStrings(main_uri, str(locs[0], &.{"uri"}));
    try t.expectEqual(@as(i64, 3), int(locs[0], &.{ "range", "start", "line" }));
    reply = try s.requestAt("textDocument/typeDefinition", main_uri, 22, 15);
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(i64, 10), int(locs[0], &.{ "range", "start", "line" }));
    // A field with an option type goes to the type inside.
    reply = try s.requestAt("textDocument/typeDefinition", main_uri, 14, 6);
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(i64, 3), int(locs[0], &.{ "range", "start", "line" }));
    // `int` has no declaration in a file.
    reply = try s.requestAt("textDocument/typeDefinition", main_uri, 21, 4);
    try t.expect(get(reply, &.{"result"}).? == .null);

    // The trait: the types that declare it.
    reply = try s.requestAt("textDocument/implementation", main_uri, 0, 6);
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 2), locs.len);
    try t.expectEqual(@as(i64, 3), int(locs[0], &.{ "range", "start", "line" }));
    try t.expectEqual(@as(i64, 10), int(locs[1], &.{ "range", "start", "line" }));
    // A call of a trait method: the methods that implement it.
    reply = try s.requestAt("textDocument/implementation", main_uri, 25, 13);
    locs = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 2), locs.len);
    try t.expectEqual(@as(i64, 7), int(locs[0], &.{ "range", "start", "line" }));
    try t.expectEqual(@as(i64, 16), int(locs[1], &.{ "range", "start", "line" }));
    // Not a trait.
    reply = try s.requestAt("textDocument/implementation", main_uri, 3, 6);
    try t.expect(get(reply, &.{"result"}).? == .null);

    // A signature that names an unknown type is not resolved. The request still answers, in the trait and in a type.
    try s.change(main_uri, 2,
        \\type Shape trait:
        \\    fn area(x Missing) -> int
        \\
        \\type Square:
        \\    with Shape
        \\    side int
        \\
        \\fn (&Square) area(x Nope) -> int:
        \\    return self.side
        \\
    );
    _ = try s.requestAt("textDocument/implementation", main_uri, 1, 8);
    _ = try s.requestAt("textDocument/implementation", main_uri, 0, 6);
    try s.change(main_uri, 3,
        \\type Shape trait:
        \\    fn area() -> int
        \\
        \\type Square:
        \\    with Shape
        \\    side int
        \\
        \\fn (&Square) area(x Nope) -> int:
        \\    return self.side
        \\
    );
    _ = try s.requestAt("textDocument/implementation", main_uri, 1, 8);
}

test "Selection ranges, document links and the semantic tokens of a range." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "b.cy", .data = "fn twice(a int) -> int:\n    return a * 2\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));
    const b_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "b.cy", .{dir}));
    try s.open(a_uri, 1,
        \\use b './b.cy'
        \\use os
        \\
        \\fn run(n int) -> int:
        \\    return b.twice(n + 1)
        \\
        \\print(run(2))
        \\
    );

    var out = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":3,"method":"textDocument/selectionRange","params":{{"textDocument":{{"uri":"{s}"}},
        \\"positions":[{{"line":4,"character":19}},{{"line":1,"character":5}}]}}}}
    , .{a_uri}));
    const chains = items(out[0], &.{"result"});
    try t.expectEqual(@as(usize, 2), chains.len);
    // `n`, `n + 1`, `(n + 1)`, the statement, the function, the document.
    try expectRange(get(chains[0], &.{"range"}).?, 4, 19, 4, 20);
    try expectRange(get(chains[0], &.{ "parent", "range" }).?, 4, 19, 4, 24);
    try expectRange(get(chains[0], &.{ "parent", "parent", "range" }).?, 4, 18, 4, 25);
    try expectRange(get(chains[0], &.{ "parent", "parent", "parent", "range" }).?, 4, 4, 4, 25);
    try expectRange(get(chains[0], &.{ "parent", "parent", "parent", "parent", "range" }).?, 3, 0, 4, 25);
    try expectRange(get(chains[1], &.{"range"}).?, 1, 4, 1, 6);

    var reply = try s.request("textDocument/documentLink", a_uri);
    const links = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 1), links.len);
    try expectRange(get(links[0], &.{"range"}).?, 0, 7, 0, 13);
    try t.expectEqualStrings(b_uri, str(links[0], &.{"target"}));

    // The tokens of the last line only: `print` and `run`.
    reply = try s.request("textDocument/semanticTokens/full", a_uri);
    const all = items(reply, &.{ "result", "data" }).len;
    out = try s.send(try std.fmt.allocPrint(arena,
        \\{{"jsonrpc":"2.0","id":4,"method":"textDocument/semanticTokens/range","params":{{"textDocument":{{"uri":"{s}"}},
        \\"range":{{"start":{{"line":6,"character":0}},"end":{{"line":7,"character":0}}}}}}}}
    , .{a_uri}));
    const data = items(out[0], &.{ "result", "data" });
    try t.expect(data.len > 0 and data.len < all);
    try t.expectEqual(@as(i64, 6), data[0].integer);
    try t.expectEqual(@as(i64, 0), data[1].integer);
}

test "The braces of a `use` complete what the module declares, and the path after them is a link." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "b.cy", .data = "const Limit = 3\n\nfn twice(a int) -> int:\n    return a * 2\n\n-fn hidden() -> int:\n    return 1\n\ntype Point:\n    x int\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));
    const b_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "b.cy", .{dir}));
    try s.open(a_uri, 1,
        \\use {
        \\    twice,
        \\    Limit,
        \\} from './b.cy'
        \\use { cos, pi } from 'math'
        \\
        \\print(twice(Limit) + cos(pi))
        \\
    );

    // The path of the file, on the line of the `}`. A module of the standard library has no file.
    var reply = try s.request("textDocument/documentLink", a_uri);
    const links = items(reply, &.{"result"});
    try t.expectEqual(@as(usize, 1), links.len);
    try expectRange(get(links[0], &.{"range"}).?, 3, 8, 3, 14);
    try t.expectEqualStrings(b_uri, str(links[0], &.{"target"}));

    // An item is the declaration in the module.
    reply = try s.requestAt("textDocument/definition", a_uri, 1, 5);
    try t.expectEqualStrings(b_uri, str(reply, &.{ "result", "uri" }));
    try t.expectEqual(@as(i64, 2), int(reply, &.{ "result", "range", "start", "line" }));

    // In the braces: the names that the module declares and that are not there yet.
    try s.change(a_uri, 2, "use {\n    twice,\n    \n} from './b.cy'\n\nprint(twice(1))\n");
    var list = items(try s.requestAt("textDocument/completion", a_uri, 2, 4), &.{ "result", "items" });
    try t.expect(findItem(list, "Limit") != null);
    try t.expect(findItem(list, "Point") != null);
    try t.expect(findItem(list, "twice") == null);
    try t.expect(findItem(list, "hidden") == null);
    try t.expect(findItem(list, "print") == null);

    // With a part of a name, and in a module of the standard library.
    try s.change(a_uri, 3, "use { twice, Li } from './b.cy'\n\nprint(twice(1))\n");
    list = items(try s.requestAt("textDocument/completion", a_uri, 0, 15), &.{ "result", "items" });
    try t.expect(findItem(list, "Limit") != null);
    try t.expect(findItem(list, "twice") == null);
    // A name that the module does not have is in the way of the compile, not of the list.
    try s.change(a_uri, 6, "use { twice, Lim,  } from './b.cy'\n\nprint(twice(1))\n");
    list = items(try s.requestAt("textDocument/completion", a_uri, 0, 18), &.{ "result", "items" });
    try t.expect(findItem(list, "Limit") != null);
    try t.expect(findItem(list, "twice") == null);
    // A `use` that fails does not stop the bodies from being checked: the members of a value and of a module, and the
    // errors of the body, are still there. A statement that names the failed alias has no report of its own.
    try s.change(a_uri, 7, "use os\nuse { twice, nope } from './b.cy'\nuse q = os.missing\n\nprint(twice(1) + nope + q.x)\nprint(undeclared)\nv := 'a'\nprint(v.");
    list = items(try s.requestAt("textDocument/completion", a_uri, 7, 8), &.{ "result", "items" });
    try t.expect(findItem(list, "starts_with") != null);
    try s.change(a_uri, 8, "use os\nuse { twice, nope } from './b.cy'\nuse q = os.missing\n\nprint(twice(1) + nope + q.x)\nprint(undeclared)\nprint(os.");
    list = items(try s.requestAt("textDocument/completion", a_uri, 6, 9), &.{ "result", "items" });
    try t.expect(findItem(list, "read_file") != null);
    try s.change(a_uri, 9, "use os\nuse { twice, nope } from './b.cy'\nuse q = os.missing\n\nprint(twice(1) + nope + q.x)\nprint(undeclared)\n");
    var diags: []Value = &.{};
    for (try s.flush()) |msg| {
        if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), a_uri)) diags = items(msg, &.{ "params", "diagnostics" });
    }
    try t.expectEqual(@as(usize, 3), diags.len);
    try t.expectEqual(@as(i64, 1), int(diags[0], &.{ "range", "start", "line" }));
    try t.expectEqual(@as(i64, 2), int(diags[1], &.{ "range", "start", "line" }));
    try t.expectEqual(@as(i64, 5), int(diags[2], &.{ "range", "start", "line" }));

    // A `use` whose condition is false still lists what its module declares.
    try s.change(a_uri, 20, "#[cond=false]\nuse { twice,  } from './b.cy'\n\nprint(1)\n");
    list = items(try s.requestAt("textDocument/completion", a_uri, 1, 13), &.{ "result", "items" });
    try t.expect(findItem(list, "Limit") != null);
    try t.expect(findItem(list, "twice") == null);

    // A module that does not load is not loaded again for the next item: its error is reported once.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "dup.cy", .data = "type A:\n    x int\n\ntype B:\n    x int\n\ntype B:\n    y int\n" });
    try tmp.dir.writeFile(t.io, .{ .sub_path = "syn.cy", .data = "fn f() -> int:\n    return (1\n\nfn g() -> int:\n    return 2\n" });
    inline for (.{ "dup.cy", "syn.cy" }, 0..) |file, n| {
        try s.change(a_uri, 10 + n, "use { A, B, f } from './" ++ file ++ "'\nuse q = A\n\nprint(undeclared)\n");
        // Once in this document, and once in the document of the module.
        var here: usize = 0;
        for (try s.flush()) |msg| {
            if (get(msg, &.{ "params", "diagnostics" }) == null) continue;
            const count = items(msg, &.{ "params", "diagnostics" }).len;
            try t.expect(count <= 1);
            if (std.mem.eql(u8, str(msg, &.{ "params", "uri" }), a_uri)) here = count;
        }
        try t.expectEqual(@as(usize, 1), here);
    }

    try s.change(a_uri, 4, "use { twice } from './b.cy'\nuse { co } from 'math'\n\nprint(twice(1))\n");
    list = items(try s.requestAt("textDocument/completion", a_uri, 1, 8), &.{ "result", "items" });
    try t.expect(findItem(list, "cos") != null);
    try t.expect(findItem(list, "pi") != null);
    try t.expect(findItem(list, "twice") == null);

    // Before the module is written, the names in scope are not offered: none of them can be in the braces.
    try s.change(a_uri, 5, "use { \n\nprint(1)\n");
    list = items(try s.requestAt("textDocument/completion", a_uri, 0, 6), &.{ "result", "items" });
    try t.expectEqual(@as(usize, 0), list.len);
}

test "A function or a const that fails to resolve does not stop the bodies from being checked." {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "m.cy", .data = "fn gone(a Nope) -> int:\n    return 1\n\nfn both(a Nope) -> int:\n    return 1\n\nfn both(a int) -> int:\n    return a\n\nconst K = nope\n" });
    const dir = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(dir);

    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    const arena = s.arena.allocator();
    const sep = std.Io.Dir.path.sep_str;
    const a_uri = try lsp.pathToUri(arena, try std.fmt.allocPrint(arena, "{s}" ++ sep ++ "a.cy", .{dir}));

    const S = struct {
        /// The lines of the diagnostics that `text` gets in the document, in order.
        fn lines(session: *Session, uri: []const u8, version: i64, text: []const u8) ![]i64 {
            try session.change(uri, version, text);
            var found: std.ArrayList(i64) = .empty;
            for (try session.flush()) |msg| {
                if (!std.mem.eql(u8, str(msg, &.{ "params", "uri" }), uri)) continue;
                found.clearRetainingCapacity();
                for (items(msg, &.{ "params", "diagnostics" })) |d| {
                    try found.append(session.arena.allocator(), int(d, &.{ "range", "start", "line" }));
                }
            }
            std.mem.sort(i64, found.items, {}, std.sort.asc(i64));
            return found.items;
        }
    };
    try s.open(a_uri, 1, "");

    // A signature that fails, with another function of the name: the call once read the signature that was never
    // set. The statements that name the function have no report, the others are checked.
    try t.expectEqualSlices(i64, &.{ 0, 10 }, try S.lines(&s, a_uri, 2,
        \\fn f(a Nope) -> int:
        \\    return 1
        \\
        \\fn f(a int) -> int:
        \\    return a
        \\
        \\fn user() -> int:
        \\    return f(1) + f('x')
        \\
        \\print(f(1))
        \\print(undeclared)
        \\print(user())
        \\
    ));

    // The only function of a name, a method, an operator and a const.
    try t.expectEqualSlices(i64, &.{ 0, 5, 8, 11, 21 }, try S.lines(&s, a_uri, 3,
        \\fn only(a Nope) -> int:
        \\    return 1
        \\
        \\type V:
        \\    x int
        \\fn (&V) scale(by Nope) -> V:
        \\    return V{x: 1}
        \\
        \\fn (&V) `+`(o Nope) -> V:
        \\    return V{x: 1}
        \\
        \\const K = nope
        \\
        \\fn (&V) twice() -> int:
        \\    return self.x * 2
        \\
        \\v := V{x: 1}
        \\print(only(1) + K)
        \\print(v.scale(2).x)
        \\print((v + v).x)
        \\print(v.twice())
        \\print(undeclared)
        \\
    ));
    // The members of the value are known: the method that failed is not one of them.
    try s.change(a_uri, 4, "type V:\n    x int\nfn (&V) scale(by Nope) -> V:\n    return V{x: 1}\nfn (&V) twice() -> int:\n    return self.x * 2\n\nv := V{x: 1}\nprint(v.");
    const list = items(try s.requestAt("textDocument/completion", a_uri, 8, 8), &.{ "result", "items" });
    try t.expect(findItem(list, "twice") != null);
    try t.expect(findItem(list, "x") != null);
    try t.expect(findItem(list, "scale") == null);

    // A function and a const of a module that failed, reached by a name, an alias and the module.
    try t.expectEqualSlices(i64, &.{ 0, 0, 0, 9 }, try S.lines(&s, a_uri, 5,
        \\use { gone, both, K } from './m.cy'
        \\use m './m.cy'
        \\use g = m.gone
        \\
        \\print(gone(1) + K)
        \\print(both(1))
        \\print(m.gone(1) + m.K)
        \\print(g(1))
        \\print(m.both(1))
        \\print(undeclared)
        \\
    ));

    // Only the report that the name is not found is dropped. An error of another name is reported, also in a
    // statement that has the operator of a method that failed, or a field or a string with the name.
    try t.expectEqualSlices(i64, &.{ 2, 5, 7, 10, 11 }, try S.lines(&s, a_uri, 9,
        \\type V:
        \\    bad int
        \\fn (&V) `+`(o Nope) -> V:
        \\    return V{bad: 1}
        \\fn user() -> int:
        \\    return 1 + undeclared1
        \\
        \\fn bad(a Nope) -> int:
        \\    return 1
        \\v := V{bad: 1}
        \\v.bad = undeclared2
        \\print('bad' + undeclared3)
        \\print(bad(1))
        \\print((v + v).bad)
        \\
    ));
    // With another function of the name left, an error in the arguments is reported.
    try t.expectEqualSlices(i64, &.{ 0, 4 }, try S.lines(&s, a_uri, 10, "fn f(a Nope) -> int:\n    return 1\nfn f(a int) -> int:\n    return a\nprint(f(undeclared3))\nprint(f(1))\n"));
    // The initializer of a global is not a body that is checked again without a statement: the compile ends
    // there, with the report of the declaration only.
    try t.expectEqualSlices(i64, &.{0}, try S.lines(&s, a_uri, 11, "fn bad(a Nope) -> int:\n    return 1\nglobal g int = bad(1)\nfn user() -> int:\n    return g + undeclared1\nprint(user())\n"));

    // An instance of a function template that fails for a const has the one report, not 'error.Unexpected' too.
    try t.expectEqualSlices(i64, &.{0}, try S.lines(&s, a_uri, 12, "fn mk[X Any](a X) -> X.Nope:\n    return a\nconst K = mk[int](1)\nconst L = mk[int](2)\n"));

    // A type or a global that fails still keeps the bodies from being checked: a body cannot be checked against a
    // type that is half set.
    try t.expectEqualSlices(i64, &.{1}, try S.lines(&s, a_uri, 6, "type T:\n    x Nope\n\nprint(undeclared)\n"));
    try t.expectEqualSlices(i64, &.{0}, try S.lines(&s, a_uri, 7, "var g int = nope\n\nprint(undeclared)\n"));
    // So does a hook, which the compiler calls by its name.
    try t.expectEqualSlices(i64, &.{2}, try S.lines(&s, a_uri, 8, "type G:\n    x int\nfn (&G) @index(i Nope) -> int:\n    return 1\n\nprint(undeclared)\n"));
}

test "A completion after `?.` lists the members of the payload." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1, "");

    const head = "type P:\n    x int\n    next ?str\nfn (&P) twice() -> int:\n    return self.x * 2\np := ?P(none)\n";
    const cases = [_]struct { []const u8, u32, []const u8 }{
        .{ "print(p?.", 6, "twice" },
        .{ "print(p?.tw", 6, "twice" },
        .{ "if 1 + p?.", 6, "next" },
        .{ "x := p\n    ?.", 7, "twice" },
        .{ "print(p.?.", 6, "twice" },
        // The payload of a member that is an option itself.
        .{ "print(p?.next?.", 6, "starts_with" },
        // `?.` reads an option through a borrow, which `.?` does not.
        .{ "fn f(q &?P):\n    q?.", 7, "twice" },
    };
    for (cases, 2..) |case, version| {
        const text = try std.mem.concat(s.arena.allocator(), u8, &.{ head, case[0] });
        try s.change(main_uri, @intCast(version), text);
        const col = text.len - (std.mem.findScalarLast(u8, text, '\n').? + 1);
        const list = items(try s.requestAt("textDocument/completion", main_uri, case[1], @intCast(col)), &.{ "result", "items" });
        errdefer std.debug.print("after: {s}\n", .{case[0]});
        try t.expect(findItem(list, case[2]) != null);
        // Of the payload of the last `?.` only.
        if (std.mem.eql(u8, case[2], "starts_with")) try t.expect(findItem(list, "twice") == null);
    }
}

test "Formatting keeps the line ends of a document that has `\\r\\n`." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    try s.initialize("[]");
    try s.open(main_uri, 1, "a := 1\r\nprint(a)\r\n");
    var reply = try s.request("textDocument/formatting", main_uri);
    try t.expectEqual(@as(usize, 0), items(reply, &.{"result"}).len);
    try s.change(main_uri, 2, "a:=1\r\nprint(a)\r\n");
    reply = try s.request("textDocument/formatting", main_uri);
    try t.expectEqualStrings("a := 1\r\nprint(a)\r\n", str(items(reply, &.{"result"})[0], &.{"newText"}));
    // The line ends inside a multiline string are the document's own and get no second `\r`.
    try s.change(main_uri, 3, "s:='''one\r\ntwo\r\n'''\r\nprint(s)\r\n");
    reply = try s.request("textDocument/formatting", main_uri);
    try t.expectEqualStrings("s := '''one\r\ntwo\r\n'''\r\nprint(s)\r\n", str(items(reply, &.{"result"})[0], &.{"newText"}));
}

test "The server registers for the files that change outside of the editor, and a cancelled request is not run." {
    var s: Session = undefined;
    try s.init();
    defer s.deinit();
    _ = try s.send(
        \\{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"capabilities":{"workspace":{"didChangeWatchedFiles":{"dynamicRegistration":true}}}}}
    );
    var out = try s.send(
        \\{"jsonrpc":"2.0","method":"initialized","params":{}}
    );
    try t.expectEqual(@as(usize, 1), out.len);
    try t.expectEqualStrings("client/registerCapability", str(out[0], &.{"method"}));
    const reg = items(out[0], &.{ "params", "registrations" })[0];
    try t.expectEqualStrings("workspace/didChangeWatchedFiles", str(reg, &.{"method"}));
    try t.expectEqualStrings("**/*.cy", str(items(reg, &.{ "registerOptions", "watchers" })[0], &.{"globPattern"}));
    // The reply of the client to the registration needs no answer.
    out = try s.send(
        \\{"jsonrpc":"2.0","id":"cyber-lsp/watch","result":null}
    );
    try t.expectEqual(@as(usize, 0), out.len);

    try s.open(main_uri, 1, "a := 1\n");
    _ = try s.flush();
    try t.expect(!s.server.hasPending());
    out = try s.send(
        \\{"jsonrpc":"2.0","method":"workspace/didChangeWatchedFiles","params":{"changes":[{"uri":"file:///cyber-lsp-test/lib.cy","type":2}]}}
    );
    try t.expectEqual(@as(usize, 0), out.len);
    try t.expect(s.server.hasPending());

    // A cancelled request gets the error of the protocol. A notification and a request with another id are run.
    const hover =
        \\{"jsonrpc":"2.0","id":5,"method":"textDocument/hover","params":{"textDocument":{"uri":"file:///cyber-lsp-test/main.cy"},"position":{"line":0,"character":0}}}
    ;
    try t.expect(try s.server.cancel(hover, &.{ "\"5\"", "5" }));
    out = try s.take();
    try t.expectEqual(@as(i64, -32800), int(out[0], &.{ "error", "code" }));
    try t.expectEqual(@as(i64, 5), int(out[0], &.{"id"}));
    try t.expect(!try s.server.cancel(hover, &.{"6"}));
    try t.expect(!try s.server.cancel(
        \\{"jsonrpc":"2.0","method":"textDocument/didSave","params":{}}
    , &.{"5"}));
    try t.expect(!try s.server.cancel(
        \\{"jsonrpc":"2.0","id":5,"method":"shutdown"}
    , &.{"5"}));
    try t.expectEqual(@as(usize, 0), (try s.take()).len);
}
