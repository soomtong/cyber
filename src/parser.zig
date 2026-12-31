const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const t = stdx.testing;
const fatal = cy.fatal;
const fmt = @import("fmt.zig");
const v = fmt.v;
const cy = @import("cyber.zig");
const c = @import("capi.zig");
const ast = cy.ast;
const Token = cy.tokenizer.Token;

const TokenId = u32;
const log = cy.log.scoped(.parser);
const IndexSlice = cy.IndexSlice(u32);

const dumpParseErrorStackTrace = builtin.mode == .debug and !cy.isWasm and true;

const attributes = std.StaticStringMap(cy.ast.AttributeType).initComptime(.{
    .{ "bind", .bind },
    .{ "extern", .extern_ },
    .{ "reserve", .reserve },
    .{ "call", .call },
    .{ "cond", .cond },
    .{ "unsafe", .unsafe },
    .{ "consteval", .consteval },
    .{ "inline", .inline_ },
    .{ "view", .view },
    .{ "runs_script", .runs_script },
});

const special_strings = std.StaticStringMap(cy.ast.SpecialStringKind).initComptime(.{
    .{ "c", .c },
    .{ "a", .ascii_cp },
    .{ "u", .unicode_cp },
});

/// A level of block nesting. Only the depth is read (`blockStack.items.len`).
const Block = struct {};

const ParseOptions = struct {
    parseComments: bool = false,

    /// Used by libcyber's `findType`.
    parse_func_types: bool = false,

    /// Continue after a syntax error to report the next ones. A statement that fails is left out of the tree, and
    /// parsing resumes at the next line that is not indented deeper than that statement. The result still has
    /// `has_error`.
    recover: bool = false,

    /// Skip the indented bodies of functions and keep where they are (`Parser.deferred`). `Parser.parseDeferredBody`
    /// parses one when it is reached. Only for a builtin module, whose bodies are checked only when reached: most of
    /// them never are, and parsing them was about 10% of the start of a small script.
    defer_bodies: bool = false,
};

/// Where a skipped function body is (`ParseOptions.defer_bodies`).
const DeferredBody = struct {
    /// The source from the line after the `:` up to the new line after the last line of the body.
    start: u32,
    end: u32,
    /// `Parser.cur_indent` at the declaration.
    indent: u32,
};

/// The number of syntax errors after which recovery stops.
const max_recover_errors = 100;

