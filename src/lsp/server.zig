//! The language server. A host of libcyber: a document is checked by compiling it as a whole program without
//! running it, and the compile reports become diagnostics. See docs/specs/2026-11-12-lsp-design.md.
//!
//! The server is single threaded. `handle` takes one message and queues the replies in `out`. A changed document
//! is only marked, and `flush` checks the marked documents once the client has been quiet for a moment.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const c = @import("../capi.zig");
const cli = @import("../cli.zig");
const position = @import("position.zig");
const symbols = @import("symbols.zig");
const complete = @import("complete.zig");
const rank = @import("rank.zig");
const workspace = @import("workspace.zig");
const assist = @import("assist.zig");
const select = @import("select.zig");

const Value = std.json.Value;
const Encoding = position.Encoding;

pub const name = "cyber-lsp";

const ErrorCode = struct {
    const parse_error = -32700;
    const invalid_request = -32600;
    const method_not_found = -32601;
    const invalid_params = -32602;
    const internal_error = -32603;
    const server_not_initialized = -32002;
    const request_failed = -32803;
    const request_cancelled = -32800;
};

const Document = struct {
    /// The key of the document for the client.
    uri: []const u8,
    /// The name of the document for the compiler: the file path of a `file:` uri, otherwise the uri.
    path: []const u8,
    text: []const u8,
    version: ?i64,
    /// Changed since it was checked.
    dirty: bool = true,
    /// Other documents that the last check of this one published diagnostics for.
    related: std.ArrayList([]const u8) = .empty,

    fn deinit(self: *Document, alloc: std.mem.Allocator) void {
        for (self.related.items) |uri| alloc.free(uri);
        self.related.deinit(alloc);
        alloc.free(self.uri);
        alloc.free(self.path);
        alloc.free(self.text);
    }
};

const Range = struct {
    start: position.Position,
    end: position.Position,

    const zero: Range = .{ .start = .{ .line = 0, .character = 0 }, .end = .{ .line = 0, .character = 0 } };
};

const Note = struct {
    uri: []const u8,
    range: Range,
    msg: []const u8,
};

const Diagnostic = struct {
    range: Range,
    msg: []const u8,
    notes: []const Note = &.{},
    /// 1 error, 2 warning, 3 information, 4 hint. Compile errors are errors, the rest come from compiler hints.
    severity: u8 = 1,
    /// The code of a diagnostic of the server (`assist.code_*`), which tells a code action what it is. Empty for
    /// compile errors.
    code: []const u8 = "",
    /// Tagged `Unnecessary`: the client fades the range.
    unnecessary: bool = false,
    /// The edit of the compiler that fixes the error. It goes out as `data.fix` and comes back with a code action
    /// request.
    fix: ?TextFix = null,
};

const TextFix = struct {
    range: Range,
    new_text: []const u8,
    /// The title of the code action. Empty for "Change to `new_text`".
    title: []const u8 = "",
};

const Group = struct {
    uri: []const u8,
    diags: std.ArrayList(Diagnostic) = .empty,
};

/// The callbacks of the VM have no context of their own and the user data of the VM belongs to `cli.zig`.
var active: ?*Server = null;

