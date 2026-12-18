//! Bytecode generation of the chunks that sema finished: the driver of the code generators. Each function and main
//! block goes through the MIR (`mir_bc`, `docs/decisions/project_mid_ir.md`). A body that the MIR does not cover yet,
//! or every body with `-Dmir=false`, goes through the tree generator (`bc_gen`), which is removed once nothing falls
//! back to it (`docs/specs/2026-12-14-mid-ir-plan.md` 4절, M5). Both write through the emitter (`bc_emit`).

const cy = @import("cyber.zig");
const log = cy.log.scoped(.codegen);
const ir = cy.ir;
const ast = cy.ast;
const v = cy.fmt.v;
const sema_resolve = cy.sema_resolve;
const emit = @import("bc_emit.zig");
const mir_bc = @import("mir_bc.zig");
const bc_gen = @import("bc_gen.zig");

const Chunk = cy.chunk.Chunk;

pub fn genAll(c: *cy.Compiler) !void {
    defer if (cy.UseMir) c.mir_cache.deinit(c.alloc);
    try emit.prepareAll(c);

    for (c.newChunks()) |chunk| {
        log.tracev("Perform codegen for chunk{}: {s}", .{ chunk.id, chunk.srcUri });

        try sema_resolve.pushChunkResolveContext(chunk, null);
        defer sema_resolve.popResolveContext(chunk);

        try genChunk(chunk);
        log.tracev("Done. performChunkCodegen {s}", .{chunk.srcUri});
    }

    try emit.finishAll(c);
}

fn genChunk(c: *Chunk) !void {
    genChunkInner(c) catch |err| {
        if (err != error.CompileError) {
            // Wrap all other errors as a CompileError.
            return c.reportErrorFmt("error.{}", &.{v(err)}, c.curNode);
        } else return err;
    };
}

fn genChunkInner(c: *Chunk) !void {
    bc_gen.beginChunk(c);
    for (c.ir.func_blocks.items) |block| {
        if (block.code == .funcBlock) {
            try genFuncBlock(c, block.cast(.funcBlock), block.node);
        } else {
            try genMainBlock(c, block.cast(.mainBlock), block.node);
        }
    }
    try emit.finishChunk(c, FuncBlockIter{ .blocks = c.ir.func_blocks.items });
}

fn genFuncBlock(c: *Chunk, stmt: *ir.FuncBlock, node: *ast.Node) !void {
    // A function that is only evaluated at compile time.
    if (stmt.skip) return;
    if (cy.UseMir) {
        if (try mir_bc.genFuncBlock(c, stmt, node)) return;
    }
    try bc_gen.genFuncBlock(c, stmt, node);
}

fn genMainBlock(c: *Chunk, stmt: *ir.MainBlock, node: *ast.Node) !void {
    log.tracev("main block:", .{});
    if (cy.UseMir) {
        if (try mir_bc.genMainBlock(c, stmt, node)) return;
    }
    try bc_gen.mainBlock(c, stmt, node);
}

/// The functions of a chunk's tree IR, for `emit.finishChunk`.
const FuncBlockIter = struct {
    blocks: []const *ir.Stmt,
    i: usize = 0,

    pub fn next(self: *FuncBlockIter) ?*cy.Func {
        while (self.i < self.blocks.len) {
            const block = self.blocks[self.i];
            self.i += 1;
            if (block.code == .funcBlock) return block.cast(.funcBlock).func;
        }
        return null;
    }
};