/// Parses source code into AST.
pub const Parser = struct {
    alloc: std.mem.Allocator,

    /// Context vars.
    next_pos: u32,
    savePos: u32,

    ast: ast.Ast,
    tokens: []const Token,

    node_stack: std.ArrayList(*ast.Node),
    blockStack: std.ArrayList(Block),
    cur_indent: u32,
    /// The indent of the cases of the `switch` being parsed, or 0. A chain continues only on a line that is indented
    /// deeper than the cases too: a `.name` line at their indent is not part of the case before it.
    case_indent: u32 = 0,

    /// The number of argument lists and literals (`f(...)`, `{...}`) around the current position, counted from the
    /// start of the indented body that holds the position. Inside a list or literal, a `,` after a one-line body
    /// ends the body (`run(fn(): f(), 2)`). Outside, the `,` can continue a multiple assignment
    /// (`if c: a, b = b, a`).
    list_depth: u32 = 0,

    /// How deeply the parser's recursion over terms and statements is nested now (`enterNest`).
    nest: u32 = 0,

    has_top_ct_stmt: bool,

    // TODO: This should be implemented by user callbacks.
    /// @name arg.
    name: []const u8,

    reportFn: *const fn (*Parser, format: []const u8, args: []const cy.fmt.FmtValue, pos: u32) anyerror,
    tokenizerReportFn: *const fn (*anyopaque, format: []const u8, args: []const cy.fmt.FmtValue, pos: u32) anyerror!void,
    ctx: *anyopaque,

    has_error: bool,

    parse_func_types: bool,

    /// Whether the parser is inside the type arguments or the element type of a type (`Box[A!%T]`, `[]A!%T`). There
    /// the `!` of `E!%T` is the infix of a result type, as it is in the outer type. The flag is cleared in call
    /// arguments, which are expressions.
    in_type_args: bool,

    /// `ParseOptions.recover`.
    recover: bool,
    /// Syntax errors reported in this parse.
    error_count: u32,
    /// Where the last syntax error was reported. A resumed statement that fails at the same place is not reported twice.
    last_error_pos: u32,
    /// With recovery: where every error was reported. A statement can be parsed again, and its errors are not reported
    /// twice.
    error_positions: std.ArrayList(u32) = .empty,
    /// With recovery: the token after the last statement of the last body that ended with tokens left (`hasBodyRest`).
    body_rest: ?u32 = null,
    /// With recovery: the tokens after a statement of a body that no surrounding syntax takes. The body reports them.
    body_ends: std.ArrayList(u32) = .empty,

    /// `ParseOptions.defer_bodies`.
    defer_bodies: bool = false,
    /// The bodies that the parse skipped and that were not parsed since.
    deferred: std.AutoHashMapUnmanaged(*ast.FuncDecl, DeferredBody) = .empty,
    /// The nodes of the bodies parsed later. The node arena of the parse grows by half of what it holds, so one small
    /// body parsed into it could take hundreds of KiB.
    deferred_arena: std.heap.ArenaAllocator,
    /// Where the tokens end in the source. The parse of a skipped body has only the tokens of the body, and a syntax
    /// error at their end is at the end of the body, where the parse of the module would report it.
    end_pos: ?u32 = null,

    /// For custom functions.
    user: struct {
        ctx: *anyopaque,
        advanceChar: *const fn (*anyopaque) void,
        peekChar: *const fn (*anyopaque) u8,
        peekCharAhead: *const fn (*anyopaque, u32) ?u8,
        isAtEndChar: *const fn (*anyopaque) bool,
        getSubStrFromDelta: *const fn (*anyopaque, u32) []const u8,
        savePos: *const fn (*anyopaque) void,
        restorePos: *const fn (*anyopaque) void,
    },

    pub fn init(self: *Parser, alloc: std.mem.Allocator) !void {
        self.* = .{
            .alloc = alloc,
            .ast = undefined,
            .next_pos = undefined,
            .savePos = undefined,
            .tokens = undefined,
            .node_stack = .empty,
            .blockStack = .empty,
            .cur_indent = 0,
            .name = "",
            .user = undefined,
            .reportFn = defaultReportFn,
            .tokenizerReportFn = cy.tokenizer.defaultReportFn,
            .ctx = undefined,
            .has_error = false,
            .parse_func_types = false,
            .in_type_args = false,
            .recover = false,
            .error_count = 0,
            .last_error_pos = 0,
            .has_top_ct_stmt = false,
            .deferred_arena = std.heap.ArenaAllocator.init(alloc),
        };
        try self.ast.init(alloc, "", 0);
    }

    pub fn deinit(self: *Parser) void {
        self.ast.deinit(self.alloc);
        self.blockStack.deinit(self.alloc);
        self.node_stack.deinit(self.alloc);
        self.error_positions.deinit(self.alloc);
        self.body_ends.deinit(self.alloc);
        self.deferred.deinit(self.alloc);
        self.deferred_arena.deinit();
    }

    pub fn parse(self: *Parser, src: []const u8, src_id: u32, opts: ParseOptions) !ResultView {
        self.ast.src = src;
        self.ast.src_id = src_id;
        self.name = "";
        self.has_error = false;
        self.parse_func_types = opts.parse_func_types;
        self.in_type_args = false;
        self.recover = opts.recover;
        self.error_count = 0;
        self.last_error_pos = 0;
        self.error_positions.clearRetainingCapacity();
        self.body_rest = null;
        self.body_ends.clearRetainingCapacity();
        self.defer_bodies = opts.defer_bodies and !opts.recover and !opts.parseComments;
        self.deferred.clearRetainingCapacity();
        // The nodes of the last parse go with it (`clearNodes`).
        _ = self.deferred_arena.reset(.free_all);

        var tokenizer = cy.Tokenizer.init(self.alloc, src);
        defer tokenizer.deinit();

        tokenizer.parseComments = opts.parseComments;
        tokenizer.reportFn = self.tokenizerReportFn;
        tokenizer.ctx = self.ctx;
        tokenizer.tokenize() catch |err| {
            log.tracev("tokenize error: {}", .{err});
            if (dumpParseErrorStackTrace and !c.silent()) {
                std.debug.dumpErrorReturnTrace(@errorReturnTrace().?);
            }
            if (err == error.TokenError) {
                return ResultView{
                    .has_error = true,
                    .root = null,
                    .ast = self.ast.view(),
                    .name = self.name,
                };
            } else {
                return err;
            }
        };
        self.ast.comments = tokenizer.consumeComments();
        self.tokens = tokenizer.tokens.items;

        self.ast.root = self.parseRoot() catch |err| {
            if (dumpParseErrorStackTrace and !c.silent()) {
                std.debug.dumpErrorReturnTrace(@errorReturnTrace().?);
            }
            if (err == error.ParseError) {
                return ResultView{
                    .has_error = true,
                    .root = null,
                    .ast = self.ast.view(),
                    .name = self.name,
                };
            } else {
                return err;
            }
        };
        return ResultView{
            .has_error = self.has_error or tokenizer.has_error,
            .root = self.ast.root,
            .ast = self.ast.view(),
            .name = self.name,
        };
    }

    fn parseRoot(self: *Parser) !*ast.Root {
        self.next_pos = 0;
        try self.ast.clearNodes();
        self.blockStack.clearRetainingCapacity();
        self.cur_indent = 0;
        self.case_indent = 0;
        self.list_depth = 0;
        self.nest = 0;

        const indent = (try self.consumeFirstIndent()) orelse {
            return self.ast.newNode(.root, .{
                .stmts = .{
                    .ptr = undefined,
                    .len = 0,
                },
                .src = self.ast.src_id,
            });
        };
        if (indent != 0) {
            return self.reportError("Unexpected indentation.", &.{});
        }

        try self.pushBlock();
        var stmts = try self.parseBodyStatements(0, .{ .allow_decls = true });
        _ = self.popBlock();

        // The top level ends at the end of the tokens. With recovery, a line that is left unfinished or a line that is
        // indented deeper is reported, and parsing resumes at the next line of the top level.
        while (true) {
            const end_pos = self.next_pos;
            if (self.consumeRootEnd()) |_| break else |err| {
                try self.recoverAt(err, end_pos, 0);
            }
            if (!try self.consumeNextLineIndent(0)) break;
            try self.pushBlock();
            const more = try self.parseBodyStatements(0, .{ .allow_decls = true });
            _ = self.popBlock();
            stmts = try std.mem.concat(self.ast.node_alloc, *ast.Node, &.{ stmts, more });
        }

        return self.ast.newNode(.root, .{
            .stmts = .{
                .ptr = stmts.ptr,
                .len = stmts.len,
            },
            .src = self.ast.src_id,
        });
    }

    /// Returns `true` for a valid indent preceding a statement.
    fn consumeNextLineIndent(self: *Parser, req_indent: u32) !bool {
        // Must consume at least one line.
        if (self.peek().tag() != .new_line) {
            return false;
        }
        self.advance();
        while (true) {
            const token = self.peek();
            switch (token.tag()) {
                .indent => {
                    const res = token.data.indent;
                    self.advance();
                    switch (self.peek().tag()) {
                        .indent => {
                            // If another indent token is encountered, it would be a different type.
                            return self.reportError("Cannot mix tabs and spaces in the indentation.", &.{});
                        },
                        .new_line => {
                            self.advance();
                            continue;
                        },
                        .null => {
                            return false;
                        },
                        else => {
                            if (res == req_indent) {
                                return true;
                            } else {
                                if (req_indent == 0 or res ^ req_indent < 0x80000000) {
                                    // Same type but different indent, or any indent at the root.
                                    return false;
                                } else {
                                    // Name the style the block expects, not the one just read.
                                    if (req_indent & 0x80000000 == 0x80000000) {
                                        return self.reportError("Expected tabs for the indentation.", &.{});
                                    } else {
                                        return self.reportError("Expected spaces for the indentation.", &.{});
                                    }
                                }
                            }
                        },
                    }
                },
                .new_line => {
                    self.advance();
                },
                .null => {
                    return false;
                },
                else => {
                    return req_indent == 0;
                },
            }
        }
    }

    /// Returns number of spaces that precedes a statement.
    fn consumeFirstIndent(self: *Parser) !?u32 {
        while (true) {
            const token = self.peek();
            switch (token.tag()) {
                .indent => {
                    const res = token.data.indent;
                    self.advance();
                    switch (self.peek().tag()) {
                        .indent => {
                            // If another indent token is encountered, it would be a different type.
                            return self.reportError("Cannot mix tabs and spaces in the indentation.", &.{});
                        },
                        .new_line => {
                            self.advance();
                            continue;
                        },
                        .null => {
                            return null;
                        },
                        else => {
                            return res;
                        },
                    }
                },
                .new_line => {
                    self.advance();
                },
                .null => {
                    return null;
                },
                else => {
                    return 0;
                },
            }
        }
    }

    fn pushNode(self: *Parser, n: *ast.Node) !void {
        try self.node_stack.append(self.alloc, n);
    }

    fn pushBlock(self: *Parser) !void {
        try self.blockStack.append(self.alloc, .{});
    }

    fn popBlock(self: *Parser) Block {
        return self.blockStack.pop().?;
    }

    fn parseSingleOrIndentedBodyStmts(self: *Parser) ![]*ast.Node {
        var token = self.peek();
        if (token.tag() != .new_line) {
            // Parse single statement only.
            const stmt = try self.parseStatement(.{ .allow_block = false });
            return self.ast.dupeNodes(&.{stmt});
        } else {
            self.advance();
            return self.parseIndentedBodyStatements(.{});
        }
    }

    /// Indent is determined by the first body statement.
    fn parseIndentedBodyStatements(self: *Parser, config: ParseStmtConfig) ![]*ast.Node {
        const reqIndent = try self.parseFirstChildIndent(self.cur_indent);
        return self.parseBodyStatements(reqIndent, config);
    }

    // Assumes the first indent is already consumed.
    fn parseBodyStatements(self: *Parser, reqIndent: u32, config: ParseStmtConfig) ![]*ast.Node {
        const prevIndent = self.cur_indent;
        self.cur_indent = reqIndent;
        defer self.cur_indent = prevIndent;
        // The statements of an indented body start new lines, so they do not count as inside a list around the body.
        const prev_list_depth = self.list_depth;
        self.list_depth = 0;
        defer self.list_depth = prev_list_depth;

        const stmt_start = self.node_stack.items.len;
        defer self.node_stack.items.len = stmt_start;
        const first_pos = self.next_pos;

        // Where the last statement starts, and the length of the node stack before it.
        var last_start = first_pos;
        var last_len = stmt_start;
        if (try self.parseStatementOrRecover(reqIndent, config)) |stmt| {
            try self.pushNode(stmt);
        }

        // Parse body statements until indentation goes back to at least the previous indent.
        while (true) {
            const start = self.next_pos;
            const more = self.consumeNextLineIndent(reqIndent) catch |err| {
                try self.recoverAt(err, start, reqIndent);
                continue;
            };
            if (!more) {
                self.next_pos = start;
                if (self.recover and self.hasBodyRest(reqIndent)) {
                    if (std.mem.indexOfScalar(u32, self.body_ends.items, start) != null) {
                        self.reportBodyRest() catch |err| {
                            try self.recoverAt(err, start, reqIndent);
                            continue;
                        };
                        self.next_pos = start;
                        break;
                    }
                    // Nested bodies end at the same token. The innermost body, which holds the statement, gets here
                    // first.
                    if (self.body_rest != start) {
                        self.body_rest = start;
                    } else if (reqIndent == 0) {
                        // Nothing around the body took the tokens. Reporting them here would skip the rest of the
                        // bodies that they ended. So the statement is parsed again, and its body reports the
                        // error (N-157).
                        try self.body_ends.append(self.alloc, start);
                        self.node_stack.items.len = last_len;
                        self.next_pos = last_start;
                        if (try self.parseStatementOrRecover(reqIndent, config)) |stmt| {
                            try self.pushNode(stmt);
                        }
                        continue;
                    }
                }
                break;
            }
            last_start = self.next_pos;
            last_len = self.node_stack.items.len;
            if (try self.parseStatementOrRecover(reqIndent, config)) |stmt| {
                try self.pushNode(stmt);
            }
        }
        // Every statement failed and was left out. A body has at least one statement.
        if (self.node_stack.items.len == stmt_start) {
            try self.pushNode(try self.newTokenNode(.passStmt, @min(first_pos, @as(u32, @intCast(self.tokens.len -| 1)))));
        }
        return self.ast.dupeNodes(self.node_stack.items[stmt_start..]);
    }

    /// Whether tokens are left after the last statement of a body at `req_indent`: more tokens on its line, or a line
    /// indented deeper. The syntax around the body can still take them (`run(fn(): f(), 2)`).
    fn hasBodyRest(self: *Parser, req_indent: u32) bool {
        switch (self.peek().tag()) {
            .null => return false,
            .new_line => {
                const i = self.nextLineToken();
                if (i >= self.tokens.len or self.tokens[i].tag() == .null) return false;
                const prev = self.tokens[i - 1];
                return prev.tag() == .indent and prev.data.indent & 0x7fffffff > req_indent & 0x7fffffff;
            },
            else => return true,
        }
    }

    /// Returns the index of the first token of the next line that is not blank. The parser is at a new line token.
    fn nextLineToken(self: *Parser) u32 {
        var i = self.next_pos;
        while (i < self.tokens.len) : (i += 1) {
            switch (self.tokens[i].tag()) {
                .new_line, .indent => {},
                else => break,
            }
        }
        return i;
    }

    /// Reports the tokens for which `hasBodyRest` is true.
    fn reportBodyRest(self: *Parser) !void {
        if (self.peek().tag() == .new_line) {
            self.next_pos = self.nextLineToken();
            return self.reportUnexpectedIndent();
        }
        return self.consumeNewLineOrEnd();
    }

    fn consumeRootEnd(self: *Parser) !void {
        try self.consumeNewLineOrEnd();
        if (try self.consumeFirstIndent()) |_| {
            return self.reportUnexpectedIndent();
        }
    }

    fn reportUnexpectedIndent(self: *Parser) anyerror {
        if (self.startsChainLine()) {
            return self.reportError("Unexpected indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.", &.{});
        }
        return self.reportError("Unexpected indentation.", &.{});
    }

    /// Whether the line at the parser starts like a chain continuation: `.name`, `.?`, `.*`, `.!` or `?.`.
    fn startsChainLine(self: *Parser) bool {
        return self.chainTokenAt(self.next_pos);
    }

    /// Parses a statement of a body at `req_indent`. With recovery, a statement that fails is reported and left out:
    /// the result is null and the parser moves to the line to resume at.
    fn parseStatementOrRecover(self: *Parser, req_indent: u32, config: ParseStmtConfig) !?*ast.Node {
        const start = self.next_pos;
        const block_len = self.blockStack.items.len;
        return self.parseStatement(config) catch |err| {
            if (!self.canRecover(err)) return err;
            // A block that the statement opened is not closed by its own code on an error.
            self.blockStack.shrinkRetainingCapacity(block_len);
            self.next_pos = self.resumePos(start, req_indent);
            return null;
        };
    }

    /// Recovers from an error outside a statement: the parser moves to the line to resume at after the token `start`.
    fn recoverAt(self: *Parser, err: anyerror, start: u32, req_indent: u32) !void {
        if (!self.canRecover(err)) return err;
        self.next_pos = self.resumePos(start, req_indent);
    }

    fn canRecover(self: *Parser, err: anyerror) bool {
        return self.recover and err == error.ParseError and self.error_count < max_recover_errors;
    }

    /// Returns the new line token before the line to resume at, after a statement at `start` failed in a body at
    /// `req_indent`. The line to resume at is the first line after `start` that is one of:
    /// - A line indented less than the body. It ends the body.
    /// - A line indented as much as the body, at or after the error. Lines before the error were already read by the
    ///   failed statement and are not read again.
    ///
    /// Lines indented deeper belong to the failed statement. When no such line is left, the result is the end of the
    /// tokens.
    fn resumePos(self: *Parser, start: u32, req_indent: u32) u32 {
        const req = req_indent & 0x7fffffff;
        var i = start + 1;
        while (i < self.tokens.len) : (i += 1) {
            if (self.tokens[i].tag() != .new_line) continue;
            // The first token of the next line that is not blank.
            var j = i + 1;
            var indent: u32 = 0;
            while (j < self.tokens.len) {
                switch (self.tokens[j].tag()) {
                    // The indent of a blank line is not the indent of the line after it.
                    .new_line => {
                        indent = 0;
                        j += 1;
                    },
                    .indent => {
                        indent = self.tokens[j].data.indent & 0x7fffffff;
                        j += 1;
                    },
                    else => break,
                }
            }
            if (j >= self.tokens.len or self.tokens[j].tag() == .null) return i;
            if (indent < req) return i;
            if (indent == req and self.tokens[j].pos() >= self.last_error_pos) return i;
            i = j - 1;
        }
        return @intCast(self.tokens.len);
    }

    /// Parses the first child indent and returns the indent size.
    fn parseFirstChildIndent(self: *Parser, fromIndent: u32) !u32 {
        const indent = (try self.consumeFirstIndent()) orelse {
            return self.reportError("Expected an indented statement in the block. Write `pass` for an empty block.", &.{});
        };
        if ((fromIndent ^ indent < 0x80000000) or fromIndent == 0) {
            // Either same indent style or indenting from root.
            if (indent > fromIndent) {
                return indent;
            } else {
                return self.reportError("Expected an indented statement in the block. Write `pass` for an empty block.", &.{});
            }
        } else {
            if (fromIndent & 0x80000000 == 0x80000000) {
                return self.reportError("Expected tabs for the indentation.", &.{});
            } else {
                return self.reportError("Expected spaces for the indentation.", &.{});
            }
        }
    }

    fn newLambdaCont(self: *Parser, start: u32, end: u32, params: []const *ast.FuncParam) !*ast.LambdaMulti {
        return self.ast.newNode(.lambda_cont, .{
            .sig_t = .infer,
            .params = params,
            .stmts = &.{},
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
            .sig_end = self.tokenPos(end) + 1,
            .ret = null,
        });
    }

    fn parseInferLambda(self: *Parser, start: u32, params: []const *ast.FuncParam) !*ast.Node {
        const end = self.next_pos;

        if (self.peek().tag() != .vert_bar) {
            return self.reportError("Expected `|`.", &.{});
        }
        self.advance();

        // Parse body expr.
        try self.pushBlock();
        const expr = (try self.parseExpr(.{})) orelse {
            return @ptrCast(try self.newLambdaCont(start, end, params));
        };
        _ = self.popBlock();

        return self.ast.newNodeErase(.lambda_expr, .{
            .sig_t = .infer,
            .expr = expr,
            .params = params,
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
            .ret = null,
        });
    }

    /// Parses a function type, `fn(P1, P2) -> R`. The return type extends as far to the right as it can, so a function
    /// type that returns a function type needs no parentheses: `fn(int) -> fn(int) -> int`.
    /// `ret_config` is the term config of the return type: `[]fn() -> int{f}` initializes the slice and not `int`.
    fn parseFuncType(self: *Parser, call_attr: ?*ast.Attribute, ret_config: ParseTermConfig) !*ast.Node {
        const start = self.next_pos;

        // Assume first token is `fn`.
        self.advance();

        const params = try self.parseParenAndFuncParams();
        const ret = try self.parseFuncReturn(ret_config);
        return self.newFuncType(start, params, ret, call_attr);
    }

    fn newFuncType(self: *Parser, start: u32, params: []*ast.FuncParam, ret: ?FuncReturn, call_attr: ?*ast.Attribute) !*ast.Node {
        for (params) |param| {
            if (param.template_param and param.type == null) {
                // `fn(%T)`. The parameter is a type, so `%T` is an infer parameter and not a template parameter
                // of the function type.
                param.name_type = try self.ast.newNodeErase(.infer_param, .{
                    .name = param.name_type,
                    .pos = param.pos,
                });
                param.template_param = false;
            }
        }
        return self.ast.newNodeErase(.fn_type, .{
            .params = .{ .ptr = params.ptr, .len = params.len },
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
            .ret = if (ret) |unwrap| unwrap.ret else null,
            .extern_ = call_attr,
        });
    }

    /// Parses `fn(...)` where an expression is expected. It is a function type when `)`, `]`, `,` or `}` follows its
    /// signature (`Func[fn(int) -> int]`, `Map[str, fn(int) -> int]{}`). Otherwise it is a lambda, which needs `:` or
    /// `=>` after the signature.
    fn parseLambdaOrFuncType(self: *Parser) !*ast.Node {
        const start = self.next_pos;

        // Assume first token is `fn`.
        self.advance();

        const params = try self.parseParenAndFuncParams();
        const ret_start = self.next_pos;
        const ret = try self.parseFuncReturn(.{});
        switch (self.peek().tag()) {
            .right_paren,
            .right_bracket,
            .right_brace,
            .comma => {
                return self.newFuncType(start, params, ret, null);
            },
            else => {
                try self.checkParamNames(params);
                return self.parseFuncLambda(ret_start, params, ret);
            },
        }
    }

    fn parseFuncSymType(self: *Parser) !*ast.Node {
        const start = self.next_pos;

        // Assume first token is `fnsym`.
        self.advance();

        const params = try self.parseParenAndFuncParams();
        const ret = try self.parseFuncReturn(.{});

        // Parse as function type.
        return self.ast.newNodeErase(.fnsym_type, .{
            .params = .{ .ptr = params.ptr, .len = params.len },
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
            .ret = if (ret) |unwrap| unwrap.ret else null,
        });
    }

    /// Assumes the signature was parsed. `start` is the token after the parameters.
    fn parseFuncLambda(self: *Parser, start: u32, params: []*ast.FuncParam, ret: ?FuncReturn) !*ast.Node {

        if (self.peek().tag() == .equal_right_angle) {
            self.advance();

            // Parse body expr.
            try self.pushBlock();
            const expr = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected the body of the lambda.", &.{});
            };
            _ = self.popBlock();

            return self.ast.newNodeErase(.lambda_expr, .{
                .params = params,
                .sig_t = .func,
                .expr = expr,
                .src = self.ast.src_id,
                .pos = self.tokenPos(start),
                .ret = if (ret) |unwrap| unwrap.ret else null,
            });
        }

        if (self.peek().tag() != .colon) {
            return self.reportError("Expected `:`.", &.{});
        }
        const sig_end = self.next_pos;
        self.advance();

        try self.pushBlock();
        const stmts = try self.parseSingleOrIndentedBodyStmts();
        _ = self.popBlock();

        const lambda = try self.ast.newNodeErase(.lambda_multi, .{
            .params = params,
            .sig_t = .func,
            .stmts = stmts,
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
            .ret = if (ret) |unwrap| unwrap.ret else null,
            .sig_end = self.tokenPos(sig_end) + 1,
        });
        return lambda;
    }

    fn parseFuncParam(self: *Parser) anyerror!*ast.FuncParam {
        const start = self.next_pos;
        const next = self.peek();

        var name_type: *ast.Node = undefined;
        var template_param = false;
        var scope_param = false;
        var sink_param = false;
        var const_param = false;

        if (next.tag() == .percent and self.peekAhead(1).tag() == .ident and self.errorUnionAfter(self.next_pos + 1)) {
            // `fn(%E!T)`: the type of a parameter of a function type, a result whose error set is inferred.
            name_type = (try self.parseTermExpr(.{ .type_spec = true })) orelse {
                return self.reportError("Expected a parameter.", &.{});
            };
        } else if (next.tag() == .percent) {
            self.advance();
            if (self.peek().tag() != .ident) {
                return self.reportError("Expected a name.", &.{});
            }
            name_type = @ptrCast(try self.newIdentNode(self.next_pos));
            self.advance();
            template_param = true;
        } else if (next.tag() == .ident and self.errorUnionAfter(self.next_pos)) {
            // `fn(A!%T)`: the type of a parameter of a function type.
            name_type = (try self.parseTermExpr(.{ .type_spec = true })) orelse {
                return self.reportError("Expected a parameter.", &.{});
            };
        } else if (next.tag() == .sink_k) {
            self.advance();
            sink_param = true;
            name_type = try self.parseParamNameAfterModifier();
        } else if (next.tag() == .scope_k) {
            self.advance();
            scope_param = true;
            name_type = try self.parseParamNameAfterModifier();
        } else if (next.tag() == .const_k) {
            self.advance();
            const_param = true;
            name_type = try self.parseParamNameAfterModifier();
        } else if (next.tag() == .ident and self.tokenEnd(self.next_pos) < self.ast.src.len and self.ast.src[self.tokenEnd(self.next_pos)] == ' ') {
            name_type = @ptrCast(try self.newIdentNode(self.next_pos));
            self.advance();
        } else {
            name_type = (try self.parseTermExpr(.{})) orelse {
                return self.reportError("Expected a parameter.", &.{});
            };
        }

        if (self.peek().tag() == .comma or self.peek().tag() == .right_paren) {
            return self.ast.newNode(.func_param, .{
                .name_type = name_type,
                .type = null,
                .template_param = template_param,
                .scope_param = scope_param,
                .sink_param = sink_param,
                .const_param = const_param,
                .pos = self.tokenPos(start),
            });
        }

        if (self.peek().pos() <= self.tokenEnd(start)) {
            return self.reportError("Expected a type.", &.{});
        }

        const type_spec = (try self.parseOptTypeSpec()) orelse {
            return self.reportError("Expected a type.", &.{});
        };
        self.consumeWhitespaceTokens();
        return self.ast.newNode(.func_param, .{
            .name_type = name_type,
            .type = type_spec,
            .template_param = template_param,
            .scope_param = scope_param,
            .sink_param = sink_param,
            .const_param = const_param,
            .pos = self.tokenPos(start),
        });
    }

    fn parseTemplateParams(self: *Parser) ![]*ast.FuncParam {
        const param_start = self.node_stack.items.len;
        defer self.node_stack.items.len = param_start;

        if (self.peek().tag() == .right_bracket) {
            return self.reportError("Expected a template parameter.", &.{});
        }

        // Parse params.
        var param = try self.parseFuncParam();
        try self.pushNode(@ptrCast(param));

        while (true) {
            switch (self.peek().tag()) {
                .comma => {
                    self.advance();
                },
                .right_bracket => {
                    self.advance();
                    break;
                },
                else => return self.reportError("Expected `,`.", &.{}),
            }
            param = try self.parseFuncParam();
            try self.pushNode(@ptrCast(param));
        }
        const params = self.node_stack.items[param_start..];
        try self.checkParamNames(@ptrCast(params));
        return @ptrCast(try self.ast.dupeNodes(params));
    }

    /// The name of a parameter after `sink`, `scope` or `const`. A name followed by a space is the name, as without the
    /// modifier: the type after it can start with `!` or `?` (`sink x !int`), which would otherwise continue the name
    /// as a postfix operator (N-263). Anything else is the type of a parameter of a function type (`fn(scope &T)`).
    fn parseParamNameAfterModifier(self: *Parser) !*ast.Node {
        if (self.peek().tag() == .ident and self.tokenEnd(self.next_pos) < self.ast.src.len and self.ast.src[self.tokenEnd(self.next_pos)] == ' ') {
            const name: *ast.Node = @ptrCast(try self.newIdentNode(self.next_pos));
            self.advance();
            return name;
        }
        return (try self.parseTermExpr(.{})) orelse {
            return self.reportError("Expected a parameter.", &.{});
        };
    }

    /// Reports a parameter without a name. A function declaration, a lambda and a template declare their parameters by
    /// name. Only a function type takes a parameter that is a type alone.
    fn checkParamNames(self: *Parser, params: []const *ast.FuncParam) !void {
        for (params) |param| {
            if (param.name_type.nameOrNull() == null) {
                return self.reportErrorAtSrc("Expected a parameter name.", &.{}, param.name_type.pos());
            }
        }
    }

    fn parseParenAndFuncParams(self: *Parser) ![]*ast.FuncParam {
        const token = self.peek();
        if (token.tag() != .left_paren) {
            return self.reportError("Expected `(`.", &.{});
        }
        self.advance();
        return self.parseFuncParams(&.{});
    }

    fn parseLambdaParam(self: *Parser) anyerror!*ast.FuncParam {
        const start = self.next_pos;

        const name_type = (try self.parseTermExpr(.{})) orelse {
            return self.reportError("Expected a parameter.", &.{});
        };

        self.consumeWhitespaceTokens();
        return self.ast.newNode(.func_param, .{
            .name_type = name_type,
            .type = null,
            .template_param = false,
            .scope_param = false,
            .sink_param = false,
            .const_param = false,
            .pos = self.tokenPos(start),
        });
    }

    fn parseLambdaParams(self: *Parser) ![]*ast.FuncParam {
        if (self.peek().tag() == .underscore) {
            self.advance();
            return &.{};
        }

        const param_start = self.node_stack.items.len;
        defer self.node_stack.items.len = param_start;

        // Parse params.
        self.consumeWhitespaceTokens();
        var param = try self.parseLambdaParam();
        try self.pushNode(@ptrCast(param));

        while (true) {
            switch (self.peek().tag()) {
                .comma => {
                    self.advance();
                    self.consumeWhitespaceTokens();
                    if (self.peek().tag() == .vert_bar) {
                        break;
                    }
                },
                .vert_bar => {
                    break;
                },
                else => return self.reportError("Expected `,`.", &.{}),
            }
            param = try self.parseLambdaParam();
            try self.pushNode(@ptrCast(param));
        }
        const params = self.node_stack.items[param_start..];
        try self.checkParamNames(@ptrCast(params));
        return @ptrCast(try self.ast.dupeNodes(params));
    }

    /// Assumes token at first param ident or right paren.
    /// Let sema check whether param types are required since it depends on the context.
    fn parseFuncParams(self: *Parser, pre_params: []const *ast.FuncParam) ![]*ast.FuncParam {
        const param_start = self.node_stack.items.len;
        defer self.node_stack.items.len = param_start;

        if (pre_params.len > 0) {
            try self.node_stack.appendSlice(self.alloc, @ptrCast(pre_params));
        }

        if (self.peek().tag() == .right_paren) {
            self.advance();
            const params = self.node_stack.items[param_start..];
            return @ptrCast(try self.ast.dupeNodes(params));
        }

        // Parse params.
        self.consumeWhitespaceTokens();
        var param = try self.parseFuncParam();
        try self.pushNode(@ptrCast(param));

        while (true) {
            switch (self.peek().tag()) {
                .comma => {
                    self.advance();
                    self.consumeWhitespaceTokens();
                    if (self.peek().tag() == .right_paren) {
                        self.advance();
                        break;
                    }
                },
                .right_paren => {
                    self.advance();
                    break;
                },
                else => return self.reportError("Expected `,`.", &.{}),
            }
            param = try self.parseFuncParam();
            try self.pushNode(@ptrCast(param));
        }
        const params = self.node_stack.items[param_start..];
        return @ptrCast(try self.ast.dupeNodes(params));
    }

    const FuncReturn = struct {
        ret: *ast.Node,
        scope_ret: bool,
    };

    /// Whether the `(...)` at the next token has a comma at its own level, as in `(int, int)`.
    fn isTupleAhead(self: *Parser) bool {
        var depth: u32 = 0;
        var i: u32 = 0;
        while (true) : (i += 1) {
            switch (self.peekAhead(i).tag()) {
                .left_paren, .left_bracket, .left_brace => depth += 1,
                .right_paren, .right_bracket, .right_brace => {
                    depth -= 1;
                    if (depth == 0) return false;
                },
                .comma => if (depth == 1) return true,
                .new_line, .null => return false,
                else => {},
            }
        }
    }

    /// Reports a return type written without `->` before the `:` of a declaration: `fn main() !void:`, `fn f() int:`.
    fn reportMissingReturnArrow(self: *Parser) !void {
        const first = self.peek();
        const looks_like_type = switch (first.tag()) {
            .bang => true,
            .ident => self.tokenAt(self.next_pos + 1).tag() == .colon,
            else => false,
        };
        if (!looks_like_type) return;
        var i = self.next_pos;
        while (i < self.tokens.len) : (i += 1) {
            switch (self.tokens[i].tag()) {
                .colon => break,
                .new_line, .null, .equal_right_angle => return,
                else => {},
            }
        } else return;
        const ty = std.mem.trim(u8, self.ast.src[first.pos()..self.tokens[i].pos()], " \t");
        if (ty.len == 0 or ty.len > 40) return;
        return self.reportError("A return type comes after `->`: write `-> {}:`.", &.{v(ty)});
    }

    fn parseFuncReturn(self: *Parser, config: ParseTermConfig) !?FuncReturn {
        var scope_ret = false;
        if (self.peek().tag() != .minus_right_angle) {
            try self.reportMissingReturnArrow();
            return null;
        } else if (self.peek().tag() == .colon) {
            return null;
        }
        self.advance();
        if (self.peek().tag() == .scope_k) {
            scope_ret = true;
            self.advance();
        }
        if (self.peek().tag() == .left_paren and self.isTupleAhead()) {
            return self.reportError("A return type cannot list several types. Declare a tuple type and return that: `type Pair(a int, b int)`, `fn f() -> Pair:`, `return {1, 2}`.", &.{});
        }
        const ret = (try self.parseOptTypeSpecWith(config)) orelse {
            return self.reportError("Expected a return type.", &.{});
        };
        return .{
            .ret = ret,
            .scope_ret = scope_ret,
        };
    }

    fn parseOptNameOrParent(self: *Parser) !?*ast.Node {
        var name = try self.parseOptName() orelse return null;

        // Look for parent template syntax.
        if (self.peek().tag() == .left_bracket) {
            if (self.peekAhead(1).tag() == .right_bracket) {
                // Make sure it doesn't match an adjacent array type.
                if (name.end() == self.tokenPos(self.next_pos)) {
                    self.advance();
                    self.advance();
                    name = try self.ast.newNodeErase(.generic_expand, .{
                        .left = name,
                        .end = self.tokenPos(self.next_pos-1) + 1,
                    });
                }
            }
        }
        return name;
    }

    /// Parses a method name or a name after `.`. `spawn` is such a name too (`Scope.spawn`), though elsewhere it starts
    /// a `spawn` expression.
    fn parseOptMemberName(self: *Parser) !?*ast.Node {
        if (self.peek().tag() == .spawn_k) {
            const start = self.next_pos;
            self.advance();
            return @ptrCast(try self.newIdentNode(start));
        }
        return self.parseOptName();
    }

    fn parseOptName(self: *Parser) !?*ast.Node {
        const start = self.next_pos;
        var token = self.peek();
        switch (token.tag()) {
            .with_k,
            .scope_k,
            .void_k,
            .struct_k,
            .global_k,
            .cstruct_k,
            .cunion_k,
            .trait_k,
            .enum_k,
            .type_k,
            .error_k,
            .none_k,
            .ident => {
                self.advance();
                return @ptrCast(try self.newIdentNode(start));
            },
            .at_ident => {
                self.advance();
                return @ptrCast(try self.newLitNode(.at_lit, start));
            },
            .raw_string => {
                self.advance();
                return @ptrCast(try self.newLitNode(.raw_string_lit, start));
            },
            .pound => {
                return try self.parseComptimeExpr();
            },
            else => {},
        }
        return null;
    }

    fn parseOptNamePath(self: *Parser) !?*ast.Node {
        var name = (try self.parseOptName()) orelse {
            return null;
        };

        if (self.peek().tag() != .dot) {
            return name;
        }

        // `a.b.c` nests to the left like a postfix chain.
        const saved_nest = self.nest;
        defer self.nest = saved_nest;
        while (self.peek().tag() == .dot) {
            try self.enterNest();
            self.advance();
            const right = (try self.parseOptName()) orelse {
                return self.reportError("Expected a name.", &.{});
            };
            name = try self.ast.newNodeErase(.accessExpr, .{
                .left = name,
                .right = right,
            });
        }
        return name;
    }

    /// A string template begins and ends with .stringt/stringt_multi token.
    /// Inside the template there are stringt_part and stringt_expr.
    fn parseStringTemplate(self: *Parser, template_kind: cy.tokenizer.TokenType) !*ast.StringTemplate {
        const start = self.next_pos;
        self.advance();

        const part_start = self.node_stack.items.len;
        defer self.node_stack.items.len = part_start;

        var expect_expr = false;
        while (true) {
            const tag = self.peek().tag();
            if (tag == template_kind) {
                // End of this template.
                self.advance();
                break;
            } else if (tag == .stringt_expr) {
                if (!expect_expr) {
                    return self.reportError("Expected a part of the string template.", &.{});
                }
                const expr_start = self.next_pos;
                self.advance();
                const child = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected an expression.", &.{});
                };
                if (self.peek().tag() != .right_brace) {
                    return self.reportError("Expected `}`.", &.{});
                }
                self.advance();
                const expr = try self.ast.newNode(.stringt_expr, .{
                    .child = child,
                    .pos = self.tokenPos(expr_start),
                });
                try self.pushNode(@ptrCast(expr));
                expect_expr = false;
            } else if (tag == .stringt_part) {
                if (expect_expr) {
                    return self.reportError("Expected an expression in the string template.", &.{});
                }
                const part = try self.newLitNode(.stringt_part, self.next_pos);
                self.advance();
                try self.pushNode(@ptrCast(part));
                expect_expr = true;
            } else {
                return self.reportError("Expected a part of the string template.", &.{});
            }
        }

        if (template_kind == .stringt) {
            return self.ast.newNode(.stringt, .{
                .parts = try self.ast.dupeNodes(self.node_stack.items[part_start..]),
                .pos = self.tokenPos(start),
            });
        } else {
            return self.ast.newNode(.stringt_multi, .{
                .parts = try self.ast.dupeNodes(self.node_stack.items[part_start..]),
                .pos = self.tokenPos(start),
            });
        }
    }

    fn parseUnionCase(self: *Parser) !*ast.UnionCase {
        const start = self.next_pos;
        if (self.peek().tag() != .case_k) {
            return self.reportError("Expected `case`.", &.{});
        }
        self.advance();

        const name = (try self.parseOptName()) orelse {
            return self.reportError("Expected a case name.", &.{});
        };
        const payload_t = (try self.parseOptTypeSpec()) orelse {
            return self.reportError("Expected a payload type for the case.", &.{});
        };
        return self.ast.newNode(.union_case, .{
            .name = name,
            .payload_t = payload_t,
            .pos = self.tokenPos(start),
        });
    }

    fn parseEnumMember(self: *Parser) !*ast.Node {
        const start = self.next_pos;

        if (self.peek().tag() != .case_k) {
            if (self.peek().tag() == .with_k) {
                return self.reportError("A `with` line comes before the cases of an enum.", &.{});
            }
            return self.reportError("Expected `case`.", &.{});
        }
        self.advance();

        const name = (try self.parseOptName()) orelse {
            return self.reportError("Expected a case name.", &.{});
        };

        var typeSpec: ?*ast.Node = null;
        const token = self.peek();
        if (token.tag() != .new_line and token.tag() != .null) {
            // Choice member.
            if (try self.parseOptTypeSpec()) |res| {
                typeSpec = res;
            }
        }
        return self.ast.newNodeErase(.enumMember, .{
            .name = name,
            .typeSpec = typeSpec,
            .pos = self.tokenPos(start),
        });
    }

    fn parseStructField(self: *Parser) !?*ast.Field {
        var hidden = false;
        if (self.peek().tag() == .minus) {
            hidden = true;
            self.advance();
        }

        const name = (try self.parseOptName()) orelse {
            return null;
        };

        // Check for 'use' after field name (type embedding)
        const is_embedded = if (self.peek().tag() == .use_k) blk: {
            self.advance();
            break :blk true;
        } else false;

        const typeSpec = try self.parseOptTypeSpec();

        // Validate embedded fields must have a type specifier
        if (is_embedded and typeSpec == null) {
            return self.reportError("An embedded field needs a type.", &.{});
        }

        var init_expr: ?*ast.Node = null;
        if (self.peek().tag() == .equal) {
            self.advance();
            init_expr = try self.parseExpr(.{}) orelse {
                return self.reportError("Expected a default value.", &.{});
            };
        }

        return self.ast.newNode(.struct_field, .{
            .name = name,
            .typeSpec = typeSpec,
            .init = init_expr,
            .hidden = hidden,
            .embedded = is_embedded,
        });
    }

    const TypeDeclConfig = struct {
        attrs: []*ast.Attribute,
        hidden: bool,
        allow_decl: bool,
    };

    fn parseTemplate(self: *Parser) !*ast.Node {
        // Assumes starting with '['.
        const tag = self.peekAhead(1).tag();
        if (tag == .right_bracket or tag == .comma) {
            // Might need to parse template child declaration in the future.
            // const args = try self.parseArrayLiteral2();
            return error.TODO;
        } else {
            self.advance();
            const params = try self.parseTemplateParams();
            return self.ast.newNodeErase(.template, .{
                .params = params,
                .child_decl = undefined,
            });
        }
    }

    fn parseTypeDecl(self: *Parser, start: u32, config: TypeDeclConfig) !*ast.Node {
        if (!config.allow_decl) {
            return self.reportError("`type` declarations are not allowed here.", &.{});
        }

        // Assumes first token is the `type` keyword.
        self.advance();

        // Parse name.
        var name = (try self.parseOptName()) orelse {
            return self.reportError("Expected a type name.", &.{});
        };

        var parent: ?*ast.Node = null;
        if (self.peek().tag() == .colon2) {
            // Allow parent for type aliases only.
            self.advance();
            parent = name;
            name = (try self.parseOptName()) orelse {
                return self.reportError("Expected a type name.", &.{});
            };
        }

        var opt_template: ?*ast.Node = null;
        if (self.peek().tag() == .left_bracket) {
            opt_template = try self.parseTemplate();
        }

        var decl: *ast.Node = undefined;
        switch (self.peek().tag()) {
            .enum_k => {
                decl = @ptrCast(try self.parseEnumDecl(start, name, config));
            },
            .error_k => {
                if (opt_template != null) {
                    return self.reportError("An error set cannot have template parameters. It only lists names.", &.{});
                }
                decl = @ptrCast(try self.parseErrorSetDecl(start, name, config));
            },
            .cstruct_k => {
                decl = @ptrCast(try self.parseStructDecl(start, name, true, config));
            },
            .cunion_k => {
                decl = @ptrCast(try self.parseCUnionDecl(start, name, config));
            },
            .trait_k => {
                decl = @ptrCast(try self.parseTraitDecl(start, name, config));
            },
            .equal => {
                self.advance();

                var target: *ast.Node = undefined;

                if (self.peek().tag() == .fn_k) {
                    target = try self.parseFuncType(null, .{});
                } else if (self.peek().tag() == .fnsym_k) {
                    target = try self.parseFuncSymType();
                } else if (self.peek().tag() == .pound) {
                    self.advance();
                    if (self.peek().tag() != .left_bracket) {
                        return self.reportError("Expected `[`.", &.{});
                    }
                    self.advance();
                    const attr = (try self.parseAttr()) orelse {
                        return self.reportError("Expected an attribute.", &.{});
                    };
                    if (attr.type != .extern_) {
                        return self.reportError("Only the call convention attribute `@extern` is recognized in a function type.", &.{});
                    }
                    if (self.peek().tag() != .right_bracket) {
                        return self.reportError("Expected `]`.", &.{});
                    }
                    self.advance();
                    if (self.peek().tag() == .fn_k) {
                        target = try self.parseFuncType(attr, .{});
                    } else {
                        return self.reportError("Expected a `fn` type.", &.{});
                    }
                } else {
                    target = (try self.parseExpr(.{ .first_expr = true })) orelse {
                        return self.reportError("Expected a target type.", &.{});
                    };
                }
                decl = try self.ast.newNodeErase(.type_alias_decl, .{
                    .name = name,
                    .parent = parent,
                    .target = target,
                    .hidden = config.hidden,
                    .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
                    .pos = self.tokenPos(start),
                });
            },
            .const_k => {
                decl = @ptrCast(try self.parseTypeConstDecl(start, name, config));
            },
            // `struct` is optional.
            .left_paren,
            .struct_k,
            .new_line,
            .colon => {
                decl = @ptrCast(try self.parseStructDecl(start, name, false, config));
            },
            .underscore => {
                decl = @ptrCast(try self.parseCustomTypeDecl(start, name, config));
            },
            else => {
                return self.reportError("Unexpected type declaration.", &.{});
            }
        }

        if (decl.type() != .type_alias_decl and parent != null) {
            return self.reportErrorAt("Only a type alias can be declared with a parent type (`A::B`).", &.{}, start);
        }

        if (opt_template) |template| {
            template.cast(.template).child_decl = decl;
            return template;
        } else {
            return decl;
        }
    }

    fn parseOptTypeSpec(self: *Parser) anyerror!?*ast.Node {
        return self.parseOptTypeSpecWith(.{});
    }

    fn parseOptTypeSpecWith(self: *Parser, config_: ParseTermConfig) anyerror!?*ast.Node {
        // `fn() -> fn() -> ...` recurses here through `parseFuncType` without a term.
        try self.enterNest();
        defer self.nest -= 1;
        var config = config_;
        config.type_spec = true;
        const token = self.peek();
        switch (token.tag()) {
            .left_paren,
            .space_left_bracket,
            .left_bracket,
            .star,
            .question,
            .ampersand,
            .double_ampersand,
            .bang,
            .caret,

            // `#extern fn()`
            .pound,

            .void_k,
            .type_k,
            .error_k,
            .percent,
            .ident => {
                const term = try self.parseTermExpr(config);
                if (self.peek().tag() == .double_vert_bar) {
                    // `-> A || B!T` or `x A || B`: a union of error sets in a type is written in parentheses.
                    return self.reportError("A union of error sets in a type is written in parentheses, `(A || B)` or `(A || B)!T`, or named with `type E = A || B`.", &.{});
                }
                return term;
            },
            // A function type. Never a lambda: `fn make() -> fn(int) -> int:` returns a function.
            .fn_k => {
                return try self.parseFuncType(null, config);
            },
            .fnsym_k => {
                return try self.parseFuncSymType();
            },
            else => {
                return null;
            },
        }
    }

    fn parseTypeConstDecl(self: *Parser, start: TokenId, name: *ast.Node, config: TypeDeclConfig) !*ast.TypeConstDecl {
        // Assumes `const`.
        self.advance();

        if (self.peek().tag() != .colon) {
            return self.reportError("Expected `:`.", &.{});
        }
        self.advance();

        const stmts = try self.parseSingleOrIndentedBodyStmts();

        return self.ast.newNode(.type_const_decl, .{
            .name = name,
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .hidden = config.hidden,
            .stmts = .{ .ptr = stmts.ptr, .len = stmts.len },
            .pos = self.tokenPos(start),
        });
    }

    fn parseCustomTypeDecl(self: *Parser, start: TokenId, name: *ast.Node, config: TypeDeclConfig) !*ast.CustomTypeDecl {
        // Assumes `_`.
        self.advance();

        if (self.peek().tag() == .colon) {
            self.advance();
            const req_indent = try self.parseFirstChildIndent(self.cur_indent);
            const prev_indent = self.pushIndent(req_indent);
            defer self.cur_indent = prev_indent;
        }
        return self.ast.newNode(.custom_type_decl, .{
            .name = name,
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .hidden = config.hidden,
            .pos = self.tokenPos(start),
        });
    }

    fn parseEnumDecl(self: *Parser, start: TokenId, name: *ast.Node, config: TypeDeclConfig) !*ast.EnumDecl {
        // Assumes first token is the `enum` keyword.
        self.advance();

        var token = self.peek();
        if (token.tag() == .colon) {
            self.advance();
        } else {
            return self.reportError("Expected `:`.", &.{});
        }

        const req_indent = try self.parseFirstChildIndent(self.cur_indent);
        const prev_indent = self.pushIndent(req_indent);
        defer self.cur_indent = prev_indent;

        // `with` lines come first, as in a struct.
        const impls = try self.parseImplDecls(req_indent);

        var member = try self.parseEnumMember();

        const member_start = self.node_stack.items.len;
        defer self.node_stack.items.len = member_start;
        try self.pushNode(@ptrCast(member));

        var isChoiceType = member.type() == .enumMember and member.cast(.enumMember).typeSpec != null;

        while (true) {
            const start2 = self.next_pos;
            if (!try self.consumeNextLineIndent(req_indent)) {
                self.next_pos = start2;
                break;
            }
            member = try self.parseEnumMember();
            if (!isChoiceType) {
                if (member.type() == .enumMember and member.cast(.enumMember).typeSpec != null) {
                    isChoiceType = true;
                }
            }
            try self.pushNode(@ptrCast(member));
        }
        const members: []*ast.Node = try self.ast.dupeNodes(self.node_stack.items[member_start..]);
        return self.ast.newNode(.enumDecl, .{
            .name = name,
            .impls = .{ .ptr = impls.ptr, .len = impls.len },
            .members = .{ .ptr = @ptrCast(members.ptr), .len = members.len },
            .isChoiceType = isChoiceType,
            .hidden = config.hidden,
            .pos = self.tokenPos(start),
        });
    }

    /// `type E error:` followed by `case Name` lines.
    fn parseErrorSetDecl(self: *Parser, start: TokenId, name: *ast.Node, config: TypeDeclConfig) !*ast.EnumDecl {
        // Assumes `error`.
        self.advance();

        if (self.peek().tag() != .colon) {
            return self.reportError("Expected `:` after `error`. An error set lists its names in `case` lines: `type E error:`.", &.{});
        }
        self.advance();

        const save = self.next_pos;
        const first = try self.consumeFirstIndent();
        self.next_pos = save;
        if (first == null or self.cur_indent == first.?) {
            return self.reportError("An error set needs at least one name: `case Name` on an indented line.", &.{});
        }
        const req_indent = try self.parseFirstChildIndent(self.cur_indent);
        const prev_indent = self.pushIndent(req_indent);
        defer self.cur_indent = prev_indent;

        const member_start = self.node_stack.items.len;
        defer self.node_stack.items.len = member_start;
        while (true) {
            if (self.peek().tag() != .case_k) {
                return self.reportError("Expected `case Name`. An error set only lists names.", &.{});
            }
            const member = try self.parseEnumMember();
            if (member.cast(.enumMember).typeSpec != null) {
                return self.reportErrorAt("An error set case has no payload. Return a struct or a choice, or fill a `Diag`, for the details of a failure.", &.{}, self.next_pos);
            }
            try self.pushNode(@ptrCast(member));

            const start2 = self.next_pos;
            if (!try self.consumeNextLineIndent(req_indent)) {
                self.next_pos = start2;
                break;
            }
        }
        const members: []*ast.Node = try self.ast.dupeNodes(self.node_stack.items[member_start..]);
        return self.ast.newNode(.enumDecl, .{
            .name = name,
            .impls = .{ .ptr = undefined, .len = 0 },
            .members = .{ .ptr = @ptrCast(members.ptr), .len = members.len },
            .isChoiceType = false,
            .is_error_set = true,
            .hidden = config.hidden,
            .pos = self.tokenPos(start),
        });
    }

    fn newCUnionDecl(self: *Parser, start: TokenId, name: *ast.Node,
        config: TypeDeclConfig, impls: []*ast.ImplDecl, cases: []*ast.UnionCase) !*ast.CUnionDecl {
        return self.ast.newNode(.cunion_decl, .{
            .name = name,
            .pos = self.tokenPos(start),
            .impls = .{ .ptr = impls.ptr, .len = impls.len },
            .cases = .{ .ptr = cases.ptr, .len = cases.len },
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .hidden = config.hidden,
        });
    }

    fn newStructDecl(self: *Parser, start: TokenId, node_t: ast.NodeType, name: *ast.Node,
        config: TypeDeclConfig, impls: []*ast.ImplDecl, fields: []*ast.Field, num_embedded_fields: usize,
        is_tuple: bool) !*ast.StructDecl {

        const n = try self.ast.newNodeErase(.struct_decl, .{
            .name = name,
            .pos = self.tokenPos(start),
            .impls = .{ .ptr = impls.ptr, .len = impls.len },
            .fields = .{ .ptr = fields.ptr, .len = fields.len },
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .num_embedded_fields = @intCast(num_embedded_fields),
            .is_tuple = is_tuple,
            .hidden = config.hidden,
        });
        n.setType(node_t);
        return @ptrCast(@alignCast(n));
    }

    fn parseImplDecls(self: *Parser, req_indent: u32) ![]*ast.ImplDecl {
        if (self.peek().tag() != .with_k) {
            return &.{};
        }

        const with_start = self.node_stack.items.len;
        defer self.node_stack.items.len = with_start;

        while (true) {
            if (self.peek().tag() != .with_k) {
                break;
            }
            const start = self.next_pos;
            self.advance();

            const trait = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected a trait type.", &.{});
            };
            const with = try self.ast.newNode(.impl_decl, .{
                .trait = trait,
                .pos = self.tokenPos(start),
            });
            try self.pushNode(@ptrCast(with));

            const save = self.next_pos;
            if (!try self.consumeNextLineIndent(req_indent)) {
                self.next_pos = save;
                break;
            }
        }

        return @ptrCast(try self.ast.dupeNodes(self.node_stack.items[with_start..]));
    }

    fn parseTupleFields(self: *Parser) ![]*ast.Field {
        self.consumeWhitespaceTokens();
        if (try self.parseUnnamedTupleField()) |field| {
            return @ptrCast(try self.ast.dupeNodes(&.{@ptrCast(field)}));
        }
        var field = (try self.parseStructField()) orelse return &.{};

        const field_start = self.node_stack.items.len;
        defer self.node_stack.items.len = field_start;
        try self.pushNode(@ptrCast(field));

        while (true) {
            if (self.peek().tag() == .right_paren) {
                self.advance();
                break;
            }
            if (self.peek().tag() != .comma) {
                return self.reportError("Expected `,` or `)`.", &.{});
            }
            self.advance();
            self.consumeWhitespaceTokens();
            field = (try self.parseStructField()) orelse return error.Unexpected;
            try self.pushNode(@ptrCast(field));
        }
        return @ptrCast(try self.ast.dupeNodes(self.node_stack.items[field_start..]));
    }

    /// Parses the field of a newtype, which is given by its type alone: `type Id(int)`, `type Email(-str)`,
    /// `type Name(use str)`. The name of the field is `0`, read as `x.0`. Returns null for anything else, which is
    /// then parsed again as named fields.
    fn parseUnnamedTupleField(self: *Parser) !?*ast.Field {
        const start = self.next_pos;
        var hidden = false;
        if (self.peek().tag() == .minus) {
            hidden = true;
            self.advance();
        }
        var embedded = false;
        if (self.peek().tag() == .use_k) {
            embedded = true;
            self.advance();
        }
        const type_start = self.next_pos;
        const spec = (try self.parseOptTypeSpec()) orelse {
            self.next_pos = start;
            return null;
        };
        if (self.peek().tag() != .right_paren) {
            self.next_pos = start;
            return null;
        }
        self.advance();
        const name = try self.ast.newNodeErase(.ident, .{
            .src = self.ast.src_id,
            .pos = self.tokenPos(type_start),
            .name = .{ .ptr = "0", .len = 1 },
        });
        return try self.ast.newNode(.struct_field, .{
            .name = name,
            .typeSpec = spec,
            .init = null,
            .hidden = hidden,
            .embedded = embedded,
        });
    }

    fn parseTypeFields(self: *Parser, req_indent: u32, out_num_embedded_fields: *usize) ![]*ast.Field {
        var num_embedded_fields: usize = 0;
        var field = (try self.parseStructField()) orelse {
            out_num_embedded_fields.* = 0;
            return &.{};
        };
        if (field.embedded) {
            num_embedded_fields += 1;
        }

        const field_start = self.node_stack.items.len;
        defer self.node_stack.items.len = field_start;
        try self.pushNode(@ptrCast(field));

        while (true) {
            const start = self.next_pos;
            if (!try self.consumeNextLineIndent(req_indent)) {
                self.next_pos = start;
                break;
            }
            field = (try self.parseStructField()) orelse {
                break;
            };
            if (field.embedded) {
                num_embedded_fields += 1;
            }
            try self.pushNode(@ptrCast(field));
        }
        out_num_embedded_fields.* = num_embedded_fields;
        return @ptrCast(try self.ast.dupeNodes(self.node_stack.items[field_start..]));
    }

    fn parseTraitFuncs(self: *Parser, req_indent: u32) ![]*ast.FuncDecl {
        if (self.isAtEnd()) {
            return &.{};
        }
        var func = try self.parseStatement(.{ .allow_decls = true });
        if (func.type() != .funcDecl) {
            return self.reportErrorAtSrc("Expected a function.", &.{}, func.pos());
        }

        const func_start = self.node_stack.items.len;
        defer self.node_stack.items.len = func_start;
        try self.pushNode(func);

        while (true) {
            const start = self.next_pos;
            if (!try self.consumeNextLineIndent(req_indent)) {
                self.next_pos = start;
                break;
            }
            func = try self.parseStatement(.{ .allow_decls = true });
            if (func.type() != .funcDecl) {
                return self.reportErrorAtSrc("Expected a function.", &.{}, func.pos());
            }
            try self.pushNode(func);
        }
        return @ptrCast(try self.ast.dupeNodes(self.node_stack.items[func_start..]));
    }

    fn parseTraitDecl(self: *Parser, start: TokenId, name: *ast.Node, config: TypeDeclConfig) anyerror!*ast.TraitDecl {
        var token = self.peek();
        if (token.tag() != .trait_k) {
            return self.reportErrorAt("Expected `trait`.", &.{}, self.next_pos);
        }
        self.advance();

        token = self.peek();
        if (token.tag() == .colon) {
            self.advance();
        } else {
            // Only declaration. No members.
            return self.ast.newNode(.trait_decl, .{
                .name = name,
                .pos = self.tokenPos(start),
                .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
                .funcs = .{ .ptr = undefined, .len = 0 },
                .hidden = config.hidden,
            });
        }

        const req_indent = try self.parseFirstChildIndent(self.cur_indent);
        const prev_indent = self.pushIndent(req_indent);
        defer self.cur_indent = prev_indent;
        const funcs = try self.parseTraitFuncs(req_indent);

        return self.ast.newNode(.trait_decl, .{
            .name = name,
            .pos = self.tokenPos(start),
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .funcs = .{ .ptr = funcs.ptr, .len = funcs.len },
            .hidden = config.hidden,
        });
    }

    fn parseCUnionDecl(self: *Parser, start: TokenId, name: *ast.Node, config: TypeDeclConfig) anyerror!*ast.CUnionDecl {
        // Assume `cunion` keyword.
        self.advance();

        const token = self.peek();
        if (token.tag() == .colon) {
            self.advance();
        } else {
            // Only declaration. No members.
            return self.newCUnionDecl(start, name, config, &.{}, &.{});
        }

        const req_indent = try self.parseFirstChildIndent(self.cur_indent);
        const prev_indent = self.pushIndent(req_indent);
        defer self.cur_indent = prev_indent;

        const impls = try self.parseImplDecls(req_indent);

        var case = try self.parseUnionCase();
        const case_start = self.node_stack.items.len;
        defer self.node_stack.items.len = case_start;
        try self.pushNode(@ptrCast(case));

        while (true) {
            const start2 = self.next_pos;
            if (!try self.consumeNextLineIndent(req_indent)) {
                self.next_pos = start2;
                break;
            }
            case = try self.parseUnionCase();
            try self.pushNode(@ptrCast(case));
        }
        const cases: []*ast.UnionCase = @ptrCast(try self.ast.dupeNodes(self.node_stack.items[case_start..]));
        return self.newCUnionDecl(start, name, config, impls, cases);
    }

    fn parseStructDecl(self: *Parser, start: TokenId, name: *ast.Node, cstruct: bool, config: TypeDeclConfig) anyerror!*ast.StructDecl {
        const ntype: ast.NodeType = if (cstruct) .cstruct_decl else .struct_decl;
        var token = self.peek();
        // Optional `struct` keyword.
        if (token.tag() == .struct_k or token.tag() == .cstruct_k) {
            self.advance();
        }

        token = self.peek();
        if (token.tag() == .colon) {
            self.advance();
        } else if (token.tag() == .left_paren) {
            self.advance();
            const fields = try self.parseTupleFields();
            // `type W(b use B)` embeds like the field `b use B` of a record type.
            var num_embedded: usize = 0;
            for (fields) |f| {
                if (f.embedded) num_embedded += 1;
            }
            if (self.peek().tag() != .colon) {
                return self.newStructDecl(start, ntype, name, config, &.{}, fields, num_embedded, true);
            }

            self.advance();
            const req_indent = try self.parseFirstChildIndent(self.cur_indent);
            const prev_indent = self.pushIndent(req_indent);
            defer self.cur_indent = prev_indent;

            // The body holds the traits of the tuple: `type Meters(float):` then `with Borrow[`+`]`.
            const impls = try self.parseImplDecls(req_indent);
            return self.newStructDecl(start, ntype, name, config, impls, fields, num_embedded, true);
        } else {
            // Only declaration. No members.
            return self.newStructDecl(start, ntype, name, config, &.{}, &.{}, 0, false);
        }

        const req_indent = try self.parseFirstChildIndent(self.cur_indent);
        const prev_indent = self.pushIndent(req_indent);
        defer self.cur_indent = prev_indent;

        const impls = try self.parseImplDecls(req_indent);
        var num_embedded_fields: usize = 0;
        const fields = try self.parseTypeFields(req_indent, &num_embedded_fields);
        return self.newStructDecl(start, ntype, name, config, impls, fields, num_embedded_fields, false);
    }

    pub fn parse_with_decl(self: *Parser, start: u32, attrs: []*ast.Attribute) !*ast.Node {
        if (self.peek().tag() != .left_bracket and self.peek().tag() != .space_left_bracket) {
            return self.reportError("Expected `[`.", &.{});
        }
        self.advance();

        const params = try self.parseTemplateParams();
        const with = try self.ast.newNode(.with, .{
            .params = .{ .ptr = params.ptr, .len = params.len },
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
            .end = self.tokenPos(self.next_pos-1) + 1,
        });

        if (self.peek().tag() != .new_line) {
            return self.reportError("Expected a new line.", &.{});
        }
        self.consumeWhitespaceTokens();

        switch (self.peek().tag()) {
            .fn_k => {
                return self.parseFuncDecl(start, .{ .with = with, .attrs = attrs, .hidden = false, .allow_decl = true});
            },
            .ident => {
                if (self.isGeneratorFn(0)) {
                    self.advance();
                    return self.parseFuncDecl(start, .{ .with = with, .attrs = attrs, .hidden = false, .allow_decl = true, .generator = true });
                }
                return self.reportError("This `with` declaration is not supported.", &.{});
            },
            else => {
                return self.reportError("This `with` declaration is not supported.", &.{});
            },
        }
    }

    /// Whether the expression ends with a statement block (a lambda with a body, `fiber:`). Nothing can follow such an
    /// expression in the same statement.
    fn endsWithBlock(node: *ast.Node) bool {
        return switch (node.type()) {
            .lambda_multi => true,
            .fiber_expr => node.cast(.fiber_expr).child.type() == .lambda_multi,
            else => false,
        };
    }

    const FuncDeclConfig = struct {
        attrs: []*ast.Attribute,
        with: ?*ast.With = null,
        hidden: bool,
        allow_decl: bool,
        generator: bool = false,
    }; 

    /// Whether the token `n` ahead is the `generator` modifier of a `generator fn` declaration.
    /// `generator` is not a reserved word: it is only a modifier when `fn` follows it.
    fn isGeneratorFn(self: *Parser, n: u32) bool {
        const token = self.peekAhead(n);
        if (token.tag() != .ident) {
            return false;
        }
        if (self.peekAhead(n + 1).tag() != .fn_k) {
            return false;
        }
        return std.mem.eql(u8, self.ast.src[token.pos()..token.data.end], "generator");
    }

    fn parseFuncDecl(self: *Parser, start: u32, config: FuncDeclConfig) !*ast.Node {
        if (!config.allow_decl) {
            return self.reportError("`fn` declarations are not allowed here.", &.{});
        }
        // Assumes that the next token is the `fn` keyword.
        self.advance();

        if (self.peek().tag() == .left_paren) {
            // Method.
            self.advance();

            const param_start = self.next_pos;
            var scope_param = false;
            var sink_param = false;
            if (self.peek().tag() == .scope_k) {
                scope_param = true;
                self.advance();
            } else if (self.peek().tag() == .sink_k) {
                sink_param = true;
                self.advance();
            }

            const self_t = (try self.parseOptTypeSpec()) orelse {
                return self.reportError("Expected a receiver type.", &.{});
            };

            const self_str = "self";
            const self_ident = try self.ast.newNodeErase(.ident, .{
                .src = cy.NullId,
                .pos = cy.NullId,
                .name = .{
                    .ptr = self_str.ptr,
                    .len = self_str.len,
                },
            });

            const self_param = try self.ast.newNode(.func_param, .{
                .name_type = self_ident,
                .type = self_t,
                .template_param = false,
                .scope_param = scope_param,
                .sink_param = sink_param,
                .const_param = false,
                .pos = self.tokenPos(param_start),
            });

            if (self.peek().tag() != .right_paren) {
                return self.reportError("Expected `)`.", &.{});
            }
            self.advance();

            const name = (try self.parseOptMemberName()) orelse {
                return self.reportError("Expected a method name.", &.{});
            };

            // TODO: Handle template params.

            if (self.peek().tag() != .left_paren) {
                return self.reportError("Expected `(`.", &.{});
            }
            self.advance();

            const params = try self.parseFuncParams(&.{ self_param });
            try self.checkParamNames(params);
            const ret = try self.parseFuncReturn(.{});

            var stmts: []*ast.Node = undefined;
            var deferred: ?DeferredBody = null;
            if (self.peek().tag() == .colon) {
                self.advance();
                deferred = self.skipBody();
                if (deferred == null) {
                    try self.pushBlock();
                    stmts = try self.parseSingleOrIndentedBodyStmts();
                    _ = self.popBlock();
                } else stmts = &.{};
            } else {
                // Just a declaration, no body.
                stmts = &.{};
            }

            var decl = try self.ast.newNode(.funcDecl, .{
                .name = name,
                .parent = null,
                .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
                .with = config.with,
                .params = .{ .ptr = params.ptr, .len = params.len },
                .ret = null,
                .scope_ret = false,
                .stmts = .{ .ptr = stmts.ptr, .len = stmts.len },
                .sig_t = .method,
                .hidden = config.hidden,
                .generator = config.generator,
                .pos = self.tokenPos(start),
            });
            if (ret) |unwrap| {
                decl.ret = unwrap.ret;
                decl.scope_ret = unwrap.scope_ret;
            }
            try self.keepDeferred(decl, deferred);
            return @ptrCast(decl);
        }

        var name = (try self.parseOptNameOrParent()) orelse {
            return self.reportError("Expected a function name.", &.{});
        };

        var parent: ?*ast.Node = null;
        if (self.peek().tag() == .colon2) {
            self.advance();
            parent = name;
            name = (try self.parseOptName()) orelse {
                return self.reportError("Expected a function name.", &.{});
            };
        } else if (name.type() == .generic_expand) {
            return self.reportErrorAtSrc("Expected `::` and a name after the parent type.", &.{}, name.pos());
        }

        var opt_template: ?*ast.TemplateDecl = null;
        if (self.peek().tag() == .left_bracket) {
            self.advance();
            const params = try self.parseTemplateParams();
            opt_template = try self.ast.newNode(.template, .{
                .params = params,
                .child_decl = undefined,
            });
            self.consumeWhitespaceTokens();
        }

        if (self.peek().tag() != .left_paren) {
            return self.reportError("Expected a parameter list.", &.{});
        }
        self.advance();

        const params = try self.parseFuncParams(&.{});
        try self.checkParamNames(params);
        const ret = try self.parseFuncReturn(.{});

        var stmts: []*ast.Node = undefined;
        var deferred: ?DeferredBody = null;
        if (self.peek().tag() == .colon) {
            self.advance();
            deferred = self.skipBody();
            if (deferred == null) {
                try self.pushBlock();
                stmts = try self.parseSingleOrIndentedBodyStmts();
                _ = self.popBlock();
            } else stmts = &.{};
        } else {
            // Just a declaration, no body.
            stmts = &.{};
        }
        var decl = try self.ast.newNode(.funcDecl, .{
            .name = name,
            .parent = parent,
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .with = config.with,
            .params = .{ .ptr = params.ptr, .len = params.len },
            .ret = null,
            .scope_ret = false,
            .stmts = .{ .ptr = stmts.ptr, .len = stmts.len },
            .sig_t = .func,
            .hidden = config.hidden,
            .generator = config.generator,
            .pos = self.tokenPos(start),
        });
        if (ret) |unwrap| {
            decl.ret = unwrap.ret;
            decl.scope_ret = unwrap.scope_ret;
        }
        try self.keepDeferred(decl, deferred);

        if (opt_template) |template| {
            template.child_decl = @ptrCast(decl);
            return @ptrCast(template);
        } else {
            return @ptrCast(decl);
        }
    }

    /// With `defer_bodies`, skips an indented function body: the lines after the `:` that are indented deeper than the
    /// declaration. Leaves the tokens where parsing the body would have left them, the new line after its last line.
    /// Returns `null` and moves nothing for a body that is parsed now: one on the same line as the `:`, or one with no
    /// deeper line, which the parse reports.
    fn skipBody(self: *Parser) ?DeferredBody {
        if (!self.defer_bodies) return null;
        const first = self.next_pos;
        if (self.peek().tag() != .new_line) return null;
        const line_start = self.tokens[first].pos() + 1;
        const outer = self.cur_indent;
        var i = first;
        // The new line after the last line of the body.
        var end: ?u32 = null;
        // Open `(`, `[` and `{` (a `%{` of a string too). A line inside them continues the line before, whatever its
        // indent. The parse also continues a line after a binary operator or before an `else` of an `if` expression
        // at any indent; a body of a builtin module does not do that at or below the indent of its declaration.
        var depth: u32 = 0;
        while (i < self.tokens.len) {
            // `i` is a new line token: the next line starts after it.
            i += 1;
            var indent: u32 = 0;
            if (i < self.tokens.len and self.tokens[i].tag() == .indent) {
                indent = self.tokens[i].data.indent & 0x7fffffff;
                i += 1;
            }
            if (i >= self.tokens.len) break;
            const tag = self.tokens[i].tag();
            if (tag == .new_line) {
                // A blank or comment line.
                continue;
            }
            if (indent <= (outer & 0x7fffffff)) break;
            // A line of the body: to its new line, past the lines that its brackets continue.
            while (i < self.tokens.len) : (i += 1) {
                switch (self.tokens[i].tag()) {
                    .left_paren, .left_bracket, .space_left_bracket, .left_brace, .stringt_expr => depth += 1,
                    .right_paren, .right_bracket, .right_brace => depth -|= 1,
                    .new_line => if (depth == 0) break,
                    else => {},
                }
            }
            // A bracket that is not closed: the parse reports it.
            if (depth > 0) return null;
            end = i;
            if (i >= self.tokens.len) break;
        }
        const last = end orelse return null;
        self.next_pos = last;
        // With the new line, so that the parse of the body ends at the same token as the parse of the module.
        const end_pos: u32 = if (last < self.tokens.len) self.tokens[last].pos() + 1 else @intCast(self.ast.src.len);
        return .{ .start = line_start, .end = end_pos, .indent = outer };
    }

    fn keepDeferred(self: *Parser, decl: *ast.FuncDecl, deferred: ?DeferredBody) !void {
        const d = deferred orelse return;
        decl.body_deferred = true;
        try self.deferred.put(self.alloc, decl, d);
    }

    /// Parses a body that the parse skipped (`ParseOptions.defer_bodies`) into `decl.stmts`. Tokenizes only the body.
    /// Reports a syntax error like the parse does and returns `error.ParseError` or `error.TokenError`. The body stays
    /// deferred then, so a later compile that reaches it reports the error again.
    pub fn parseDeferredBody(self: *Parser, decl: *ast.FuncDecl) !void {
        // `body_deferred` is set only with an entry.
        const d = self.deferred.get(decl).?;

        var tokenizer = cy.Tokenizer.init(self.alloc, self.ast.src[0..d.end]);
        defer tokenizer.deinit();
        tokenizer.reportFn = self.tokenizerReportFn;
        tokenizer.ctx = self.ctx;
        try tokenizer.tokenizeFrom(d.start);

        // The tokens are freed with the tokenizer.
        defer self.tokens = &.{};
        self.end_pos = d.end;
        defer self.end_pos = null;
        const node_alloc = self.ast.node_alloc;
        defer self.ast.node_alloc = node_alloc;
        self.ast.node_alloc = self.deferred_arena.allocator();
        self.tokens = tokenizer.tokens.items;
        self.next_pos = 0;
        self.cur_indent = d.indent;
        self.case_indent = 0;
        self.list_depth = 0;
        self.nest = 0;
        self.in_type_args = false;
        self.parse_func_types = false;
        // As inside the declarations of the module: not a top level statement.
        const blocks = self.blockStack.items.len;
        defer self.blockStack.items.len = blocks;
        try self.pushBlock();
        try self.pushBlock();
        const stmts = try self.parseIndentedBodyStatements(.{});
        // The body is every line deeper than the declaration. One that is not as deep as the first, or deeper than a
        // statement that takes no body, is not a statement of it.
        try self.consumeRootEnd();
        decl.stmts = .{ .ptr = stmts.ptr, .len = stmts.len };
        decl.body_deferred = false;
        _ = self.deferred.remove(decl);
    }

    fn parseElseStmts(self: *Parser) ![]*ast.Node {
        var else_stmt: ?*ast.Node = (try self.parseElseStmt()) orelse {
            return &.{};
        };
        const start = self.node_stack.items.len;
        defer self.node_stack.items.len = start;

        while (else_stmt != null) {
            try self.pushNode(@ptrCast(else_stmt.?));
            else_stmt = try self.parseElseStmt();
        }

        return @ptrCast(try self.ast.dupeNodes(self.node_stack.items[start..]));
    }

    fn parseElseStmt(self: *Parser) anyerror!?*ast.Node {
        const save = self.next_pos;
        const indent = try self.consumeFirstIndent();
        if (indent != self.cur_indent) {
            self.next_pos = save;
            return null;
        }

        var token = self.peek();
        var ct = false;
        if (token.tag() == .pound) {
            ct = true;
            self.advance();
            token = self.peek();
        }
        if (token.tag() != .else_k) {
            self.next_pos = save;
            return null;
        }

        const start = self.next_pos;
        self.advance();

        token = self.peek();
        if (token.tag() == .colon) {
            // else block.
            self.advance();

            const stmts = try self.parseSingleOrIndentedBodyStmts();
            var res = try self.ast.newNodeErase(.else_block, .{
                .stmts = stmts,
                .src = self.ast.src_id,
                .pos = self.tokenPos(start),
            });
            if (ct) {
                res = try self.ast.newNodeErase(.ct_stmt, .{
                    .child = res,
                    .pos = self.tokenPos(start),
                });
            }
            return res;
        } else {
            // else if block.
            if (token.tag() == .if_k and self.peekAhead(1).tag() != .left_paren) {
                // `else if c:` from Python and C. `if (c) a else b` is still an if expression.
                return self.reportError("Expected a condition or `:`. Write `else cond:`, not `else if cond:`.", &.{});
            }
            const cond = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected a condition or `:` after `else`.", &.{});
            };
            // `else opt |x|:` unwraps an option like `if opt |x|:`.
            var unwrap: ?*ast.Node = null;
            if (self.peek().tag() == .vert_bar) {
                self.advance();
                unwrap = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a variable for the unwrapped value.", &.{});
                };
                if (self.peek().tag() != .vert_bar) {
                    return self.reportError("Expected `|`.", &.{});
                }
                self.advance();
            }
            token = self.peek();
            if (token.tag() == .colon) {
                self.advance();
                const stmts = try self.parseSingleOrIndentedBodyStmts();
                var res = try self.ast.newNodeErase(.elseif_block, .{
                    .cond = cond,
                    .stmts = stmts,
                    .unwrap = unwrap,
                    .pos = self.tokenPos(start),
                });
                if (ct) {
                    res = try self.ast.newNodeErase(.ct_stmt, .{
                        .child = res,
                        .pos = self.tokenPos(start),
                    });
                }
                return res;
            } else {
                return self.reportError("Expected `:` after the `else` condition.", &.{});
            }
        }
    }

    fn parseSwitch(self: *Parser, isStmt: bool) !*ast.SwitchBlock {
        const start = self.next_pos;
        // Assumes first token is the `switch` keyword.
        self.advance();

        const expr = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected an expression after `switch`.", &.{});
        };

        if (self.peek().tag() != .colon) {
            return self.reportError("Expected `:`.", &.{});
        }
        self.advance();
        const caseIndent = try self.parseFirstChildIndent(self.cur_indent);
        const prev_case_indent = self.case_indent;
        self.case_indent = caseIndent;
        defer self.case_indent = prev_case_indent;

        var case = (try self.parse_switch_case_stmt()) orelse {
            return self.reportError("Expected a `case` or an `else` block.", &.{});
        };

        const case_start = self.node_stack.items.len;
        defer self.node_stack.items.len = case_start;
        try self.pushNode(@ptrCast(case));

        // Parse case blocks until the indentation recedes.
        while (true) {
            const save = self.next_pos;
            if (!try self.consumeNextLineIndent(caseIndent)) {
                self.next_pos = save;
                break;
            }
            case = (try self.parse_switch_case_stmt()) orelse {
                return self.reportError("Expected a `case` or an `else` block.", &.{});
            };
            try self.pushNode(@ptrCast(case));
        }

        const cases: []*ast.CaseStmt = @ptrCast(try self.ast.dupeNodes(self.node_stack.items[case_start..]));
        const switch_n = try self.ast.newNode(.switch_stmt, .{
            .expr = expr,
            .cases = .{ .ptr = @ptrCast(cases.ptr), .len = cases.len },
            .pos = self.tokenPos(start),
        });
        if (!isStmt) {
            @as(*ast.Node, @ptrCast(switch_n)).setType(.switchExpr);
        }
        return switch_n;
    }

    /// Parses the `else |err|:` block after the body of `for`, at the indent of `for`. The block handles the error that
    /// the `next` of the iterator returns (`!?T`). The capture is optional, as for `try:`.
    fn parseForElse(self: *Parser, ct: bool) !?*ast.CatchStmt {
        // `#for` has no `else` block, because its iterator runs at compile time. An `else` after `#for` belongs to
        // something else: in a `switch`, `#for` makes cases and the `else` case follows it at the same indent.
        if (ct) return null;
        const save = self.next_pos;
        const indent = try self.consumeFirstIndent();
        if (indent != self.cur_indent or self.peek().tag() != .else_k) {
            self.next_pos = save;
            return null;
        }
        const else_start = self.next_pos;
        self.advance();
        var error_var: ?*ast.Node = null;
        if (self.peek().tag() == .vert_bar) {
            self.advance();
            if (self.peek().tag() != .ident) {
                return self.reportError("Expected a variable for the error.", &.{});
            }
            error_var = @ptrCast(try self.newIdentNode(self.next_pos));
            self.advance();
            if (self.peek().tag() != .vert_bar) {
                return self.reportError("Expected `|`.", &.{});
            }
            self.advance();
        }
        if (self.peek().tag() != .colon) {
            return self.reportError("Expected `:` after the `else` of `for`. Write `else |err|:`.", &.{});
        }
        self.advance();
        const else_stmts = try self.parseSingleOrIndentedBodyStmts();
        return try self.ast.newNode(.catchStmt, .{
            .errorVar = error_var,
            .stmts = else_stmts,
            .src = self.ast.src_id,
            .pos = self.tokenPos(else_start),
        });
    }

    fn parseTryStmt(self: *Parser) !*ast.TryStmt {
        const start = self.next_pos;
        // Assumes first tokens are `try` and `:`.
        self.advance();
        self.advance();

        const tryStmts = try self.parseSingleOrIndentedBodyStmts();

        const indent = try self.consumeFirstIndent();
        if (indent != self.cur_indent) {
            return self.reportError("Expected an `else` block after the `try` block.", &.{});
        }

        var token = self.peek();
        if (token.tag() != .else_k) {
            return self.reportError("Expected an `else` block after the `try` block.", &.{});
        }
        const catch_start = self.next_pos;
        self.advance();

        // Optional `|err|` capture, the same shape as `!else |err|:`.
        token = self.peek();
        var errorVar: ?*ast.Node = null;
        if (token.tag() == .vert_bar) {
            self.advance();
            if (self.peek().tag() != .ident) {
                return self.reportError("Expected a variable for the error.", &.{});
            }
            errorVar = @ptrCast(try self.newIdentNode(self.next_pos));
            self.advance();
            if (self.peek().tag() != .vert_bar) {
                return self.reportError("Expected `|`.", &.{});
            }
            self.advance();
        }

        token = self.peek();
        if (token.tag() != .colon) {
            return self.reportError("Expected `:`.", &.{});
        }
        self.advance();

        const catch_stmts = try self.parseSingleOrIndentedBodyStmts();
        const catchStmt = try self.ast.newNode(.catchStmt, .{
            .errorVar = errorVar,
            .stmts = catch_stmts,
            .src = self.ast.src_id,
            .pos = self.tokenPos(catch_start),
        });

        return self.ast.newNode(.tryStmt, .{
            .stmts = tryStmts,
            .catchStmt = catchStmt,
            .pos = self.tokenPos(start),
        });
    }

    fn parseScopeBlock(self: *Parser) !*ast.Node {
        const start = self.next_pos;
        // Assumes the first tokens are `scope` and `|`.
        self.advance();
        self.advance();
        if (self.peek().tag() != .ident) {
            return self.reportError("Expected a name for the scope.", &.{});
        }
        const name = try self.newIdentNode(self.next_pos);
        self.advance();
        if (self.peek().tag() != .vert_bar) {
            return self.reportError("Expected `|`.", &.{});
        }
        self.advance();
        if (self.peek().tag() != .colon) {
            return self.reportError("Expected `:`.", &.{});
        }
        self.advance();
        const stmts = try self.parseSingleOrIndentedBodyStmts();
        return self.ast.newNodeErase(.scope_stmt, .{
            .name = name,
            .stmts = stmts,
            .pos = self.tokenPos(start),
        });
    }

    fn parse_begin_block(self: *Parser) !*ast.Node {
        const start = self.next_pos;
        // Assumes first token is the `begin` keyword.
        self.advance();

        if (self.peek().tag() != .colon) {
            return self.reportError("Expected `:`.", &.{});
        }
        self.advance();
        const stmts = try self.parseSingleOrIndentedBodyStmts();
        return self.ast.newNodeErase(.begin_stmt, .{
            .stmts = stmts,
            .pos = self.tokenPos(start),
        });
    }

    fn parseIfStatement(self: *Parser) !*ast.Node {
        const start = self.next_pos;
        // Assumes first token is the `if` keyword.
        self.advance();

        const cond = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected a condition after `if`.", &.{});
        };

        var token = self.peek();
        if (token.tag() == .colon) {
            self.advance();
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            const else_blocks = try self.parseElseStmts();

            return self.ast.newNodeErase(.if_stmt, .{
                .cond = cond,
                .stmts = stmts,
                .else_blocks = else_blocks,
                .pos = self.tokenPos(start),
            });
        } else if (token.tag() == .vert_bar) {
            self.advance();

            const unwrap = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected a variable for the unwrapped value.", &.{});
            };

            if (self.peek().tag() != .vert_bar) {
                return self.reportError("Expected `|`.", &.{});
            }
            self.advance();

            if (self.peek().tag() != .colon) {
                return self.reportError("Expected `:`.", &.{});
            }
            self.advance();

            const stmts = try self.parseSingleOrIndentedBodyStmts();
            const else_blocks = try self.parseElseStmts();
            return self.ast.newNodeErase(.if_unwrap_stmt, .{
                .opt = cond,
                .unwrap = unwrap,
                .stmts = stmts,
                .else_blocks = else_blocks,
                .pos = self.tokenPos(start),
            });
        } else {
            return self.reportError("Expected `:`.", &.{});
        }
    }

    const AliasDeclConfig = struct {
        hidden: bool,
        attrs: []*ast.Attribute,
    };

    fn parseUseStmt(self: *Parser, config: AliasDeclConfig) !*ast.Node {
    
        const start = self.next_pos;
        // Assumes first token is the `use` keyword.
        self.advance();

        var name: *ast.Node = undefined;
        var spec: ?*ast.Node = null;
        if (self.peek().tag() == .ident) {
            name = (try self.parseOptNamePath()) orelse {
                return self.reportError("Expected a name.", &.{});
            };

            var opt_template: ?*ast.Node = null;
            if (self.peek().tag() == .left_bracket) {
                opt_template = try self.parseTemplate();
                self.consumeWhitespaceTokens();
            }

            switch (self.peek().tag()) {
                .sq_string => {
                    spec = @ptrCast(try self.newLitNode(.sq_string_lit, self.next_pos));
                    self.advance();
                },
                .new_line => {},
                .null => {},
                .equal => {
                    self.advance();

                    const target = (try self.parseExpr(.{})) orelse {
                        return self.reportError("Expected a target expression.", &.{});
                    };
                    const decl = try self.ast.newNodeErase(.use_alias, .{
                        .name = name,
                        .target = target,
                        .hidden = config.hidden,
                        .attrs = config.attrs,
                        .pos = self.tokenPos(start),
                    });

                    if (opt_template) |template| {
                        template.cast(.template).child_decl = decl;
                        return template;
                    } else {
                        return decl;
                    }
                },
                else => {
                    return self.reportError("Expected a module in quotes, such as `'./utils.cy'`.", &.{});
                },
            }
        } else if (self.peek().tag() == .star) {
            name = try self.newTokenNode(.all, self.next_pos);
            self.advance();

            if (self.peek().tag() != .sq_string) {
                return self.reportError("Expected a module in quotes, such as `'./utils.cy'`.", &.{});
            }
            spec = @ptrCast(try self.newLitNode(.sq_string_lit, self.next_pos));
            self.advance();
        } else if (self.peek().tag() == .left_brace) {
            // `use { a, b } from 'mod'`. `from` is a word only here, so it stays a name elsewhere.
            name = @ptrCast(try self.parseSeqDestructure(true));
            if (self.peek().tag() != .ident or
                !std.mem.eql(u8, self.ast.src[self.peek().pos()..self.peek().data.end], "from"))
            {
                return self.reportError("Expected `from` and a module in quotes, such as `use { cos } from 'math'`.", &.{});
            }
            self.advance();
            if (self.peek().tag() != .sq_string) {
                return self.reportError("Expected a module in quotes, such as `'./utils.cy'`.", &.{});
            }
            spec = @ptrCast(try self.newLitNode(.sq_string_lit, self.next_pos));
            self.advance();
        } else {
            return self.reportError("Expected a name, `{` or `*` after `use`.", &.{});
        }

        const import = try self.ast.newNode(.import_stmt, .{
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .name = name,
            .spec = spec,
            .pos = self.tokenPos(start),
        });
        return @ptrCast(import);
    }

    fn parseWhileStatement(self: *Parser) !*ast.Node {
        const start = self.next_pos;
        // Assumes first token is the `while` keyword.
        self.advance();

        var token = self.peek();
        if (token.tag() == .colon) {
            self.advance();

            // Infinite loop.
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            return self.ast.newNodeErase(.whileInfStmt, .{
                .stmts = stmts,
                .src = self.ast.src_id,
                .pos = self.tokenPos(start),
            });
        }

        // Parse next token as expression.
        const expr = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected an expression.", &.{});
        };

        token = self.peek();
        if (token.tag() == .colon) {
            self.advance();
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            return self.ast.newNodeErase(.whileCondStmt, .{
                .cond = expr,
                .stmts = stmts,
                .pos = self.tokenPos(start),
            });
        } else if (token.tag() == .vert_bar) {
            self.advance();
            token = self.peek();
            const ident = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected a name.", &.{});
            };
            if (ident.type() != .ident) {
                return self.reportError("Expected a name.", &.{});
            }

            if (self.peek().tag() != .vert_bar) {
                return self.reportError("Expected `|`.", &.{});
            }
            self.advance();

            token = self.peek();
            if (token.tag() != .colon) {
                return self.reportError("Expected `:`.", &.{});
            }
            self.advance();
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            return self.ast.newNodeErase(.while_unwrap_stmt, .{
                .opt = expr,
                .capture = ident,
                .stmts = stmts,
                .pos = self.tokenPos(start),
            });
        } else {
            return self.reportError("Expected `:`.", &.{});
        }
    }

    fn parseForCase(self: *Parser) !*ast.CaseStmt {
        const start = self.next_pos;

        // Assume at `for`.
        self.advance();

        var token = self.peek();
        // Parse next token as expression.
        const expr_pos = self.next_pos;
        _ = expr_pos;
        const expr = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected an expression.", &.{});
        };

        if (expr.type() == .range) {
            const range = expr.cast(.range);
            if (range.end == null) {
                return self.reportError("Expected the end of the range.", &.{});
            }
            if (range.start == null) {
                return self.reportError("Expected the start of the range.", &.{});
            }

            token = self.peek();
            var is_body_expr: bool = undefined;
            var each: ?*ast.Node = null;
            if (token.tag() == .colon) {
                self.advance();
                is_body_expr = false;
            } else if (token.tag() == .vert_bar) {
                self.advance();

                token = self.peek();
                if (token.tag() == .underscore) return self.reportLoopPlaceholder();
                each = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a name.", &.{});
                };
                if (each.?.type() != .ident) {
                    return self.reportErrorAt("Expected a name.", &.{}, token.pos());
                }

                if (self.peek().tag() != .vert_bar) {
                    return self.reportError("Expected `|`.", &.{});
                }
                self.advance();

                token = self.peek();
                if (token.tag() == .colon) {
                    self.advance();
                    is_body_expr = false;
                } else if (token.tag() == .equal_right_angle) {
                    self.advance();
                    is_body_expr = true;
                } else {
                    return self.reportError("Expected `:`.", &.{});
                }
            } else if (token.tag() == .equal_right_angle) {
                self.advance();
                is_body_expr = true;
            } else {
                return self.reportError("Expected `:`.", &.{});
            }

            // Parse body.
            var stmts: []*ast.Node = undefined;
            if (is_body_expr) {
                const body_expr = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected an expression.", &.{});
                };
                stmts = @as([*]*ast.Node, @ptrCast(@alignCast(body_expr)))[0..1];
            } else {
                stmts = try self.parseSingleOrIndentedBodyStmts();
            }
            return error.Unsupported;
            // return self.ast.newNode(.ct_for_range_case, .{
            //     .stmts = stmts,
            //     .start = range.start.?,
            //     .end = range.end.?,
            //     .increment = range.inc,
            //     .each = each,
            //     .body_expr = is_body_expr,
            //     .pos = self.tokenPos(start),
            // });
        }

        token = self.peek();
        var each: ?*ast.Node = null;
        var count: ?*ast.Node = null;
        var is_body_expr: bool = undefined;
        if (token.tag() == .colon) {
            self.advance();
            is_body_expr = false;
        } else if (token.tag() == .vert_bar) {
            self.advance();
            token = self.peek();
            if (token.tag() == .left_brace) {
                each = @ptrCast(try self.parseSeqDestructure(false));
            } else {
                each = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a variable name in `|x|`.", &.{});
                };
            }

            // Optional count var.
            if (self.peek().tag() == .comma) {
                self.advance();
                count = each;
                each = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a variable for the element after `,`.", &.{});
                };
            }

            if (self.peek().tag() != .vert_bar) {
                return self.reportError("Expected `|`.", &.{});
            }
            self.advance();

            if (self.peek().tag() == .colon) {
                self.advance();
                is_body_expr = false;
            } else if (self.peek().tag() == .right_angle_equal) {
                self.advance();
                is_body_expr = true;
            } else {
                return self.reportError("Expected `:`.", &.{});
            }
        } else if (token.tag() == .right_angle_equal) {
            self.advance();
            is_body_expr = true;
        } else {
            return self.reportError("Expected `:`.", &.{});
        }

        var res = try self.ast.newNode(.case_stmt, .{
            .kind = .case_for,
            .data = .{
                .case_for = .{
                    .iter = expr,
                    .capture = each,
                    // .count = count,
                },
            },
            .body_data = undefined,
            .body_kind = undefined,
            .pos = self.tokenPos(start),
        });
        if (is_body_expr) {
            const body_expr = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected an expression.", &.{});
            };
            res.body_data = .{ .expr = body_expr };
            res.body_kind = .expr;
        } else {
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            res.body_data = .{ .block = .{ .ptr=stmts.ptr, .len=stmts.len }};
            res.body_kind = .block;
        }
        return res;
    }

    /// Reports that the token after the iterable of a `for` is neither `:` nor `|`.
    fn reportForHeadError(self: *Parser, token: Token) anyerror {
        if (token.tag() == .ident and std.mem.eql(u8, self.ast.src[token.pos()..token.data.end], "in")) {
            return self.reportError("Expected `:` or `|x|:`. A `for` loop is written `for xs |x|:` or `for 0..n |i|:`, not `for x in xs:`.", &.{});
        }
        if (token.tag() == .comma) {
            // `for i, x in enumerate(xs):` from Python: the comma follows the first name.
            if (self.tokenAt(self.next_pos + 1).tag() == .ident and self.isIdentText(self.tokenAt(self.next_pos + 2), "in")) {
                return self.reportError("Expected `:` or `|x|:`. The index and the value are written `for xs |i, x|:`, not `for i, x in enumerate(xs):`.", &.{});
            }
            return self.reportError("Expected `:` or `|x|:`. To loop over values, put them in a list literal: `for {a, b} |x|:`.", &.{});
        }
        return self.reportError("Expected `:`.", &.{});
    }

    fn isIdentText(self: *Parser, token: Token, text: []const u8) bool {
        return token.tag() == .ident and std.mem.eql(u8, self.ast.src[token.pos()..token.data.end], text);
    }

    /// Reports that the token after `|x|` of a `for` is not `:`. `bar_pos` is the token index of the closing `|`.
    fn reportForCaptureEndError(self: *Parser, token: Token, bar_pos: u32) anyerror {
        if (!self.isIdentText(token, "in")) {
            return self.reportError("Expected `:`.", &.{});
        }
        // `for p |s| in {'a', 'b'}:` from Python. Show the loop with the values that follow `in`.
        var open_pos = bar_pos - 1;
        while (open_pos > 0 and self.tokens[open_pos].tag() != .vert_bar) : (open_pos -= 1) {}
        const capture = self.ast.src[self.tokens[open_pos].pos()..self.tokens[bar_pos].pos()+1];
        var line_end: usize = token.data.end;
        while (line_end < self.ast.src.len and self.ast.src[line_end] != '\n') : (line_end += 1) {}
        var values = std.mem.trim(u8, self.ast.src[token.data.end..line_end], " \t\r");
        if (values.len > 0 and values[values.len-1] == ':') {
            values = std.mem.trimEnd(u8, values[0..values.len-1], " \t");
        }
        if (values.len == 0 or values.len > 40) {
            values = "{a, b}";
        }
        return self.reportErrorAtSrc("A `for` loop has no `in`. The values come first and the name goes in `|x|`: `for {} {}:`.", &.{v(values), v(capture)}, token.pos());
    }

    /// Whether the identifier `text` is on the line from the token index `from` to the line end.
    fn findIdentOnLine(self: *Parser, from: u32, text: []const u8) bool {
        var i = from;
        while (i < self.tokens.len) : (i += 1) {
            switch (self.tokens[i].tag()) {
                .new_line, .null => return false,
                else => if (self.isIdentText(self.tokens[i], text)) return true,
            }
        }
        return false;
    }

    /// The token index of the first `=` from `from` to the line end.
    fn findEqualOnLine(self: *Parser, from: u32) ?u32 {
        var i = from;
        while (i < self.tokens.len) : (i += 1) {
            switch (self.tokens[i].tag()) {
                .equal => return i,
                .new_line, .null => return null,
                else => {},
            }
        }
        return null;
    }

    /// Whether `name` is a declaration keyword of another language. `let x = 1` would otherwise read as `name T = v`.
    /// `const` is not in the list, because it declares a constant in Cyber.
    fn isForeignDeclKeyword(name: []const u8) bool {
        const keywords = [_][]const u8{ "let", "mut", "val", "auto" };
        for (keywords) |kw| {
            if (std.mem.eql(u8, name, kw)) return true;
        }
        return false;
    }

    /// Whether the names `name second` start a declaration of older Cyber (`my x = 1`, `dyn x = 1`) and not a typed
    /// declaration of a variable named `my` or `dyn` (`dyn str = 'a'`). In the older form the second name is not a
    /// builtin type and does not start with a capital letter.
    fn isOldCyberDecl(name: []const u8, second: []const u8) bool {
        if (!std.mem.eql(u8, name, "my") and !std.mem.eql(u8, name, "dyn")) return false;
        if (second.len == 0 or std.ascii.isUpper(second[0])) return false;
        const types = [_][]const u8{ "int", "float", "str", "bool", "byte", "symbol", "void", "i8", "i16", "i32", "i64", "r8", "r16", "r32", "r64", "f32", "f64" };
        for (types) |ty| {
            if (std.mem.eql(u8, second, ty)) return false;
        }
        return true;
    }

    /// Returns the message that tells how to fix a statement keyword of another language or of older Cyber at the start
    /// of a statement: `def f(x):`, `class P:`, `import os`, `raise E()`, `throw error.X`, `match x:`.
    fn foreignStmtHint(name: []const u8) ?[]const u8 {
        const Hint = struct { []const u8, []const u8 };
        const hints = [_]Hint{
            .{ "def", "Cyber has no `def`. Declare a function with `fn name(a int) -> int:`." },
            .{ "func", "Cyber has no `func`. Declare a function with `fn name(a int) -> int:`." },
            .{ "function", "Cyber has no `function`. Declare a function with `fn name(a int) -> int:`." },
            .{ "class", "Cyber has no `class`. Declare a type with `type Name:` and fields such as `name str` below it." },
            .{ "import", "Cyber has no `import`. Write `use name`, or `use name 'file.cy'` for a file." },
            .{ "from", "Cyber has no `from ... import`. Write `use { a, b } from 'file.cy'`, or `use name` for a whole module." },
            .{ "raise", "Cyber has no `raise`. Return a failure with `return error.Name` from a function that returns `!T`." },
            .{ "throw", "Cyber has no `throw`. Return a failure with `return error.Name` from a function that returns `!T`." },
            .{ "match", "Cyber has no `match`. Write `switch x:` with a `case value:` line for each case." },
        };
        for (hints) |hint| {
            if (std.mem.eql(u8, name, hint[0])) return hint[1];
        }
        return null;
    }

    /// Reports a declaration with a foreign keyword: `let x = 1`, `let x: int = 1`, `let mut x = 1`. `kw_pos` is the
    /// token index of the first keyword.
    fn reportForeignDeclError(self: *Parser, kw_pos: u32) anyerror {
        const src = self.ast.src;
        const kw_tok = self.tokens[kw_pos];
        const kw = src[kw_tok.pos()..kw_tok.data.end];

        // Skip further keywords (`let mut x`).
        var i = kw_pos + 1;
        while (self.tokenAt(i).tag() == .ident) {
            const tok = self.tokens[i];
            if (!isForeignDeclKeyword(src[tok.pos()..tok.data.end])) break;
            i += 1;
        }
        const name_tok = self.tokenAt(i);
        if (name_tok.tag() != .ident) {
            return self.reportErrorAtSrc("Cyber has no `{}`. Declare a variable with `x := value`, or `var x T = value` for a type.", &.{v(kw)}, kw_tok.pos());
        }
        const name = src[name_tok.pos()..name_tok.data.end];

        if (self.tokenAt(i + 1).tag() == .colon_equal) {
            // `let x := 1`: only the keyword is extra.
            const op_end = self.tokens[i + 1].pos() + 2;
            var line_end: usize = op_end;
            while (line_end < src.len and src[line_end] != '\n') : (line_end += 1) {}
            var value = std.mem.trim(u8, src[op_end..line_end], " \t\r");
            if (value.len == 0 or value.len > 40) value = "value";
            return self.reportErrorAtSrc("Cyber has no `{}`. Declare a variable with `{} := {}`.", &.{v(kw), v(name), v(value)}, kw_tok.pos());
        }

        var value: []const u8 = "value";
        var value_t: []const u8 = "T";
        var type_src: ?[]const u8 = null;
        // The type ends at `=`, or at the end of the line for `let x: int`.
        var type_end = i + 1;
        while (true) : (type_end += 1) {
            switch (self.tokenAt(type_end).tag()) {
                .equal, .new_line, .null => break,
                else => {},
            }
        }
        var type_start = i + 1;
        if (self.tokenAt(type_start).tag() == .colon) type_start += 1;
        if (type_start < type_end) {
            const end_src = if (type_end < self.tokens.len) self.tokens[type_end].pos() else src.len;
            const ty = std.mem.trim(u8, src[self.tokens[type_start].pos()..end_src], " \t\r");
            if (ty.len > 0 and ty.len <= 40) type_src = ty;
        }
        if (self.tokenAt(type_end).tag() == .equal) {
            const eq_src = self.tokens[type_end].pos();
            var line_end: usize = eq_src + 1;
            while (line_end < src.len and src[line_end] != '\n') : (line_end += 1) {}
            const val_src = std.mem.trim(u8, src[eq_src+1..line_end], " \t\r");
            if (val_src.len > 0 and val_src.len <= 40) {
                value = val_src;
            }
            if (val_src.len > 0 and (val_src[0] == '\'' or val_src[0] == '"') and val_src[val_src.len-1] == val_src[0]) {
                value_t = "str";
            } else {
                const after = self.tokenAt(type_end + 2).tag();
                if (after == .new_line or after == .null) {
                    value_t = switch (self.tokenAt(type_end + 1).tag()) {
                        .dec, .hex, .bin, .oct => "int",
                        .float => "float",
                        .true_k, .false_k => "bool",
                        else => "T",
                    };
                }
            }
        }
        if (type_src) |ty| {
            return self.reportErrorAtSrc("Cyber has no `{}`. Declare a variable with `var {} {} = {}`.", &.{v(kw), v(name), v(ty), v(value)}, kw_tok.pos());
        }
        return self.reportErrorAtSrc("Cyber has no `{}`. Declare a variable with `{} := {}`, or `var {} {} = {}` for a type.", &.{
            v(kw), v(name), v(value), v(name), v(value_t), v(value),
        }, kw_tok.pos());
    }

    /// Reports a typed variable written without `var`: `name: T = v` or `name T = v`.
    /// `name_pos` and `type_pos` are token indexes.
    fn reportTypedDeclError(self: *Parser, name_pos: u32, type_pos: u32) anyerror {
        const src = self.ast.src;
        const name_tok = self.tokens[name_pos];
        const name = src[name_tok.pos()..name_tok.data.end];
        if (isForeignDeclKeyword(name)) {
            return self.reportForeignDeclError(name_pos);
        }
        const second_tok = self.tokens[type_pos];
        if (second_tok.tag() == .ident and isOldCyberDecl(name, src[second_tok.pos()..second_tok.data.end])) {
            return self.reportForeignDeclError(name_pos);
        }
        const eq_pos = self.findEqualOnLine(type_pos) orelse {
            const type_tok = self.tokens[type_pos];
            const type_name = src[type_tok.pos()..type_tok.data.end];
            return self.reportErrorAtSrc("To declare a typed variable, write `var {} {} = value`.", &.{v(name), v(type_name)}, name_tok.pos());
        };
        const eq_src = self.tokens[eq_pos].pos();
        const type_src = std.mem.trim(u8, src[self.tokens[type_pos].pos()..eq_src], " \t");
        var line_end: usize = eq_src + 1;
        while (line_end < src.len and src[line_end] != '\n') : (line_end += 1) {}
        var value = std.mem.trim(u8, src[eq_src+1..line_end], " \t\r");
        if (value.len == 0 or value.len > 40) {
            value = "value";
        }
        if (type_src.len == 0 or type_src.len > 40) {
            return self.reportErrorAtSrc("To declare a typed variable, write `var {} T = value`.", &.{v(name)}, name_tok.pos());
        }
        switch (self.tokenAt(eq_pos + 1).tag()) {
            .dec, .float, .hex, .bin, .oct => {
                const after = self.tokenAt(eq_pos + 2).tag();
                if (after == .new_line or after == .null) {
                    return self.reportErrorAtSrc("To declare a typed variable, write `var {} {} = {}` or `{} := {}({})`.", &.{
                        v(name), v(type_src), v(value), v(name), v(type_src), v(value),
                    }, name_tok.pos());
                }
            },
            else => {},
        }
        return self.reportErrorAtSrc("To declare a typed variable, write `var {} {} = {}`.", &.{v(name), v(type_src), v(value)}, name_tok.pos());
    }

    /// Rewrites `for xs |&&x|:`, which changes the elements in place, to `for 0..xs.len() |i|:`. The body starts with
    /// `x := &&xs[i]` and ends with `_ = x`, so the element stays borrowed through the body and the body cannot change
    /// `xs`. `xs` is read for each iteration, so it must be a place without calls: a variable or a field of one
    /// (`self.items`). `ex_iterable` marks the loop for the checker (`sema_stmt`).
    fn desugarForExBorrow(self: *Parser, iterable: *ast.Node, each: *ast.Node, count: ?*ast.Node, stmts: []*ast.Node,
        else_stmt: ?*ast.CatchStmt, ct: bool, start: u32) !*ast.Node {
        const pos = self.tokenPos(start);
        if (ct) {
            return self.reportErrorAtSrc("`|&&x|` cannot be used in a compile-time loop.", &.{}, each.pos());
        }
        if (else_stmt != null) {
            return self.reportErrorAtSrc("`|&&x|` iterates the elements of a list, which cannot fail. Remove the `else` block.", &.{}, each.pos());
        }
        if (!isPlainPlace(iterable)) {
            return self.reportErrorAtSrc("`|&&x|` changes the elements of a variable or of a field (`for xs |&&x|:`, `for self.items |&&x|:`). Keep the list in a variable first.", &.{}, iterable.pos());
        }
        const name = each.cast(.ex_borrow).child;
        if (name.type() != .ident) {
            return self.reportErrorAtSrc("Expected a variable name after `&&`.", &.{}, name.pos());
        }
        if (std.mem.eql(u8, placeRootName(iterable), name.cast(.ident).name.slice())) {
            return self.reportErrorAtSrc("The element cannot have the name of the list that it is in. Give it another name.", &.{}, name.pos());
        }
        // The nodes that are not in the source get the position of the `for` keyword, so that a hover or a message on
        // `xs` or `x` finds the nodes of `xs` and `x`. The hidden index of an inner loop hides the one of an outer
        // loop.
        const index = count orelse try self.ast.newNodeErase(.ident, .{
            .src = self.ast.src_id,
            .pos = pos,
            .name = .{ .ptr = "for#i", .len = 5 },
        });
        const len_name = try self.ast.newNodeErase(.ident, .{
            .src = self.ast.src_id,
            .pos = pos,
            .name = .{ .ptr = "len", .len = 3 },
        });
        const len_call = try self.ast.newNodeErase(.callExpr, .{
            .callee = try self.ast.newNodeErase(.accessExpr, .{ .left = iterable, .right = len_name }),
            .args = .{ .ptr = undefined, .len = 0 },
            .hasNamedArg = false,
            .end = iterable.end(),
        });
        const zero = try self.ast.newNodeErase(.decLit, .{
            .src = self.ast.src_id,
            .pos = pos,
            .value = .{ .ptr = "0", .len = 1 },
        });
        const index_args = try self.ast.node_alloc.alloc(*ast.Node, 1);
        index_args[0] = index;
        const elem = try self.ast.newNodeErase(.index_expr, .{
            .left = iterable,
            .args = .{ .ptr = index_args.ptr, .len = 1 },
            // The source of the element runs to the end of the capture, so a message about `x` shows `xs |&&x`.
            .end = name.end(),
        });
        const decl = try self.ast.newNodeErase(.var_decl, .{
            .name = name,
            .typeSpec = null,
            .right = try self.ast.newNodeErase(.ex_borrow, .{ .child = elem, .pos = each.pos() }),
            .pos = each.pos(),
        });
        // `_ = x`, as the parser reads it.
        const keep = try self.ast.newNodeErase(.var_decl, .{
            .name = try self.ast.newNodeErase(.void_lit, .{ .src = self.ast.src_id, .pos = name.pos() }),
            .typeSpec = null,
            .right = name,
            .pos = name.pos(),
        });
        const body = try self.ast.node_alloc.alloc(*ast.Node, stmts.len + 2);
        body[0] = decl;
        @memcpy(body[1 .. stmts.len + 1], stmts);
        body[stmts.len + 1] = keep;
        return self.ast.newNodeErase(.for_range_stmt, .{
            .stmts = body,
            .start = zero,
            .end = len_call,
            .end_inclusive = false,
            .increment = true,
            .step = null,
            .ex_iterable = iterable,
            .each = index,
            .pos = pos,
        });
    }

    fn placeRootName(node: *ast.Node) []const u8 {
        return switch (node.type()) {
            .ident => node.cast(.ident).name.slice(),
            .accessExpr => placeRootName(node.cast(.accessExpr).left),
            else => "",
        };
    }

    /// Whether `node` is a variable or a field path of one (`a`, `a.b.c`). Reading such a place twice runs no code.
    fn isPlainPlace(node: *ast.Node) bool {
        return switch (node.type()) {
            .ident => true,
            .accessExpr => node.cast(.accessExpr).right.type() == .ident and isPlainPlace(node.cast(.accessExpr).left),
            else => false,
        };
    }

    fn reportForSwapError(self: *Parser, token: Token) anyerror {
        return self.reportErrorAtSrc("Expected a variable name in `|x|`. The values come first and the name goes in `|x|`: `for {a, b} |x|:`.", &.{}, token.pos());
    }

    /// Whether the `{...}` at the next token holds only names, as in `|{a, b}|`.
    fn isNameListAhead(self: *Parser) bool {
        var i: u32 = 1;
        while (true) : (i += 1) {
            switch (self.peekAhead(i).tag()) {
                .ident, .comma, .new_line, .indent => {},
                .right_brace => return true,
                else => return false,
            }
        }
    }

    /// Returns the range and the step of `(a..b).step_by(k)` in a `for` header, or null for another expression.
    fn steppedRange(expr: *ast.Node) ?struct { range: *ast.Range, step: *ast.Node } {
        if (!isStepByCall(expr)) return null;
        const call = expr.cast(.callExpr);
        const left = call.callee.cast(.accessExpr).left;
        if (left.type() != .group) return null;
        const child = left.cast(.group).child;
        if (child.type() != .range) return null;
        return .{ .range = child.cast(.range), .step = call.args.ptr[0] };
    }

    /// Whether `expr` is `x.step_by(k)` with one positional argument.
    fn isStepByCall(expr: *ast.Node) bool {
        if (expr.type() != .callExpr) return false;
        const call = expr.cast(.callExpr);
        if (call.callee.type() != .accessExpr or call.args.len != 1 or call.hasNamedArg) return false;
        const name = call.callee.cast(.accessExpr).right.nameOrNull() orelse return false;
        return std.mem.eql(u8, name, "step_by");
    }

    fn parseForStatement(self: *Parser, comptime ct: bool) !*ast.Node {
        const start = self.next_pos;
        // Assumes first token is the `for` keyword.
        self.advance();

        var token = self.peek();
        // Parse next token as expression.
        const expr_pos = self.next_pos;
        _ = expr_pos;
        const expr = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected an expression.", &.{});
        };

        var range_step: ?*ast.Node = null;
        var range_node: ?*ast.Range = null;
        if (expr.type() == .range) {
            range_node = expr.cast(.range);
        } else if (steppedRange(expr)) |stepped| {
            range_node = stepped.range;
            range_step = stepped.step;
        }
        if (range_node) |range| {
            if (range.end) |end| {
                if (isStepByCall(end)) {
                    return self.reportErrorAtSrc("The range goes in parentheses: write `(a..b).step_by(k)`.", &.{}, end.pos());
                }
            }
            if (range.end == null) {
                return self.reportError("Expected the end of the range.", &.{});
            }
            if (range.start == null) {
                return self.reportError("Expected the start of the range.", &.{});
            }

            token = self.peek();
            var each: ?*ast.Node = undefined;
            if (token.tag() == .colon) {
                self.advance();
                each = null;
            } else if (token.tag() == .vert_bar) {
                self.advance();

                token = self.peek();
                if (token.tag() == .underscore) return self.reportLoopPlaceholder();
                const ident = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a name.", &.{});
                };
                if (ident.type() != .ident) {
                    return self.reportErrorAt("Expected a name.", &.{}, token.pos());
                }
                each = ident;

                if (self.peek().tag() != .vert_bar) {
                    return self.reportError("Expected `|`.", &.{});
                }
                const capture_end = self.next_pos;
                self.advance();

                token = self.peek();
                if (token.tag() != .colon) {
                    return self.reportForCaptureEndError(token, capture_end);
                }
                self.advance();
            } else {
                return self.reportError("Expected `:`.", &.{});
            }

            const range_start = range.start orelse {
                return self.reportError("Expected the start of the range.", &.{});
            };

            const stmts = try self.parseSingleOrIndentedBodyStmts();
            var res = try self.ast.newNodeErase(.for_range_stmt, .{
                .stmts = stmts,
                .start = range_start,
                .end = range.end.?,
                .end_inclusive = range.end_inclusive,
                .increment = range.inc,
                .step = range_step,
                .each = each,
                .pos = self.tokenPos(start),
            });
            if (ct) {
                res = try self.ast.newNodeErase(.ct_stmt, .{
                    .child = res,
                    .pos = self.tokenPos(start),
                });
            }
            return res;
        }

        token = self.peek();
        var each: ?*ast.Node = null;
        var count: ?*ast.Node = null;
        if (token.tag() == .colon) {
            self.advance();
        } else if (token.tag() == .vert_bar) {
            self.advance();
            token = self.peek();
            if (token.tag() == .left_brace) {
                if (!self.isNameListAhead()) {
                    return self.reportForSwapError(token);
                }
                each = @ptrCast(try self.parseSeqDestructure(false));
            } else {
                each = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a variable name in `|x|`.", &.{});
                };
                if (each.?.type() != .ident and each.?.type() != .borrow and each.?.type() != .ex_borrow) {
                    return self.reportForSwapError(token);
                }
            }

            // Optional count var.
            if (self.peek().tag() == .comma) {
                self.advance();
                count = each;
                each = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a variable for the element after `,`.", &.{});
                };
            }

            if (self.peek().tag() != .vert_bar) {
                return self.reportError("Expected `|`.", &.{});
            }
            const capture_end = self.next_pos;
            self.advance();

            if (self.peek().tag() == .colon) {
                self.advance();
            } else {
                return self.reportForCaptureEndError(self.peek(), capture_end);
            }
        } else {
            return self.reportForHeadError(token);
        }

        const stmts = try self.parseSingleOrIndentedBodyStmts();
        const else_stmt = try self.parseForElse(ct);
        if (each != null and each.?.type() == .ex_borrow) {
            return self.desugarForExBorrow(expr, each.?, count, stmts, else_stmt, ct, start);
        }
        var res = try self.ast.newNodeErase(.for_iter_stmt, .{
            .iterable = expr,
            .each = each,
            .count = count,
            .stmts = stmts,
            .else_stmt = else_stmt,
            .pos = self.tokenPos(start),
        });
        if (ct) {
            res = try self.ast.newNodeErase(.ct_stmt, .{
                .child = res,
                .pos = self.tokenPos(start),
            });
        }
        return res;
    }

    // fn parseBlock(self: *Parser) !*ast.Node {
    //     const start = self.next_pos;
    //     // Assumes first token is the ident.
    //     const name = try self.pushSpanNode(.ident, start);
    //     self.advance();
    //     // Assumes second token is colon.
    //     self.advance();

    //     // Parse body.
    //     try self.pushBlock();
    //     const res = try self.parseIndentedBodyStatements();
    //     _ = self.popBlock();

    //     const id = try self.pushNode(.label_decl, start);
    //     self.nodes.items[id].head = .{
    //         .left_right = .{
    //             .left = name,
    //             .right = res.first,
    //         },
    //     };
    //     return id;
    // }

    fn parse_case_stmt(self: *Parser, ct: bool) !*ast.Node {
        const start = self.next_pos;
        self.advance();

        var bodyExpr: bool = false;
        var capture: ?*ast.Node = null;
        const case_start = self.node_stack.items.len;
        defer self.node_stack.items.len = case_start;

        var cond = (try self.parseExpr(.{ .parse_infer_lambda = false })) orelse {
            return self.reportError("Expected a value or a case name after `case`.", &.{});
        };
        try self.pushNode(cond);

        while (true) {
            var token = self.peek();
            if (token.tag() == .colon) {
                self.advance();
                break;
            } else if (token.tag() == .equal_right_angle) {
                self.advance();
                bodyExpr = true;
                break;
            } else if (token.tag() == .comma) {
                self.advance();
                self.consumeWhitespaceTokens();
                cond = (try self.parseExpr(.{ .parse_infer_lambda = false })) orelse {
                    return self.reportError("Expected a value or a case name after `case`.", &.{});
                };
                try self.pushNode(cond);
            } else if (token.tag() == .vert_bar) {
                self.advance();

                // Parse next token as expression.
                capture = try self.parseTightTerm(.{});

                if (self.peek().tag() != .vert_bar) {
                    return self.reportError("Expected `|`.", &.{});
                }
                self.advance();

                token = self.peek();
                if (token.tag() == .colon) {
                    self.advance();
                    break;
                } else if (token.tag() == .equal_right_angle) {
                    self.advance();
                    bodyExpr = true;
                    break;
                } else {
                    return self.reportError("Expected `:` or `=>`.", &.{});
                }
            } else if (token.tag() == .new_line) {
                // Fallthrough case.
                const conds = try self.ast.dupeNodes(self.node_stack.items[case_start..]);
                var res = try self.ast.newNodeErase(.case_stmt, .{
                    .kind = .case,
                    .data = .{ .case = .{
                        .conds = .{ .ptr = conds.ptr, .len = conds.len },
                        .capture = capture,
                    }},
                    .body_data = undefined,
                    .body_kind = .fallthrough,
                    .pos = self.tokenPos(start),
                });
                if (ct) {
                    res = try self.ast.newNodeErase(.ct_stmt, .{
                        .child = res,
                        .pos = self.tokenPos(start),
                    });
                }
                return res;
            } else {
                return self.reportError("Expected `:` or `=>`.", &.{});
            }
        }

        const conds = try self.ast.dupeNodes(self.node_stack.items[case_start..]);
        var res = try self.ast.newNodeErase(.case_stmt, .{
            .kind = .case,
            .data = .{ .case = .{
                .conds = .{ .ptr = conds.ptr, .len = conds.len },
                .capture = capture,
            }},
            .body_data = undefined,
            .body_kind = undefined,
            .pos = self.tokenPos(start),
        });

        // Parse body. `=> return x`, `=> break` and `=> continue` leave without a value, so the body is a block of one
        // statement.
        if (bodyExpr and !isJumpKeyword(self.peek().tag())) {
            const expr = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected an expression.", &.{});
            };
            const case_stmt = res.cast(.case_stmt);
            case_stmt.body_data = .{ .expr = expr };
            case_stmt.body_kind = .expr;
        } else {
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            const case_stmt = res.cast(.case_stmt);
            case_stmt.body_data = .{ .block = .{ .ptr = stmts.ptr, .len = stmts.len } };
            case_stmt.body_kind = .block;
        }

        if (ct) {
            res = try self.ast.newNodeErase(.ct_stmt, .{
                .child = @ptrCast(res),
                .pos = self.tokenPos(start),
            });
        }
        return res;
    }

    fn parse_case_else(self: *Parser, ct: bool) !*ast.Node {
        const start = self.next_pos;
        self.advance();
        var bodyExpr: bool = false;
        if (self.peek().tag() == .colon) {
            self.advance();
        } else if (self.peek().tag() == .equal_right_angle) {
            self.advance();
            bodyExpr = true;
        } else {
            return self.reportError("Expected `:` or `=>`.", &.{});
        }

        var res = try self.ast.newNode(.case_stmt, .{
            .kind = .else_,
            .data = .{ .else_ = .{ .src = self.ast.src_id }},
            .body_data = undefined,
            .body_kind = undefined,
            .pos = self.tokenPos(start),
        });
        // Parse body.
        if (bodyExpr and !isJumpKeyword(self.peek().tag())) {
            const expr = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected an expression.", &.{});
            };
            res.body_data = .{ .expr = expr };
            res.body_kind = .expr;
        } else {
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            res.body_data = .{ .block = .{ .ptr = stmts.ptr, .len = stmts.len } };
            res.body_kind = .block;
        }

        if (ct) {
            const ct_stmt = try self.ast.newNodeErase(.ct_stmt, .{
                .child = @ptrCast(res),
                .pos = self.tokenPos(start),
            });
            return ct_stmt;
        } else {
            return @ptrCast(res);
        }
    }

    fn parse_switch_case_stmt(self: *Parser) !?*ast.Node {
        var token = self.peek();

        var ct = false;
        if (token.tag() == .pound) {
            ct = true;
            self.advance();
            token = self.peek();
        }

        if (token.tag() == .case_k) {
            return self.parse_case_stmt(ct);
        } else if (token.tag() == .else_k) {
            return self.parse_case_else(ct);
        } else if (token.tag() == .for_k and ct) {
            return self.parseForStatement(true);
        } else {
            return null;
        }
    }

    const ParseStmtConfig = struct {
        allow_decls: bool = false,
        allow_block: bool = true,
    };

    /// `elif cond:` from Python: the identifier `elif` followed by the start of an expression on the same line.
    fn isElifStmt(self: *Parser) bool {
        const token = self.peek();
        if (!std.mem.eql(u8, self.ast.src[token.pos()..token.data.end], "elif")) return false;
        return switch (self.peekAhead(1).tag()) {
            .ident, .dec, .float, .hex, .bin, .oct, .string, .sq_string, .raw_string, .true_k, .false_k, .none_k, .not_k => true,
            else => false,
        };
    }

    /// Parses one statement. Does not consume the line end.
    fn parseStatement(self: *Parser, config: ParseStmtConfig) anyerror!*ast.Node {
        try self.enterNest();
        defer self.nest -= 1;
        return self.parseStatement2(config);
    }

    /// The limit of the parser's recursion depth (findings N-21). A term nested in parentheses, brackets, calls or
    /// prefix operators takes one or two levels, and a statement in a block takes one. Sema has its own, smaller limit
    /// (`sema.max_nest`). This limit keeps the parser and the formatter, which do not run sema, from overflowing the
    /// native stack.
    pub const max_nest = 1000;

    fn enterNest(self: *Parser) !void {
        if (self.nest >= max_nest) {
            return self.reportError("The code nests too deeply. The parser can nest at most {} levels of terms and statements. Move inner parts into local variables or functions.", &.{v(@as(u32, max_nest))});
        }
        self.nest += 1;
    }

    fn parseStatement2(self: *Parser, config: ParseStmtConfig) anyerror!*ast.Node {
        const start = self.next_pos;
        switch (self.peek().tag()) {
            .ident => {
                const token2 = self.peekAhead(1);
                if (self.isElifStmt()) {
                    return self.reportError("`elif` is not a keyword. Write `else cond:`, not `elif cond:`.", &.{});
                }
                if (token2.tag() == .fn_k and self.isGeneratorFn(0)) {
                    self.advance();
                    return self.parseFuncDecl(start, .{ .attrs = &.{}, .hidden = false, .allow_decl = config.allow_decls, .generator = true });
                }
                if (token2.tag() == .colon) {
                    // return try self.parseBlock();
                    if (self.peekAhead(2).tag() == .ident) {
                        // `q: byte = 0` from Python.
                        return self.reportTypedDeclError(self.next_pos, self.next_pos + 2);
                    }
                    return self.reportError("This block statement is not supported.", &.{});
                } else {
                    if (try self.parseExprOrAssignStatement(config.allow_block)) |id| {
                        return id;
                    }
                }
            },
            .pound => {
                try self.checkPoundComment(self.peek());
                self.advance();
                const token = self.peek();
                if (token.tag() == .left_bracket) {
                    return self.parseAttrsDecl(start, config.allow_decls);
                } else if (token.tag() != .left_brace) {
                    const stmt = try self.parseStatement(.{});

                    if (self.blockStack.items.len == 1) {
                        self.has_top_ct_stmt = true;
                    }

                    return self.ast.newNodeErase(.ct_stmt, .{
                        .child = stmt,
                        .pos = self.tokenPos(start),
                    });
                } else {
                    return self.parseStatement(.{});
                }
            },
            .minus => {
                const next = self.peekAhead(1).tag();
                switch (next) {
                    .type_k => {
                        self.advance();
                        return try self.parseTypeDecl(start, .{
                            .attrs = &.{},
                            .hidden = true,
                            .allow_decl = config.allow_decls,
                        });
                    },
                    .fn_k => {
                        self.advance();
                        return self.parseFuncDecl(start, .{
                            .attrs = &.{},
                            .hidden = true,
                            .allow_decl = config.allow_decls,
                        });
                    },
                    .ident => {
                        if (self.isGeneratorFn(1)) {
                            self.advance();
                            self.advance();
                            return self.parseFuncDecl(start, .{
                                .attrs = &.{},
                                .hidden = true,
                                .allow_decl = config.allow_decls,
                                .generator = true,
                            });
                        }
                    },
                    .const_k => {
                        self.advance();
                        return self.parseConstDecl(start, .{ .attrs = &.{}, .hidden = true, .allow_static = config.allow_decls });
                    },
                    .global_k => {
                        self.advance();
                        return self.parseGlobalDecl(start, .{ .attrs = &.{}, .hidden = true, .allow_static = config.allow_decls });
                    },
                    .use_k => {
                        self.advance();
                        return self.parseUseStmt(.{ .attrs = &.{}, .hidden = true });
                    },
                    else => {},
                }
            },
            .type_k => {
                return try self.parseTypeDecl(start, .{
                    .attrs = &.{},
                    .hidden = false,
                    .allow_decl = config.allow_decls,
                });
            },
            .with_k => {
                self.advance();
                return self.parse_with_decl(start, &.{});
            },
            .fn_k => {
                return self.parseFuncDecl(start, .{ .attrs = &.{}, .hidden = false, .allow_decl = config.allow_decls});
            },
            .if_k => {
                return try self.parseIfStatement();
            },
            .begin_k => {
                return try self.parse_begin_block();
            },
            .scope_k => {
                // `scope |s|:`. In other positions `scope` is a lifetime modifier of a type.
                if (self.peekAhead(1).tag() == .vert_bar) {
                    return try self.parseScopeBlock();
                }
            },
            .try_k => {
                if (self.peekAhead(1).tag() == .colon) {
                    return @ptrCast(try self.parseTryStmt());
                }
            },
            .case_k => {
                // Parse child case statement in #for case.
                return self.parse_case_stmt(false);
            },
            .switch_k => {
                return @ptrCast(try self.parseSwitch(true));
            },
            .for_k => {
                return try self.parseForStatement(false);
            },
            .while_k => {
                return try self.parseWhileStatement();
            },
            .use_k => {
                return self.parseUseStmt(.{ .attrs = &.{}, .hidden = false });
            },
            .pass_k => {
                self.advance();
                return self.newTokenNode(.passStmt, start);
            },
            .continue_k => {
                self.advance();
                return self.newTokenNode(.continueStmt, start);
            },
            .break_k => {
                self.advance();
                return self.newTokenNode(.breakStmt, start);
            },
            .suspend_k => {
                self.advance();
                switch (self.peek().tag()) {
                    .new_line, .null, .right_paren, .right_bracket, .right_brace, .comma => {},
                    else => return self.reportError("`suspend` takes no value. Use `yield` in a generator.", &.{}),
                }
                return self.newTokenNode(.suspend_stmt, start);
            },
            .yield_k => {
                self.advance();
                const child = try self.parseExpr(.{});
                return self.ast.newNodeErase(.yield_stmt, .{
                    .child = child,
                    .src = self.ast.src_id,
                    .pos = self.tokenPos(start),
                });
            },
            .return_k => {
                return try self.parseReturnStatement();
            },
            .const_k => {
                // A `const` in a block is visible only in that block (`sema_local.declareLocalConst`).
                return try self.parseConstDecl(start, .{ .attrs = &.{}, .hidden = false, .allow_static = true });
            },
            .global_k => {
                return try self.parseGlobalDecl(start, .{ .attrs = &.{}, .hidden = false, .allow_static = config.allow_decls });
            },
            .var_k => {
                return try self.parseVarDecl();
            },
            else => {},
        }
        if (try self.parseExprOrAssignStatement(config.allow_block)) |id| {
            return id;
        }
        const token = self.peek();
        return self.reportErrorAtSrc("Unknown token: {}.", &.{v(token.tag())}, token.pos());
    }

    fn reportError(self: *Parser, format: []const u8, args: []const fmt.FmtValue) anyerror {
        return self.reportErrorAt(format, args, self.next_pos);
    }

    fn reportErrorAt(self: *Parser, format: []const u8, args: []const fmt.FmtValue, token_pos: u32) anyerror {
        var srcPos: u32 = undefined;
        if (token_pos >= self.tokens.len) {
            srcPos = self.end_pos orelse @intCast(self.ast.src.len);
        } else {
            srcPos = self.tokens[token_pos].pos();
        }
        return self.reportErrorAtSrc(format, args, srcPos);
    }

    fn reportErrorAtSrc(self: *Parser, format: []const u8, args: []const fmt.FmtValue, srcPos: u32) anyerror {
        // Wherever the parser stops at a `//` or a `/*`, that is the reason.
        const src = self.ast.src;
        if (srcPos < src.len and src[srcPos] == '/') {
            // At the second `/`, the first one was taken for a division.
            const second = srcPos > 0 and src[srcPos - 1] == '/';
            const pos = if (second) srcPos - 1 else srcPos;
            if (cy.tokenizer.foreignComment(src, pos, second)) |msg| return self.reportErrorAtSrc2("{}", &.{v(msg)}, pos);
        }
        return self.reportErrorAtSrc2(format, args, srcPos);
    }

    fn reportErrorAtSrc2(self: *Parser, format: []const u8, args: []const fmt.FmtValue, srcPos: u32) anyerror {
        if (self.recover) {
            // This place was already reported: a statement resumed after the error failed here again, or the statement
            // was parsed again.
            if (std.mem.indexOfScalar(u32, self.error_positions.items, srcPos) != null) {
                self.last_error_pos = srcPos;
                return error.ParseError;
            }
            try self.error_positions.append(self.alloc, srcPos);
        }
        self.has_error = true;
        self.error_count += 1;
        self.last_error_pos = srcPos;
        return self.reportFn(self, format, args, srcPos);
    }

    /// Reports a `#` followed by a space or the line end, which is a comment in another language's syntax.
    fn checkPoundComment(self: *Parser, token: Token) !void {
        const pos = token.pos() + 1;
        if (pos < self.ast.src.len) {
            switch (self.ast.src[pos]) {
                ' ', '\t', '\n', '\r' => {},
                else => return,
            }
        }
        return self.reportErrorAtSrc("A comment starts with `--`, not `#`.", &.{}, token.pos());
    }

    fn consumeNewLineOrEnd(self: *Parser) !void {
        const tag = self.peek().tag();
        if (tag == .new_line) {
            self.advance();
            return;
        }
        if (tag == .null) {
            return;
        }
        if (tag == .pound) {
            try self.checkPoundComment(self.peek());
        }
        if (tag == .else_k and self.next_pos > 0 and self.tokens[self.next_pos - 1].tag() == .bang) {
            return self.reportError("`!else` is written without a space: `res !else 0`. `f()! else` unwraps, and its `else` belongs to an `if` expression.", &.{});
        }
        return self.reportError("Expected the end of the line or file, found {}.", &.{v(tag)});
    }

    fn consumeNewLineWhitespace(self: *Parser) void {
        if (self.peek().tag() == .new_line) {
            self.next_pos += 1;
            self.consumeWhitespaceTokens();
        }
    }

    fn consumeWhitespaceTokens(self: *Parser) void {
        var token = self.peek();
        while (token.tag() != .null) {
            switch (token.tag()) {
                .new_line, .indent => {
                    self.advance();
                    token = self.peek();
                    continue;
                },
                else => return,
            }
        }
    }

    /// Assume inside `#[]`.
    fn parseAttr(self: *Parser) !?*ast.Attribute {
        const start = self.next_pos;
        const arg = (try self.parseExpr(.{})) orelse {
            return null;
        };
        if (arg.type() != .ident) {
            return self.reportError("Expected an attribute name.", &.{});
        }
        const name = arg.as_name();
        const attr_t = attributes.get(name) orelse {
            if (std.mem.eql(u8, name, "generator")) {
                return self.reportError("The `#[generator]` attribute was replaced by `generator fn`.", &.{});
            }
            return self.reportError("Unknown attribute.", &.{});
        };

        var val: ?*ast.Node = null;
        if (self.peek().tag() == .equal) {
            self.advance();
            val = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected a value for the attribute.", &.{});
            };
        }
        if (self.peek().tag() == .comma) {
            self.advance();
        }
        return self.ast.newNode(.attribute, .{
            .type = attr_t,
            .value = val,
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
        });
    }

    fn parseAttrs(self: *Parser) ![]*ast.Attribute {
        // Assume at first arg.
        const attr_start = self.node_stack.items.len;
        defer self.node_stack.items.len = attr_start;
        while (try self.parseAttr()) |attr| {
            try self.pushNode(@ptrCast(attr));
        } 
        if (self.peek().tag() != .right_bracket) {
            return self.reportError("Expected `]`.", &.{});
        }
        self.advance();
        return @ptrCast(try self.ast.dupeNodes(self.node_stack.items[attr_start..]));
    }

    fn parseAttrsDecl(self: *Parser, start: u32, allow_decls: bool) !*ast.Node {
        self.advance();
        const attrs = try self.parseAttrs();
        self.consumeWhitespaceTokens();

        var hidden = false;
        if (self.peek().tag() == .minus) {
            hidden = true;
            self.advance();
        }

        var ct = false;
        if (self.peek().tag() == .pound) {
            ct = true;
            self.advance();
        }
        if (self.peek().tag() == .fn_k) {
            return self.parseFuncDecl(start, .{ .hidden = hidden, .attrs = attrs, .allow_decl = allow_decls });
        } else if (self.isGeneratorFn(0)) {
            self.advance();
            return self.parseFuncDecl(start, .{ .hidden = hidden, .attrs = attrs, .allow_decl = allow_decls, .generator = true });
        } else if (self.peek().tag() == .global_k) {
            return try self.parseGlobalDecl(start, .{ .hidden = hidden, .attrs = attrs, .allow_static = allow_decls });
        } else if (self.peek().tag() == .use_k) {
            return try self.parseUseStmt(.{ .attrs = attrs, .hidden = hidden });
        } else if (self.peek().tag() == .type_k) {
            return try self.parseTypeDecl(start, .{
                .attrs = attrs,
                .hidden = hidden,
                .allow_decl = allow_decls,
            });
        } else if (self.peek().tag() == .with_k) {
            self.advance();
            return self.parse_with_decl(start, attrs);
        } else {
            return self.reportError("Expected a declaration.", &.{});
        }
    }

    fn parseSeqDestructure(self: *Parser, require_comma: bool) !*ast.SeqDestructure {
        const start = self.next_pos;
        // Assumes that the next token is the left brace.
        self.advance();

        const decl_start = self.node_stack.items.len;
        defer self.node_stack.items.len = decl_start;

        outer: {
            self.consumeWhitespaceTokens();
            var token = self.peek();

            if (token.tag() == .right_brace) {
                // Empty.
                return self.reportError("Expected at least one name.", &.{});
            } else {
                const decl = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected a name.", &.{});
                };
                if (decl.type() != .ident) {
                    return self.reportError("Expected a name.", &.{});
                }
                try self.pushNode(decl);
            }

            while (true) {
                self.consumeWhitespaceTokens();
                token = self.peek();
                if (token.tag() == .comma) {
                    self.advance();
                    if (self.peek().tag() == .new_line) {
                        self.advance();
                        self.consumeWhitespaceTokens();
                    }
                } else if (token.tag() == .right_brace) {
                    break :outer;
                } else if (require_comma) {
                    return self.reportError("Expected `,` or `}`.", &.{});
                }

                token = self.peek();
                if (token.tag() == .right_brace) {
                    break :outer;
                } else {
                    const decl = (try self.parseExpr(.{})) orelse {
                        return self.reportError("Expected a name.", &.{});
                    };
                    if (decl.type() != .ident) {
                        return self.reportError("Expected a name.", &.{});
                    }
                    try self.pushNode(decl);
                }
            }
        }

        // Parse the closing brace.
        const token = self.peek();
        if (token.tag() == .right_brace) {
            const end = self.next_pos;
            self.advance();

            const args = try self.ast.dupeNodes(self.node_stack.items[decl_start..]);
            return self.ast.newNode(.seqDestructure, .{
                .args = args,
                .pos = self.tokenPos(start),
                .end = self.tokenPos(end) + 1,
            });
        } else return self.reportError("Expected `}`.", &.{});
    }

    fn parseBracketArgs(self: *Parser) ![]*ast.Node {
        const start = self.next_pos;
        _ = start;
        // Assume left bracket is already consumed.
        self.consumeWhitespaceTokens();

        if (self.peek().tag() == .colon) return self.reportPythonSlice();
        var arg = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected an argument in `[]`.", &.{});
        };

        const arg_start = self.node_stack.items.len;
        defer self.node_stack.items.len = arg_start;
        try self.pushNode(arg);

        while (true) {
            self.consumeWhitespaceTokens();
            if (self.peek().tag() == .comma) {
                self.advance();
                self.consumeWhitespaceTokens();
            } else {
                break;
            }
            if (self.peek().tag() == .right_bracket) {
                break;
            }

            arg = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected an argument in `[]`.", &.{});
            };
            try self.pushNode(arg);
        }

        if (self.peek().tag() != .right_bracket) {
            if (self.peek().tag() == .colon) return self.reportPythonSlice();
            return self.reportErrorAt("Expected `]`.", &.{}, self.next_pos);
        }
        self.advance();

        return self.ast.dupeNodes(self.node_stack.items[arg_start..]);
    }

    /// Reports `for 0..n |_|:`. A loop that does not use its value has no capture.
    fn reportLoopPlaceholder(self: *Parser) anyerror {
        return self.reportErrorAt("A loop that does not use its value is written `for 0..n:` or `for xs:`. `|_|` is not allowed.", &.{}, self.next_pos);
    }

    /// Reports Python's slice: `s[:3]`, `s[2:]`, `s[1:3]`. The `:` is the next token.
    fn reportPythonSlice(self: *Parser) anyerror {
        return self.reportErrorAt("A slice is written `s[..3]`, `s[2..]` or `s[1..3]`, not `s[:3]`.", &.{}, self.next_pos);
    }

    fn parseInitLit(self: *Parser) !*ast.InitLit {
        const start = self.next_pos;
        // Assume first token is left brace.
        self.advance();
        self.list_depth += 1;
        defer self.list_depth -= 1;
        self.consumeWhitespaceTokens();

        if (self.peek().tag() == .right_brace) {
            const end = self.next_pos;
            self.advance();
            return self.ast.newNode(.init_lit, .{
                .args = .{ .ptr = undefined, .len = 0 },
                .src = self.ast.src_id,
                .pos = self.tokenPos(start),
                .end = self.tokenPos(end) + 1,
                .array_like = true,
            });
        }

        var array_like = true;
        var is_pair = false;
        var entry = try self.parseInitEntry(&is_pair);
        if (is_pair) {
            array_like = false;
        }
        const entry_start = self.node_stack.items.len;
        defer self.node_stack.items.len = entry_start;
        try self.pushNode(@ptrCast(entry));

        while (true) {
            self.consumeWhitespaceTokens();
            if (self.peek().tag() == .comma) {
                self.advance();
                self.consumeWhitespaceTokens();
            } else {
                break;
            }
            if (self.peek().tag() == .right_brace) {
                break;
            }

            entry = try self.parseInitEntry(&is_pair);
            if (is_pair) {
                array_like = false;
            }
            try self.pushNode(@ptrCast(entry));
        }

        if (self.peek().tag() != .right_brace) {
            return self.reportErrorAt("Expected `}`.", &.{}, self.next_pos);
        }
        const end = self.next_pos;
        self.advance();

        const args: []*ast.Node = try self.ast.dupeNodes(self.node_stack.items[entry_start..]);
        return self.ast.newNode(.init_lit, .{
            .args = .{ .ptr = args.ptr, .len = args.len },
            .src = self.ast.src_id,
            .pos = self.tokenPos(start),
            .end = self.tokenPos(end) + 1,
            .array_like = array_like,
        });
    }

    fn parseInitEntry(self: *Parser, is_pair: *bool) !*ast.Node {
        const arg = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected an element or `key: value`.", &.{});
        };

        if (self.peek().tag() != .colon) {
            if (self.peek().tag() == .equal) {
                return self.reportError("Expected `:` between a key and a value. An initializer uses `key: value`, not `key=value`.", &.{});
            }
            is_pair.* = false;
            return arg;
        }
        self.advance();

        if (!isRecordKeyNodeType(arg.type())) {
            return self.reportError("Expected a key. A key is a name, a single-quoted string (`'a'`), a number or an expression in parentheses (`(k)`).", &.{});
        }

        const val = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected a value.", &.{});
        };
        is_pair.* = true;
        return self.ast.newNodeErase(.keyValue, .{
            .key = arg,
            .value = val,
        });
    }

    fn parseCallArg(self: *Parser) !?*ast.Node {
        self.consumeWhitespaceTokens();
        const token = self.peek();
        if (token.tag() == .ident) {
            if (self.peekAhead(1).tag() == .colon) {
                // Named arg.
                _ = self.consume();
                _ = self.consume();
                const arg = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected an argument.", &.{});
                };
                return self.ast.newNodeErase(.namedArg, .{
                    .name_pos = token.pos(),
                    .name_len = token.data.end - token.pos(),
                    .arg = arg,
                });
            }
        }
        return self.parseExpr(.{});
    }

    /// The message for `f(name: value)` and `f(name=value)`. Cyber has no named arguments
    /// (`docs/decisions/project_planned_features.md`): optional settings go in a struct with default field values,
    /// which the call passes as a literal.
    pub const named_arg_msg = "Cyber has no named arguments. Pass `{}` by position. A function with optional settings takes a struct with default field values, and the call passes `{{}: ...}`.";

    /// Reports the first named argument of a call, for the calls that the parser checks (`spawn`, `fiber`).
    fn reportNamedArg(self: *Parser, call: *ast.CallExpr) anyerror {
        for (call.args.slice()) |arg| {
            if (arg.type() != .namedArg) continue;
            const na = arg.cast(.namedArg);
            const name = self.ast.src[na.name_pos..][0..na.name_len];
            return self.reportErrorAtSrc(named_arg_msg, &.{ v(name), v(name) }, na.name_pos);
        }
        unreachable;
    }

    fn parseCallArgs(self: *Parser, hasNamedArg: *bool) ![]*ast.Node {
        // Assume first token is left paren.
        self.advance();
        self.list_depth += 1;
        defer self.list_depth -= 1;

        const start = self.node_stack.items.len;
        defer self.node_stack.items.len = start;

        var has_named_arg = false;
        inner: {
            var arg = (try self.parseCallArg()) orelse {
                break :inner;
            };
            try self.pushNode(arg);
            if (arg.type() == .namedArg) {
                has_named_arg = true;
            }
            while (true) {
                const token = self.peek();
                if (token.tag() != .comma and token.tag() != .new_line) {
                    break;
                }
                // An indented block ends the list. A `,` right after a lambda ends its one-line body instead.
                if (endsWithBlock(arg) and token.tag() != .comma) {
                    break;
                }
                self.advance();
                arg = (try self.parseCallArg()) orelse {
                    break;
                };
                try self.pushNode(arg);
                if (arg.type() == .namedArg) {
                    has_named_arg = true;
                }
            }
        }

        hasNamedArg.* = has_named_arg;

        self.consumeWhitespaceTokens();
        if (self.peek().tag() != .right_paren) {
            const tag = self.peek().tag();
            if (tag == .equal or tag == .colon_equal) {
                for (self.node_stack.items[start..]) |arg| {
                    if (arg.type() != .lambda_multi) continue;
                    return self.reportError("A `,` in an argument list ends the one-line body of a lambda before it. Write the body as an indented block to assign more than one value.", &.{});
                }
                // Python's keyword argument `f(a=1)`: the `=` right after a name, not after a `,`.
                if (tag == .equal and self.node_stack.items.len > start) {
                    const last = self.node_stack.items[self.node_stack.items.len - 1];
                    const between = self.ast.src[last.end()..self.peek().pos()];
                    if (last.type() == .ident and std.mem.trim(u8, between, " \t\r\n").len == 0) {
                        const name = self.ast.src[last.pos()..last.end()];
                        return self.reportErrorAtSrc(named_arg_msg, &.{ v(name), v(name) }, last.pos());
                    }
                }
            }
            return self.reportError("Expected `)`.", &.{});
        }
        self.advance();

        return self.ast.dupeNodes(self.node_stack.items[start..]);
    }

    fn parseCallExpression(self: *Parser, callee: *ast.Node) !*ast.CallExpr {
        var hasNamedArg: bool = undefined;
        const saved = self.in_type_args;
        self.in_type_args = false;
        const args = args: {
            defer self.in_type_args = saved;
            break :args try self.parseCallArgs(&hasNamedArg);
        };
        return self.ast.newNode(.callExpr, .{
            .callee = callee,
            .args = .{ .ptr = args.ptr, .len = args.len },
            .hasNamedArg = hasNamedArg,
            .end = self.tokenPos(self.next_pos-1) + 1,
        });
    }

    /// Parses the right expression of a BinaryExpression.
    fn parseRightExpr(self: *Parser, left_op: cy.ast.BinaryExprOp) anyerror!*ast.Node {
        if (left_op == .slash) {
            // `x /* note */`. Without this it would read as `x / (*note)`, a division by a pointer.
            const op_pos = self.tokenPos(self.next_pos - 1);
            if (op_pos + 1 < self.ast.src.len and self.ast.src[op_pos + 1] == '*') {
                return self.reportErrorAtSrc2("{}", &.{v(cy.tokenizer.foreignComment(self.ast.src, op_pos, true).?)}, op_pos);
            }
        }
        if (self.peek().tag() == .new_line) {
            self.advance();
            self.consumeWhitespaceTokens();
        }
        const right = (try self.parseTermExpr(.{})) orelse {
            return self.reportError("Expected an operand on the right.", &.{});
        };
        if (endsWithBlock(right)) {
            return right;
        }
        return self.parseRightExpr2(left_op, right);
    }

    fn parseRightExpr2(self: *Parser, left_op: cy.ast.BinaryExprOp, right_id: *ast.Node) anyerror!*ast.Node {
        // Check if next token is an operator with higher precedence.
        var token = self.peek();

        const rightOp = toBinExprOp(token.tag()) orelse {
            return right_id;
        };

        const op_prec = getBinOpPrecedence(left_op);
        const right_op_prec = getBinOpPrecedence(rightOp);
        if (right_op_prec > op_prec) {
            // Continue parsing right.
            const start = self.next_pos;
            _ = self.consume();
            const next_right = try self.parseRightExpr(rightOp);

            const binExpr = try self.ast.newNode(.binExpr, .{
                .left = right_id,
                .right = next_right,
                .op = rightOp,
                .op_pos = self.tokenPos(start),
            });

            // Before returning the expr, perform left recursion if the op prec greater than the starting op.
            // e.g. a + b * c * d
            //         ^ parseRightExpr starts here
            // Returns ((b * c) * d).
            // e.g. a < b * c - d
            //         ^ parseRightExpr starts here
            // Returns ((b * c) - d).
            var left: *ast.Node = @ptrCast(binExpr);
            while (true) {
                token = self.peek();

                const rightOp2 = toBinExprOp(token.tag()) orelse {
                    return left;
                };
                const right2_op_prec = getBinOpPrecedence(rightOp2);
                if (right2_op_prec > op_prec) {
                    const op2_start = self.next_pos;
                    self.advance();
                    const rightExpr = try self.parseRightExpr(rightOp2);
                    const newBinExpr = try self.ast.newNode(.binExpr, .{
                        .left = left,
                        .right = rightExpr,
                        .op = rightOp2,
                        .op_pos = self.tokenPos(op2_start),
                    });
                    left = @ptrCast(newBinExpr);
                    continue;
                } else {
                    return left;
                }
            }
        }
        return right_id;
    }

    // Assume at `if` token.
    fn parseIfExpr(self: *Parser, start: u32) !*ast.Node {
        self.advance();

        if (self.peek().tag() != .left_paren) {
            return self.reportError("Expected `(`. An `if` expression is written `if (cond) a else b`.", &.{});
        }
        self.advance();

        const cond = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected a condition for the `if` expression.", &.{});
        };

        if (self.peek().tag() != .right_paren) {
            return self.reportError("Expected `)`.", &.{});
        }
        self.advance();

        const body = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected a value after the condition of the `if` expression.", &.{});
        };

        self.consumeNewLineWhitespace();
        if (self.peek().tag() != .else_k) {
            return self.reportError("Expected `else`.", &.{});
        }
        self.advance();

        const elseExpr = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected a value after `else`.", &.{});
        };

        return self.ast.newNodeErase(.if_expr, .{
            .cond = cond,
            .body = body,
            .pos = self.tokenPos(start),
            .else_expr = elseExpr,
        });
    }

    /// Whether the `!` at `next_pos` is the infix `!` of `E!T`: `left` is a name of a type (`E`, `mod.E`, `(A || B)`)
    /// and `!` touches both the name and the payload type. Otherwise `!` unwraps: `f()!%2`, `r!?else 0`, `f()![0]`.
    /// `f !int` is a name followed by an open result type (a field `f` of type `!int`).
    /// An infer parameter (`E!%T`) is only read where a type is expected (`type_pos`): in an expression, `r!%n` is
    /// the remainder of the unwrapped value.
    fn startsErrorUnionChild(self: *Parser, left: *ast.Node, type_pos: bool) bool {
        if (!isTypeNameNode(left)) return false;
        if (self.next_pos + 1 >= self.tokens.len) return false;
        if (left.end() != self.tokenPos(self.next_pos)) return false;
        if (self.tokenPos(self.next_pos + 1) != self.tokenPos(self.next_pos) + 1) return false;
        return self.startsTypeAt(1, type_pos);
    }

    /// Whether the token at `pos` is followed by `!` and a type without spaces: `E!T` in a parameter list.
    fn errorUnionAfter(self: *Parser, pos: u32) bool {
        if (pos + 2 >= self.tokens.len) return false;
        if (self.tokens[pos + 1].tag() != .bang) return false;
        if (self.tokenEnd(pos) != self.tokenPos(pos + 1)) return false;
        if (self.tokenPos(pos + 2) != self.tokenPos(pos + 1) + 1) return false;
        const n = pos + 2 - self.next_pos;
        return self.startsTypeAt(n, true);
    }

    /// Whether the tokens from `next_pos + n` start a type: a name, `void`, `?T`, `&T`, `^T`, `%T`, `[]T` or `[N]T`.
    fn startsTypeAt(self: *Parser, n: u32, type_pos: bool) bool {
        return switch (self.peekAhead(n).tag()) {
            .ident, .void_k => true,
            .question, .ampersand, .caret => self.startsTypeAt(n + 1, type_pos),
            .percent => type_pos and self.peekAhead(n + 1).tag() == .ident,
            .left_bracket => switch (self.peekAhead(n + 1).tag()) {
                .right_bracket => self.startsTypeAt(n + 2, type_pos),
                .dec, .ident => self.peekAhead(n + 2).tag() == .right_bracket and self.startsTypeAt(n + 3, type_pos),
                else => false,
            },
            else => false,
        };
    }

    /// Sets `in_type_args` when the term is a type (`type_spec`) or already inside one. Returns the old value.
    fn enterTypeArgs(self: *Parser, type_spec: bool) bool {
        const saved = self.in_type_args;
        if (type_spec) self.in_type_args = true;
        return saved;
    }

    /// Returns the index of the token that continues a postfix chain on a later line, or null. The line must be
    /// indented deeper than the statements of the block and must start with `.name`, `.?`, `.*`, `.!` or `?.`:
    ///
    ///     p := retry.exponential(time.millis(100))
    ///         .cap(time.seconds(5))
    ///
    /// Blank and comment lines in between are skipped. Such a line was an indentation error before.
    fn chainContinuation(self: *Parser) ?u32 {
        var i = self.next_pos;
        var indent: ?u32 = null;
        while (i < self.tokens.len) {
            switch (self.tokens[i].tag()) {
                .new_line => indent = null,
                .indent => {
                    // Tabs and spaces mixed in one indent are left to the statement, which reports it.
                    if (indent != null) return null;
                    indent = self.tokens[i].data.indent;
                },
                else => break,
            }
            i += 1;
        }
        if (i >= self.tokens.len) return null;
        const res = indent orelse return null;
        const block = @max(self.cur_indent & 0x7fffffff, self.case_indent & 0x7fffffff);
        // A different kind of indentation is left to the statement, which reports it.
        if (self.cur_indent != 0 and res ^ self.cur_indent >= 0x80000000) return null;
        if (res & 0x7fffffff <= block) return null;
        if (!self.chainTokenAt(i)) return null;
        return i;
    }

    /// Whether the token at `i` starts a chain line: `.name` (no space), `.?`, `.*`, `.!` or `?.`.
    fn chainTokenAt(self: *Parser, i: u32) bool {
        if (i >= self.tokens.len) return false;
        const tok = self.tokens[i];
        const adjacent = i + 1 < self.tokens.len and self.tokenPos(i + 1) == tok.pos() + 1;
        return switch (tok.tag()) {
            .dot_question, .dot_star, .dot_bang => true,
            .dot => adjacent and self.tokens[i + 1].tag() != .new_line,
            .question => adjacent and self.tokens[i + 1].tag() == .dot,
            else => false,
        };
    }

    fn parseTightTermWithLeft(self: *Parser, left_: *ast.Node, config: ParseTermConfig) !*ast.Node {
        var left = left_;
        // Each link of the chain (`a.b().c[0]`) nests the term one level deeper on the left, and the walks over
        // the tree that follow (`Node.pos`, sema) recurse into it.
        const saved_nest = self.nest;
        defer self.nest = saved_nest;
        while (true) {
            try self.enterNest();
            const next = self.peek();
            switch (next.tag()) {
                .new_line => {
                    if (config.type_spec or self.in_type_args) break;
                    const pos = self.chainContinuation() orelse break;
                    self.next_pos = pos;
                    continue;
                },
                .dot => {
                    self.advance();
                    // Access expr. `x.0` is the field of a newtype `type Id(int)`, whose one field has no name.
                    const right = (try self.parseOptMemberName()) orelse b: {
                        const tok = self.peek();
                        if (tok.tag() == .dec and tok.data.end - tok.pos() == 1 and self.ast.src[tok.pos()] == '0') {
                            const start = self.next_pos;
                            self.advance();
                            break :b try self.newIdentNode(start);
                        }
                        // `b.0.0` of a newtype of a newtype: the tokenizer reads `0.0` as a float.
                        if (tok.tag() == .float and std.mem.eql(u8, self.ast.src[tok.pos()..tok.data.end], "0.0")) {
                            self.advance();
                            const pos = tok.pos();
                            const first = try self.ast.newNodeErase(.ident, .{
                                .src = self.ast.src_id,
                                .pos = pos,
                                .name = .{ .ptr = self.ast.src.ptr + pos, .len = 1 },
                            });
                            left = try self.ast.newNodeErase(.accessExpr, .{
                                .left = left,
                                .right = first,
                            });
                            break :b try self.ast.newNodeErase(.ident, .{
                                .src = self.ast.src_id,
                                .pos = pos + 2,
                                .name = .{ .ptr = self.ast.src.ptr + pos + 2, .len = 1 },
                            });
                        }
                        return self.reportError("Expected a name.", &.{});
                    };
                    left = try self.ast.newNodeErase(.accessExpr, .{
                        .left = left,
                        .right = right,
                    });
                },
                .bang => {
                    // The `!else` of `res !else d` is written without a space. With a space, `f()! else` unwraps and
                    // the `else` belongs to an `if` expression: `if (c) f()! else g()`.
                    if (self.peekAhead(1).tag() == .else_k and self.tokenPos(self.next_pos + 1) == self.tokenPos(self.next_pos) + 1) {
                        break;
                    }
                    if (self.startsErrorUnionChild(left, config.type_spec or self.parse_func_types or self.in_type_args)) {
                        // `E!T`: a result type with the error set `E`.
                        self.advance();
                        const child = try self.parseTightTerm(.{
                            .parse_call_expr = config.parse_call_expr,
                            .parse_record_expr = config.parse_record_expr,
                        });
                        left = try self.ast.newNodeErase(.error_union, .{
                            .err = left,
                            .child = child,
                        });
                        continue;
                    }
                    const end = self.next_pos;
                    self.advance();
                    left = try self.ast.newNodeErase(.unwrap_res, .{
                        .res = left,
                        .end = self.tokenPos(end) + 1,
                    });
                },
                .dot_bang => {
                    self.advance();
                    const right = (try self.parseOptName()) orelse {
                        // `x.!` with no case name: likely meant to unwrap an option or an error.
                        return self.reportError("Expected a choice case name after `.!` (`c.!line`). Unwrap an option with `.?`, and an error with `!` after the call (`f()!`).", &.{});
                    };
                    left = try self.ast.newNodeErase(.unwrap_choice, .{
                        .left = left,
                        .right = right,
                    });
                },
                .question => {
                    // The `?.` of `opt?.name` is written without a space. The rest of the postfix chain runs on the
                    // payload, so it becomes the body of the `opt_chain` node: when `a` is `none`, `a?.b.c(1)` is
                    // `none` without reading `.b` or calling `.c`.
                    if (self.peekAhead(1).tag() != .dot or self.tokenPos(self.next_pos + 1) != self.tokenPos(self.next_pos) + 1) {
                        break;
                    }
                    const pos = self.tokenPos(self.next_pos);
                    self.advance();
                    const ref = try self.ast.newNodeErase(.opt_chain_ref, .{
                        .src = self.ast.src_id,
                        .pos = pos,
                    });
                    const body = try self.parseTightTermWithLeft(ref, config);
                    left = try self.ast.newNodeErase(.opt_chain, .{
                        .opt = left,
                        .body = body,
                    });
                    break;
                },
                .dot_question => {
                    const end = self.next_pos;
                    self.advance();
                    left = try self.ast.newNodeErase(.unwrap, .{
                        .opt = left,
                        .end = self.tokenPos(end) + 2,
                    });
                },
                .dot_star => {
                    const end = self.next_pos;
                    self.advance();
                    left = try self.ast.newNodeErase(.deref, .{
                        .left = left,
                        .end = self.tokenPos(end) + 2,
                    });
                },
                .left_bracket => {
                    self.advance();
                    if (self.peek().tag() == .right_bracket) {
                        self.advance();
                        left = try self.ast.newNodeErase(.generic_expand, .{
                            .left = left,
                            .end = self.tokenPos(self.next_pos-1) + 1,
                        });
                    } else {
                        // The arguments of a type (`Box[A!%T]`) are types too.
                        const saved = self.enterTypeArgs(config.type_spec);
                        defer self.in_type_args = saved;
                        const args = try self.parseBracketArgs();
                        left = try self.ast.newNodeErase(.index_expr, .{
                            .left = left,
                            .args = .{ .ptr = args.ptr, .len = args.len },
                            .end = self.tokenPos(self.next_pos-1) + 1,
                        });
                    }
                },
                .left_brace => {
                    if (!config.parse_record_expr) break;
                    const lit = try self.parseInitLit();
                    left = try self.ast.newNodeErase(.init_expr, .{
                        .left = left,
                        .lit = lit,
                    });
                },
                .left_paren => {
                    if (!config.parse_call_expr) {
                        break;
                    }
                    left = @ptrCast(try self.parseCallExpression(left));
                    if (config.stop_after_call) {
                        break;
                    }
                },
                .sq_string => {
                    if (left.type() == .ident) {
                        if (special_strings.get(left.as_name())) |kind| {
                            const lit = try self.newLitNode(.sq_string_lit, self.next_pos);
                            self.advance();
                            left = try self.ast.newNodeErase(.special_string_lit, .{
                                .kind = kind,
                                .lit = lit,
                                .pos = left.pos(),
                            });
                            continue;
                        }
                    }
                    break;
                },
                .sq_string_multi => {
                    if (left.type() == .ident) {
                        if (special_strings.get(left.as_name())) |kind| {
                            const lit = try self.newLitNode(.sq_string_multi_lit, self.next_pos);
                            self.advance();
                            left = try self.ast.newNodeErase(.special_string_lit, .{
                                .kind = kind,
                                .lit = lit,
                                .pos = left.pos(),
                            });
                            continue;
                        }
                    }
                    break;
                },
                .string => {
                    if (left.type() == .ident) {
                        if (special_strings.get(left.as_name())) |kind| {
                            const lit = try self.newLitNode(.string_lit, self.next_pos);
                            self.advance();
                            left = try self.ast.newNodeErase(.special_string_lit, .{
                                .kind = kind,
                                .lit = lit,
                                .pos = left.pos(),
                            });
                            continue;
                        }
                    }
                    break;
                },
                .string_multi => {
                    if (left.type() == .ident) {
                        if (special_strings.get(left.as_name())) |kind| {
                            const lit = try self.newLitNode(.string_multi_lit, self.next_pos);
                            self.advance();
                            left = try self.ast.newNodeErase(.special_string_lit, .{
                                .kind = kind,
                                .lit = lit,
                                .pos = left.pos(),
                            });
                            continue;
                        }
                    }
                    break;
                },
                .dot_dot_rangle,
                .dot_dot_rangle_equal,
                .dot2,
                .right_bracket,
                .right_paren,
                .right_brace,
                .else_k,
                .comma,
                .colon,
                .equal,   
                .plus,
                .minus,
                .star,
                .slash,
                .ampersand,
                .vert_bar,
                .double_ampersand,
                .double_vert_bar,
                .double_left_angle,
                .double_right_angle,
                .double_star,
                .caret,
                .left_angle,
                .left_angle_equal,
                .right_angle,
                .right_angle_equal,
                .percent,
                .equal_equal,
                .bang_equal,
                .and_k,
                .or_k,
                .minus_right_angle,
                .bin,
                .oct,
                .hex,
                .dec,
                .float,
                .if_k,
                .stringt,
                .stringt_multi,
                .equal_right_angle,
                .null => break,
                else => break,
            }
        }
        return left;
    }

    /// Parses an expression term: an operand with its prefix operators (`-x`, `&x`) and suffixes (`x.y`, `f(x)`). It
    /// has no binary operator at the top. Reports an error when there is no term.
    fn parseTightTerm(self: *Parser, config: ParseTermConfig) anyerror!*ast.Node {
        return (try self.parseTightTermOpt(config)) orelse {
            return self.reportError("Expected an expression, found {}.", &.{v(self.peek().tag())});
        };
    }

    /// The call after `fiber` or `spawn`, up to its first argument list: `fiber f(x).resume()` resumes the fiber.
    /// Null when the term is not a call.
    fn parseEntryCall(self: *Parser) anyerror!?*ast.Node {
        const left = (try self.parseTightTermLeft(.{})) orelse return null;
        const term = try self.parseTightTermWithLeft(left, .{ .stop_after_call = true });
        if (term.type() != .callExpr) return null;
        return term;
    }

    fn parseTightTermOpt(self: *Parser, config: ParseTermConfig) anyerror!?*ast.Node {
        try self.enterNest();
        defer self.nest -= 1;
        return self.parseTightTermOpt2(config);
    }

    fn parseTightTermOpt2(self: *Parser, config: ParseTermConfig) anyerror!?*ast.Node {
        const left = (try self.parseTightTermLeft(config)) orelse return null;
        return try self.parseTightTermWithLeft(left, config);
    }

    fn parseTightTermLeft(self: *Parser, config: ParseTermConfig) !?*ast.Node {
        const start = self.next_pos;
        var token = self.peek();
        switch (token.tag()) {
            .ident => {
                self.advance();
                const n = try self.newIdentNode(start);
                return @ptrCast(n);
            },
            .dot => {
                self.advance();
                if (try self.parseOptName()) |name| {
                    if (name.pos() != self.tokenPos(start) + 1) {
                        // The literal's text runs from the `.` to the end of the name, and the name is that text
                        // without the `.`. With whitespace in between, the name could never match a case.
                        return self.reportErrorAtSrc("Expected the name right after `.`.", &.{}, self.tokenPos(start));
                    }
                    return @ptrCast(try self.ast.newLitNode(.dot_lit, self.tokenPos(start), name.end()));
                } else {
                    return try self.newTokenNode(.dot, start);
                }
            },
            .at_ident => {
                self.advance();
                return @ptrCast(try self.newLitNode(.at_lit, start));
            },
            .type_k => {
                self.advance();
                return @ptrCast(try self.newIdentNode(start));
            },
            .struct_k => {
                self.advance();
                return @ptrCast(try self.newIdentNode(start));
            },
            .error_k => {
                self.advance();
                token = self.peek();
                if (token.tag() == .dot) {
                    // Error symbol literal.
                    self.advance();
                    token = self.peek();
                    if (token.tag() == .ident) {
                        const name = try self.newIdentNode(self.next_pos);
                        self.advance();
                        return try self.ast.newNodeErase(.error_lit, .{
                            .name = name,
                            .pos = self.tokenPos(start),
                        });
                    } else {
                        return self.reportError("Expected a name for the symbol.", &.{});
                    }
                } else {
                    // Becomes an ident.
                    return @ptrCast(try self.newIdentNode(start));
                }
            },
            .double_ampersand => {
                self.advance();
                const child = (try self.parseTermExpr(config)) orelse {
                    return self.reportError("Expected an expression on the right.", &.{});
                };
                return try self.ast.newNodeErase(.ex_borrow, .{
                    .child = child,
                    .pos = self.tokenPos(start),
                });
            },
            .ampersand => {
                self.advance();
                const child = (try self.parseTermExpr(config)) orelse {
                    return self.reportError("Expected an expression on the right.", &.{});
                };
                return try self.ast.newNodeErase(.borrow, .{
                    .child = child,
                    .pos = self.tokenPos(start),
                });
            },
            .star => {
                self.advance();
                const child = (try self.parseTightTermOpt(config)) orelse {
                    return self.reportError("Expected an expression on the right.", &.{});
                };
                return try self.ast.newNodeErase(.ptr, .{
                    .child = child,
                    .pos = self.tokenPos(start),
                });
            },
            .caret => {
                self.advance();
                const child = (try self.parseTermExpr(config)) orelse {
                    return self.reportError("Expected an expression on the right.", &.{});
                };
                return try self.ast.newNodeErase(.ref, .{
                    .child = child,
                    .pos = self.tokenPos(start),
                });
            },
            .fn_k => {
                // The operand of a type prefix: `?fn() -> int`, `[]fn(int) -> int`, `!fn() -> int`.
                // The prefix takes the whole function type.
                return try self.parseFuncType(null, .{ .parse_call_expr = config.parse_call_expr, .parse_record_expr = config.parse_record_expr });
            },
            .underscore => {
                self.advance();
                return try self.newTokenNode(.void_lit, start);
            },
            .true_k => {
                self.advance();
                return try self.newTokenNode(.trueLit, start);
            },
            .false_k => {
                self.advance();
                return try self.newTokenNode(.falseLit, start);
            },
            .none_k => {
                self.advance();
                return try self.newTokenNode(.noneLit, start);
            },
            .void_k => {
                self.advance();
                return @ptrCast(try self.newIdentNode(start));
            },
            .undef_k => {
                self.advance();
                return try self.newTokenNode(.undef_lit, start);
            },
            .dec => {
                self.advance();
                return @ptrCast(try self.newLitNode(.decLit, start));
            },
            .dec_u => {
                self.advance();
                return @ptrCast(try self.newLitNode(.dec_u, start));
            },
            .float => {
                self.advance();
                return @ptrCast(try self.newLitNode(.floatLit, start));
            },
            .bin => {
                self.advance();
                return @ptrCast(try self.newLitNode(.binLit, start));
            },
            .oct => {
                self.advance();
                return @ptrCast(try self.newLitNode(.octLit, start));
            },
            .hex => {
                self.advance();
                return @ptrCast(try self.newLitNode(.hexLit, start));
            },
            .raw_string => {
                self.advance();
                return @ptrCast(try self.newLitNode(.raw_string_lit, start));
            },
            .raw_string_multi => {
                self.advance();
                return @ptrCast(try self.newLitNode(.raw_string_multi_lit, start));
            },
            .sq_string => {
                self.advance();
                return @ptrCast(try self.newLitNode(.sq_string_lit, start));
            },
            .sq_string_multi => {
                self.advance();
                return @ptrCast(try self.newLitNode(.sq_string_multi_lit, start));
            },
            .string => {
                self.advance();
                return @ptrCast(try self.newLitNode(.string_lit, start));
            },
            .string_multi => {
                self.advance();
                return @ptrCast(try self.newLitNode(.string_multi_lit, start));
            },
            .stringt => {
                return @ptrCast(try self.parseStringTemplate(.stringt));
            },
            .stringt_multi => {
                return @ptrCast(try self.parseStringTemplate(.stringt_multi));
            },
            .pound => {
                try self.checkPoundComment(self.peek());
                if (self.peekAhead(1).tag() == .left_bracket) {
                    self.advance();
                    self.advance();
                    const attrs = try self.parseAttrs();
                    if (self.peek().tag() != .fn_k) {
                        return self.reportError("Expected `fn`.", &.{});
                    }
                    return self.parseFuncType(attrs[0], .{ .parse_call_expr = config.parse_call_expr, .parse_record_expr = config.parse_record_expr });
                }
                return @ptrCast(try self.parseComptimeExpr());
            },
            .left_paren => {
                self.advance();

                const expr = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected an expression.", &.{});
                };

                const end = self.next_pos;
                if (self.peek().tag() != .right_paren) {
                    return self.reportError("Expected `)`.", &.{});
                }
                self.advance();

                return try self.ast.newNodeErase(.group, .{
                    .child = expr,
                    .pos = self.tokenPos(start),
                    .end = self.tokenPos(end) + 1,
                });
            },
            .vert_bar => {
                self.advance();
                const params = try self.parseLambdaParams();
                return @ptrCast(try self.parseInferLambda(start, params));
            },
            .left_brace => {
                return @ptrCast(try self.parseInitLit());
            },
            .space_left_bracket,
            .left_bracket => {
                self.advance();
                // The element type of a type (`[]A!%T`) is a type too.
                const saved_type_args = self.enterTypeArgs(config.type_spec);
                defer self.in_type_args = saved_type_args;

                if (self.peek().tag() == .underscore) {
                    // generic_vector_type
                    self.advance();

                    if (self.peek().tag() != .right_bracket) {
                        return self.reportError("Expected `]`.", &.{});
                    }
                    self.advance();

                    const elem_t = (try self.parseTightTermOpt(.{ .parse_record_expr = false })) orelse {
                        return self.reportError("Expected the element type of `[n]T`.", &.{});
                    };
                    return self.ast.newNodeErase(.generic_vector_type, .{
                        .elem_t = elem_t,
                        .pos = self.tokenPos(start),
                    });
                } else if (self.peek().tag() == .ampersand) {
                    // span, or a read only span `[&const]T`
                    self.advance();
                    var is_const = false;
                    if (self.peek().tag() == .const_k) {
                        self.advance();
                        is_const = true;
                    }
                    if (self.peek().tag() != .right_bracket) {
                        return self.reportError("Expected `]`.", &.{});
                    }
                    self.advance();
                    const elem_t = (try self.parseTightTermOpt(.{ .parse_record_expr = false, .parse_call_expr = false })) orelse {
                        if (is_const) return self.reportError("Expected the element type of `[&const]T`.", &.{});
                        return self.reportError("Expected the element type of `[&]T`.", &.{});
                    };
                    return self.ast.newNodeErase(.span_type, .{
                        .child = elem_t,
                        .pos = self.tokenPos(start),
                        .is_const = is_const,
                    });
                } else if (self.peek().tag() == .right_bracket) {
                    // slice 
                    self.advance();

                    const elem_t = (try self.parseTightTermOpt(.{ .parse_record_expr = false, .parse_call_expr = false })) orelse {
                        return self.reportError("Expected the element type of `[]T`.", &.{});
                    };
                    return self.ast.newNodeErase(.slice_type, .{
                        .child = elem_t,
                        .pos = self.tokenPos(start),
                    });
                } else if (self.peek().tag() == .dot2) {
                    // partial_vector_type
                    self.advance();
                    const size = (try self.parseExpr(.{})) orelse {
                        return self.reportError("Expected the size of `[..n]T`.", &.{});
                    };
                    if (self.peek().tag() != .right_bracket) {
                        return self.reportError("Expected `]`.", &.{});
                    }
                    self.advance();
                    const elem_t = (try self.parseTightTermOpt(.{ .parse_record_expr = false, .parse_call_expr = false })) orelse {
                        return self.reportError("Expected the element type of `[..n]T`.", &.{});
                    };
                    return self.ast.newNodeErase(.partial_vector_type, .{
                        .child = elem_t,
                        .n = size,
                        .pos = self.tokenPos(start),
                    });
                } else {
                    // vector_type
                    const size = (try self.parseExpr(.{})) orelse {
                        return self.reportError("Expected the size of `[n]T`.", &.{});
                    };
                    if (self.peek().tag() == .comma) {
                        // `[a, b]` is not a list literal.
                        return self.reportError(list_literal_hint, &.{});
                    }
                    if (self.peek().tag() != .right_bracket) {
                        return self.reportError("Expected `]`.", &.{});
                    }
                    self.advance();
                    const elem_t = (try self.parseTightTermOpt(.{ .parse_record_expr = false, .parse_call_expr = false })) orelse {
                        return self.reportError("Expected the element type of `[n]T`. " ++ list_literal_hint, &.{});
                    };
                    switch (elem_t.type()) {
                        // `for ['a'] |f|:` reads `|f|` as a lambda.
                        .lambda_cont, .lambda_cont_expr, .lambda_expr, .lambda_multi => {
                            return self.reportErrorAtSrc("Expected the element type of `[n]T`. " ++ list_literal_hint, &.{}, elem_t.pos());
                        },
                        else => {},
                    }
                    return self.ast.newNodeErase(.vector_type, .{
                        .child = elem_t,
                        .n = size,
                        .pos = self.tokenPos(start),
                    });
                }
            },
            // `fiber` and `spawn` are tight terms, so that a prefix operator applies to the whole term:
            // `-spawn f(x).await()` is `-(spawn f(x).await())`.
            .fiber_k => {
                self.advance();
                if (self.peek().tag() == .colon) {
                    // `fiber:` with a body. The body is a lambda with no parameters.
                    const sig_end = self.next_pos;
                    self.advance();

                    try self.pushBlock();
                    const stmts = try self.parseSingleOrIndentedBodyStmts();
                    _ = self.popBlock();

                    const lambda = try self.ast.newNodeErase(.lambda_multi, .{
                        .params = &.{},
                        .sig_t = .func,
                        .stmts = stmts,
                        .src = self.ast.src_id,
                        .pos = self.tokenPos(start),
                        .ret = null,
                        .sig_end = self.tokenPos(sig_end) + 1,
                    });
                    return self.ast.newNodeErase(.fiber_expr, .{
                        .child = lambda,
                        .src = self.ast.src_id,
                        .pos = self.tokenPos(start),
                    });
                }
                const child = (try self.parseEntryCall()) orelse {
                    return self.reportErrorAt("Expected a function call after `fiber`.", &.{}, start);
                };
                if (child.cast(.callExpr).hasNamedArg) {
                    return self.reportNamedArg(child.cast(.callExpr));
                }
                const node = try self.ast.newNodeErase(.fiber_expr, .{
                    .child = child,
                    .src = self.ast.src_id,
                    .pos = self.tokenPos(start),
                });
                return try self.parseTightTermWithLeft(node, .{});
            },
            .spawn_k => {
                self.advance();
                if (self.peek().tag() == .left_paren) {
                    // The old form `spawn(f, {a, b})` was a function that took the arguments as a tuple.
                    return self.reportErrorAt("Expected a function call after `spawn`: `spawn f(a, b)`. The form `spawn(f, {a, b})` was replaced.", &.{}, start);
                }
                const child = (try self.parseEntryCall()) orelse {
                    return self.reportErrorAt("Expected a function call after `spawn`.", &.{}, start);
                };
                if (child.cast(.callExpr).hasNamedArg) {
                    return self.reportNamedArg(child.cast(.callExpr));
                }
                const node = try self.ast.newNodeErase(.spawn_expr, .{
                    .child = child,
                    .src = self.ast.src_id,
                    .pos = self.tokenPos(start),
                });
                return try self.parseTightTermWithLeft(node, .{});
            },
            .minus => {
                self.advance();
                const child = try self.parseTightTerm(.{});
                return self.ast.newNodeErase(.unary_expr, .{
                    .child = child,
                    .op = .minus,
                    .pos = self.tokenPos(start),
                });
            },
            .tilde => {
                self.advance();
                const child = try self.parseTightTerm(.{});
                return self.ast.newNodeErase(.unary_expr, .{
                    .child = child,
                    .op = .bitwiseNot,
                    .pos = self.tokenPos(start),
                });
            },
            .question => {
                self.advance();
                // `?fn() -> int` is an optional function. The child of `?` is a type, so `fn` is not a lambda.
                // The child ends before a call or an initializer: `?int(1)` calls `?int` and `[]?int{1}` is a
                // slice of `?int`.
                const child = if (self.peek().tag() == .fn_k)
                    try self.parseFuncType(null, .{ .parse_call_expr = false, .parse_record_expr = config.parse_record_expr })
                else (try self.parseTermExpr(.{ .parse_call_expr = false, .parse_record_expr = false, .type_spec = config.type_spec })) orelse {
                    return self.reportError("Expected the type that the option holds.", &.{});
                };
                return self.ast.newNodeErase(.option_type, .{
                    .child = child,
                    .pos = self.tokenPos(start),
                });
            },
            .bang => {
                self.advance();
                // As the operand of a type prefix (`?!int(x)`, `[]!int{}`), `!T` ends before the call or the
                // initializer like any other type operand. Otherwise `?!int(x)` would read as `?(!int(x))`.
                const child = try self.parseTightTerm(.{
                    .parse_call_expr = config.parse_call_expr,
                    .parse_record_expr = config.parse_record_expr,
                });
                return self.ast.newNodeErase(.unary_expr, .{
                    .child = child,
                    .op = .lnot,
                    .pos = self.tokenPos(start),
                });
            },
            .percent => {
                self.advance();
                if (self.peek().tag() != .ident) {
                    return self.reportError("Expected a name.", &.{});
                }
                const name = try self.newIdentNode(self.next_pos);
                self.advance();
                return self.ast.newNodeErase(.infer_param, .{
                    .name = name,
                    .pos = self.tokenPos(start),
                });
            },
            else => {
                return null;
            },
        }
    }

    fn parseComptimeExpr(self: *Parser) !*ast.Node {
        const start = self.next_pos;
        // Assumes current token is `#`.
        self.advance();

        if (self.peek().tag() != .left_brace) {
            return self.reportError("Expected `{`.", &.{});
        }
        self.advance();
        const expr = (try self.parseExpr(.{})) orelse {
            return self.reportError("Expected an expression.", &.{});
        };
        if (self.peek().tag() != .right_brace) {
            return self.reportError("Expected `}`.", &.{});
        }
        const end = self.next_pos;
        self.advance();
        return self.ast.newNodeErase(.expand_lit, .{
            .child = expr,
            .pos = self.tokenPos(start),
            .end = self.tokenPos(end) + 1,
        });
    }

    /// An error can be returned during the expr parsing.
    /// If null is returned instead, no token begins an expression
    /// and the caller can assume next_pos did not change. Instead of reporting
    /// a generic error message, it delegates that to the caller.
    fn parseExpr(self: *Parser, config: ParseExprConfig) anyerror!?*ast.Node {
        if (self.peek().tag() == .new_line) {
            self.advance();
            self.consumeWhitespaceTokens();
        }
        const start = self.next_pos;
        const left = (try self.parseTermExpr(.{ .first_expr = config.first_expr })) orelse return null;
        if (endsWithBlock(left)) {
            return left;
        }
        return try self.parseExprWithLeft(start, left, .{ .parse_infer_lambda = config.parse_infer_lambda });
    }

    /// A term includes the following in order of precedence:
    /// 1. Postfix operators.
    /// 2. Tight prefix operators.
    /// 3. Spaced prefix operators.
    fn parseTermExpr(self: *Parser, config: ParseTermConfig) anyerror!?*ast.Node {
        try self.enterNest();
        defer self.nest -= 1;
        return self.parseTermExpr2(config);
    }

    fn parseTermExpr2(self: *Parser, config: ParseTermConfig) anyerror!?*ast.Node {
        const start = self.next_pos;
        switch (self.peek().tag()) {
            .null => return null,
            .right_paren => return null,
            .right_bracket => return null,
            .as_k => {
                self.advance();
                var target: ?*ast.Node = null;
                if (self.peek().tag() == .left_bracket) {
                    self.advance();
                    target = (try self.parseOptTypeSpec()) orelse {
                        return self.reportError("Expected a type.", &.{});
                    };
                    if (self.peek().tag() != .right_bracket) {
                        return self.reportError("Expected `]`.", &.{});
                    }
                    self.advance();
                }
                const expr =(try self.parseTermExpr(.{})) orelse {
                    return self.reportError("Expected an expression for `as`.", &.{});
                };
                return self.ast.newNodeErase(.as_expr, .{
                    .target = target,
                    .expr = expr,
                    .pos = self.tokenPos(start),
                });
            },
            .move_k => {
                self.advance();
                const expr = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected an expression after `move`.", &.{});
                };
                return self.ast.newNodeErase(.move_expr, .{
                    .expr = expr,
                    .pos = self.tokenPos(start),
                });
            },
            .not_k => {
                self.advance();
                // `not` binds weaker than a comparison and tighter than `and` and `or`:
                // `not a == b` is `not (a == b)` and `not a and b` is `(not a) and b`.
                const term = (try self.parseTermExpr(.{})) orelse {
                    return self.reportError("Expected an expression after `not`.", &.{});
                };
                const child = try self.parseRightExpr2(.and_op, term);
                return self.ast.newNodeErase(.unary_expr, .{
                    .child = child,
                    .op = .lnot,
                    .pos = self.tokenPos(start),
                });
            },
            .if_k => {
                return self.parseIfExpr(start);
            },
            .dot2 => {
                // `..` or `..end`. Only a slice index takes a range without a start.
                const op_end = self.next_pos;
                self.advance();
                const end: ?*ast.Node = if (try self.parseTermExpr(.{})) |right| b: {
                    break :b try self.parseRightExpr2(.range, right);
                } else null;
                return self.ast.newNodeErase(.range, .{
                    .start = null,
                    .end = end,
                    .inc = true,
                    .end_inclusive = false,
                    .src = self.ast.src_id,
                    .pos = self.tokenPos(start),
                    .op_end = self.tokenPos(op_end) + 2,
                });
            },
            .fn_k => {
                if (self.parse_func_types or config.type_spec) {
                    return self.parseFuncType(null, .{ .parse_call_expr = config.parse_call_expr, .parse_record_expr = config.parse_record_expr });
                } else {
                    return self.parseLambdaOrFuncType();
                }
            },
            .fnsym_k => {
                // `fnsym` always starts a type, also outside type declarations, as in the `const` template parameter
                // `const HASH fnsym(K) -> int` (N-27).
                return self.parseFuncSymType();
            },
            .left_paren => {
                self.advance();

                const expr = (try self.parseExpr(.{})) orelse {
                    return self.reportError("Expected an expression.", &.{});
                };

                const end = self.next_pos;
                if (self.peek().tag() != .right_paren) {
                    return self.reportError("Expected `)`.", &.{});
                }
                self.advance();

                const group = try self.ast.newNodeErase(.group, .{
                    .child = expr,
                    .pos = self.tokenPos(start),
                    .end = self.tokenPos(end) + 1,
                });
                const term = try self.parseTightTermWithLeft(group, .{ .type_spec = config.type_spec });
                // A group is a term. The caller parses the operators after the group, so that the precedence of the
                // operator before the group holds: `a - (b) / 2 + 1` is `(a - ((b) / 2)) + 1`.
                return term;
            },
            .vert_bar => {
                // Parse infer lambda.
                self.advance();
                const params = try self.parseLambdaParams();
                return @ptrCast(try self.parseInferLambda(start, params));
            },
            .switch_k => {
                if (config.first_expr) {
                    return @ptrCast(try self.parseSwitch(false));
                }
            },
            else => {},
        }
        return try self.parseTightTermOpt(config);
    }

    fn parseExprWithLeft(self: *Parser, start: u32, left_: *ast.Node, config: ParseExprConfig) !*ast.Node {
        _ = config;
        var left = left_;
        // Like a postfix chain, `1 + 2 + 3` nests to the left one level for each operator.
        const saved_nest = self.nest;
        defer self.nest = saved_nest;
        while (true) {
            try self.enterNest();
            const next = self.peek();
            switch (next.tag()) {
                .colon_equal,
                .equal => {
                    break;
                },
                .double_vert_bar,
                .double_ampersand,
                .double_left_angle,
                .double_right_angle,
                .tilde,
                .plus,
                .minus,
                .star,
                .slash => {
                    if (self.peekAhead(1).tag() == .equal) {
                        break;
                    }
                    const bin_op = toBinExprOp(next.tag()).?;
                    const op_start = self.next_pos;
                    self.advance();
                    const right = try self.parseRightExpr(bin_op);
                    if (bin_op == .bitwiseOr and right.type() == .error_union) {
                        // `A || B!T` would read as `A || (B!T)`.
                        return self.reportErrorAt("`A || B!T` is ambiguous. Put the union of error sets in parentheses: `(A || B)!T`.", &.{}, op_start);
                    }
                    left = try self.ast.newNodeErase(.binExpr, .{
                        .left = left,
                        .right = right,
                        .op = bin_op,
                        .op_pos = self.tokenPos(op_start),
                    });
                },
                .double_star,
                .left_angle,
                .left_angle_equal,
                .right_angle,
                .percent,
                .equal_equal,
                .bang_equal,
                .and_k,
                .or_k,
                .right_angle_equal => {
                    const bin_op = toBinExprOp(next.tag()).?;
                    const op_start = self.next_pos;
                    self.advance();
                    const right = try self.parseRightExpr(bin_op);
                    left = try self.ast.newNodeErase(.binExpr, .{
                        .left = left,
                        .right = right,
                        .op = bin_op,
                        .op_pos = self.tokenPos(op_start),
                    });
                },
                .dot_dot_rangle => {
                    const op_end = self.next_pos;
                    self.advance();
                    const end: *ast.Node = if (try self.parseTightTermOpt(.{})) |right| b: {
                        break :b try self.parseRightExpr2(.reverse_range, right);
                    } else {
                        return self.reportError("Expected the end of the range.", &.{});
                    };
                    left = try self.ast.newNodeErase(.range, .{
                        .start = left,
                        .end = end,
                        .inc = false,
                        .end_inclusive = false,
                        .src = self.ast.src_id,
                        .pos = self.tokenPos(start),
                        .op_end = self.tokenPos(op_end) + 3,
                    });
                },
                .dot_dot_rangle_equal => {
                    const op_end = self.next_pos;
                    self.advance();
                    const end: *ast.Node = if (try self.parseTightTermOpt(.{})) |right| b: {
                        break :b try self.parseRightExpr2(.reverse_range, right);
                    } else {
                        return self.reportError("Expected the end of the range.", &.{});
                    };
                    left = try self.ast.newNodeErase(.range, .{
                        .start = left,
                        .end = end,
                        .inc = false,
                        .end_inclusive = true,
                        .src = self.ast.src_id,
                        .pos = self.tokenPos(start),
                        .op_end = self.tokenPos(op_end) + 4,
                    });
                },
                .dot_dot_equal => {
                    const op_end = self.next_pos;
                    self.advance();
                    const end: *ast.Node = if (try self.parseTightTermOpt(.{})) |right| b: {
                        break :b try self.parseRightExpr2(.range, right);
                    } else {
                        return self.reportError("Expected the end of the range.", &.{});
                    };
                    left = try self.ast.newNodeErase(.range, .{
                        .start = left,
                        .end = end,
                        .inc = true,
                        .end_inclusive = true,
                        .src = self.ast.src_id,
                        .pos = self.tokenPos(start),
                        .op_end = self.tokenPos(op_end) + 3,
                    });
                },
                .dot2 => {
                    const op_end = self.next_pos;
                    self.advance();
                    const end: ?*ast.Node = if (try self.parseTermExpr(.{})) |right| b: {
                        break :b try self.parseRightExpr2(.range, right);
                    } else null;
                    left = try self.ast.newNodeErase(.range, .{
                        .start = left,
                        .end = end,
                        .inc = true,
                        .end_inclusive = false,
                        .src = self.ast.src_id,
                        .pos = self.tokenPos(start),
                        .op_end = self.tokenPos(op_end) + 2,
                    });
                },
                .bang => {
                    self.advance();
                    if (self.peek().tag() != .else_k) {
                        return self.reportError("Expected `else`.", &.{});
                    }
                    self.advance();
                    if (self.peek().tag() == .vert_bar) {
                        self.advance();
                        const capture = (try self.parseExpr(.{})) orelse {
                            return self.reportError("Expected a variable for the error.", &.{});
                        };

                        if (self.peek().tag() != .vert_bar) {
                            return self.reportError("Expected `|`.", &.{});
                        }
                        self.advance();

                        if (self.peek().tag() != .colon and !isJumpKeyword(self.peek().tag())) {
                            return self.reportError("Expected `:`. `!else |e|` takes a block, `!else |e|:` with statements below, or a jump such as `!else |e| return ...`. For a fallback value write `!else value`, without `|e|`.", &.{});
                        }
                        if (self.peek().tag() == .colon) self.advance();
                        try self.pushBlock();
                        const stmts = try self.parseSingleOrIndentedBodyStmts();
                        _ = self.popBlock();
                        return self.ast.newNodeErase(.unwrap_res_or_block, .{
                            .res = left,
                            .capture = capture,
                            .else_stmts = stmts,
                        });
                    } else if (self.peek().tag() == .colon or isJumpKeyword(self.peek().tag())) {
                        // `!else: ...`, or one `return`, `break` or `continue` on the same line: `!else return none`.
                        if (self.peek().tag() == .colon) self.advance();
                        try self.pushBlock();
                        const stmts = try self.parseSingleOrIndentedBodyStmts();
                        _ = self.popBlock();
                        return self.ast.newNodeErase(.unwrap_res_or_block, .{
                            .res = left,
                            .capture = null,
                            .else_stmts = stmts,
                        });
                    } else {
                        const default = (try self.parseExpr(.{})) orelse {
                            return self.reportError("Expected a default value.", &.{});
                        };
                        left = try self.ast.newNodeErase(.unwrap_res_or, .{
                            .res = left,
                            .default = default,
                        });
                    }
                },
                .question => {
                    self.advance();
                    if (self.peek().tag() != .else_k) {
                        return self.reportError("Expected `else`.", &.{});
                    }
                    self.advance();
                    if (self.peek().tag() == .colon or isJumpKeyword(self.peek().tag())) {
                        // `?else: ...`, or one `return`, `break` or `continue` on the same line: `?else return none`.
                        if (self.peek().tag() == .colon) self.advance();
                        try self.pushBlock();
                        const stmts = try self.parseSingleOrIndentedBodyStmts();
                        _ = self.popBlock();
                        return self.ast.newNodeErase(.unwrap_or_block, .{
                            .opt = left,
                            .else_stmts = stmts,
                        });
                    } else {
                        const default = (try self.parseExpr(.{})) orelse {
                            return self.reportError("Expected a default value.", &.{});
                        };
                        left = try self.ast.newNodeErase(.unwrap_or, .{
                            .opt = left,
                            .default = default,
                        });
                    }
                },
                .right_bracket, .right_paren, .right_brace, .else_k, .comma, .colon, .minus_right_angle, .new_line, .null => break,
                else => {
                    return left;
                }
            }
        }
        return left;
    }

    fn pushIndent(self: *Parser, indent: u32) u32 {
        defer self.cur_indent = indent;
        return self.cur_indent;
    }

    fn parseConstDecl(self: *Parser, start: u32, config: TheDeclConfig) !*ast.Node {
        if (!config.allow_static) {
            return self.reportError("This declaration is not allowed here.", &.{});
        }

        self.advance();

        // Var name.
        var name = (try self.parseOptNameOrParent()) orelse {
            return self.reportError("Expected a name for the constant.", &.{});
        };

        var parent: ?*ast.Node = null;
        if (self.peek().tag() == .colon2) {
            self.advance();
            parent = name;
            name = (try self.parseOptName()) orelse {
                return self.reportError("Expected a name for the constant.", &.{});
            };
        } else if (name.type() == .generic_expand) {
            return self.reportErrorAtSrc("Expected `::` and a name after the parent type.", &.{}, name.pos());
        }
        const type_ = try self.parseOptTypeSpec();

        var right: ?*ast.Node = null;
        inner: {
            var token = self.peek();
            if (token.tag() == .new_line or token.tag() == .null) {
                break :inner;
            }

            if (self.peek().tag() != .equal) {
                return self.reportError("Expected `=` after the name of the constant.", &.{});
            }
            self.advance();

            // Continue parsing right expr.
            right = try self.parseExpr(.{ .first_expr = true });
        }

        const decl = try self.ast.newNodeErase(.const_decl, .{
            .name = name,
            .parent = parent,
            .type = type_,
            .attrs = .{ .ptr = config.attrs.ptr, .len = config.attrs.len },
            .right = right,
            .hidden = config.hidden,
            .pos = self.tokenPos(start),
        });
        return decl;
    }

    fn parseVarDecl(self: *Parser) !*ast.Node {
        const start = self.next_pos;

        // Assumes `var`.
        self.advance();

        const name = try self.parseOptName() orelse {
            return self.reportError("Expected a variable name.", &.{});
        };

        const var_t = try self.parseOptTypeSpec() orelse {
            if (self.peek().tag() == .equal) {
                // `var x = value`: the type is left out.
                const src = self.ast.src;
                const name_src = src[name.pos()..name.end()];
                const eq_src = self.peek().pos();
                var line_end: usize = eq_src + 1;
                while (line_end < src.len and src[line_end] != '\n') : (line_end += 1) {}
                var value = std.mem.trim(u8, src[eq_src+1..line_end], " \t\r");
                if (value.len == 0 or value.len > 40) value = "value";
                return self.reportError("Expected a type for the variable. Write `{} := {}` to infer the type, or `var {} T = {}`.", &.{
                    v(name_src), v(value), v(name_src), v(value),
                });
            }
            return self.reportError("Expected a type for the variable.", &.{});
        };

        if (self.peek().tag() != .equal) {
            return self.reportError("Expected `=`.", &.{});
        }
        self.advance();

        // Right can be an expr or stmt.
        var right = (try self.parseExpr(.{ .first_expr = true })) orelse {
            return self.reportError("Expected a value to assign.", &.{});
        };

        if (self.peek().tag() == .colon) {
            self.advance();
            try self.pushBlock();
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            _ = self.popBlock();
            right = try self.ast.newNodeErase(.lambda_cont_expr, .{
                .child = right,
                .stmts = stmts,
            });
        }

        return self.ast.newNodeErase(.var_decl, .{
            .name = name,
            .typeSpec = var_t,
            .right = right,
            .pos = self.tokenPos(start),
        });
    }

    /// Parses the rest of `a, b = b, a + b` or `a, b := 0, 1` after the first left expression. Each pair becomes an
    /// `assign_stmt` or a `var_decl` of a `multi_stmt`.
    fn parseMultiStmt(self: *Parser, start: u32, first: *ast.Node) !*ast.Node {
        var lefts: std.ArrayList(*ast.Node) = .empty;
        defer lefts.deinit(self.alloc);
        try lefts.append(self.alloc, first);
        while (self.peek().tag() == .comma) {
            self.advance();
            const left = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected a variable after `,`.", &.{});
            };
            try lefts.append(self.alloc, left);
        }
        const decl = switch (self.peek().tag()) {
            .colon_equal => true,
            .equal => false,
            else => return self.reportError("Expected `=` or `:=` after the list of variables. `+=` and the other compound assignments take one variable.", &.{}),
        };
        for (lefts.items) |left| {
            if (decl) {
                if (left.type() != .ident) {
                    return self.reportErrorAtSrc("Expected a variable name in the declaration.", &.{}, left.pos());
                }
            } else switch (left.type()) {
                .accessExpr, .deref, .index_expr, .ident => {},
                else => return self.reportErrorAtSrc("Expected a variable, a field or an element to assign to.", &.{}, left.pos()),
            }
        }
        self.advance();

        var rights: std.ArrayList(*ast.Node) = .empty;
        defer rights.deinit(self.alloc);
        while (true) {
            const right = (try self.parseExpr(.{})) orelse {
                return self.reportError("Expected a value to assign.", &.{});
            };
            try rights.append(self.alloc, right);
            if (self.peek().tag() != .comma) break;
            self.advance();
        }
        if (rights.items.len != lefts.items.len) {
            const what: []const u8 = if (decl) "variables" else "places";
            return self.reportErrorAt("{} {} take {} values, found {}. Write one value for each: `a, b = x, y`.", &.{
                v(lefts.items.len), v(what), v(lefts.items.len), v(rights.items.len),
            }, start);
        }

        var pairs: std.ArrayList(*ast.Node) = .empty;
        defer pairs.deinit(self.alloc);
        for (lefts.items, rights.items) |left, right| {
            try pairs.append(self.alloc, if (decl) try self.ast.newNodeErase(.var_decl, .{
                .name = left,
                .typeSpec = null,
                .right = right,
                .pos = left.pos(),
            }) else try self.ast.newNodeErase(.assign_stmt, .{
                .left = left,
                .right = right,
            }));
        }
        return self.ast.newNodeErase(.multi_stmt, .{
            .stmts = try self.ast.dupeNodes(pairs.items),
            .decl = decl,
        });
    }

    fn parseVarDeclInfer(self: *Parser, start: u32, name: *ast.Node) !*ast.Node {
        // Assumes `:=`.
        self.advance();

        // Right can be an expr or stmt.
        var right = (try self.parseExpr(.{ .first_expr = true })) orelse {
            return self.reportError("Expected a value to assign.", &.{});
        };

        if (self.peek().tag() == .colon) {
            self.advance();
            try self.pushBlock();
            const stmts = try self.parseSingleOrIndentedBodyStmts();
            _ = self.popBlock();
            right = try self.ast.newNodeErase(.lambda_cont_expr, .{
                .child = right,
                .stmts = stmts,
            });
        }

        return self.ast.newNodeErase(.var_decl, .{
            .name = name,
            .typeSpec = null,
            .right = right,
            .pos = self.tokenPos(start),
        });
    }

    const TheDeclConfig = struct {
        attrs: []*ast.Attribute,
        hidden: bool,
        allow_static: bool,
    };

    fn parseGlobalDecl(self: *Parser, start: u32, config: TheDeclConfig) !*ast.Node {
        self.advance();

        var name = (try self.parseOptNameOrParent()) orelse {
            return self.reportError("Expected a name for the global.", &.{});
        };

        var parent: ?*ast.Node = null;
        if (self.peek().tag() == .colon2) {
            self.advance();
            parent = name;
            name = (try self.parseOptName()) orelse {
                return self.reportError("Expected a name for the global.", &.{});
            };
        } else if (name.type() == .generic_expand) {
            return self.reportErrorAtSrc("Expected `::` and a name after the parent type.", &.{}, name.pos());
        }

        const var_t = (try self.parseOptTypeSpec()) orelse {
            return self.reportError("Expected a type for the global.", &.{});
        };
        return self.parseGlobalDecl2(start, parent, name, var_t, config);
    }

    fn parseLambdaContExpr(self: *cy.Parser, child: *ast.Node) !*ast.Node {
        // Assume colon.
        self.advance();

        try self.pushBlock();
        const stmts = try self.parseSingleOrIndentedBodyStmts();
        _ = self.popBlock();
        return self.ast.newNodeErase(.lambda_cont_expr, .{
            .child = child,
            .stmts = stmts,
        });
    }

    fn parseGlobalDecl2(self: *cy.Parser, start: u32, parent: ?*ast.Node, name: *ast.Node, type_spec: *ast.Node, config: TheDeclConfig) !*ast.Node {
        if (!config.allow_static) {
            return self.reportError("This declaration is not allowed here.", &.{});
        }

        var right: ?*ast.Node = null;
        inner: {
            var token = self.peek();
            if (token.tag() == .new_line or token.tag() == .null) {
                break :inner;
            }

            if (self.peek().tag() != .equal) {
                return self.reportError("Expected `=` after the variable name.", &.{});
            }
            self.advance();

            // Continue parsing right expr.
            right = try self.parseExpr(.{});

            if (right != null) {
                if (self.peek().tag() == .colon) {
                    right = try self.parseLambdaContExpr(right.?);
                }
            }
        }

        const decl = try self.ast.newNodeErase(.global_decl, .{
            .name = name,
            .parent = parent,
            .typeSpec = type_spec,
            .attrs = .{
                .ptr = config.attrs.ptr,
                .len = config.attrs.len,
            },
            .right = right,
            .hidden = config.hidden,
            .pos = self.tokenPos(start),
        });
        return decl;
    }

    /// Assumes next token is the return token.
    fn parseReturnStatement(self: *Parser) !*ast.Node {
        const start = self.next_pos;
        self.advance();
        const token = self.peek();
        switch (token.tag()) {
            // A `return` without a value also ends an expression: `f(x ?else return)`, `{a: o ?else return}`.
            .new_line,
            .null,
            .right_paren,
            .right_bracket,
            .right_brace => {
                return self.newTokenNode(.returnStmt, start);
            },
            // A `,` ends the `return` only inside a list (`f(o ?else return, 2)`). Elsewhere, `return ,a` is a missing
            // value.
            .comma => {
                if (self.list_depth == 0) {
                    return self.reportError("Expected an expression after `return`.", &.{});
                }
                return self.newTokenNode(.returnStmt, start);
            },
            else => {
                const right = (try self.parseExpr(.{ .first_expr = true })) orelse {
                    return self.reportError("Expected an expression after `return`.", &.{});
                };
                if (self.peek().tag() == .comma) {
                    return self.reportError("A function returns one value. Declare a tuple type and return that: `type Pair(a int, b int)`, `fn f() -> Pair:`, `return {1, 2}`.", &.{});
                }
                return self.ast.newNodeErase(.returnExprStmt, .{
                    .child = right,
                    .pos = self.tokenPos(start),
                });
            },
        }
    }

    /// Whether the `,` at `from` continues a one-line multiple assignment (`if c: a, b = b, a`) rather than ending a
    /// one-line body inside a list (`run(fn(): f(), 2)`, `H{f: fn(): f(), n: 1}`, `add(o ?else: panic('x'), 2)`).
    /// The rest of the line must close no bracket it did not open and must hold a `=` or `:=` outside brackets.
    fn isMultiStmtOnLine(self: *Parser, from: u32) bool {
        var depth: u32 = 0;
        var has_equal = false;
        var i = from;
        while (i < self.tokens.len) : (i += 1) {
            switch (self.tokens[i].tag()) {
                .left_paren, .left_bracket, .left_brace => depth += 1,
                .right_paren, .right_bracket, .right_brace => {
                    if (depth == 0) return false;
                    depth -= 1;
                },
                .equal, .colon_equal => if (depth == 0) {
                    has_equal = true;
                },
                .new_line, .null => break,
                else => {},
            }
        }
        return has_equal;
    }

    fn parseExprOrAssignStatement(self: *Parser, allow_block: bool) !?*ast.Node {
        const start = self.next_pos;
        var expr = (try self.parseExpr(.{})) orelse {
            return null;
        };

        if (self.peek().tag() == .comma and (allow_block or (self.list_depth == 0 and self.isMultiStmtOnLine(self.next_pos)))) {
            return self.parseMultiStmt(start, expr);
        }

        var is_assign_stmt = false;
        const tag = self.peek().tag();
        const op_start = self.next_pos;
        switch (tag) {
            .colon_equal => {
                // Local decl.
                switch (expr.type()) {
                    .ident => {},
                    else => {
                        return self.reportErrorAtSrc("Expected a variable name in the declaration.", &.{}, expr.pos());
                    },
                }
                return self.parseVarDeclInfer(start, expr);
            },
            .equal => {
                if (expr.type() == .void_lit) {
                    return self.parseVarDeclInfer(start, expr);
                }
                self.advance();
                is_assign_stmt = true;
            },
            .double_left_angle,
            .double_right_angle,
            .double_vert_bar,
            .double_ampersand,
            .plus,
            .tilde,
            .minus,
            .star,
            .slash => {
                // +=, -=, etc.
                self.advance();
                self.advance();
                is_assign_stmt = true;
            },
            else => {},
        }

        if (!is_assign_stmt) {
            if (expr.type() == .ident and (self.peek().tag() == .ident or self.peek().tag() == .error_k)) {
                // `def f(x):`, `import os`, `throw error.X`: two names in a row are never a statement of Cyber.
                const expr_name = self.ast.src[self.tokens[start].pos()..self.tokens[start].data.end];
                if (foreignStmtHint(expr_name)) |hint| {
                    // `from` is a common name: only `from x import y` gets the hint.
                    if (!std.mem.eql(u8, expr_name, "from") or self.findIdentOnLine(self.next_pos, "import")) {
                        return self.reportErrorAtSrc("{}", &.{v(hint)}, self.tokens[start].pos());
                    }
                }
            }
            if (expr.type() == .ident and self.peek().tag() == .ident) {
                // `in_s str = ''` without `var`, or `let x` from another language.
                const expr_name = self.ast.src[self.tokens[start].pos()..self.tokens[start].data.end];
                if (self.findEqualOnLine(self.next_pos) != null or isForeignDeclKeyword(expr_name)) {
                    return self.reportTypedDeclError(start, self.next_pos);
                }
            }
            if (allow_block and self.peek().tag() == .colon) {
                expr = try self.parseLambdaContExpr(expr);
            }
            return self.ast.newNodeErase(.exprStmt, .{
                .child = expr,
            });
        }

        switch (expr.type()) {
            .callExpr,
            .accessExpr,
            .deref,
            .index_expr,
            .ident => {},
            .opt_chain => {
                // `a?.b = 1` would silently assign nothing when `a` is `none`.
                return self.reportErrorAtSrc("Cannot assign through `?.`: there is no place to assign when the option is `none`. Unwrap it with `.?` (`opt.?.x = 1`), which panics on `none`.", &.{}, expr.pos());
            },
            else => {
                return self.reportError("Cannot assign to this expression: {}.", &.{v(expr.type())});
            },
        }

        // Right can be an expr or stmt.
        var right = (try self.parseExpr(.{ .first_expr = true })) orelse {
            return self.reportError("Expected a value to assign.", &.{});
        };

        if (allow_block and self.peek().tag() == .colon) {
            right = try self.parseLambdaContExpr(right);
        }

        if (tag == .equal) {
            return self.ast.newNodeErase(.assign_stmt, .{
                .left = expr,
                .right = right,
            });
        } else {
            return self.ast.newNodeErase(.op_assign_stmt, .{
                .left = expr,
                .right = right,
                .op = toBinExprOp(tag).?,
                .assign_pos = self.tokenPos(op_start),
            });
        }
    }

    fn tokenPos(self: *Parser, idx: u32) u32 {
        return self.tokens[idx].pos();
    }

    fn tokenEnd(self: *Parser, idx: u32) u32 {
        return self.tokens[idx].data.end;
    }

    pub fn newTokenNode(self: *Parser, comptime node_t: ast.NodeType, start: u32) !*ast.Node {
        const token = self.tokens[start];
        return self.ast.newNodeErase(node_t, .{
            .src = self.ast.src_id,
            .pos = token.pos(),
        });
    }

    pub fn newIdentNode(self: *Parser, start: u32) !*ast.Node {
        const token = self.tokens[start];
        const pos = token.pos();
        return self.ast.newNodeErase(.ident, .{
            .src = self.ast.src_id,
            .pos = pos,
            .name = .{
                .ptr = self.ast.src.ptr + pos,
                .len = token.data.end - pos,
            },
        });
    }

    fn newLitNode(self: *Parser, comptime node_t: ast.NodeType, start: u32) !*ast.Literal {
        const token = self.tokens[start];
        const pos = token.pos();
        return self.ast.newLitNode(node_t, pos, token.data.end);
    }

    /// The token at `pos`, or a `.null` token past the end of the list.
    inline fn tokenAt(self: Parser, pos: u32) Token {
        if (pos < self.tokens.len) {
            return self.tokens[pos];
        } else {
            return Token.init(.null, pos, 0);
        }
    }

    /// The token `n` places after the next one, or a `.null` token past the end of the list. With `n` 0 it is the next
    /// token, like `peek`.
    inline fn peekAhead(self: Parser, n: u32) Token {
        if (self.next_pos + n < self.tokens.len) {
            return self.tokens[self.next_pos + n];
        } else {
            return Token.init(.null, self.next_pos, 0);
        }
    }

    inline fn peek(self: Parser) Token {
        if (!self.isAtEnd()) {
            return self.tokens[self.next_pos];
        } else {
            return Token.init(.null, self.end_pos orelse @intCast(self.ast.src.len), 0);
        }
    }

    inline fn advance(self: *Parser) void {
        self.next_pos += 1;
    }

    inline fn isAtEnd(self: Parser) bool {
        return self.tokens.len == self.next_pos;
    }

    inline fn consume(self: *Parser) Token {
        const token = self.tokens[self.next_pos];
        self.next_pos += 1;
        return token;
    }
};