pub const Server = struct {
    alloc: std.mem.Allocator,
    vm: *c.VM,
    cli_resolver: c.ResolverFn,

    docs: std.StringHashMapUnmanaged(*Document) = .empty,

    /// The folders of the workspace, as paths. Searched for requests that go beyond the open documents.
    roots: std.ArrayList([]const u8) = .empty,

    /// The `.cy` files of the workspace folders, listed on the first request that needs them and again after
    /// a document was opened, saved or closed. Walking the folders for every keystroke in a symbol search is
    /// too slow for a large workspace. A file that another program creates is seen after the next such event.
    files: std.ArrayList([]const u8) = .empty,
    files_arena: ?std.heap.ArenaAllocator = null,
    files_listed: bool = false,

    /// The document that the VM compiled last, which the VM can be asked about. Null when a document changed since or
    /// the VM compiled another text.
    compiled: ?*Document = null,
    /// The result of that compile.
    compiled_code: c.ResultCode = c.Success,

    /// Compiles the pattern literals of `regex.compile` and `peg.compile` (`checkPattern`). Made on first use.
    pattern_vm: ?*c.VM = null,
    /// The result of each pattern literal, by the module and the literal's source. Cleared when it grows large.
    pattern_cache: std.StringHashMapUnmanaged(?PatternError) = .empty,

    /// The line starts of the text that positions were last converted in (`positionIn`). A reply converts many
    /// offsets of one text, and a scan from the start of the text for each would take time quadratic in its
    /// size. Dropped at the start of each message and each check, when a text can have been freed.
    lines: ?position.LineIndex = null,

    /// Bodies of the messages to send, in order. The server owns them. `transport.sendAll` sends and frees them.
    out: std.ArrayList([]u8) = .empty,

    encoding: Encoding = .utf16,
    related_information: bool = false,
    /// The client lets the server register for the files that change outside of the editor.
    watch_files: bool = false,
    initialized: bool = false,
    shutdown: bool = false,
    exit: bool = false,

    /// `self` must not move after this.
    pub fn init(self: *Server, alloc: std.mem.Allocator) !void {
        const vm = c.vm_initx(alloc);
        errdefer c.vm_deinit(vm);
        try cli.init_cli(vm, alloc);
        self.* = .{
            .alloc = alloc,
            .vm = vm,
            .cli_resolver = c.c.cl_vm_resolver(vm),
        };
        // stdout carries the protocol. Nothing that a compile prints may reach it.
        c.vm_set_printer(vm, dropPrint);
        c.vm_set_eprinter(vm, dropPrint);
        c.vm_set_logger(vm, dropLog);
        // One diagnostic per body that has an error, not one per document.
        c.vm_set_error_recovery(vm, true);
        // Hover and go to definition ask the compiler what a name refers to.
        c.vm_set_symbol_info(vm, true);
        c.vm_set_resolver(vm, resolver);
        c.vm_set_loader(vm, loader);
        active = self;
    }

    pub fn deinit(self: *Server) void {
        if (active == self) active = null;
        var iter = self.docs.valueIterator();
        while (iter.next()) |doc| {
            doc.*.deinit(self.alloc);
            self.alloc.destroy(doc.*);
        }
        self.docs.deinit(self.alloc);
        for (self.roots.items) |root| self.alloc.free(root);
        self.roots.deinit(self.alloc);
        if (self.files_arena) |*arena| arena.deinit();
        self.dropLines();
        for (self.out.items) |msg| self.alloc.free(msg);
        self.out.deinit(self.alloc);
        self.clearPatternCache();
        self.pattern_cache.deinit(self.alloc);
        if (self.pattern_vm) |vm| {
            c.vm_deinit(vm);
            captured.clearAndFree(captured_alloc);
        }
        cli.deinit_cli(self.vm);
        c.vm_deinit(self.vm);
    }

    /// The position of a byte offset of `text` in the encoding of the client.
    fn positionIn(self: *Server, text: []const u8, offset: usize) position.Position {
        if (self.lines) |index| {
            if (index.src.ptr == text.ptr and index.src.len == text.len) return index.fromOffset(offset, self.encoding);
        }
        // A short text is scanned: the index would cost more than it saves.
        if (text.len < 4096) return position.fromOffset(text, offset, self.encoding);
        self.dropLines();
        self.lines = position.LineIndex.init(self.alloc, text) catch return position.fromOffset(text, offset, self.encoding);
        return self.lines.?.fromOffset(offset, self.encoding);
    }

    fn dropLines(self: *Server) void {
        if (self.lines) |*index| index.deinit(self.alloc);
        self.lines = null;
    }

    fn clearPatternCache(self: *Server) void {
        var iter = self.pattern_cache.iterator();
        while (iter.next()) |e| {
            self.alloc.free(e.key_ptr.*);
            if (e.value_ptr.*) |err| self.alloc.free(err.msg);
        }
        self.pattern_cache.clearRetainingCapacity();
    }

    /// Where and why the pattern literal `lit` (with its quotes) does not compile. It is compiled with
    /// `module.compile` in a VM of its own, as the run would do. Null when it compiles, or when the check itself
    /// failed.
    fn checkPattern(self: *Server, module: []const u8, lit: []const u8) !?PatternError {
        const key = try std.mem.concat(self.alloc, u8, &.{ module, "\x00", lit });
        if (self.pattern_cache.get(key)) |res| {
            self.alloc.free(key);
            return res;
        }
        if (self.pattern_cache.count() >= 256) self.clearPatternCache();
        const res = self.compilePattern(module, lit) catch null;
        errdefer if (res) |err| self.alloc.free(err.msg);
        self.pattern_cache.put(self.alloc, key, res) catch |err| {
            self.alloc.free(key);
            return err;
        };
        return res;
    }

    fn compilePattern(self: *Server, module: []const u8, lit: []const u8) !?PatternError {
        const vm = self.pattern_vm orelse b: {
            // The default loader of the library has `regex` and `peg`. The loader of the CLI would read the eval's
            // own uri as a path.
            const vm = c.vm_initx(self.alloc);
            c.vm_set_printer(vm, capturePrint);
            c.vm_set_eprinter(vm, dropPrint);
            c.vm_set_logger(vm, dropLog);
            self.pattern_vm = vm;
            break :b vm;
        };
        // The VM starts over for each pattern. Without the reset it would keep the main chunk of each eval.
        c.vm_reset(vm);
        const src = try std.fmt.allocPrint(self.alloc,
            \\use m '{s}'
            \\var d m.Diag = {{}}
            \\try:
            \\    _ = m.compile({s}, &&d)!
            \\else:
            \\    print('%{{d.pos}}\n%{{d.msg}}')
            \\
        , .{ module, lit });
        defer self.alloc.free(src);
        captured.clearRetainingCapacity();
        var res: c.EvalResult = undefined;
        if (c.vm_eval(vm, src, &res) != c.Success) return null;
        const out = captured.items;
        const nl = std.mem.indexOfScalar(u8, out, '\n') orelse return null;
        const pos = std.fmt.parseInt(u32, out[0..nl], 10) catch return null;
        const msg = std.mem.trimEnd(u8, out[nl + 1 ..], "\n");
        return .{ .pos = pos, .msg = try self.alloc.dupe(u8, msg) };
    }

    /// Whether `flush` has work to do.
    pub fn hasPending(self: *Server) bool {
        var iter = self.docs.valueIterator();
        while (iter.next()) |doc| {
            if (doc.*.dirty) return true;
        }
        return false;
    }

    /// Checks the documents that changed and queues their diagnostics.
    pub fn flush(self: *Server) !void {
        var iter = self.docs.valueIterator();
        while (iter.next()) |doc| {
            if (doc.*.dirty) try self.analyze(doc.*);
        }
    }

    /// Takes one message of the client. Replies are appended to `out`.
    pub fn handle(self: *Server, body: []const u8) !void {
        self.dropLines();
        defer self.dropLines();
        var arena_state: std.heap.ArenaAllocator = .init(self.alloc);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        const root = std.json.parseFromSliceLeaky(Value, arena, body, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return self.replyError(null, ErrorCode.parse_error, "The message is not JSON."),
        };
        if (root != .object) {
            return self.replyError(null, ErrorCode.invalid_request, "The message is not an object.");
        }
        const id: ?Value = root.object.get("id");
        // An id is a number or a string. It is echoed in the reply, so anything else is refused here
        // (a deeply nested array as the id would otherwise be written back as it came).
        if (id) |v| {
            if (v != .integer and v != .string and v != .float and v != .number_string) {
                return self.replyError(null, ErrorCode.invalid_request, "The id of a request is a number or a string.");
            }
        }
        // A message without a method is the reply to a request. The server sends none.
        const method = getStr(root, "method") orelse return;
        const params: Value = root.object.get("params") orelse .null;
        // A request has an id. Without one there is nobody to reply to: what is not a notification is dropped.
        if (id == null and !isNotification(method)) return;

        self.dispatch(arena, method, id, params) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidParams => if (id != null) {
                try self.replyError(id, ErrorCode.invalid_params, "Invalid parameters.");
            },
            else => if (id != null) {
                try self.replyError(id, ErrorCode.internal_error, @errorName(err));
            },
        };
    }

    /// Answers the request `body` with the error `RequestCancelled` if its id is one of `ids` (each the JSON text of an
    /// id). Returns false, with nothing done, for any other message: a notification changes the state of the server
    /// and is never skipped, nor are `initialize` and `shutdown`.
    pub fn cancel(self: *Server, body: []const u8, ids: []const []const u8) !bool {
        var arena_state: std.heap.ArenaAllocator = .init(self.alloc);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const root = std.json.parseFromSliceLeaky(Value, arena, body, .{}) catch return false;
        if (root != .object) return false;
        const id = root.object.get("id") orelse return false;
        if (id != .integer and id != .string) return false;
        const method = getStr(root, "method") orelse return false;
        if (std.mem.eql(u8, method, "initialize") or std.mem.eql(u8, method, "shutdown")) return false;
        const text = try std.json.Stringify.valueAlloc(arena, id, .{});
        for (ids) |cancelled| {
            if (std.mem.eql(u8, cancelled, text)) {
                try self.replyError(id, ErrorCode.request_cancelled, "The request was cancelled.");
                return true;
            }
        }
        return false;
    }

    fn dispatch(self: *Server, arena: std.mem.Allocator, method: []const u8, id: ?Value, params: Value) !void {
        if (std.mem.eql(u8, method, "exit")) {
            self.exit = true;
            return;
        }
        if (std.mem.eql(u8, method, "initialize")) {
            return self.onInitialize(id, params);
        }
        if (!self.initialized) {
            // Requests before `initialize` are refused and notifications are dropped.
            if (id != null) try self.replyError(id, ErrorCode.server_not_initialized, "The server is not initialized.");
            return;
        }
        if (std.mem.eql(u8, method, "shutdown")) {
            self.shutdown = true;
            return self.replyNull(id);
        }
        if (self.shutdown) {
            if (id != null) try self.replyError(id, ErrorCode.invalid_request, "The server is shut down.");
            return;
        }

        if (std.mem.eql(u8, method, "textDocument/didOpen")) {
            try self.onDidOpen(params);
        } else if (std.mem.eql(u8, method, "textDocument/didChange")) {
            try self.onDidChange(arena, params);
        } else if (std.mem.eql(u8, method, "textDocument/didSave")) {
            // A saved file can be a module of any open document.
            self.markAllDirty();
            self.files_listed = false;
        } else if (std.mem.eql(u8, method, "textDocument/didClose")) {
            try self.onDidClose(params);
        } else if (std.mem.eql(u8, method, "textDocument/formatting")) {
            try self.onFormatting(id, params);
        } else if (std.mem.eql(u8, method, "textDocument/rangeFormatting")) {
            try self.onRangeFormatting(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/documentSymbol")) {
            try self.onDocumentSymbol(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/foldingRange")) {
            try self.onFoldingRange(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/hover")) {
            try self.onHover(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/definition")) {
            try self.onDefinition(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/completion")) {
            try self.onCompletion(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/signatureHelp")) {
            try self.onSignatureHelp(arena, id, params);
        } else if (std.mem.eql(u8, method, "workspace/symbol")) {
            try self.onWorkspaceSymbol(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/semanticTokens/full") or
            std.mem.eql(u8, method, "textDocument/semanticTokens/range"))
        {
            try self.onSemanticTokens(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/selectionRange")) {
            try self.onSelectionRange(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/documentLink")) {
            try self.onDocumentLink(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/typeDefinition")) {
            try self.onTypeDefinition(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/implementation")) {
            try self.onImplementation(arena, id, params);
        } else if (std.mem.eql(u8, method, "initialized")) {
            try self.onInitialized();
        } else if (std.mem.eql(u8, method, "workspace/didChangeWatchedFiles")) {
            // A file that another program wrote can be a module of any open document.
            self.markAllDirty();
            self.files_listed = false;
        } else if (std.mem.eql(u8, method, "textDocument/references")) {
            try self.onReferences(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/documentHighlight")) {
            try self.onDocumentHighlight(id, params);
        } else if (std.mem.eql(u8, method, "textDocument/prepareRename")) {
            try self.onPrepareRename(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/rename")) {
            try self.onRename(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/codeAction")) {
            try self.onCodeAction(arena, id, params);
        } else if (std.mem.eql(u8, method, "textDocument/inlayHint")) {
            try self.onInlayHint(id, params);
        } else if (std.mem.eql(u8, method, "textDocument/prepareCallHierarchy")) {
            try self.onPrepareCallHierarchy(arena, id, params);
        } else if (std.mem.eql(u8, method, "callHierarchy/incomingCalls")) {
            try self.onIncomingCalls(arena, id, params);
        } else if (std.mem.eql(u8, method, "callHierarchy/outgoingCalls")) {
            try self.onOutgoingCalls(arena, id, params);
        } else if (id != null) {
            try self.replyError(id, ErrorCode.method_not_found, "The method is not supported.");
        }
        // Other notifications (`initialized`, `$/cancelRequest`, `$/setTrace`, ...) need no action.
    }

    // -----------------------------------
    // [ Lifecycle ]
    // -----------------------------------

    fn onInitialize(self: *Server, id: ?Value, params: Value) !void {
        // Positions are bytes if the client can count that way, which saves the conversion on both sides.
        self.encoding = .utf16;
        if (getPath(params, &.{ "capabilities", "general", "positionEncodings" })) |encodings| {
            if (encodings == .array) {
                for (encodings.array.items) |enc| {
                    if (enc == .string and std.mem.eql(u8, enc.string, "utf-8")) self.encoding = .utf8;
                }
            }
        }
        self.related_information = false;
        if (getPath(params, &.{ "capabilities", "textDocument", "publishDiagnostics", "relatedInformation" })) |v| {
            self.related_information = v == .bool and v.bool;
        }
        self.watch_files = false;
        if (getPath(params, &.{ "capabilities", "workspace", "didChangeWatchedFiles", "dynamicRegistration" })) |v| {
            self.watch_files = v == .bool and v.bool;
        }
        for (self.roots.items) |root| self.alloc.free(root);
        self.roots.clearRetainingCapacity();
        if (getPath(params, &.{"workspaceFolders"})) |folders| {
            if (folders == .array) {
                for (folders.array.items) |folder| {
                    if (getStr(folder, "uri")) |uri| try self.addRoot(uri);
                }
            }
        }
        // Clients from before workspace folders name one root.
        if (self.roots.items.len == 0) {
            if (getStr(params, "rootUri")) |uri| try self.addRoot(uri);
        }
        self.initialized = true;

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginObject();
        {
            try jw.objectField("capabilities");
            try jw.beginObject();
            try jw.objectField("positionEncoding");
            try jw.write(self.encoding.name());
            try jw.objectField("textDocumentSync");
            try jw.beginObject();
            try jw.objectField("openClose");
            try jw.write(true);
            // Incremental sync: a change carries the range that it replaces.
            try jw.objectField("change");
            try jw.write(2);
            try jw.objectField("save");
            try jw.write(true);
            try jw.endObject();
            try jw.objectField("documentFormattingProvider");
            try jw.write(true);
            try jw.objectField("documentRangeFormattingProvider");
            try jw.write(true);
            try jw.objectField("callHierarchyProvider");
            try jw.write(true);
            try jw.objectField("documentSymbolProvider");
            try jw.write(true);
            try jw.objectField("foldingRangeProvider");
            try jw.write(true);
            try jw.objectField("hoverProvider");
            try jw.write(true);
            try jw.objectField("definitionProvider");
            try jw.write(true);
            try jw.objectField("referencesProvider");
            try jw.write(true);
            try jw.objectField("workspaceSymbolProvider");
            try jw.write(true);
            try jw.objectField("semanticTokensProvider");
            try jw.beginObject();
            try jw.objectField("legend");
            try jw.beginObject();
            try jw.objectField("tokenTypes");
            try jw.beginArray();
            for (semantic_types) |name_| try jw.write(name_);
            try jw.endArray();
            try jw.objectField("tokenModifiers");
            try jw.beginArray();
            try jw.write("readonly");
            try jw.endArray();
            try jw.endObject();
            try jw.objectField("full");
            try jw.write(true);
            try jw.objectField("range");
            try jw.write(true);
            try jw.endObject();
            try jw.objectField("selectionRangeProvider");
            try jw.write(true);
            try jw.objectField("documentLinkProvider");
            try jw.beginObject();
            try jw.objectField("resolveProvider");
            try jw.write(false);
            try jw.endObject();
            try jw.objectField("typeDefinitionProvider");
            try jw.write(true);
            try jw.objectField("implementationProvider");
            try jw.write(true);
            try jw.objectField("completionProvider");
            try jw.beginObject();
            try jw.objectField("triggerCharacters");
            try jw.beginArray();
            try jw.write(".");
            try jw.endArray();
            try jw.endObject();
            try jw.objectField("signatureHelpProvider");
            try jw.beginObject();
            try jw.objectField("triggerCharacters");
            try jw.beginArray();
            try jw.write("(");
            try jw.write(",");
            try jw.endArray();
            try jw.endObject();
            try jw.objectField("documentHighlightProvider");
            try jw.write(true);
            try jw.objectField("renameProvider");
            try jw.beginObject();
            try jw.objectField("prepareProvider");
            try jw.write(true);
            try jw.endObject();
            try jw.objectField("codeActionProvider");
            try jw.beginObject();
            try jw.objectField("codeActionKinds");
            try jw.beginArray();
            try jw.write("quickfix");
            try jw.endArray();
            try jw.endObject();
            try jw.objectField("inlayHintProvider");
            try jw.write(true);
            try jw.endObject();

            try jw.objectField("serverInfo");
            try jw.beginObject();
            try jw.objectField("name");
            try jw.write(name);
            try jw.objectField("version");
            try jw.write(c.version());
            try jw.endObject();
        }
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    // -----------------------------------
    // [ Documents ]
    // -----------------------------------

    fn onDidOpen(self: *Server, params: Value) !void {
        const item = getPath(params, &.{"textDocument"}) orelse return error.InvalidParams;
        const uri = getStr(item, "uri") orelse return error.InvalidParams;
        const text = getStr(item, "text") orelse return error.InvalidParams;
        try self.setDocument(uri, text, getInt(item, "version"));
    }

    /// Asks the client to tell when a `.cy` file changes outside of the editor: a `git checkout`, a generator, another
    /// editor. Without it such a file is read again only after the next document is opened, saved or closed.
    fn onInitialized(self: *Server) !void {
        if (!self.watch_files) return;
        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try jw.beginObject();
        try jw.objectField("jsonrpc");
        try jw.write("2.0");
        try jw.objectField("id");
        try jw.write("cyber-lsp/watch");
        try jw.objectField("method");
        try jw.write("client/registerCapability");
        try jw.objectField("params");
        try jw.beginObject();
        try jw.objectField("registrations");
        try jw.beginArray();
        try jw.beginObject();
        try jw.objectField("id");
        try jw.write("cyber-lsp/watch");
        try jw.objectField("method");
        try jw.write("workspace/didChangeWatchedFiles");
        try jw.objectField("registerOptions");
        try jw.beginObject();
        try jw.objectField("watchers");
        try jw.beginArray();
        try jw.beginObject();
        try jw.objectField("globPattern");
        try jw.write("**/*.cy");
        try jw.endObject();
        try jw.endArray();
        try jw.endObject();
        try jw.endObject();
        try jw.endArray();
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    fn markAllDirty(self: *Server) void {
        var iter = self.docs.valueIterator();
        while (iter.next()) |doc| doc.*.dirty = true;
        self.compiled = null;
    }

    /// Applies the changes in order. A change with a range replaces that range of the text as the changes before it
    /// left it. A change without one is the whole text.
    fn onDidChange(self: *Server, arena: std.mem.Allocator, params: Value) !void {
        const item = getPath(params, &.{"textDocument"}) orelse return error.InvalidParams;
        const uri = getStr(item, "uri") orelse return error.InvalidParams;
        const changes = getPath(params, &.{"contentChanges"}) orelse return error.InvalidParams;
        if (changes != .array or changes.array.items.len == 0) return error.InvalidParams;
        // One buffer takes every change: a replace of all matches comes as thousands of changes in one message.
        var text: std.ArrayList(u8) = .empty;
        var known = false;
        if (self.docs.get(uri)) |doc| {
            try text.appendSlice(arena, doc.text);
            known = true;
        }
        for (changes.array.items) |change| {
            const new_text = getStr(change, "text") orelse return error.InvalidParams;
            const range_v = getPath(change, &.{"range"}) orelse {
                text.clearRetainingCapacity();
                try text.appendSlice(arena, new_text);
                known = true;
                continue;
            };
            // A range edit of a document that was never opened has nothing to apply to.
            if (!known) return error.InvalidParams;
            const start = positionOffset(text.items, getPath(range_v, &.{"start"}), self.encoding) orelse return error.InvalidParams;
            const end = positionOffset(text.items, getPath(range_v, &.{"end"}), self.encoding) orelse return error.InvalidParams;
            if (start > end) return error.InvalidParams;
            try text.replaceRange(arena, start, end - start, new_text);
        }
        try self.setDocument(uri, text.items, getInt(item, "version"));
    }

    fn setDocument(self: *Server, uri: []const u8, text: []const u8, version: ?i64) !void {
        // Any open document can use this one as a module. The server does not track who uses what,
        // so all of them are checked again.
        var iter = self.docs.valueIterator();
        while (iter.next()) |other| other.*.dirty = true;

        self.compiled = null;
        if (self.docs.get(uri)) |doc| {
            const new_text = try self.alloc.dupe(u8, text);
            self.alloc.free(doc.text);
            doc.text = new_text;
            doc.version = version;
            doc.dirty = true;
            return;
        }
        const path = try documentPath(self.alloc, uri);
        errdefer self.alloc.free(path);
        // Two uris can name one file (`a%2Ecy` and `a.cy`, or a path through a symbolic link). The compiler
        // knows a source by its path, so there is one document per path: the new one replaces the other.
        if (self.docByPath(path)) |other| {
            try self.closeDocument(other);
        }
        const doc = try self.alloc.create(Document);
        errdefer self.alloc.destroy(doc);
        const uri_dup = try self.alloc.dupe(u8, uri);
        errdefer self.alloc.free(uri_dup);
        const text_dup = try self.alloc.dupe(u8, text);
        errdefer self.alloc.free(text_dup);
        doc.* = .{ .uri = uri_dup, .path = path, .text = text_dup, .version = version };
        try self.docs.put(self.alloc, uri_dup, doc);
        self.files_listed = false;
    }

    fn onDidClose(self: *Server, params: Value) !void {
        const uri = getStr(getPath(params, &.{"textDocument"}) orelse return error.InvalidParams, "uri") orelse return error.InvalidParams;
        const doc = self.docs.get(uri) orelse return;
        try self.closeDocument(doc);
    }

    fn closeDocument(self: *Server, doc: *Document) !void {
        _ = self.docs.remove(doc.uri);
        self.compiled = null;
        self.files_listed = false;
        defer {
            doc.deinit(self.alloc);
            self.alloc.destroy(doc);
        }
        // A document that used this one as a module now reads the file on disk instead of the editor's text.
        var iter = self.docs.valueIterator();
        while (iter.next()) |other| other.*.dirty = true;
        // The diagnostics of a closed document go away with it. A module that is open has its diagnostics from
        // its own check, and they stay.
        try self.publish(doc.uri, null, &.{});
        for (doc.related.items) |related| {
            if (self.docs.contains(related)) continue;
            try self.publish(related, null, &.{});
        }
    }

    fn docOf(self: *Server, params: Value) !*Document {
        const uri = getStr(getPath(params, &.{"textDocument"}) orelse return error.InvalidParams, "uri") orelse return error.InvalidParams;
        return self.docs.get(uri) orelse error.InvalidParams;
    }

    fn docByPath(self: *Server, path: []const u8) ?*Document {
        var iter = self.docs.valueIterator();
        while (iter.next()) |doc| {
            if (std.mem.eql(u8, doc.*.path, path)) return doc.*;
        }
        return null;
    }

    // -----------------------------------
    // [ Diagnostics ]
    // -----------------------------------

    fn analyze(self: *Server, doc: *Document) !void {
        doc.dirty = false;
        // The sources of other modules are read into the arena of this check.
        self.dropLines();
        defer self.dropLines();

        var arena_state: std.heap.ArenaAllocator = .init(self.alloc);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        // The document is checked as a program of its own. The VM is reset first, so one check leaves
        // nothing behind for the next. Nothing is run and no code is generated.
        const code = self.compile(doc);

        var groups: std.ArrayList(Group) = .empty;
        try groups.append(arena, .{ .uri = doc.uri });

        if (code == c.ErrorCompile) {
            const count = c.vm_compile_report_count(self.vm);
            var i: usize = 0;
            while (i < count) : (i += 1) {
                var rep: c.Report = undefined;
                if (!c.vm_compile_report(self.vm, i, &rep)) break;
                const msg = try validText(arena, c.from_bytes(rep.msg));

                var notes: std.ArrayList(Note) = .empty;
                var note: c.Report = undefined;
                var j: usize = 0;
                while (c.vm_compile_report_note(self.vm, i, j, &note)) : (j += 1) {
                    // A note without a place has nothing to point at.
                    if (!note.has_loc) continue;
                    // Nor has a note inside a standard module, which has no document.
                    if (!self.hasDocument(doc, note)) continue;
                    const note_msg = c.from_bytes(note.msg);
                    try notes.append(arena, .{
                        .uri = try self.uriOfReport(arena, doc, note),
                        .range = try self.rangeOfReport(arena, doc, note),
                        // The call that expanded the template that the error is in has no message.
                        .msg = if (note_msg.len > 0) try validText(arena, note_msg) else "Template expanded here.",
                    });
                }

                const uri = try self.uriOfReport(arena, doc, rep);
                const range = try self.rangeOfReport(arena, doc, rep);
                if (std.mem.eql(u8, uri, doc.uri)) {
                    var fix: ?TextFix = null;
                    if (rep.has_fix and rep.fix_pos <= rep.fix_end_pos and rep.fix_end_pos <= doc.text.len) {
                        fix = .{
                            .range = .{
                                .start = self.positionIn(doc.text, rep.fix_pos),
                                .end = self.positionIn(doc.text, rep.fix_end_pos),
                            },
                            .new_text = try validText(arena, c.from_bytes(rep.fix_text)),
                            .title = try validText(arena, c.from_bytes(rep.fix_title)),
                        };
                    }
                    try groups.items[0].diags.append(arena, .{ .range = range, .msg = msg, .notes = notes.items, .fix = fix });
                    continue;
                }

                // The error is in a module that the document uses. A module with a file gets the diagnostic.
                // A standard module (`core`) is embedded in the server and has no document to show it in.
                const has_document = self.hasDocument(doc, rep);
                if (has_document) {
                    const group = try groupOf(arena, &groups, uri);
                    try group.diags.append(arena, .{ .range = range, .msg = msg, .notes = notes.items });
                }
                // The document gets a diagnostic that points to the error. It is at the place in the document that led
                // there (the outermost call that expanded a template), or at the start of the document.
                var at = Range.zero;
                for (notes.items) |n| {
                    if (std.mem.eql(u8, n.uri, doc.uri)) at = n.range;
                }
                var origin: []const Note = notes.items;
                if (has_document) {
                    const one = try arena.alloc(Note, 1);
                    one[0] = .{ .uri = uri, .range = range, .msg = msg };
                    origin = one;
                }
                try groups.items[0].diags.append(arena, .{
                    .range = at,
                    .msg = try std.fmt.allocPrint(arena, "In `{s}`: {s}", .{ try validText(arena, c.from_bytes(rep.uri)), msg }),
                    .notes = origin,
                });
            }
        } else if (code != c.Success) {
            try groups.items[0].diags.append(arena, .{
                .range = Range.zero,
                .msg = try std.fmt.allocPrint(arena, "The document could not be checked (result {}).", .{code}),
            });
        }
        try self.hintDiagnostics(arena, doc, &groups.items[0].diags);

        // The diagnostics of another open document come from its own check. Two checks that publish for the
        // same document would replace each other's result.
        var i: usize = 1;
        while (i < groups.items.len) {
            if (self.docs.contains(groups.items[i].uri)) {
                _ = groups.orderedRemove(i);
            } else {
                i += 1;
            }
        }
        for (groups.items, 0..) |group, group_i| {
            try self.publish(group.uri, if (group_i == 0) doc.version else null, group.diags.items);
        }

        // A module that had an error in the last check and has none now is cleared. A module that has been opened
        // since has its diagnostics from its own check: an empty list from here would replace them.
        for (doc.related.items) |old| {
            if (self.docs.contains(old)) continue;
            var still = false;
            for (groups.items[1..]) |group| {
                if (std.mem.eql(u8, group.uri, old)) still = true;
            }
            if (!still) try self.publish(old, null, &.{});
        }
        for (doc.related.items) |old| self.alloc.free(old);
        doc.related.clearRetainingCapacity();
        for (groups.items[1..]) |group| {
            const dup = try self.alloc.dupe(u8, group.uri);
            errdefer self.alloc.free(dup);
            try doc.related.append(self.alloc, dup);
        }
    }

    /// Appends a diagnostic for each hint of the compiler for the checked document that is worth one:
    /// - statements that wait for the fibers of a `scope` block (information)
    /// - names that are never used (warning, faded)
    /// - a pattern literal of `regex.compile` or `peg.compile` that does not compile (error)
    /// - the `else` of a `switch` on an error set that takes names of the set (hint, with the edit that names
    ///   them)
    fn hintDiagnostics(self: *Server, arena: std.mem.Allocator, doc: *Document, diags: *std.ArrayList(Diagnostic)) !void {
        var ptr: [*c]const c.Hint = null;
        const count = c.vm_symbol_hints(self.vm, &ptr);
        for (0..count) |i| {
            const hint = ptr[i];
            if (hint.pos > hint.end_pos or hint.end_pos > doc.text.len) continue;
            const detail = c.from_bytes(hint.detail);
            var start: usize = hint.pos;
            var end: usize = hint.end_pos;
            var diag: Diagnostic = undefined;
            switch (hint.kind) {
                c.HintScopeExit => {
                    // The keyword is enough to point at.
                    end = @min(end, start + detail.len);
                    const msg = if (std.mem.eql(u8, detail, "return"))
                        "`return` waits for the fibers of the `scope` block before it leaves, and its value is computed after them. An error of a fiber leaves in its place."
                    else
                        try std.fmt.allocPrint(arena, "`{s}` waits for the fibers of the `scope` block before it leaves the block. An error of a fiber leaves in its place.", .{detail});
                    diag = .{ .range = undefined, .msg = msg, .severity = 3, .code = assist.code_scope_exit };
                },
                c.HintUnusedLocal => {
                    diag = .{
                        .range = undefined,
                        .msg = try std.fmt.allocPrint(arena, "`{s}` is never used. Prefix it with `_` to keep it.", .{detail}),
                        .severity = 2,
                        .code = assist.code_unused_local,
                        .unnecessary = true,
                    };
                },
                c.HintPatternLiteral => {
                    const lit = doc.text[start..end];
                    const err = (try self.checkPattern(detail, lit)) orelse continue;
                    // The offset is into the value of the literal. Without escapes it is the text after the quote.
                    const quote: usize = if (std.mem.startsWith(u8, lit, "'''") or std.mem.startsWith(u8, lit, "\"\"\"") or std.mem.startsWith(u8, lit, "```")) 3 else 1;
                    const body = lit[@min(quote, lit.len)..lit.len -| quote];
                    const raw = lit.len > 0 and lit[0] == '`';
                    if ((raw or std.mem.indexOfScalar(u8, body, '\\') == null) and err.pos < body.len) {
                        start += quote + err.pos;
                        end = start + (std.unicode.utf8ByteSequenceLength(doc.text[start]) catch 1);
                    }
                    diag = .{
                        .range = undefined,
                        .msg = try std.fmt.allocPrint(arena, "`{s}.compile` will fail: {s}", .{ detail, err.msg }),
                        .severity = 1,
                        .code = assist.code_pattern_literal,
                    };
                },
                c.HintSwitchElse => {
                    const names = try std.mem.replaceOwned(u8, arena, detail, ", ", "` and `");
                    diag = .{
                        .range = undefined,
                        .msg = try std.fmt.allocPrint(arena, "This `else` takes `{s}`, and any name that the error set gets later, unchecked. Write `case {s}` to have each checked.", .{ names, detail }),
                        .severity = 4,
                        .code = assist.code_switch_else,
                        .fix = .{
                            .range = .{
                                .start = self.positionIn(doc.text, start),
                                .end = self.positionIn(doc.text, end),
                            },
                            .new_text = try std.fmt.allocPrint(arena, "case {s}", .{detail}),
                            .title = "Name the cases that `else` takes",
                        },
                    };
                },
                c.HintUnusedUse => {
                    // The statement without the line break.
                    while (end > start and std.ascii.isWhitespace(doc.text[end - 1])) end -= 1;
                    diag = .{
                        .range = undefined,
                        // The range of an item of `use { a, b } from 'mod'` is its name alone.
                        .msg = if (end - start == detail.len)
                            try std.fmt.allocPrint(arena, "`{s}` is never used.", .{detail})
                        else
                            try std.fmt.allocPrint(arena, "The module `{s}` is never used.", .{detail}),
                        .severity = 2,
                        .code = assist.code_unused_use,
                        .unnecessary = true,
                    };
                },
                else => continue,
            }
            start = @min(start, end);
            diag.range = .{
                .start = self.positionIn(doc.text, start),
                .end = self.positionIn(doc.text, end),
            };
            try diags.append(arena, diag);
        }
    }

    /// Quick fixes for the diagnostics that the client sends back. A compile error carries the edit of the
    /// compiler in `data.fix`. A diagnostic of the server (an unused name) gets its edit from `assist.quickFix`.
    fn onCodeAction(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        if (getPath(params, &.{ "context", "diagnostics" })) |diags| {
            if (diags == .array) {
                for (diags.array.items) |diag| {
                    var fix: assist.Fix = undefined;
                    if (getPath(diag, &.{ "data", "fix" })) |data_fix| {
                        const new_text = getStr(data_fix, "newText") orelse continue;
                        const start = self.offsetAt(doc, getPath(data_fix, &.{ "range", "start" })) orelse continue;
                        const end = self.offsetAt(doc, getPath(data_fix, &.{ "range", "end" })) orelse continue;
                        if (start > end) continue;
                        const title = getStr(data_fix, "title") orelse "";
                        fix = .{
                            .title = if (title.len > 0) title else try std.fmt.allocPrint(arena, "Change to `{s}`", .{new_text}),
                            .start = start,
                            .end = end,
                            .new_text = new_text,
                        };
                    } else {
                        const code = getStr(diag, "code") orelse continue;
                        const range_v = getPath(diag, &.{"range"}) orelse continue;
                        const start = self.offsetAt(doc, getPath(range_v, &.{"start"})) orelse continue;
                        const end = self.offsetAt(doc, getPath(range_v, &.{"end"})) orelse continue;
                        fix = (try assist.quickFix(arena, doc.text, start, end, code)) orelse continue;
                    }
                    try jw.beginObject();
                    try jw.objectField("title");
                    try jw.write(fix.title);
                    try jw.objectField("kind");
                    try jw.write("quickfix");
                    try jw.objectField("isPreferred");
                    try jw.write(true);
                    try jw.objectField("diagnostics");
                    try jw.beginArray();
                    try jw.write(diag);
                    try jw.endArray();
                    try jw.objectField("edit");
                    try jw.beginObject();
                    try jw.objectField("changes");
                    try jw.beginObject();
                    try jw.objectField(doc.uri);
                    try jw.beginArray();
                    try jw.beginObject();
                    try jw.objectField("range");
                    try writeRange(jw, .{
                        .start = self.positionIn(doc.text, fix.start),
                        .end = self.positionIn(doc.text, fix.end),
                    });
                    try jw.objectField("newText");
                    try jw.write(fix.new_text);
                    try jw.endObject();
                    try jw.endArray();
                    try jw.endObject();
                    try jw.endObject();
                    try jw.endObject();
                }
            }
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// Replies with the inlay hints:
    /// - the type of `x := expr` after the name, unless the initializer already names it
    /// - `waits for fibers` after a statement that waits for the fibers of a `scope` block before it leaves
    /// - the parameter names before the arguments of a call
    fn onInlayHint(self: *Server, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        var start: usize = 0;
        var end: usize = doc.text.len;
        if (getPath(params, &.{"range"})) |range_v| {
            start = self.offsetAt(doc, getPath(range_v, &.{"start"})) orelse 0;
            end = self.offsetAt(doc, getPath(range_v, &.{"end"})) orelse doc.text.len;
        }
        if (self.compiled != doc) _ = self.compile(doc);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        var ptr: [*c]const c.Hint = null;
        const count = c.vm_symbol_hints(self.vm, &ptr);
        for (0..count) |i| {
            const hint = ptr[i];
            if (hint.pos > hint.end_pos or hint.end_pos > doc.text.len) continue;
            if (hint.pos < start or hint.pos > end) continue;
            const detail = c.from_bytes(hint.detail);
            var label: []const u8 = undefined;
            var at: usize = hint.end_pos;
            var kind: ?u8 = null;
            var pad_left = true;
            var label_buf: [128]u8 = undefined;
            switch (hint.kind) {
                c.HintLocalType => {
                    // Only `x := init`: a declared type is in the source already.
                    var rest = std.mem.trimStart(u8, doc.text[hint.end_pos..], " \t");
                    if (!std.mem.startsWith(u8, rest, ":=")) continue;
                    rest = rest[2..];
                    const line_end = std.mem.findScalar(u8, rest, '\n') orelse rest.len;
                    if (assist.typeIsWritten(rest[0..line_end], detail)) continue;
                    label = detail;
                    kind = 1;
                },
                c.HintScopeExit => {
                    label = "waits for fibers";
                    // After the statement, on its first line.
                    const line_end = std.mem.findScalarPos(u8, doc.text, hint.pos, '\n') orelse doc.text.len;
                    at = @min(hint.end_pos, line_end);
                    while (at > hint.pos and std.ascii.isWhitespace(doc.text[at - 1])) at -= 1;
                },
                c.HintParamName => {
                    // Before the argument: `add(first: 1, second: 2)`.
                    label = std.fmt.bufPrint(&label_buf, "{s}:", .{detail}) catch continue;
                    at = hint.pos;
                    kind = 2;
                    pad_left = false;
                },
                else => continue,
            }
            try jw.beginObject();
            try jw.objectField("position");
            try writePosition(jw, self.positionIn(doc.text, at));
            try jw.objectField("label");
            try jw.write(label);
            if (kind) |k| {
                try jw.objectField("kind");
                try jw.write(k);
            }
            try jw.objectField(if (pad_left) "paddingLeft" else "paddingRight");
            try jw.write(true);
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// The byte offset of an LSP position object in the document. Null when it is not one.
    fn offsetAt(self: *Server, doc: *Document, pos_v: ?Value) ?usize {
        return positionOffset(doc.text, pos_v, self.encoding);
    }

    /// Compiles `text` as the source `path` without running it. The VM then no longer holds the compile of a document.
    fn compileText(self: *Server, path: []const u8, text: []const u8) c.ResultCode {
        var config = c.defaultCompileConfig();
        config.skip_codegen = true;
        const code = c.vm_compile(self.vm, path, text, config);
        self.compiled = null;
        return code;
    }

    fn compile(self: *Server, doc: *Document) c.ResultCode {
        const code = self.compileText(doc.path, doc.text);
        self.compiled = doc;
        self.compiled_code = code;
        return code;
    }

    /// Writes to `out` what the compiler knows about the position in `params`, and returns the document. Null if there
    /// is nothing at the position. The VM holds one compile: if it is not the one of this document, the document is
    /// compiled again first.
    fn symbolAt(self: *Server, params: Value, out: *c.SymbolInfo) !?*Document {
        const doc = try self.docOf(params);
        const offset = try self.offsetOf(doc, params);
        if (self.compiled != doc) {
            _ = self.compile(doc);
        }
        if (!c.vm_symbol_at(self.vm, @intCast(offset), out)) return null;
        return doc;
    }

    /// The text of a source that the compiler names `path`, to convert offsets in it. Null if it cannot be read.
    fn sourceOf(self: *Server, arena: std.mem.Allocator, doc: *Document, path: []const u8) ?[]const u8 {
        if (path.len == 0 or std.mem.eql(u8, path, doc.path)) return doc.text;
        if (self.docByPath(path)) |other| return other.text;
        if (!std.Io.Dir.path.isAbsolute(path)) return null;
        return std.Io.Dir.cwd().readFileAlloc(stdx.io(), path, arena, .limited(1 << 26)) catch null;
    }

    fn onHover(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        var info: c.SymbolInfo = undefined;
        const doc = (try self.symbolAt(params, &info)) orelse return self.replyNull(id);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginObject();
        try jw.objectField("contents");
        try jw.beginObject();
        try jw.objectField("kind");
        try jw.write("markdown");
        try jw.objectField("value");
        // The doc comment of a declaration in a source that the server can read.
        var doc_text: []const u8 = "";
        if (info.has_def and info.kind == c.SymbolDecl) {
            if (self.sourceOf(arena, doc, c.from_bytes(info.def_uri))) |src| {
                doc_text = try assist.docComment(arena, src, info.def_pos);
            }
        }
        const value = if (doc_text.len > 0)
            try std.fmt.allocPrint(arena, "```cyber\n{s}\n```\n\n{s}", .{ c.from_bytes(info.detail), doc_text })
        else
            try std.fmt.allocPrint(arena, "```cyber\n{s}\n```", .{c.from_bytes(info.detail)});
        try jw.write(value);
        try jw.endObject();
        try jw.objectField("range");
        try writeRange(jw, .{
            .start = self.positionIn(doc.text, info.pos),
            .end = self.positionIn(doc.text, info.end_pos),
        });
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    fn onDefinition(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        var info: c.SymbolInfo = undefined;
        const doc = (try self.symbolAt(params, &info)) orelse return self.replyNull(id);
        if (!info.has_def) return self.replyNull(id);
        // A declaration in a standard module has no document to go to.
        const path = c.from_bytes(info.def_uri);
        const src = self.sourceOf(arena, doc, path) orelse return self.replyNull(id);
        if (info.def_end_pos > src.len) return self.replyNull(id);
        const uri = if (std.mem.eql(u8, path, doc.path))
            doc.uri
        else if (self.docByPath(path)) |other|
            other.uri
        else
            try pathToUri(arena, path);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginObject();
        try jw.objectField("uri");
        try jw.write(uri);
        try jw.objectField("range");
        try writeRange(jw, .{
            .start = self.positionIn(src, info.def_pos),
            .end = self.positionIn(src, info.def_end_pos),
        });
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    /// Replies with the declaration of the type of the name or expression at the position: of `Vec2` for a local
    /// `v &Vec2` or `?Vec2`. Null for a type without a declaration in a file (`int`, a type of a standard module).
    fn onTypeDefinition(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const offset = try self.offsetOf(doc, params);
        if (self.compiled != doc) _ = self.compile(doc);
        var info: c.SymbolInfo = undefined;
        if (!c.vm_type_def_at(self.vm, @intCast(offset), &info) or !info.has_def) return self.replyNull(id);
        const loc: c.Location = .{ .uri = info.def_uri, .pos = info.def_pos, .end_pos = info.def_end_pos };
        // A type of a standard module has no document to go to.
        if (self.sourceOf(arena, doc, c.from_bytes(info.def_uri)) == null) return self.replyNull(id);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        try self.writeLocation(arena, jw, doc, loc);
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// Replies with the types that implement the trait at the position, or with the methods that implement the trait
    /// method there. Only the types that the document and its modules declare are known: the document is what was
    /// compiled.
    fn onImplementation(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const offset = try self.offsetOf(doc, params);
        if (self.compiled != doc) _ = self.compile(doc);
        var ptr: [*c]const c.Location = null;
        const len = c.vm_implementations_at(self.vm, @intCast(offset), &ptr);
        if (len == 0 or ptr == null) return self.replyNull(id);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        for (ptr[0..len]) |loc| try self.writeLocation(arena, jw, doc, loc);
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// Writes a place that the compiler names, if it is in a source that the server can read. A standard module has
    /// no document to go to.
    fn writeLocation(self: *Server, arena: std.mem.Allocator, jw: *std.json.Stringify, doc: *Document, loc: c.Location) !void {
        const path = c.from_bytes(loc.uri);
        const src = self.sourceOf(arena, doc, path) orelse return;
        if (loc.pos > loc.end_pos or loc.end_pos > src.len) return;
        const uri = if (std.mem.eql(u8, path, doc.path))
            doc.uri
        else if (self.docByPath(path)) |other|
            other.uri
        else
            try pathToUri(arena, path);
        try jw.beginObject();
        try jw.objectField("uri");
        try jw.write(uri);
        try jw.objectField("range");
        try writeRange(jw, .{
            .start = self.positionIn(src, loc.pos),
            .end = self.positionIn(src, loc.end_pos),
        });
        try jw.endObject();
    }

    /// Replies, for each position, with the ranges that "expand selection" steps through, as a chain from the
    /// smallest to the whole document (`select.selectionRanges`).
    fn onSelectionRange(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const positions = getPath(params, &.{"positions"}) orelse return error.InvalidParams;
        if (positions != .array) return error.InvalidParams;

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        for (positions.array.items) |pos_v| {
            const offset = self.offsetAt(doc, pos_v) orelse return error.InvalidParams;
            const ranges = try select.selectionRanges(arena, doc.text, offset);
            // Each range holds the next larger one as its `parent`. The largest has none.
            for (ranges, 0..) |range, i| {
                if (i > 0) try jw.objectField("parent");
                try jw.beginObject();
                try jw.objectField("range");
                try writeRange(jw, .{
                    .start = self.positionIn(doc.text, range.start),
                    .end = self.positionIn(doc.text, range.end),
                });
            }
            for (ranges) |_| try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// Replies with a link for the path or the url of each `use` statement. A path is relative to the document.
    fn onDocumentLink(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const links = try select.useLinks(arena, doc.text);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        for (links) |link| {
            var target: []const u8 = undefined;
            if (std.mem.startsWith(u8, link.spec, "http://") or std.mem.startsWith(u8, link.spec, "https://")) {
                target = link.spec;
            } else {
                // `use { cos } from 'math'`: a module of the standard library has no file.
                if (isStdModule(link.spec)) continue;
                // A document that has no file has no directory for the path to start from.
                if (!std.Io.Dir.path.isAbsolute(doc.path)) continue;
                const dir = std.Io.Dir.path.dirname(doc.path) orelse continue;
                const path = try std.Io.Dir.path.resolve(arena, &.{ dir, link.spec });
                target = try pathToUri(arena, path);
            }
            try jw.beginObject();
            try jw.objectField("range");
            try writeRange(jw, .{
                .start = self.positionIn(doc.text, link.start),
                .end = self.positionIn(doc.text, link.end),
            });
            try jw.objectField("target");
            try jw.write(target);
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// The byte offset of `params.position`. A missing or negative position is invalid.
    fn offsetOf(self: *Server, doc: *Document, params: Value) !usize {
        return self.offsetAt(doc, getPath(params, &.{"position"})) orelse error.InvalidParams;
    }

    /// Compiles `text` in place of the document. Returns whether it got past the parser: after a syntax error
    /// the compiler has resolved nothing that could be asked about.
    fn compilePatched(self: *Server, doc: *Document, text: []const u8) bool {
        const code = self.compileText(doc.path, text);
        if (code != c.ErrorCompile) return code == c.Success;
        var rep: c.Report = undefined;
        if (!c.vm_compile_report(self.vm, 0, &rep)) return false;
        return rep.kind == c.ReportCompileError;
    }

    /// Replies with the members of the receiver or the names in scope, as the compiler lists them. The source around
    /// the cursor is patched until it parses (`complete.zig`). The client filters the list by what is typed and orders it
    /// by `sortText` (`rank.zig`).
    fn onCompletion(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const offset = try self.offsetOf(doc, params);
        // In the braces of `use { a, b } from 'mod'`: what the module declares, without the names that are there.
        const use_items = try complete.useItems(arena, doc.text, offset, true);
        const place: complete.Place = if (use_items == null) try complete.placeOf(arena, doc.text, offset) else .none;

        var items: []const c.Item = &.{};
        if (use_items) |use| b: {
            if (use.text == null) break :b;
            var ptr: [*c]const c.Item = null;
            var len: usize = 0;
            // A name in the braces that the module does not have ends the compile before the members are known.
            for ([_]bool{ true, false }) |keep_listed| {
                const patch = if (keep_listed) use else (try complete.useItems(arena, doc.text, offset, false)).?;
                if (!self.compilePatched(doc, patch.text.?)) continue;
                len = c.vm_members_at(self.vm, @intCast(patch.pos), &ptr);
                if (len > 0 and ptr != null) break;
                if (use.listed.len == 0) break;
            }
            if (len == 0 or ptr == null) break :b;
            var left: std.ArrayList(c.Item) = .empty;
            next: for (ptr[0..len]) |item| {
                for (use.listed) |listed| {
                    if (std.mem.eql(u8, listed, c.from_bytes(item.name))) continue :next;
                }
                try left.append(arena, item);
            }
            items = left.items;
        }
        if (place == .use_) items = &std_module_items;
        var attempt: usize = 0;
        while (place != .none and place != .use_ and attempt < complete.num_attempts) : (attempt += 1) {
            const patch = (try complete.patchCompletion(arena, doc.text, offset, attempt)) orelse continue;
            if (!self.compilePatched(doc, patch.text)) continue;
            var ptr: [*c]const c.Item = null;
            const len = switch (patch.kind) {
                .member => c.vm_members_at(self.vm, @intCast(patch.pos), &ptr),
                .scope => c.vm_names_at(self.vm, @intCast(patch.pos), &ptr),
            };
            if (len == 0 or ptr == null) continue;
            items = ptr[0..len];
            break;
        }
        const typed = complete.typedAt(doc.text, offset);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginObject();
        try jw.objectField("isIncomplete");
        try jw.write(false);
        try jw.objectField("items");
        try jw.beginArray();
        for (items) |item| {
            try jw.beginObject();
            try jw.objectField("label");
            try jw.write(c.from_bytes(item.name));
            try jw.objectField("kind");
            try jw.write(completionKind(item));
            try jw.objectField("detail");
            try jw.write(c.from_bytes(item.detail));
            try jw.objectField("sortText");
            // The client compares the texts, so every rank has the same number of digits.
            try jw.print("\"{x:0>8}\"", .{rank.rank(if (use_items == null) place else .member, item, typed)});
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    fn isStdModule(spec: []const u8) bool {
        for (cli.std_mod_names) |mod| {
            if (std.mem.eql(u8, mod, spec)) return true;
        }
        return false;
    }

    /// What can follow `use`.
    const std_module_items = b: {
        var items: [cli.std_mod_names.len]c.Item = undefined;
        for (cli.std_mod_names, 0..) |mod, i| {
            items[i] = .{
                .name = c.to_bytes(mod),
                .detail = c.to_bytes("module " ++ mod),
                .kind = c.ItemModule,
                .origin = c.OriginModule,
            };
        }
        break :b items;
    };

    /// `CompletionItemKind` of the protocol.
    fn completionKind(item: c.Item) u8 {
        return switch (item.kind) {
            c.ItemLocal, c.ItemGlobal => 6,
            c.ItemMethod => 2,
            c.ItemFunction => 3,
            c.ItemType => 22,
            c.ItemField => 5,
            c.ItemCase => 20,
            c.ItemConstant => 21,
            c.ItemModule => 9,
            else => 1,
        };
    }

    /// The header of the function whose call the cursor is in, and the argument it is at.
    fn onSignatureHelp(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const offset = try self.offsetOf(doc, params);
        const call = (try complete.enclosingCall(arena, doc.text, offset)) orelse return self.replyNull(id);

        var label: []const u8 = "";
        var attempt: usize = 0;
        while (attempt < 2) : (attempt += 1) {
            const text = (try complete.patchCall(arena, doc.text, offset, call, attempt)) orelse continue;
            if (!self.compilePatched(doc, text)) continue;
            var info: c.SymbolInfo = undefined;
            // The name that is called ends where the arguments begin. Its place is the same in the patch.
            if (!c.vm_symbol_at(self.vm, @intCast(call.callee_end), &info)) continue;
            if (info.kind != c.SymbolDecl or info.end_pos != call.callee_end) continue;
            const detail = c.from_bytes(info.detail);
            if (!std.mem.startsWith(u8, detail, "fn ")) continue;
            label = try arena.dupe(u8, detail);
            break;
        }
        if (label.len == 0) return self.replyNull(id);
        // `fn add(a int) -> int (+1 overloads)`: the note is not part of the header.
        if (std.mem.find(u8, label, " (+")) |note| label = label[0..note];
        const sig_params = try complete.signatureParams(arena, label);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginObject();
        try jw.objectField("signatures");
        try jw.beginArray();
        try jw.beginObject();
        try jw.objectField("label");
        try jw.write(label);
        try jw.objectField("parameters");
        try jw.beginArray();
        for (sig_params) |param| {
            try jw.beginObject();
            try jw.objectField("label");
            try jw.write(label[param.start..param.end]);
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try jw.endArray();
        try jw.objectField("activeSignature");
        try jw.write(0);
        try jw.objectField("activeParameter");
        try jw.write(call.arg);
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    /// The places in the document that name what `info` describes. Owned by the VM until its next call.
    fn rangesOf(self: *Server, info: c.SymbolInfo) []const c.Range {
        var ptr: [*c]const c.Range = null;
        const len = c.vm_symbol_refs(self.vm, info.pos, &ptr);
        if (len == 0 or ptr == null) return &.{};
        return ptr[0..len];
    }

    fn rangeIn(self: *Server, doc: *Document, range: c.Range) Range {
        return .{
            .start = self.positionIn(doc.text, range.pos),
            .end = self.positionIn(doc.text, range.end_pos),
        };
    }

    fn addRoot(self: *Server, uri: []const u8) !void {
        // The canonical path, like the paths of the documents and of the modules that the compiler resolves.
        const path = try documentPath(self.alloc, uri);
        errdefer self.alloc.free(path);
        self.files_listed = false;
        // Only a folder on disk can be listed.
        if (!std.Io.Dir.path.isAbsolute(path)) {
            self.alloc.free(path);
            return;
        }
        try self.roots.append(self.alloc, path);
    }

    const Source = struct {
        path: []const u8,
        uri: []const u8,
        text: []const u8,
    };

    /// The sources of the workspace: the open documents with the text of the editor, and the `.cy` files of the
    /// workspace folders that are not open, with their paths only (`text` is empty until `load`).
    fn sources(self: *Server, arena: std.mem.Allocator) ![]Source {
        var out: std.ArrayList(Source) = .empty;
        var iter = self.docs.valueIterator();
        while (iter.next()) |doc| {
            try out.append(arena, .{ .path = doc.*.path, .uri = doc.*.uri, .text = doc.*.text });
        }
        const num_open = out.items.len;
        if (!self.files_listed) {
            if (self.files_arena) |*files_arena| files_arena.deinit();
            self.files_arena = std.heap.ArenaAllocator.init(self.alloc);
            self.files = .empty;
            const files_alloc = self.files_arena.?.allocator();
            var budget: workspace.Budget = .{};
            for (self.roots.items) |root| {
                try workspace.collectFiles(files_alloc, root, &self.files, &budget, 0);
            }
            self.files_listed = true;
        }
        for (self.files.items) |path| {
            if (self.docByPath(path) != null) continue;
            try out.append(arena, .{ .path = path, .uri = "", .text = "" });
        }
        // The open documents get a fixed order too: the map has none.
        std.mem.sort(Source, out.items[0..num_open], {}, struct {
            fn lessThan(_: void, x: Source, y: Source) bool {
                return std.mem.order(u8, x.path, y.path) == .lt;
            }
        }.lessThan);
        return out.items;
    }

    /// Reads a source that `sources` listed by path. False if it cannot be read.
    fn load(arena: std.mem.Allocator, src: *Source) !bool {
        if (src.uri.len > 0) return true;
        src.text = workspace.readFile(arena, src.path) orelse return false;
        src.uri = try pathToUri(arena, src.path);
        return true;
    }

    /// The uses of a name. A local is only used in its function. Anything else can be used by every source of
    /// the workspace: each one that has the name in its text is compiled as a program of its own, and the
    /// compiler is asked for the places that name the same declaration.
    fn onReferences(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        var info: c.SymbolInfo = undefined;
        const doc = (try self.symbolAt(params, &info)) orelse return self.replyNull(id);
        var include_decl = true;
        if (getPath(params, &.{ "context", "includeDeclaration" })) |v| {
            include_decl = !(v == .bool and !v.bool);
        }
        // What the VM owns is copied: it compiles other sources below.
        const def_path = try arena.dupe(u8, c.from_bytes(info.def_uri));
        const name_ = try arena.dupe(u8, doc.text[info.pos..info.end_pos]);
        const decl_here = info.has_def and std.mem.eql(u8, def_path, doc.path);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        try self.writeLocations(jw, doc.uri, doc.text, self.rangesOf(info), if (!include_decl and decl_here) info.def_pos else null);

        // A declaration in a standard module has no place that other sources could be matched against.
        const everywhere = info.kind == c.SymbolDecl and info.has_def and
            (decl_here or std.Io.Dir.path.isAbsolute(def_path) or self.docByPath(def_path) != null);
        if (everywhere) {
            var compiled: usize = 0;
            for (try self.sources(arena)) |*src| {
                if (std.mem.eql(u8, src.path, doc.path)) continue;
                if (compiled >= max_reference_compiles) break;
                if (!try load(arena, src)) continue;
                if (!workspace.hasWord(src.text, name_)) continue;
                _ = self.compileText(src.path, src.text);
                compiled += 1;
                var ptr: [*c]const c.Range = null;
                const len = c.vm_symbol_refs_to(self.vm, c.to_bytes(def_path), info.def_pos, &ptr);
                if (len == 0 or ptr == null) continue;
                const declares = std.mem.eql(u8, src.path, def_path);
                try self.writeLocations(jw, src.uri, src.text, ptr[0..len], if (!include_decl and declares) info.def_pos else null);
            }
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// Writes a location for each range. With `skip_decl_at`, the first range at or after that offset is left out,
    /// because it is the name in the declaration.
    fn writeLocations(self: *Server, jw: *std.json.Stringify, uri: []const u8, text: []const u8, ranges: []const c.Range, skip_decl_at: ?u32) !void {
        var skipped = skip_decl_at == null;
        for (ranges) |range| {
            if (range.end_pos > text.len) continue;
            if (!skipped and range.pos >= skip_decl_at.?) {
                skipped = true;
                continue;
            }
            try jw.beginObject();
            try jw.objectField("uri");
            try jw.write(uri);
            try jw.objectField("range");
            try writeRange(jw, .{
                .start = self.positionIn(text, range.pos),
                .end = self.positionIn(text, range.end_pos),
            });
            try jw.endObject();
        }
    }

    /// The declarations of every source of the workspace whose name matches the query. Only the parser runs.
    fn onWorkspaceSymbol(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const query = getStr(params, "query") orelse "";

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        var count: usize = 0;
        for (try self.sources(arena)) |*src| {
            if (count >= max_workspace_symbols) break;
            if (!try load(arena, src)) continue;
            const syms = (try symbols.documentSymbols(arena, src.text)) orelse continue;
            try self.writeWorkspaceSymbols(jw, src.*, syms, "", query, &count);
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    fn writeWorkspaceSymbols(self: *Server, jw: *std.json.Stringify, src: Source, syms: []const symbols.Symbol, container: []const u8, query: []const u8, count: *usize) !void {
        for (syms) |sym| {
            if (count.* >= max_workspace_symbols) return;
            // The locals of a main block are not what a search across files is for.
            if (container.len == 0 and sym.kind == .variable) continue;
            if (workspace.matches(sym.name, query)) {
                count.* += 1;
                try jw.beginObject();
                try jw.objectField("name");
                try jw.write(sym.name);
                try jw.objectField("kind");
                try jw.write(@intFromEnum(sym.kind));
                if (container.len > 0) {
                    try jw.objectField("containerName");
                    try jw.write(container);
                }
                try jw.objectField("location");
                try jw.beginObject();
                try jw.objectField("uri");
                try jw.write(src.uri);
                try jw.objectField("range");
                try writeRange(jw, .{
                    .start = self.positionIn(src.text, sym.name_pos),
                    .end = self.positionIn(src.text, sym.name_end),
                });
                try jw.endObject();
                try jw.endObject();
            }
            try self.writeWorkspaceSymbols(jw, src, sym.children, sym.name, query, count);
        }
    }

    /// Replies with a token for each name that the compiler resolved. The type of the token is what the name refers to.
    /// A name that the compiler did not reach (after the first error of its body) has no token and keeps the color of
    /// the grammar.
    fn onSemanticTokens(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        if (self.compiled != doc) {
            _ = self.compile(doc);
        }
        var ptr: [*c]const c.Token = null;
        const len = c.vm_symbol_tokens(self.vm, &ptr);
        const tokens: []const c.Token = if (len == 0 or ptr == null) &.{} else ptr[0..len];
        // `semanticTokens/range` asks for the tokens that touch a range, which is what an editor shows first.
        var from: usize = 0;
        var to: usize = doc.text.len;
        if (getPath(params, &.{"range"})) |range_v| {
            from = self.offsetAt(doc, getPath(range_v, &.{"start"})) orelse return error.InvalidParams;
            to = self.offsetAt(doc, getPath(range_v, &.{"end"})) orelse return error.InvalidParams;
        }

        // Five numbers per token: the line and the start relative to the token before, the length, the type
        // and the modifiers. The tokens come sorted, so the text is walked once.
        var data: std.ArrayList(u32) = .empty;
        var offset: usize = 0;
        var line: u32 = 0;
        var line_start: usize = 0;
        var prev_line: u32 = 0;
        var prev_char: u32 = 0;
        for (tokens) |token| {
            if (token.end_pos > doc.text.len or token.pos < offset) continue;
            if (token.end_pos < from or token.pos > to) continue;
            const semantic = semanticType(token.kind) orelse continue;
            while (offset < token.pos) : (offset += 1) {
                if (doc.text[offset] == '\n') {
                    line += 1;
                    line_start = offset + 1;
                }
            }
            const char = position.units(doc.text[line_start..token.pos], self.encoding);
            try data.appendSlice(arena, &.{
                line - prev_line,
                if (line == prev_line) char - prev_char else char,
                position.units(doc.text[token.pos..token.end_pos], self.encoding),
                semantic.type,
                semantic.modifiers,
            });
            prev_line = line;
            prev_char = char;
        }

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginObject();
        try jw.objectField("data");
        try jw.beginArray();
        for (data.items) |n| try jw.write(n);
        try jw.endArray();
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    fn onDocumentHighlight(self: *Server, id: ?Value, params: Value) !void {
        var info: c.SymbolInfo = undefined;
        const doc = (try self.symbolAt(params, &info)) orelse return self.replyNull(id);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        for (self.rangesOf(info)) |range| {
            try jw.beginObject();
            try jw.objectField("range");
            try writeRange(jw, self.rangeIn(doc, range));
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// A local or a parameter: all of its uses are in the function that declares it.
    fn isLocal(info: c.SymbolInfo) bool {
        return info.kind == c.SymbolLocal and info.has_def;
    }

    /// Why a declaration cannot be renamed across the workspace, or null if a rename can be tried. Only `onRename`
    /// checks the uses, because that needs a compile of every source that has the name.
    fn declRenameRefusal(self: *Server, arena: std.mem.Allocator, doc: *Document, info: c.SymbolInfo) !?[]const u8 {
        if (info.kind != c.SymbolDecl or !info.has_def) {
            return "Only a local, a parameter or a declaration of the workspace can be renamed.";
        }
        const def_path = c.from_bytes(info.def_uri);
        const name_ = doc.text[info.pos..info.end_pos];
        if (std.mem.startsWith(u8, c.from_bytes(info.detail), "module ")) {
            return try std.fmt.allocPrint(arena, "`{s}` names a module. Rename it in its `use` and where it is used by hand.", .{name_});
        }
        if (!(std.mem.eql(u8, def_path, doc.path) or std.Io.Dir.path.isAbsolute(def_path) or self.docByPath(def_path) != null)) {
            return try std.fmt.allocPrint(arena, "`{s}` is declared in the standard module `{s}`, which cannot be changed.", .{ name_, def_path });
        }
        // An alias (`use tw = lib.twice`, `type Alias = Foo`) is another name for a declaration. A use of the alias is
        // recorded as a use of that declaration, so the uses of the alias are not told apart from the others.
        const def_src = (try self.sourceByPath(arena, def_path)) orelse return null;
        if (info.def_pos > info.def_end_pos or info.def_end_pos > def_src.text.len) return null;
        const decl = def_src.text[info.def_pos..info.def_end_pos];
        // A source that does not tokenize is refused by `renameEverywhere`.
        const named = (try assist.identsNamed(arena, decl, name_)) orelse return null;
        if (named.len == 0) {
            return try std.fmt.allocPrint(arena, "`{s}` is an alias of `{s}`. Rename it in its declaration and where it is used by hand.", .{ name_, c.from_bytes(info.detail) });
        }
        if (try assist.isTypeAlias(arena, decl, name_)) {
            return try std.fmt.allocPrint(arena, "`{s}` is a type alias, whose uses are not told apart from those of its target. Rename it in its declaration and where it is used by hand.", .{name_});
        }
        return null;
    }

    fn onPrepareRename(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        var info: c.SymbolInfo = undefined;
        const doc = (try self.symbolAt(params, &info)) orelse return self.replyNull(id);
        if (!isLocal(info)) {
            if (try self.declRenameRefusal(arena, doc, info)) |msg| {
                // There is nothing to say about what is neither a local nor a declaration (a literal, an expression).
                if (info.kind != c.SymbolDecl) return self.replyNull(id);
                return self.replyError(id, ErrorCode.request_failed, msg);
            }
        }

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        try beginReply(&b.jw, id);
        try b.jw.objectField("result");
        try writeRange(&b.jw, self.rangeIn(doc, .{ .pos = info.pos, .end_pos = info.end_pos }));
        try b.jw.endObject();
        try self.send(&b);
    }

    const RenameEdits = struct {
        uri: []const u8,
        text: []const u8,
        ranges: []const c.Range,
    };

    fn onRename(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const new_name = getStr(params, "newName") orelse return error.InvalidParams;
        var info: c.SymbolInfo = undefined;
        const doc = (try self.symbolAt(params, &info)) orelse {
            return self.replyError(id, ErrorCode.request_failed, "There is nothing to rename here.");
        };
        if (!assist.isIdentifier(new_name)) {
            return self.replyError(id, ErrorCode.request_failed, "The new name is not an identifier.");
        }
        if (assist.isKeyword(new_name)) {
            return self.replyError(id, ErrorCode.request_failed, try std.fmt.allocPrint(arena, "`{s}` is a keyword.", .{new_name}));
        }
        var files: std.ArrayList(RenameEdits) = .empty;
        if (isLocal(info)) {
            // What the VM owns is copied: the check below compiles again.
            const uses = try arena.dupe(c.Range, self.rangesOf(info));
            sortRanges(uses);
            const name_ = try arena.dupe(u8, doc.text[info.pos..info.end_pos]);
            // `symbolAt` left the compile of the document in the VM: it may have errors.
            const before: Compiled = .{ .code = self.compiled_code, .reports = c.vm_compile_report_count(self.vm) };
            if (uses.len > 0) {
                const probe: RenameProbe = .{ .use = uses[0].pos };
                if (try self.renameChangesMeaning(arena, doc.path, doc.text, uses, uses, name_, new_name, probe, before)) |line| {
                    return self.replyError(id, ErrorCode.request_failed, try renameClash(arena, name_, new_name, doc.path, line));
                }
            }
            try files.append(arena, .{ .uri = doc.uri, .text = doc.text, .ranges = uses });
        } else {
            if (try self.declRenameRefusal(arena, doc, info)) |msg| {
                return self.replyError(id, ErrorCode.request_failed, msg);
            }
            if (try self.renameEverywhere(arena, doc, info, new_name, &files)) |msg| {
                return self.replyError(id, ErrorCode.request_failed, msg);
            }
        }

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginObject();
        try jw.objectField("changes");
        try jw.beginObject();
        for (files.items) |file| {
            if (file.ranges.len == 0) continue;
            try jw.objectField(file.uri);
            try jw.beginArray();
            for (file.ranges) |range| {
                try jw.beginObject();
                try jw.objectField("range");
                try writeRange(jw, .{
                    .start = self.positionIn(file.text, range.pos),
                    .end = self.positionIn(file.text, range.end_pos),
                });
                try jw.objectField("newText");
                try jw.write(new_name);
                try jw.endObject();
            }
            try jw.endArray();
        }
        try jw.endObject();
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    /// Appends to `out` the places of a declaration in every source of the workspace that has its name, like
    /// `onReferences`. The sources outside the workspace are not seen. Returns null, or why the declaration cannot be
    /// renamed. It cannot when a source could hold a use that is not known:
    /// - The source has a compile error. Nothing after the error is resolved.
    /// - The source has the name as an identifier where the compiler did not resolve it (a branch of `#if` that was
    ///   not taken, a template without an instance).
    fn renameEverywhere(self: *Server, arena: std.mem.Allocator, doc: *Document, info: c.SymbolInfo, new_name: []const u8, out: *std.ArrayList(RenameEdits)) !?[]const u8 {
        // What the VM owns is copied: it compiles other sources below.
        const def_path = try arena.dupe(u8, c.from_bytes(info.def_uri));
        const def_pos = info.def_pos;
        const def_end = info.def_end_pos;
        const name_ = try arena.dupe(u8, doc.text[info.pos..info.end_pos]);
        var renames_decl = false;
        var compiled: usize = 0;
        // A file made outside the editor since the last listing could use it. A rename is rare: list again.
        self.files_listed = false;
        for (try self.sources(arena)) |*src| {
            if (!try load(arena, src)) continue;
            const idents = (try assist.identsNamed(arena, src.text, name_)) orelse {
                if (!workspace.hasWord(src.text, name_)) continue;
                return try std.fmt.allocPrint(arena, "`{s}` does not tokenize, so the uses of `{s}` in it are not known.", .{ std.Io.Dir.path.basename(src.path), name_ });
            };
            if (idents.len == 0) continue;
            if (compiled >= max_reference_compiles) {
                return try std.fmt.allocPrint(arena, "More than {} sources have the name `{s}`.", .{ max_reference_compiles, name_ });
            }
            const code = self.compileText(src.path, src.text);
            compiled += 1;
            if (code != c.Success) {
                return try std.fmt.allocPrint(arena, "`{s}` has a compile error, so not every use of `{s}` in it is known. Fix it first.", .{ std.Io.Dir.path.basename(src.path), name_ });
            }
            var ptr: [*c]const c.Range = null;
            const len = c.vm_symbol_refs_to(self.vm, c.to_bytes(def_path), def_pos, &ptr);
            // All uses that the compiler found, also those written with another name: the check below compares them.
            const refs: []c.Range = if (len > 0 and ptr != null) try arena.dupe(c.Range, ptr[0..len]) else &.{};
            var ranges: std.ArrayList(c.Range) = .empty;
            {
                for (refs) |range| {
                    // A use that is written with another name (an alias: `use tw = lib.twice`, `type Alias = Foo`)
                    // keeps that name. The name in the declaration of the alias is renamed.
                    if (range.end_pos > src.text.len or !std.mem.eql(u8, src.text[range.pos..range.end_pos], name_)) continue;
                    try ranges.append(arena, range);
                }
            }
            const found = ranges.items.len;
            const declares = std.mem.eql(u8, src.path, def_path);
            // The name of the declaration is the first identifier in it.
            var decl_name_at: ?u32 = null;
            // Every identifier with the name has to be one of the ranges or resolve to something else.
            for (idents) |at| {
                if (declares and decl_name_at == null and at >= def_pos and at < def_end) decl_name_at = at;
                const in_ranges = for (ranges.items[0..found]) |range| {
                    if (range.pos == at) break true;
                } else false;
                if (in_ranges) {
                    if (decl_name_at == at) renames_decl = true;
                    continue;
                }
                var other: c.SymbolInfo = undefined;
                if (c.vm_symbol_at(self.vm, at, &other) and other.pos == at and other.end_pos == at + name_.len) {
                    // The name of another overload: the overloads are one symbol, whose uses are renamed together.
                    if (other.kind == c.SymbolDecl and other.has_def and other.def_pos == def_pos and std.mem.eql(u8, c.from_bytes(other.def_uri), def_path)) {
                        try ranges.append(arena, .{ .pos = at, .end_pos = at + @as(u32, @intCast(name_.len)) });
                    }
                    continue;
                }
                const line = lineAt(src.text, at);
                return try std.fmt.allocPrint(arena, "`{s}` is written at {s}:{} where the compiler did not resolve it (a branch of `#if` that was not taken, or a template that is not used), so it is not known what it names. Rename it by hand.", .{ name_, std.Io.Dir.path.basename(src.path), line });
            }
            sortRanges(ranges.items);
            // In the source of the declaration the new name must not meet another declaration (a function of the
            // same name, a name that is used after it). The sources that only use the declaration are not checked this
            // way: for them the module keeps the old name until the whole edit is applied.
            if (declares and ranges.items.len > 0) {
                const probe: RenameProbe = .{ .decl = .{ .path = def_path, .pos = def_pos } };
                if (try self.renameChangesMeaning(arena, src.path, src.text, ranges.items, refs, name_, new_name, probe, .{ .code = c.Success, .reports = 0 })) |line| {
                    return try renameClash(arena, name_, new_name, src.path, line);
                }
            }
            try out.append(arena, .{ .uri = src.uri, .text = src.text, .ranges = ranges.items });
        }
        if (!renames_decl) {
            return try std.fmt.allocPrint(arena, "The declaration of `{s}` is not in a source of the workspace.", .{name_});
        }
        return null;
    }

    /// Where `renameChangesMeaning` asks the compiler for the uses after the edit: at one of the uses of a local,
    /// or by the declaration of a symbol of the workspace.
    const RenameProbe = union(enum) {
        use: u32,
        decl: struct { path: []const u8, pos: u32 },
    };

    /// The outcome of the compile of a source before a rename.
    const Compiled = struct {
        code: c.ResultCode,
        reports: usize,
    };

    /// Checks that a rename leaves every name referring to what it referred to before. Returns the line (1-based, in
    /// the edited text) of the first difference, or null when there is none.
    ///
    /// `text` is compiled with `new_name` at `edits` (sorted). The compiler must find the uses `uses_before` again,
    /// moved by the edits, and no other. A use that now refers to another declaration makes a difference, and so does
    /// a name that now refers to the renamed one. Two more differences are reported at the first edit:
    /// - a compile with more reports than `compiled_before` (a declaration of the new name that is now twice in a
    ///   scope)
    /// - a compile that ends another way
    fn renameChangesMeaning(
        self: *Server,
        arena: std.mem.Allocator,
        path: []const u8,
        text: []const u8,
        edits: []const c.Range,
        uses_before: []const c.Range,
        old_name: []const u8,
        new_name: []const u8,
        probe: RenameProbe,
        compiled_before: Compiled,
    ) !?usize {
        const shift = RenameShift{ .edits = edits, .old_len = old_name.len, .new_len = new_name.len };
        const patched = try applyRename(arena, text, edits, new_name);
        const code = self.compileText(path, patched);
        const reports = if (code == c.ErrorCompile) c.vm_compile_report_count(self.vm) else 0;
        // A compile error is compared by the number of reports. Any other result (an internal error of the
        // compiler) must be the one of before.
        const same_end = code == compiled_before.code or (code == c.Success and compiled_before.code == c.ErrorCompile);
        if (!same_end or reports > compiled_before.reports) return lineAt(patched, shift.map(edits[0].pos));

        var ptr: [*c]const c.Range = null;
        const len = switch (probe) {
            .use => |pos| c.vm_symbol_refs(self.vm, @intCast(shift.map(pos)), &ptr),
            .decl => |d| c.vm_symbol_refs_to(self.vm, c.to_bytes(d.path), @intCast(shift.map(d.pos)), &ptr),
        };
        const after = try arena.dupe(c.Range, if (len == 0 or ptr == null) &.{} else ptr[0..len]);
        sortRanges(after);
        const expected = try arena.alloc(c.Range, uses_before.len);
        for (uses_before, expected) |range, *e| {
            e.* = .{ .pos = @intCast(shift.map(range.pos)), .end_pos = @intCast(shift.map(range.end_pos)) };
        }
        sortRanges(expected);
        const a = uniqueRanges(after);
        const e = uniqueRanges(expected);
        const n = @min(a.len, e.len);
        for (a[0..n], e[0..n]) |x, y| {
            if (x.pos != y.pos or x.end_pos != y.end_pos) return lineAt(patched, @min(x.pos, y.pos));
        }
        if (a.len != e.len) {
            const extra = if (a.len > n) a[n] else e[n];
            return lineAt(patched, extra.pos);
        }
        return null;
    }

    // -----------------------------------
    // [ Call hierarchy ]
    // -----------------------------------

    /// A function of the call hierarchy: a declaration in a source that the server can read, or the top level of
    /// a source (`sym` is null), which calls but is not called.
    const CallItem = struct {
        path: []const u8,
        uri: []const u8,
        text: []const u8,
        sym: ?symbols.Symbol,
    };

    /// A source by the path that the compiler names it: an open document or a file. Null for a standard module.
    fn sourceByPath(self: *Server, arena: std.mem.Allocator, path: []const u8) !?Source {
        if (self.docByPath(path)) |doc| return .{ .path = doc.path, .uri = doc.uri, .text = doc.text };
        if (!std.Io.Dir.path.isAbsolute(path)) return null;
        var src: Source = .{ .path = try arena.dupe(u8, path), .uri = "", .text = "" };
        if (!try load(arena, &src)) return null;
        return src;
    }

    /// Compiles a source as the main source. An open document is compiled like for its other requests.
    fn compileSource(self: *Server, src: Source) c.ResultCode {
        if (self.docByPath(src.path)) |doc| {
            if (self.compiled == doc) return c.Success;
            return self.compile(doc);
        }
        return self.compileText(src.path, src.text);
    }

    /// The function of the outline of `text` whose name is inside `pos`..`end`: the one that the compiler
    /// reports as declared there.
    fn functionDeclaredIn(arena: std.mem.Allocator, text: []const u8, pos: u32, end: u32) !?symbols.Symbol {
        const outline = (try symbols.documentSymbols(arena, text)) orelse return null;
        for (outline) |sym| {
            if (sym.kind != .function and sym.kind != .method) continue;
            if (sym.name_pos >= pos and sym.name_pos < end) return sym;
        }
        return null;
    }

    /// The function of the outline whose declaration holds `pos`. Null at the top level.
    fn functionAround(outline: []const symbols.Symbol, pos: u32) ?symbols.Symbol {
        for (outline) |sym| {
            if (sym.kind != .function and sym.kind != .method) continue;
            if (pos >= sym.pos and pos < sym.end) return sym;
        }
        return null;
    }

    fn writeCallItem(self: *Server, jw: *std.json.Stringify, item: CallItem) !void {
        try jw.beginObject();
        if (item.sym) |sym| {
            try jw.objectField("name");
            try jw.write(sym.name);
            try jw.objectField("kind");
            try jw.write(@intFromEnum(sym.kind));
        } else {
            try jw.objectField("name");
            try jw.write(std.Io.Dir.path.basename(item.path));
            // `File`.
            try jw.objectField("kind");
            try jw.write(1);
        }
        try jw.objectField("detail");
        try jw.write(std.Io.Dir.path.basename(item.path));
        try jw.objectField("uri");
        try jw.write(item.uri);
        const whole: c.Range = .{ .pos = 0, .end_pos = @intCast(item.text.len) };
        const range: c.Range = if (item.sym) |sym| .{ .pos = sym.pos, .end_pos = sym.end } else whole;
        const name_range: c.Range = if (item.sym) |sym| .{ .pos = sym.name_pos, .end_pos = sym.name_end } else .{ .pos = 0, .end_pos = 0 };
        try jw.objectField("range");
        try self.writeRangeOf(jw, item.text, range);
        try jw.objectField("selectionRange");
        try self.writeRangeOf(jw, item.text, name_range);
        // What the next requests need to find the function or the top level again: they come with the item only.
        try jw.objectField("data");
        try jw.beginObject();
        try jw.objectField("path");
        try jw.write(item.path);
        try jw.objectField("name_pos");
        if (item.sym) |sym| try jw.write(sym.name_pos) else try jw.write(-1);
        try jw.endObject();
        try jw.endObject();
    }

    fn writeRangeOf(self: *Server, jw: *std.json.Stringify, text: []const u8, range: c.Range) !void {
        try writeRange(jw, .{
            .start = self.positionIn(text, range.pos),
            .end = self.positionIn(text, range.end_pos),
        });
    }

    /// The function at the position: a call of it or its declaration. Null for a name that is not a function
    /// or whose declaration is in a standard module.
    fn onPrepareCallHierarchy(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        var info: c.SymbolInfo = undefined;
        _ = (try self.symbolAt(params, &info)) orelse return self.replyNull(id);
        if (info.kind != c.SymbolDecl or !info.has_def) return self.replyNull(id);
        const def_path = try arena.dupe(u8, c.from_bytes(info.def_uri));
        const src = (try self.sourceByPath(arena, def_path)) orelse return self.replyNull(id);
        if (info.def_end_pos > src.text.len) return self.replyNull(id);
        const sym = (try functionDeclaredIn(arena, src.text, info.def_pos, info.def_end_pos)) orelse return self.replyNull(id);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        try self.writeCallItem(jw, .{ .path = src.path, .uri = src.uri, .text = src.text, .sym = sym });
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// The item of a `callHierarchy/*` request, read again from its source. The source may have changed since
    /// the item was made: its function is the one whose name is still at the same place.
    fn callItemOf(self: *Server, arena: std.mem.Allocator, params: Value) !?CallItem {
        const data = getPath(params, &.{ "item", "data" }) orelse return error.InvalidParams;
        const path = getStr(data, "path") orelse return error.InvalidParams;
        const name_pos = getInt(data, "name_pos") orelse return error.InvalidParams;
        const src = (try self.sourceByPath(arena, path)) orelse return null;
        var item: CallItem = .{ .path = src.path, .uri = src.uri, .text = src.text, .sym = null };
        if (name_pos < 0) return item;
        const outline = (try symbols.documentSymbols(arena, src.text)) orelse return null;
        for (outline) |sym| {
            if ((sym.kind == .function or sym.kind == .method) and sym.name_pos == name_pos) {
                item.sym = sym;
                return item;
            }
        }
        return null;
    }

    const CallGroup = struct {
        item: CallItem,
        ranges: std.ArrayList(c.Range) = .empty,
    };

    fn writeCallGroups(self: *Server, id: ?Value, groups: []const CallGroup, field: []const u8, from_text: ?[]const u8) !void {
        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        for (groups) |group| {
            try jw.beginObject();
            try jw.objectField(field);
            try self.writeCallItem(jw, group.item);
            try jw.objectField("fromRanges");
            try jw.beginArray();
            // Incoming calls are in the caller, outgoing calls in the item of the request.
            const text = from_text orelse group.item.text;
            for (group.ranges.items) |range| try self.writeRangeOf(jw, text, range);
            try jw.endArray();
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// The functions that name the item, in every source of the workspace that has its name, like
    /// `textDocument/references`. A name of the function that is not called (`map(twice)`) counts as a call.
    /// A source with a compile error gives the uses before its error.
    fn onIncomingCalls(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const item = (try self.callItemOf(arena, params)) orelse return self.replyNull(id);
        const sym = item.sym orelse return self.writeCallGroups(id, &.{}, "from", null);
        _ = self.compileSource(.{ .path = item.path, .uri = item.uri, .text = item.text });
        var info: c.SymbolInfo = undefined;
        if (!c.vm_symbol_at(self.vm, sym.name_pos, &info) or info.kind != c.SymbolDecl or !info.has_def) {
            return self.replyNull(id);
        }
        const def_path = try arena.dupe(u8, c.from_bytes(info.def_uri));
        const def_pos = info.def_pos;
        // The name in the source: `bar` for the method that the outline calls `Foo.bar`.
        const word = item.text[sym.name_pos..sym.name_end];

        var groups: std.ArrayList(CallGroup) = .empty;
        var compiled: usize = 0;
        for (try self.sources(arena)) |*src| {
            if (compiled >= max_reference_compiles) break;
            if (!try load(arena, src)) continue;
            if (!workspace.hasWord(src.text, word)) continue;
            _ = self.compileSource(src.*);
            compiled += 1;
            var ptr: [*c]const c.Range = null;
            const len = c.vm_symbol_refs_to(self.vm, c.to_bytes(def_path), def_pos, &ptr);
            if (len == 0 or ptr == null) continue;
            const ranges = try arena.dupe(c.Range, ptr[0..len]);
            const outline = (try symbols.documentSymbols(arena, src.text)) orelse &.{};
            const declares = std.mem.eql(u8, src.path, def_path);
            for (ranges) |range| {
                if (range.end_pos > src.text.len) continue;
                const caller = functionAround(outline, range.pos);
                // The name in a declaration of the function is not a call.
                if (declares and caller != null and caller.?.name_pos == range.pos) continue;
                const group = for (groups.items) |*group| {
                    if (!std.mem.eql(u8, group.item.path, src.path)) continue;
                    const same = if (group.item.sym) |g| caller != null and caller.?.name_pos == g.name_pos else caller == null;
                    if (same) break group;
                } else blk: {
                    try groups.append(arena, .{ .item = .{ .path = src.path, .uri = src.uri, .text = src.text, .sym = caller } });
                    break :blk &groups.items[groups.items.len - 1];
                };
                try group.ranges.append(arena, range);
            }
        }
        try self.writeCallGroups(id, groups.items, "from", null);
    }

    /// The functions that the item names in its body. For the top level of a source, the names outside of its
    /// functions. Functions of the standard modules are left out: there is no source to go to.
    fn onOutgoingCalls(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const item = (try self.callItemOf(arena, params)) orelse return self.replyNull(id);
        _ = self.compileSource(.{ .path = item.path, .uri = item.uri, .text = item.text });
        var ptr: [*c]const c.Token = null;
        const len = c.vm_symbol_tokens(self.vm, &ptr);
        const tokens = if (len == 0 or ptr == null) &[_]c.Token{} else try arena.dupe(c.Token, ptr[0..len]);
        const outline = (try symbols.documentSymbols(arena, item.text)) orelse &.{};

        const Callee = struct {
            def_path: []const u8,
            def_pos: u32,
            def_end: u32,
            ranges: std.ArrayList(c.Range) = .empty,
        };
        var callees: std.ArrayList(Callee) = .empty;
        for (tokens) |token| {
            if (token.kind != c.ItemFunction and token.kind != c.ItemMethod) continue;
            if (token.end_pos > item.text.len) continue;
            if (item.sym) |sym| {
                if (token.pos < sym.pos or token.pos >= sym.end or token.pos == sym.name_pos) continue;
            } else if (functionAround(outline, token.pos) != null) continue;
            var info: c.SymbolInfo = undefined;
            if (!c.vm_symbol_at(self.vm, token.pos, &info) or info.kind != c.SymbolDecl or !info.has_def) continue;
            const def_path = c.from_bytes(info.def_uri);
            const range: c.Range = .{ .pos = token.pos, .end_pos = token.end_pos };
            const callee = for (callees.items) |*callee| {
                if (callee.def_pos == info.def_pos and std.mem.eql(u8, callee.def_path, def_path)) break callee;
            } else blk: {
                try callees.append(arena, .{ .def_path = try arena.dupe(u8, def_path), .def_pos = info.def_pos, .def_end = info.def_end_pos });
                break :blk &callees.items[callees.items.len - 1];
            };
            try callee.ranges.append(arena, range);
        }

        var groups: std.ArrayList(CallGroup) = .empty;
        for (callees.items) |callee| {
            const src = (try self.sourceByPath(arena, callee.def_path)) orelse continue;
            if (callee.def_end > src.text.len) continue;
            const sym = (try functionDeclaredIn(arena, src.text, callee.def_pos, callee.def_end)) orelse continue;
            try groups.append(arena, .{ .item = .{ .path = src.path, .uri = src.uri, .text = src.text, .sym = sym }, .ranges = callee.ranges });
        }
        try self.writeCallGroups(id, groups.items, "to", item.text);
    }

    fn groupOf(arena: std.mem.Allocator, groups: *std.ArrayList(Group), uri: []const u8) !*Group {
        for (groups.items) |*group| {
            if (std.mem.eql(u8, group.uri, uri)) return group;
        }
        try groups.append(arena, .{ .uri = uri });
        return &groups.items[groups.items.len - 1];
    }

    /// Whether the source of a report is something a client can open: the checked document, another open
    /// document or a file. The standard modules are embedded in the server and named `core`, `os`, ...
    fn hasDocument(self: *Server, doc: *Document, rep: c.Report) bool {
        const path = c.from_bytes(rep.uri);
        if (path.len == 0 or std.mem.eql(u8, path, doc.path)) return true;
        if (self.docByPath(path) != null) return true;
        return std.Io.Dir.path.isAbsolute(path);
    }

    /// The document that a report belongs to. A report without a source belongs to the checked document.
    fn uriOfReport(self: *Server, arena: std.mem.Allocator, doc: *Document, rep: c.Report) ![]const u8 {
        const path = c.from_bytes(rep.uri);
        if (path.len == 0 or std.mem.eql(u8, path, doc.path)) return doc.uri;
        if (self.docByPath(path)) |other| return other.uri;
        return pathToUri(arena, path);
    }

    fn rangeOfReport(self: *Server, arena: std.mem.Allocator, doc: *Document, rep: c.Report) !Range {
        if (!rep.has_loc) return Range.zero;
        const bytes: Range = .{
            .start = .{ .line = rep.line, .character = rep.col },
            .end = .{ .line = rep.end_line, .character = rep.end_col },
        };
        if (self.encoding == .utf8) return bytes;

        // Columns in UTF-16 units need the text of the lines.
        const path = c.from_bytes(rep.uri);
        var src: []const u8 = undefined;
        if (path.len == 0 or std.mem.eql(u8, path, doc.path)) {
            src = doc.text;
        } else if (self.docByPath(path)) |other| {
            src = other.text;
        } else {
            src = std.Io.Dir.cwd().readFileAlloc(stdx.io(), path, arena, .limited(1 << 26)) catch return bytes;
        }
        if (rep.end_pos > src.len) return bytes;
        return .{
            .start = self.positionIn(src, rep.pos),
            .end = self.positionIn(src, rep.end_pos),
        };
    }

    fn publish(self: *Server, uri: []const u8, version: ?i64, diags: []const Diagnostic) !void {
        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try jw.beginObject();
        try jw.objectField("jsonrpc");
        try jw.write("2.0");
        try jw.objectField("method");
        try jw.write("textDocument/publishDiagnostics");
        try jw.objectField("params");
        try jw.beginObject();
        try jw.objectField("uri");
        try jw.write(uri);
        if (version) |v| {
            try jw.objectField("version");
            try jw.write(v);
        }
        try jw.objectField("diagnostics");
        try jw.beginArray();
        for (diags) |diag| {
            try jw.beginObject();
            try jw.objectField("range");
            try writeRange(jw, diag.range);
            try jw.objectField("severity");
            try jw.write(diag.severity);
            try jw.objectField("source");
            try jw.write("cyber");
            if (diag.code.len > 0) {
                try jw.objectField("code");
                try jw.write(diag.code);
            }
            if (diag.unnecessary) {
                try jw.objectField("tags");
                try jw.beginArray();
                try jw.write(1);
                try jw.endArray();
            }
            try jw.objectField("message");
            try jw.write(diag.msg);
            if (diag.fix) |fix| {
                try jw.objectField("data");
                try jw.beginObject();
                try jw.objectField("fix");
                try jw.beginObject();
                try jw.objectField("range");
                try writeRange(jw, fix.range);
                try jw.objectField("newText");
                try jw.write(fix.new_text);
                if (fix.title.len > 0) {
                    try jw.objectField("title");
                    try jw.write(fix.title);
                }
                try jw.endObject();
                try jw.endObject();
            }
            if (self.related_information and diag.notes.len > 0) {
                try jw.objectField("relatedInformation");
                try jw.beginArray();
                for (diag.notes) |note| {
                    try jw.beginObject();
                    try jw.objectField("location");
                    try jw.beginObject();
                    try jw.objectField("uri");
                    try jw.write(note.uri);
                    try jw.objectField("range");
                    try writeRange(jw, note.range);
                    try jw.endObject();
                    try jw.objectField("message");
                    try jw.write(note.msg);
                    try jw.endObject();
                }
                try jw.endArray();
            }
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }

    // -----------------------------------
    // [ Requests ]
    // -----------------------------------

    fn onFormatting(self: *Server, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        var out: c.Bytes = c.NullStr;
        const res = c.c.cl_vm_format(self.vm, c.to_bytes(doc.text), &out);
        defer if (out.ptr != null) c.vm_freeb(self.vm, c.from_bytes(out));
        // A source with a syntax error is left as it is. The diagnostics already say why.
        if (res != c.FormatOk) return self.replyNull(id);
        var text = c.from_bytes(out);
        // The formatter writes `\n`. A document with `\r\n` keeps its line ends: an editor that does not convert the
        // edit would otherwise get a file with both, and one that does would see a change where there is none.
        var crlf: ?[]u8 = null;
        defer if (crlf) |buf| self.alloc.free(buf);
        if (usesCrlf(doc.text)) {
            // A multiline string keeps its own line ends, which already have the `\r`.
            var buf: std.ArrayList(u8) = .empty;
            errdefer buf.deinit(self.alloc);
            try buf.ensureTotalCapacity(self.alloc, text.len + text.len / 16);
            for (text, 0..) |ch, i| {
                if (ch == '\n' and (i == 0 or text[i - 1] != '\r')) try buf.append(self.alloc, '\r');
                try buf.append(self.alloc, ch);
            }
            crlf = try buf.toOwnedSlice(self.alloc);
            text = crlf.?;
        }

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        if (!std.mem.eql(u8, text, doc.text)) {
            // One edit that replaces the whole text. The formatter keeps every token, so a client that wants
            // smaller edits can diff the two.
            try jw.beginObject();
            try jw.objectField("range");
            try writeRange(jw, .{
                .start = .{ .line = 0, .character = 0 },
                .end = self.positionIn(doc.text, doc.text.len),
            });
            try jw.objectField("newText");
            try jw.write(text);
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    /// Formats the whole document and replies with the edits of the lines in the range. The formatter never joins
    /// or splits a line and only drops blank ones, so `assist.lineEdits` can match its output with the lines of the
    /// document. A range that ends at the start of a line leaves that line out (a selection of whole lines).
    fn onRangeFormatting(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const range_v = getPath(params, &.{"range"}) orelse return error.InvalidParams;
        const start_line = getInt(getPath(range_v, &.{"start"}) orelse return error.InvalidParams, "line") orelse return error.InvalidParams;
        const end_v = getPath(range_v, &.{"end"}) orelse return error.InvalidParams;
        const end_line = getInt(end_v, "line") orelse return error.InvalidParams;
        const end_char = getInt(end_v, "character") orelse return error.InvalidParams;
        if (start_line < 0 or end_line < start_line or end_char < 0) return error.InvalidParams;
        const first: usize = @intCast(start_line);
        const last: usize = if (end_char == 0 and end_line > start_line) @intCast(end_line - 1) else @intCast(end_line);

        var out: c.Bytes = c.NullStr;
        const res = c.c.cl_vm_format(self.vm, c.to_bytes(doc.text), &out);
        defer if (out.ptr != null) c.vm_freeb(self.vm, c.from_bytes(out));
        // A source with a syntax error is left as it is, like `formatting`.
        if (res != c.FormatOk) return self.replyNull(id);
        const edits = (try assist.lineEdits(arena, doc.text, c.from_bytes(out), first, last)) orelse return self.replyNull(id);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        for (edits) |edit| {
            try jw.beginObject();
            try jw.objectField("range");
            try writeRange(jw, .{
                .start = self.positionIn(doc.text, edit.start),
                .end = self.positionIn(doc.text, edit.end),
            });
            try jw.objectField("newText");
            try jw.write(edit.new_text);
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    fn onDocumentSymbol(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const syms = (try symbols.documentSymbols(arena, doc.text)) orelse &.{};

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try self.writeSymbols(jw, doc.text, syms);
        try jw.endObject();
        try self.send(&b);
    }

    fn writeSymbols(self: *Server, jw: *std.json.Stringify, src: []const u8, syms: []const symbols.Symbol) !void {
        try jw.beginArray();
        for (syms) |sym| {
            try jw.beginObject();
            try jw.objectField("name");
            try jw.write(sym.name);
            if (sym.detail.len > 0) {
                try jw.objectField("detail");
                try jw.write(sym.detail);
            }
            try jw.objectField("kind");
            try jw.write(@intFromEnum(sym.kind));
            try jw.objectField("range");
            try writeRange(jw, .{
                .start = self.positionIn(src, sym.pos),
                .end = self.positionIn(src, sym.end),
            });
            try jw.objectField("selectionRange");
            try writeRange(jw, .{
                .start = self.positionIn(src, sym.name_pos),
                .end = self.positionIn(src, sym.name_end),
            });
            if (sym.children.len > 0) {
                try jw.objectField("children");
                try self.writeSymbols(jw, src, sym.children);
            }
            try jw.endObject();
        }
        try jw.endArray();
    }

    fn onFoldingRange(self: *Server, arena: std.mem.Allocator, id: ?Value, params: Value) !void {
        const doc = try self.docOf(params);
        const folds = try symbols.foldingRanges(arena, doc.text);

        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("result");
        try jw.beginArray();
        for (folds) |fold| {
            try jw.beginObject();
            try jw.objectField("startLine");
            try jw.write(fold.start_line);
            try jw.objectField("endLine");
            try jw.write(fold.end_line);
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        try self.send(&b);
    }

    // -----------------------------------
    // [ Output ]
    // -----------------------------------

    fn send(self: *Server, b: *Builder) !void {
        const body = try b.aw.toOwnedSlice();
        errdefer self.alloc.free(body);
        try self.out.append(self.alloc, body);
    }

    fn replyNull(self: *Server, id: ?Value) !void {
        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        try beginReply(&b.jw, id);
        try b.jw.objectField("result");
        try b.jw.write(null);
        try b.jw.endObject();
        try self.send(&b);
    }

    fn replyError(self: *Server, id: ?Value, code: i32, msg: []const u8) !void {
        var b: Builder = undefined;
        b.init(self.alloc);
        defer b.deinit();
        const jw = &b.jw;
        try beginReply(jw, id);
        try jw.objectField("error");
        try jw.beginObject();
        try jw.objectField("code");
        try jw.write(code);
        try jw.objectField("message");
        try jw.write(msg);
        try jw.endObject();
        try jw.endObject();
        try self.send(&b);
    }
};

const Builder = struct {
    aw: std.Io.Writer.Allocating,
    jw: std.json.Stringify,

    /// `self` must not move after this: the JSON writer points at the buffer.
    fn init(self: *Builder, alloc: std.mem.Allocator) void {
        self.aw = .init(alloc);
        self.jw = .{ .writer = &self.aw.writer, .options = .{} };
    }

    fn deinit(self: *Builder) void {
        self.aw.deinit();
    }
};

/// A copy of `bytes` that is valid UTF-8, which a JSON string has to be. A message can quote bytes of the source.
fn validText(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const out = try arena.dupe(u8, bytes);
    if (std.unicode.utf8ValidateSlice(out)) return out;
    var i: usize = 0;
    while (i < out.len) {
        const len = std.unicode.utf8ByteSequenceLength(out[i]) catch 0;
        if (len > 0 and i + len <= out.len and std.unicode.utf8ValidateSlice(out[i .. i + len])) {
            i += len;
        } else {
            out[i] = '?';
            i += 1;
        }
    }
    return out;
}

/// How the offsets of a source move when every edit (sorted, not overlapping) replaces `old_len` bytes with
/// `new_len`: an offset moves by the edits that start before it.
const RenameShift = struct {
    edits: []const c.Range,
    old_len: usize,
    new_len: usize,

    fn map(self: RenameShift, offset: usize) usize {
        var before: usize = 0;
        for (self.edits) |edit| {
            if (edit.pos >= offset) break;
            before += 1;
        }
        return offset + before * self.new_len - before * self.old_len;
    }
};

/// `text` with `new_name` in place of each range of `edits` (sorted, not overlapping).
fn applyRename(arena: std.mem.Allocator, text: []const u8, edits: []const c.Range, new_name: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    for (edits) |edit| {
        if (edit.pos < at or edit.end_pos > text.len) continue;
        try out.appendSlice(arena, text[at..edit.pos]);
        try out.appendSlice(arena, new_name);
        at = edit.end_pos;
    }
    try out.appendSlice(arena, text[at..]);
    return out.items;
}

/// Whether the first line of `text` ends with `\r\n`.
fn usesCrlf(text: []const u8) bool {
    const nl = std.mem.findScalar(u8, text, '\n') orelse return false;
    return nl > 0 and text[nl - 1] == '\r';
}

fn sortRanges(ranges: []c.Range) void {
    std.mem.sort(c.Range, ranges, {}, struct {
        fn lessThan(_: void, x: c.Range, y: c.Range) bool {
            return x.pos < y.pos or (x.pos == y.pos and x.end_pos < y.end_pos);
        }
    }.lessThan);
}

/// The sorted ranges without repeats, in place.
fn uniqueRanges(ranges: []c.Range) []c.Range {
    if (ranges.len == 0) return ranges;
    var n: usize = 1;
    for (ranges[1..]) |r| {
        const last = ranges[n - 1];
        if (r.pos == last.pos and r.end_pos == last.end_pos) continue;
        ranges[n] = r;
        n += 1;
    }
    return ranges[0..n];
}

/// The line (1-based) of a byte offset.
fn lineAt(text: []const u8, offset: usize) usize {
    return std.mem.count(u8, text[0..@min(offset, text.len)], "\n") + 1;
}

fn renameClash(arena: std.mem.Allocator, old_name: []const u8, new_name: []const u8, path: []const u8, line: usize) ![]const u8 {
    return std.fmt.allocPrint(arena, "Renaming `{s}` to `{s}` would change what a name refers to at {s}:{}. Choose another name.", .{ old_name, new_name, std.Io.Dir.path.basename(path), line });
}

/// The number of sources that one request for references, incoming calls or a rename compiles at most. Each takes a few
/// milliseconds. A rename that needs more is refused, the other two leave the rest out.
const max_reference_compiles = 300;

const max_workspace_symbols = 1000;

/// The token types of the legend, by index.
const semantic_types = [_][]const u8{ "namespace", "type", "enumMember", "function", "method", "property", "variable" };

const SemanticType = struct {
    type: u32,
    /// Bit 0 is `readonly`.
    modifiers: u32 = 0,
};

fn semanticType(kind: u32) ?SemanticType {
    return switch (kind) {
        c.ItemModule => .{ .type = 0 },
        c.ItemType => .{ .type = 1 },
        c.ItemCase => .{ .type = 2 },
        c.ItemFunction => .{ .type = 3 },
        c.ItemMethod => .{ .type = 4 },
        c.ItemField => .{ .type = 5 },
        c.ItemLocal, c.ItemGlobal => .{ .type = 6 },
        c.ItemConstant => .{ .type = 6, .modifiers = 1 },
        else => null,
    };
}

/// The notifications that the server acts on. Every other method is a request and needs an id.
fn isNotification(method: []const u8) bool {
    const known = [_][]const u8{
        "exit",
        "initialized",
        "workspace/didChangeWatchedFiles",
        "textDocument/didOpen",
        "textDocument/didChange",
        "textDocument/didSave",
        "textDocument/didClose",
    };
    for (known) |name_| {
        if (std.mem.eql(u8, method, name_)) return true;
    }
    return false;
}

/// Opens the object of a reply. The caller writes `result` or `error` and closes it.
fn beginReply(jw: *std.json.Stringify, id: ?Value) !void {
    try jw.beginObject();
    try jw.objectField("jsonrpc");
    try jw.write("2.0");
    try jw.objectField("id");
    if (id) |v| try jw.write(v) else try jw.write(null);
}

fn writeRange(jw: *std.json.Stringify, range: Range) !void {
    try jw.beginObject();
    try jw.objectField("start");
    try writePosition(jw, range.start);
    try jw.objectField("end");
    try writePosition(jw, range.end);
    try jw.endObject();
}

/// The byte offset of an LSP position object in `text`. Null when it is not one.
fn positionOffset(text: []const u8, pos_v: ?Value, encoding: Encoding) ?usize {
    const v = pos_v orelse return null;
    const line = getInt(v, "line") orelse return null;
    const character = getInt(v, "character") orelse return null;
    return position.toOffset(text, .{
        .line = std.math.cast(u32, line) orelse return null,
        .character = std.math.cast(u32, character) orelse return null,
    }, encoding);
}

fn writePosition(jw: *std.json.Stringify, pos: position.Position) !void {
    try jw.beginObject();
    try jw.objectField("line");
    try jw.write(pos.line);
    try jw.objectField("character");
    try jw.write(pos.character);
    try jw.endObject();
}

pub fn getPath(root: Value, path: []const []const u8) ?Value {
    var cur = root;
    for (path) |key| {
        if (cur != .object) return null;
        cur = cur.object.get(key) orelse return null;
    }
    return cur;
}

fn getStr(obj: Value, key: []const u8) ?[]const u8 {
    if (obj != .object) return null;
    const v = obj.object.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

fn getInt(obj: Value, key: []const u8) ?i64 {
    if (obj != .object) return null;
    const v = obj.object.get(key) orelse return null;
    return if (v == .integer) v.integer else null;
}

// -----------------------------------
// [ VM callbacks ]
// -----------------------------------

fn dropPrint(_: ?*c.Thread, _: c.Bytes) callconv(.c) void {}

/// Where and why a pattern literal did not compile: `pos` is a byte offset into the pattern.
const PatternError = struct {
    pos: u32,
    msg: []u8,
};

/// What the pattern VM printed (`Server.compilePattern`).
var captured: std.ArrayList(u8) = .empty;
var captured_alloc: std.mem.Allocator = std.heap.c_allocator;

fn capturePrint(_: ?*c.Thread, s: c.Bytes) callconv(.c) void {
    captured.appendSlice(captured_alloc, c.from_bytes(s)) catch {};
}

fn dropLog(_: ?*c.VM, _: c.Bytes) callconv(.c) void {}

/// An open document resolves to itself, so that a document that was never saved can be checked.
/// Everything else resolves like in the CLI.
fn resolver(vm: ?*c.VM, params: c.ResolverParams, res_uri_len: ?*usize) callconv(.c) bool {
    const self = active.?;
    const spec = c.from_bytes(params.uri);
    // The path of a document is absolute or has a scheme (`documentPath`), so it is never the name of a
    // standard module.
    if (self.docByPath(spec) != null and spec.len <= params.bufLen) {
        @memcpy(params.buf[0..spec.len], spec);
        res_uri_len.?.* = spec.len;
        return true;
    }
    return self.cli_resolver.?(vm, params, res_uri_len);
}

/// A module that is open in the editor is read from the editor, not from the disk.
fn loader(vm: ?*c.VM, mod: ?*c.Sym, spec: c.Bytes, res: [*c]c.LoaderResult) callconv(.c) bool {
    const self = active.?;
    if (self.docByPath(c.from_bytes(spec))) |doc| {
        res[0] = .{ .src = c.to_bytes(doc.text), .manage_src = false };
        return true;
    }
    return cli.loader(vm, mod, spec, res);
}

// -----------------------------------
// [ URIs ]
// -----------------------------------

/// The name of a document for the compiler:
/// - A file is known by its canonical path, the way the compiler names a module that it resolves. A document reached
///   through a symbolic link is then the same source as the file it links to.
/// - A file that does not exist yet keeps its path, with the directory made canonical if there is one.
/// - A uri that is not a file keeps its scheme, and a bare name gets one, so that no document is taken for a standard
///   module (`core`).
pub fn documentPath(alloc: std.mem.Allocator, uri: []const u8) ![]u8 {
    const path = try uriToPath(alloc, uri);
    errdefer alloc.free(path);
    if (!std.Io.Dir.path.isAbsolute(path)) {
        if (std.mem.findScalar(u8, path, ':') != null) return path;
        const named = try std.fmt.allocPrint(alloc, "untitled:{s}", .{path});
        alloc.free(path);
        return named;
    }
    const io = stdx.io();
    const cwd = std.Io.Dir.cwd();
    if (cwd.realPathFileAlloc(io, path, alloc)) |real| {
        defer alloc.free(real);
        const copy = try alloc.dupe(u8, real);
        alloc.free(path);
        return copy;
    } else |_| {}
    const dir = std.Io.Dir.path.dirname(path) orelse return path;
    if (cwd.realPathFileAlloc(io, dir, alloc)) |real_dir| {
        defer alloc.free(real_dir);
        const joined = try std.Io.Dir.path.join(alloc, &.{ real_dir, std.Io.Dir.path.basename(path) });
        alloc.free(path);
        return joined;
    } else |_| {}
    return path;
}

/// The file path of a `file:` uri. Any other uri is its own name.
pub fn uriToPath(alloc: std.mem.Allocator, uri: []const u8) ![]u8 {
    const prefix = "file://";
    if (!std.mem.startsWith(u8, uri, prefix)) return alloc.dupe(u8, uri);
    var rest = uri[prefix.len..];
    // Skip the authority (`file://localhost/...`).
    if (std.mem.findScalar(u8, rest, '/')) |slash| rest = rest[slash..];

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 0;
    while (i < rest.len) : (i += 1) {
        if (rest[i] == '%' and i + 2 < rest.len) {
            if (std.fmt.parseInt(u8, rest[i + 1 .. i + 3], 16)) |byte| {
                try out.append(alloc, byte);
                i += 2;
                continue;
            } else |_| {}
        }
        try out.append(alloc, rest[i]);
    }
    // `/C:/dir/file.cy` is `C:/dir/file.cy`.
    if (out.items.len >= 3 and out.items[0] == '/' and std.ascii.isAlphabetic(out.items[1]) and out.items[2] == ':') {
        _ = out.orderedRemove(0);
    }
    if (builtin.os.tag == .windows) {
        // The compiler names a module by its canonical path, which has backslashes.
        std.mem.replaceScalar(u8, out.items, '/', '\\');
    }
    return out.toOwnedSlice(alloc);
}

pub fn pathToUri(alloc: std.mem.Allocator, path: []const u8) ![]u8 {
    // A name that is already a uri (`untitled:Untitled-1`, `https://...`) stays.
    if (std.mem.find(u8, path, "://") != null) return alloc.dupe(u8, path);
    if (!std.Io.Dir.path.isAbsolute(path)) return alloc.dupe(u8, path);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.appendSlice(alloc, "file://");
    if (path.len > 0 and path[0] != '/') try out.append(alloc, '/');
    for (path, 0..) |ch, i| {
        const keep = std.ascii.isAlphanumeric(ch) or switch (ch) {
            '-', '.', '_', '~', '/' => true,
            // The colon of a drive (`C:\dir`) is written as it is, the way most clients write it.
            ':' => i == 1 and std.ascii.isAlphabetic(path[0]),
            else => false,
        };
        if (keep) {
            try out.append(alloc, ch);
        } else if (ch == '\\') {
            try out.append(alloc, '/');
        } else {
            const hex = "0123456789ABCDEF";
            try out.appendSlice(alloc, &.{ '%', hex[ch >> 4], hex[ch & 15] });
        }
    }
    return out.toOwnedSlice(alloc);
}

test "File uris and paths convert both ways." {
    const t = std.testing;
    if (builtin.os.tag != .windows) {
        const path = try uriToPath(t.allocator, "file:///home/me/a%20b/%ED%95%9C.cy");
        defer t.allocator.free(path);
        try t.expectEqualStrings("/home/me/a b/한.cy", path);
        const uri = try pathToUri(t.allocator, path);
        defer t.allocator.free(uri);
        try t.expectEqualStrings("file:///home/me/a%20b/%ED%95%9C.cy", uri);
    }

    const win = try uriToPath(t.allocator, "file:///C:/dir/x.cy");
    defer t.allocator.free(win);
    try t.expectEqualStrings(if (builtin.os.tag == .windows) "C:\\dir\\x.cy" else "C:/dir/x.cy", win);

    const other = try uriToPath(t.allocator, "untitled:Untitled-1");
    defer t.allocator.free(other);
    try t.expectEqualStrings("untitled:Untitled-1", other);
    const back = try pathToUri(t.allocator, "untitled:Untitled-1");
    defer t.allocator.free(back);
    try t.expectEqualStrings("untitled:Untitled-1", back);
}