/// Result data is not owned.
pub const ResultView = struct {
    root: ?*ast.Root,
    has_error: bool,

    ast: cy.ast.AstView,

    name: []const u8,
};

/// Whether `node` can name an error set: `E`, `mod.E` or a parenthesized union `(A || B)`.
fn isTypeNameNode(node: *ast.Node) bool {
    return switch (node.type()) {
        .ident => true,
        .accessExpr => isTypeNameNode(node.cast(.accessExpr).left),
        .group => true,
        // `%E!%T`: an error set that a template infers from its argument.
        .infer_param => true,
        else => false,
    };
}

fn toBinExprOp(op: cy.tokenizer.TokenType) ?cy.ast.BinaryExprOp {
    return switch (op) {
        .plus => .plus,
        .minus => .minus,
        .star => .star,
        .tilde => .bitwiseXor,
        .double_star => .pow,
        .slash => .slash,
        .percent => .percent,
        .double_ampersand => .bitwiseAnd,
        .double_vert_bar => .bitwiseOr,
        .double_left_angle => .bitwiseLeftShift,
        .double_right_angle => .bitwiseRightShift,
        .bang_equal => .bang_equal,
        .left_angle => .less,
        .left_angle_equal => .less_equal,
        .right_angle => .greater,
        .right_angle_equal => .greater_equal,
        .equal_equal => .equal_equal,
        .and_k => .and_op,
        .or_k => .or_op,
        else => null,
    };
}

pub fn getBinOpPrecedence(op: cy.ast.BinaryExprOp) u8 {
    switch (op) {
        .pow => return 11,

        .slash, .percent, .star => {
            return 10;
        },

        .minus, .plus => {
            return 9;
        },

        // Below the arithmetic operators, as in Python, C, Rust and Zig: `a << n % 8` is `a << (n % 8)` and
        // `xs << x + 1` appends `x + 1`.
        .bitwiseLeftShift, .bitwiseRightShift => return 8,

        // Below the shifts and above the comparisons, as in Python and Rust: `flags && 1 << bit` is
        // `flags && (1 << bit)` and `a || b && m` is `a || (b && m)`.
        .bitwiseAnd => return 7,

        .bitwiseXor => return 6,

        .bitwiseOr => return 5,

        .greater, .greater_equal, .less, .less_equal, .bang_equal, .equal_equal => {
            return 3;
        },

        .and_op => return 2,

        .or_op => return 1,

        .range, .reverse_range => return 0,

        else => return 0,
    }
}

pub fn logSrcPos(src: []const u8, start: u32, len: u32) void {
    if (start + len > src.len) {
        log.tracev("{s}", .{src[start..]});
    } else {
        log.tracev("{s}", .{src[start .. start + len]});
    }
}

const ParseExprConfig = struct {
    first_expr: bool = false,
    parse_infer_lambda: bool = true,
};

const ParseTermConfig = struct {
    first_expr: bool = false,
    parse_call_expr: bool = true,
    parse_record_expr: bool = true,
    parse_infer_lambda: bool = true,
    /// Stop after the first call: `spawn f(x).await()` is `(spawn f(x)).await()`.
    stop_after_call: bool = false,
    /// The term is a type specifier. `fn(...)` is a function type and never a lambda: `-> ^fn(int) -> int:`.
    type_spec: bool = false,
};

const list_literal_hint = "A list literal uses braces: `{a, b}` or `[]T{a, b}`.";

fn isRecordKeyNodeType(node_t: ast.NodeType) bool {
    switch (node_t) {
        .ident,
        .sq_string_lit,
        .decLit,
        .binLit,
        .octLit,
        .hexLit,
        // `(expr): value` evaluates the key.
        .group => {
            return true;
        },
        else => {
            return false;
        },
    }
}

fn defaultReportFn(p: *cy.Parser, format: []const u8, args: []const cy.fmt.FmtValue, pos: u32) anyerror {
    _ = p;
    _ = format;
    _ = args;
    _ = pos;
    return error.ParseError;
}

/// Whether `tag` starts a `return`, `break` or `continue` statement. Such a statement leaves the code after `?else` or
/// `!else` without a value, so it can follow `?else` or `!else` on the same line without `:` (`?else return none`).
fn isJumpKeyword(tag: cy.tokenizer.TokenType) bool {
    return tag == .return_k or tag == .break_k or tag == .continue_k;
}
