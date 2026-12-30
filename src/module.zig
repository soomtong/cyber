const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const stdx = @import("stdx");
const t = stdx.testing;
const cy = @import("cyber.zig");
const C = @import("capi.zig");
const sema = cy.sema;
const sema_hint = cy.sema_hint;
const sema_resolve = cy.sema_resolve;
const sema_type = cy.sema_type;
const types = cy.types;
const bt = types.BuiltinTypes;
const ir = cy.ir;
const fmt = cy.fmt;
const v = fmt.v;
const vmc = cy.vmc;
const log = cy.log.scoped(.module);
const ast = cy.ast;

pub const ModFuncKey = cy.hash.KeyU128;

/// A module contains symbols declared in Cyber source code and through the embedded API.
/// Overloaded functions are linked together so that type signatures can be checked sequentially.
pub const Module = struct {
    /// Name to sym.
    symMap: std.StringHashMapUnmanaged(*cy.Sym),

    /// Sym+funcSig to func sym. This is used to check whether an overloaded function is unique.
    /// This should only be populated for a function sym once it's overloaded.
    overloadedFuncMap: std.HashMapUnmanaged(ModFuncKey, *cy.Func, cy.hash.KeyU128Context, 80),

    /// Sym+params-only funcSig to func sym. Overloads must differ in their parameters, not only in the return type (F-21).
    overloadedParamsMap: std.HashMapUnmanaged(ModFuncKey, *cy.Func, cy.hash.KeyU128Context, 80),

    pub fn init() Module {
        return .{
            .symMap = .empty,
            .overloadedFuncMap = .empty,
            .overloadedParamsMap = .empty,
        };
    }

    pub fn deinit(self: *Module, alloc: std.mem.Allocator) void {
        self.symMap.deinit(alloc);
        self.overloadedFuncMap.deinit(alloc);
        self.overloadedParamsMap.deinit(alloc);
    }

    pub fn getFirstFunc(m: *const Module, name: []const u8) ?*cy.Func {
        const sym = m.symMap.get(name) orelse return null;
        return sym.cast(.func).first;
    }

    pub fn getSym(m: *Module, name: []const u8) ?*cy.Sym {
        return m.symMap.get(name);
    }

    fn isFuncUnique(m: *Module, func: *cy.sym.FuncSym, sig: *cy.FuncSig) bool {
        if (func.firstFuncSig == sig) {
            return false;
        }
        if (func.numFuncs == 1) {
            return true;
        }
        
        const key = ModFuncKey.initModFuncKey(func, sig);
        return !m.overloadedFuncMap.contains(key);
    }

    pub fn addSym(m: *Module, alloc: std.mem.Allocator, name: []const u8, sym: *cy.Sym) !void {
        try m.symMap.putNoClobber(alloc, name, sym);
    }

    pub fn updateParentRefs(m: *Module, parent: *cy.Sym) void {
        var iter = m.symMap.valueIterator();
        while (iter.next()) |val_ptr| {
            val_ptr.*.parent = parent;
        }
    }
};

pub fn reportDupSym(c: *cy.Chunk, sym: *cy.Sym, name: []const u8, decl: ?*ast.Node) !void {
    const id = try c.addReportFmt("`{}` has already been declared as a `{}`.", &.{v(name), v(sym.type)}, decl);
    var last = &c.compiler.reports.items[id];
    // A field or a case does not keep its declaration. The report then has no "First declared at".
    if (sym.declNodeOrNull()) |first_decl| {
        last = try c.appendContextTrace(last, "First declared at:", first_decl);
    }
    try c.appendErrorTrace(last);
    return error.CompileError;
}

/// A `persist_main` eval carries the previous main's symbols over as use aliases without a declaration.
/// A new declaration of the same name replaces them, like redefining in a REPL.
fn isCarriedOverSym(sym: *cy.Sym) bool {
    return sym.type == .use_alias and sym.cast(.use_alias).decl == null;
}

pub fn addUniqueSym(c: *cy.Chunk, mod: *Module, name: []const u8, sym: *cy.Sym, decl: ?*ast.Node) !void {
    const res = try mod.symMap.getOrPut(c.alloc, name);
    if (res.found_existing) {
        const existing = res.value_ptr.*;
        if (!isCarriedOverSym(existing)) {
            try reportDupSym(c, existing, name, decl);
        } else if (sym.type == .use_alias) {
            sym.cast(.use_alias).replaced = existing.cast(.use_alias);
        }
    }
    res.value_ptr.* = sym;
}

fn prepareFuncSym(c: *cy.Chunk, parent: *cy.Sym, mod: *Module, name: []const u8, decl: ?*ast.FuncDecl) !*cy.sym.FuncSym {
    const hidden = if (decl) |d| d.hidden else false;
    if (mod.symMap.get(name)) |sym| {
        if (isCarriedOverSym(sym)) {
            _ = mod.symMap.remove(name);
        } else if (sym.type == .func) {
            // Overloads share one func sym, so they share one visibility (F-30).
            if (sym.getMetadata().private != hidden) {
                return c.reportErrorFmt("Overloads of `{}` must have the same visibility.", &.{v(name)}, @ptrCast(decl));
            }
            return sym.cast(.func);
        } else {
            try reportDupSym(c, sym, name, @ptrCast(decl));
        }
    }
    // Create func sym.
    const sym = try c.createFuncSym(parent, name);
    sym.head.getMetadata().private = hidden;
    try mod.addSym(c.alloc, name, @ptrCast(sym));
    return sym;
}

/// Takes out of `mod` what the chunks from `start` on declared in it. The module belongs to a type of an earlier
/// eval of the session. This is called when the compile that declared a method or a member for the type failed or
/// was discarded (`Compiler.dropLateDecls`, F-199). The chunks still own the symbols and the functions.
pub fn dropDeclsFrom(alloc: std.mem.Allocator, mod: *Module, start: u32) void {
    // A removal invalidates the iterator, so the scan starts again after each one.
    scan: while (true) {
        var iter = mod.symMap.iterator();
        while (iter.next()) |e| {
            if (dropSymDeclsFrom(alloc, mod, e.value_ptr.*, start)) {
                mod.symMap.removeByPtr(e.key_ptr);
                continue :scan;
            }
        }
        break;
    }
}

/// With recovery: takes the functions of `sym` that `failed` has out of the module `mod`, and `sym` with them when
/// none is left, so that a body finds the module as if they were not declared. Returns whether `sym` is the symbol
/// of its name in `mod`: a function that is somewhere else cannot be taken out.
pub fn dropFailedFuncs(alloc: std.mem.Allocator, mod: *Module, sym: *cy.sym.FuncSym, failed: *const std.AutoHashMapUnmanaged(*const anyopaque, void)) bool {
    const name = sym.head.name();
    const entry = mod.symMap.getEntry(name) orelse return false;
    if (entry.value_ptr.* != @as(*cy.Sym, @ptrCast(sym))) return false;
    if (dropFuncsOf(alloc, mod, sym, .{ .failed = failed })) {
        mod.symMap.removeByPtr(entry.key_ptr);
    }
    return true;
}

/// Takes the symbol `sym` out of the module `mod`. Returns whether it was the symbol of its name there.
pub fn dropSym(mod: *Module, sym: *cy.Sym) bool {
    const entry = mod.symMap.getEntry(sym.name()) orelse return false;
    if (entry.value_ptr.* != sym) return false;
    mod.symMap.removeByPtr(entry.key_ptr);
    return true;
}

const DropFuncs = union(enum) {
    /// The functions that the chunks from this one on declared.
    from: u32,
    /// The functions in this set.
    failed: *const std.AutoHashMapUnmanaged(*const anyopaque, void),
};

/// Takes out of `sym` what the chunks from `start` on declared. Returns whether nothing of `sym` is left.
fn dropSymDeclsFrom(alloc: std.mem.Allocator, mod: *Module, sym: *cy.Sym, start: u32) bool {
    switch (sym.type) {
        .func => {
            return dropFuncsOf(alloc, mod, sym.cast(.func), .{ .from = start });
        },
        .variant_func => {
            const variant = sym.cast(.variant_func);
            // The first declaration made the symbol, so the others are not older.
            if (declSrc(variant.decl.decl) >= start) return true;
            const rest = variant.rest();
            var keep: usize = 0;
            for (rest.items) |decl| {
                if (declSrc(decl.decl) >= start) {
                    alloc.free(decl.with_cstrs.slice());
                    continue;
                }
                rest.items[keep] = decl;
                keep += 1;
            }
            rest.items.len = keep;
            return false;
        },
        .variant_member => {
            return sym.cast(.variant_member).decl.src() >= start;
        },
        else => {
            const decl = sym.declNodeOrNull() orelse return false;
            return decl.src() >= start;
        },
    }
}

/// Unlinks the functions of `func_sym` that `which` names. Returns whether none is left.
fn dropFuncsOf(alloc: std.mem.Allocator, mod: *Module, func_sym: *cy.sym.FuncSym, which: DropFuncs) bool {
    _ = alloc;
    if (func_sym.numFuncs == 0) return false;
    var kept_first: ?*cy.Func = null;
    var kept_last: ?*cy.Func = null;
    var num_kept: u16 = 0;
    var cur: ?*cy.Func = func_sym.first;
    while (cur) |func| {
        cur = func.next;
        const dropped = switch (which) {
            .from => |start| if (func.decl) |decl| decl.src() >= start else false,
            .failed => |failed| failed.contains(func),
        };
        if (dropped) {
            func.next = null;
            removeOverload(&mod.overloadedFuncMap, func);
            removeOverload(&mod.overloadedParamsMap, func);
            continue;
        }
        if (kept_last) |last| {
            last.next = func;
        } else {
            kept_first = func;
        }
        kept_last = func;
        func.next = null;
        num_kept += 1;
    }
    if (num_kept == func_sym.numFuncs) return false;
    func_sym.numFuncs = num_kept;
    const first = kept_first orelse return true;
    if (func_sym.first != first) {
        func_sym.firstFuncSig = if (first.info.resolved) first.sig else null;
    }
    func_sym.first = first;
    func_sym.last = kept_last.?;
    return false;
}

fn declSrc(decl: *ast.FuncDecl) u32 {
    const node: *ast.Node = @ptrCast(decl);
    return node.src();
}

fn removeOverload(map: *std.HashMapUnmanaged(ModFuncKey, *cy.Func, cy.hash.KeyU128Context, 80), func: *cy.Func) void {
    var iter = map.iterator();
    while (iter.next()) |e| {
        if (e.value_ptr.* == func) {
            map.removeByPtr(e.key_ptr);
            return;
        }
    }
}

pub fn reserveUseAlias(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: ?*ast.Node) !*cy.sym.UseAlias {
    const sym = try c.createUseAlias(parent, name, decl);
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
} 

pub fn reserve_type_const(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: *ast.TypeConstDecl) !*cy.sym.TypeConst {
    const sym = try c.createTypeConst(parent, name, decl.hidden, decl);
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
} 

pub fn reserveTypeAlias(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: *ast.TypeAliasDecl) !*cy.sym.TypeAlias {
    const sym = try c.createTypeAlias(parent, name, decl.hidden, decl);
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
} 

pub fn reserveFuncTemplateSym(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, callable: bool, decl: *ast.TemplateDecl) !*cy.sym.FuncTemplate {
    const sym = try c.createFuncTemplate(parent, name, callable, decl);
    sym.head.getMetadata().private = ast.isHiddenDecl(decl.child_decl);
    const mod = parent.getMod().?;
    try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn reserveTemplate(c: *cy.Chunk, parent: *cy.Sym, name: []const u8,
    kind: cy.sym.TemplateType, decl: *ast.TemplateDecl) !*cy.sym.Template {

    const sym = try c.createTemplate(parent, name, kind, decl);
    sym.head.getMetadata().private = ast.isHiddenDecl(decl.child_decl);
    const mod = parent.getMod().?;
    try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn declareEnumCase(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, type_: *cy.Type,
    val: u32, decl: *ast.EnumMember) !*cy.sym.EnumCase {
    const sym = try c.createEnumCase(parent, name, type_, val);
    const mod = parent.getMod().?;
    try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn declareChoiceCase(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, type_: *cy.Type,
    val: u32, idx: u32, payload_t: *cy.Type, decl: *ast.Node) !*cy.sym.ChoiceCase {
    const sym = try c.createChoiceCase(parent, name, type_, val, idx, payload_t);
    const mod = parent.getMod().?;
    try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn declareUnionCase(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, type_: *cy.Type,
    idx: u32, payload_t: *cy.Type, decl: *ast.Node) !*cy.sym.UnionCase {
    const sym = try c.createUnionCase(parent, name, type_, idx, payload_t);
    const mod = parent.getMod().?;
    try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn reserveExternVar(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: ?*ast.GlobalDecl) !*cy.sym.ExternVar {
    const sym = try c.createExternVar(parent, name, decl);
    sym.head.getMetadata().private = if (decl) |d| d.hidden else false;
    const mod = parent.getMod().?;
    try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn reserveHostVar(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: ?*ast.GlobalDecl) !*cy.sym.HostVar {
    const sym = try c.createHostVar(parent, name, decl);
    sym.head.getMetadata().private = if (decl) |d| d.hidden else false;
    const mod = parent.getMod().?;
    try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn resolveHostVar(c: *cy.Chunk, sym: *cy.sym.HostVar, var_t: *cy.Type, val: *anyopaque) !void {
    _ = c;
    sym.type = var_t;
    sym.val = val;
} 

pub fn reserveConst(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: ?*ast.ConstDecl) !*cy.sym.Const {
    const sym = try c.createConst(parent, name, decl);
    sym.head.getMetadata().private = if (decl) |d| d.hidden else false;
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn reserveUserVar(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: ?*ast.GlobalDecl) !*cy.sym.UserVar {
    const sym = try c.createUserVar(parent, name, decl);
    sym.head.getMetadata().private = if (decl) |d| d.hidden else false;
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn resolveUserVarType(c: *cy.Chunk, sym: *cy.sym.UserVar, type_: *cy.Type) void {
    _ = c;
    sym.type = type_;
}

pub fn declareField(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, idx: usize, type_: *cy.Type, decl: ?*ast.Node) !*cy.sym.Field {
    const sym = try c.createField(parent, name, idx, type_);
    if (decl) |d| {
        if (d.type() == .struct_field) {
            sym.head.getMetadata().private = d.cast(.struct_field).hidden;
        }
    }
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), decl);
    return sym;
}

pub fn reserveTypeSym(c: *cy.Chunk, parent: *cy.Sym, name: []const u8, type_: *cy.Type, decl: ?*ast.Node) !*cy.sym.TypeSym {
    const sym = try c.createTypeSym(parent, name, type_, decl);
    sym.head.getMetadata().private = if (decl) |d| ast.isHiddenDecl(d) else false;
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn addUserLambda(c: *cy.Chunk, parent: *cy.Sym, decl: *ast.Node) !*cy.Func {
    const config = cy.sym.FuncConfig{
        .is_method = false,
        .extern_ = false,
    };
    const func = try c.createFunc(.userLambda, parent, config, decl);
    try c.appendFunc(func);
    return func;
}

/// Resolves the signature of a lambda. A lambda cannot return a borrow (`&T`, `?&T`, `!&T`, a borrow container): a
/// call of a function value does not tie its result to an argument, and a lambda has no `scope` parameter that its
/// body is checked against. Only a named function with a `scope` parameter and a `scope` return type can return a
/// borrow.
pub fn resolveUserLambda(c: *cy.Chunk, func: *cy.Func, sig: *cy.FuncSig) !void {
    if (sig.ret.info.borrow_only) {
        const decl = func.decl.?;
        const ret_n: ?*ast.Node = switch (decl.type()) {
            .lambda_expr => decl.cast(.lambda_expr).ret,
            .lambda_multi => decl.cast(.lambda_multi).ret,
            else => null,
        };
        const what: []const u8 = if (sig.ret.kind() == .borrow) "a borrow" else "a borrow container";
        const name = try c.sema.allocTypeName(sig.ret);
        defer c.alloc.free(name);
        return c.reportErrorFmt("A lambda cannot return {} (`{}`). Declare a named function with a `scope` parameter and a `scope` return type.", &.{v(what), v(name)}, ret_n orelse decl);
    }
    func.sig = sig;
    func.info.resolved = true;
}

pub fn reserveVariantMember(
    c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: *ast.Node,
) !*cy.sym.VariantMember {
    const sym = try c.createVariantMember(parent, name, @ptrCast(decl));
    sym.head.getMetadata().private = ast.isHiddenDecl(decl);
    const mod = parent.getMod().?;
    _ = try addUniqueSym(c, mod, name, @ptrCast(sym), @ptrCast(decl));
    return sym;
}

pub fn reserveVariantFunc(
    c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: *ast.FuncDecl,
) !*cy.sym.VariantFunc {
    // const sym = try c.createVariantMember(parent, name, @ptrCast(decl));
    const mod = parent.getMod().?;
    if (mod.symMap.get(name)) |sym| {
        if (sym.type == .variant_func) {
            const sym_ = sym.cast(.variant_func);
            if (sym.getMetadata().private != decl.hidden) {
                return c.reportErrorFmt("Overloads of `{}` must have the same visibility.", &.{v(name)}, @ptrCast(decl));
            }
            try sym_.rest().append(c.alloc, .{
                .decl = decl,
                .with_cstrs = .{ .ptr = undefined, .len = 0 },
                .resolved = false,
            });
            if (declSrc(sym_.decl.decl) != declSrc(decl)) {
                // An earlier eval of the session declared the method. An instance can have expanded it.
                try c.compiler.noteLateVariant(sym_);
            }
            return sym_;
        } else {
            try reportDupSym(c, sym, name, @ptrCast(decl));
            unreachable;
        }
    } else {
        const sym = try c.createVariantFunc(parent, name, decl);
        sym.head.getMetadata().private = decl.hidden;
        try mod.addSym(c.alloc, name, @ptrCast(sym));
        return sym;
    }
}

pub fn resolveHostFunc(c: *cy.Chunk, func: *cy.Func, sig: *sema.FuncSig, func_ptr: cy.ZHostFn, eval_ptr: ?cy.ZConstEvalFn) !void {
    func.type = .hostFunc;
    try resolveFunc(c, func, sig);
    func.data = .{ .hostFunc = .{
        .ptr = func_ptr,
        .eval = eval_ptr,
    }};
}

pub fn resolveHostBuiltinFunc(c: *cy.Chunk, func: *cy.Func, sig: *sema.FuncSig, func_ptr: cy.ZBuiltinFn, eval_ptr: ?cy.ZBuiltinEvalFn) !void {
    func.type = .host_builtin;
    try resolveFunc(c, func, sig);
    func.data = .{ .host_builtin = .{
        .ptr = func_ptr,
        .eval = eval_ptr,
    }};
}

pub fn resolveHostConstEvalFunc(c: *cy.Chunk, func: *cy.Func, sig: *cy.FuncSig, func_ptr: cy.ZConstEvalFn) !void {
    func.type = .host_const_eval;
    func.info.const_eval_only = true;
    try resolveFunc(c, func, sig);
    func.data = .{ .host_const_eval = .{ .ptr = func_ptr }};
}

pub fn reserveTraitFunc(
    c: *cy.Chunk, parent: *cy.Sym, name: []const u8, node: *ast.FuncDecl, vtable_idx: usize,
) !*cy.Func {
    const mod = parent.getMod().?;
    const sym = try prepareFuncSym(c, parent, mod, name, node);
    const config = cy.sym.FuncConfig{
        .is_method = true,
        .extern_ = false,
    };
    const func = try c.createFunc(.trait, @ptrCast(sym), config, @ptrCast(node));
    func.data = .{
        .trait = .{
            .vtable_idx = @intCast(vtable_idx),
        },
    };
    sym.addFunc(func);
    return func;
}

/// Reserves the method that the type `parent` gets from the default method `decl` of `trait_t`.
/// The caller resolves its signature.
pub fn reserveDefaultMethod(
    c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: *ast.FuncDecl, trait_t: *cy.types.GenericTrait,
) !*cy.Func {
    const mod = parent.getMod().?;
    const sym = try prepareFuncSym(c, parent, mod, name, decl);
    const config = cy.sym.FuncConfig{
        .is_method = true,
        .extern_ = false,
    };
    const func = try c.createFunc(.userFunc, @ptrCast(sym), config, @ptrCast(decl));
    func.default_trait = trait_t;
    try c.funcs.append(c.alloc, func);
    sym.addFunc(func);
    return func;
}

pub fn reserveFunc(
    c: *cy.Chunk, parent: *cy.Sym, name: []const u8, decl: *ast.FuncDecl,
) !?*cy.Func {
    const mod = parent.getMod().?;

    var extern_ = false;
    for (decl.attrs.slice()) |attr| {
        if (attr.type == .extern_) {
            extern_ = true;
        } else if (attr.type == .cond) {
            // The condition of a template member can name the template parameters of the instance.
            const in_instance = parent.instance() != null;
            if (in_instance) {
                try sema_resolve.pushSymResolveContext(c, parent, attr.value.?);
            }
            defer if (in_instance) sema_resolve.popResolveContext(c);
            const res = try cy.cte.evalCheck(c, attr.value.?, c.sema.bool_t);
            if (!res.value.asBool()) {
                // Skip.
                return null;
            }
        }
    }

    // This comes after the `#[cond]` check: a skipped declaration must not leave a function symbol without a function.
    const sym = try prepareFuncSym(c, parent, mod, name, decl);

    const config = cy.sym.FuncConfig{
        .is_method = decl.sig_t == .method,
        .extern_ = extern_,
    };
    if (config.is_method) {
        if (parent.type == .template) {
            return c.reportErrorFmt("A method of a template must be declared for its instance `{}[]`.", &.{v(parent.name())}, @ptrCast(decl));
        }
    }
    const func = try c.createFunc(.unresolved, @ptrCast(sym), config, @ptrCast(decl));
    func.data = .{ .unresolved = {} };
    try c.funcs.append(c.alloc, func);
    sym.addFunc(func);
    return func;
}

pub fn reserveUserFunc(
    c: *cy.Chunk, parent: *cy.Sym, name: []const u8, config: cy.sym.FuncConfig, node: *ast.FuncDecl,
) !*cy.Func {
    const mod = parent.getMod().?;
    const sym = try prepareFuncSym(c, parent, mod, name, node);
    const func = try c.createFunc(.userFunc, @ptrCast(sym), config, @ptrCast(node));
    func.data = .{.userFunc = .{.loc = undefined}};
    try c.funcs.append(c.alloc, func);
    sym.addFunc(func);
    return func;
}

pub fn appendFunc(c: *cy.Chunk, func: *cy.Func) !void {
    try c.funcs.append(c.alloc, func);
}

pub fn resolveUserFunc(c: *cy.Chunk, func: *cy.Func, sig: *cy.FuncSig) !void {
    try checkFreeOperatorFunc(c, func, sig);
    if (!func.info.const_eval_only) {
        for (sig.params()) |param| {
            if (param.get_type().info.ct) {
                func.info.const_eval_only = true;
                break;
            }
        }
    }
    try resolveFunc(c, func, sig);
}

const free_ops = [_][]const u8{ "+", "-", "*", "/", "%", "**", "&&", "||", "~", "<<", ">>" };
const compare_ops = [_][]const u8{ "<", "<=", ">", ">=" };

/// Checks the declaration of a module-level operator function. `` fn `*`(a A, b B) `` is found by `a * b` only through
/// the module that declares `A` or `B` (`sema_expr.semaFreeOp`). Anywhere else the function would never be called, so
/// it is an error: one module cannot add an operator to two types that it does not own. Comparison operators are only
/// methods of the left type.
fn checkFreeOperatorFunc(c: *cy.Chunk, func: *cy.Func, sig: *cy.FuncSig) !void {
    if (func.decl == null) return;
    if (func.isMethod()) return checkCompareMethod(c, func, sig);
    const parent = func.parent.parent orelse return;
    if (parent.type != .chunk) return;
    const name = func.name();
    for (compare_ops) |op| {
        if (std.mem.eql(u8, name, op)) {
            return c.reportErrorFmt("Declare `{}` as a method of the left operand type. A comparison operator is not looked up in the module of its operands.", &.{v(name)}, func.decl);
        }
    }
    for (free_ops) |op| {
        if (std.mem.eql(u8, name, op)) break;
    } else return;
    if (sig.params_len != 2) {
        return c.reportErrorFmt("A module-level operator function takes two parameters, the left and the right operand.", &.{}, func.decl);
    }
    for (sig.params()) |param| {
        var param_t = param.get_type();
        switch (param_t.kind()) {
            .borrow => param_t = param_t.cast(.borrow).child_t,
            .ex_borrow => param_t = param_t.cast(.ex_borrow).child_t,
            else => {},
        }
        // An infer parameter (`s %T`) stands for a type that is not known here.
        if (param_t.id() == bt.Infer or param_t.id() == bt.Dependent) return;
        if (param_t.kind() == .null) continue;
        if (param_t.sym().head.getRootChunk() == c) return;
    }
    return c.reportErrorFmt("The operator function `{}` must take a type declared in this module, so that `a {} b` can find it from the type of `a` or `b`.", &.{v(name), v(name)}, func.decl);
}

/// Checks that a comparison method of a type that cannot be copied borrows both operands
/// (`` fn (&R) `<`(o &R) -> bool ``). By value, `a < b` would move `a` and `b` away, and `sort()` could not compare the
/// elements that it borrows. Also checks the form of a `!=` method.
fn checkCompareMethod(c: *cy.Chunk, func: *cy.Func, sig: *cy.FuncSig) !void {
    // A trait method is checked where a type implements it. Its `Self` is the trait, and resolving the trait again
    // from its own method would not end.
    if (func.type == .trait) return;
    const name = func.name();
    const ne = std.mem.eql(u8, name, "!=");
    if (ne) {
        if (sig.params_len != 2) {
            return c.reportError("`!=` takes the right operand: `fn (&T) `!=`(o &T) -> []bool`.", func.decl);
        }
        // `a != b` is the negation of `a == b`. A `!=` that returns `bool` could disagree with `==`, so only a type
        // whose `==` returns another type (an element-wise mask) declares it.
        if (sig.ret.id() == bt.Bool) {
            return c.reportError("`!=` is the negation of `==` when `==` returns `bool`. Declare `!=` only for an `==` that returns another type.", func.decl);
        }
    }
    if (sig.params_len != 2) return;
    if (!ne) {
        for (compare_ops) |op| {
            if (std.mem.eql(u8, name, op)) break;
        } else return;
    }
    for (sig.params()) |param| {
        const param_t = param.get_type();
        if (param_t.kind() == .null or param_t.id() == bt.Infer or param_t.id() == bt.Dependent) continue;
        try sema_type.ensure_resolved_type(c, param_t, func.decl.?);
        if (!param_t.info.no_copy or param_t.info.borrow_only) continue;
        const type_name = try c.sema.allocTypeName(param_t);
        defer c.alloc.free(type_name);
        const ret_name = try c.sema.allocTypeName(sig.ret);
        defer c.alloc.free(ret_name);
        return c.reportErrorFmt("The comparison operator `{}` must borrow its operands, since `{}` cannot be copied: `fn (&{}) `{}`(o &{}) -> {}`.", &.{
            v(name), v(type_name), v(type_name), v(name), v(type_name), v(ret_name),
        }, func.decl);
    }
}

pub fn resolveFunc(c: *cy.Chunk, func: *cy.Func, sig: *cy.FuncSig) !void {
    if (func.instance == null and func.type == .generic and hasInferParamType(c, sig)) {
        // The signature has the same placeholder for every parameter type with an infer parameter, so `x ?%T` and
        // `x []%T` have the same `FuncSig`. Two such overloads are the same only when their parameters are
        // declared the same way.
        const sym = func.parent.cast(.func);
        try checkTemplateOverloadUnique(c, sym, func, sig);
        if (sym.first == func) {
            sym.firstFuncSig = sig;
        }
        resolveFuncInfo(c, func, sig);
        return;
    }
    if (func.instance == null) {
        const sym = func.parent.cast(.func);
        const mod = sym.head.parent.?.getMod().?;
        if (!mod.isFuncUnique(sym, sig)) {
            return c.reportErrorFmt("`{}` has already been declared with the same function signature.", &.{v(func.name())}, @ptrCast(func.decl));
        }
        if (sym.first == func) {
            sym.firstFuncSig = sig;
        }
        if (sym.numFuncs > 1) {
            // A function that was resolved as the only one of its name is in neither map, so the first one is added
            // here. A later eval of a session can declare an overload of a method of an earlier eval (F-199).
            if (sym.first != func) {
                if (sym.firstFuncSig) |first_sig| {
                    const first_res = try mod.overloadedFuncMap.getOrPut(c.alloc, ModFuncKey.initModFuncKey(sym, first_sig));
                    if (!first_res.found_existing) first_res.value_ptr.* = sym.first;
                    const first_params = try c.sema.ensureFuncSig2(first_sig.params(), c.sema.void_t, first_sig.extern_, if (first_sig.scope_param_idx == cy.NullU8) null else first_sig.scope_param_idx);
                    const first_params_res = try mod.overloadedParamsMap.getOrPut(c.alloc, ModFuncKey.initModFuncKey(sym, first_params));
                    if (!first_params_res.found_existing) first_params_res.value_ptr.* = sym.first;
                }
            }
            const key = ModFuncKey.initModFuncKey(sym, sig);
            try mod.overloadedFuncMap.putNoClobber(c.alloc, key, func);

            // Overloads that differ only in the return type cannot be told apart at a call site.
            const params_sig = try c.sema.ensureFuncSig2(sig.params(), c.sema.void_t, sig.extern_, if (sig.scope_param_idx == cy.NullU8) null else sig.scope_param_idx);
            const params_key = ModFuncKey.initModFuncKey(sym, params_sig);
            const params_res = try mod.overloadedParamsMap.getOrPut(c.alloc, params_key);
            if (params_res.found_existing) {
                return c.reportErrorFmt("`{}` has already been declared with the same parameters. Overloads must differ in their parameter types, not only in the return type.", &.{v(func.name())}, @ptrCast(func.decl));
            }
            params_res.value_ptr.* = func;
        }
    }
    resolveFuncInfo(c, func, sig);
}

fn hasInferParamType(c: *cy.Chunk, sig: *cy.FuncSig) bool {
    for (sig.params()) |param| {
        const param_t = param.get_type();
        if (param_t == c.sema.infer_t or param_t == c.sema.dependent_t) return true;
    }
    return false;
}

/// Reports `func` when an earlier template overload with the same placeholder signature declares the same
/// parameter types. The parameter types are compared by their source without spaces, with each infer parameter
/// named by its order: `fn f(x []%T)` and `fn f(y []%U)` are the same, `fn f(x ?%T)` and `fn f(x []%T)` are not.
fn checkTemplateOverloadUnique(c: *cy.Chunk, sym: *cy.sym.FuncSym, func: *cy.Func, sig: *cy.FuncSig) !void {
    var key: std.ArrayListUnmanaged(u8) = .empty;
    defer key.deinit(c.alloc);
    try templateParamsKey(c, func, &key);
    var other_key: std.ArrayListUnmanaged(u8) = .empty;
    defer other_key.deinit(c.alloc);
    var cur: ?*cy.Func = sym.first;
    while (cur) |other| : (cur = other.next) {
        if (other == func) break;
        if (!other.info.resolved or other.type != .generic or other.sig != sig) continue;
        other_key.clearRetainingCapacity();
        try templateParamsKey(c, other, &other_key);
        if (std.mem.eql(u8, key.items, other_key.items)) {
            return c.reportErrorFmt("`{}` has already been declared with the same function signature.", &.{v(func.name())}, @ptrCast(func.decl));
        }
    }
}

fn templateParamsKey(c: *cy.Chunk, func: *cy.Func, out: *std.ArrayListUnmanaged(u8)) !void {
    const decl = func.decl.?.cast(.funcDecl);
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer names.deinit(c.alloc);
    var buf: [24]u8 = undefined;
    for (decl.params.slice()) |param| {
        const type_n = param.type orelse {
            try out.appendSlice(c.alloc, "_,");
            continue;
        };
        const src = c.nodeString(type_n);
        var i: usize = 0;
        while (i < src.len) {
            const ch = src[i];
            if (std.ascii.isAlphabetic(ch) or ch == '_') {
                var end = i + 1;
                while (end < src.len and (std.ascii.isAlphanumeric(src[end]) or src[end] == '_')) end += 1;
                const name = src[i..end];
                const declares = i > 0 and src[i - 1] == '%';
                var idx: ?usize = null;
                for (names.items, 0..) |n, ni| {
                    if (std.mem.eql(u8, n, name)) idx = ni;
                }
                if (declares and idx == null) {
                    try names.append(c.alloc, name);
                    idx = names.items.len - 1;
                }
                if (idx) |ni| {
                    try out.appendSlice(c.alloc, try std.fmt.bufPrint(&buf, "#{}", .{ni}));
                } else {
                    try out.appendSlice(c.alloc, name);
                }
                i = end;
                continue;
            }
            if (!std.ascii.isWhitespace(ch)) {
                try out.append(c.alloc, ch);
            }
            i += 1;
        }
        try out.append(c.alloc, ',');
    }
}

pub fn resolveFuncInfo(c: *cy.Chunk, func: *cy.Func, sig: *cy.FuncSig) void {
    _ = c;
    func.sig = sig;
    func.info.resolved = true;
}

pub fn get_pub_resolved_chunk_sym(c: *cy.Chunk, chunk: *cy.sym.Chunk, name: []const u8, node: *ast.Node) anyerror!?*cy.Sym {
    const mod = chunk.getMod();
    const sym = mod.getSym(name) orelse return null;
    if (!is_sym_visible(c, sym, node)) {
        // A `-` symbol of a fallback module (core) is not reachable from a script by its bare name (F-30).
        return null;
    }
    switch (sym.type) {
        .module_alias => {
            {
                // TODO: check visibility.
                return null;
            }
            return sym.cast(.module_alias).sym;
        },
        .use_alias => {
            const alias = sym.cast(.use_alias);
            {
                // TODO: check visibility.
                return null;
            }
            if (!alias.resolved) {
                try sema_resolve.resolveUseAlias(c, alias);
            }
            return alias.sym;
        },
        .type_alias => {
            const alias = sym.cast(.type_alias);
            if (!alias.resolved) {
                try sema_type.resolve_type_alias(c, alias);
            }
            return &alias.sym.head;
        },
        else => {
            return sym;
        }
    }
}

/// The chunk that an access is written in. `c` can be a different chunk: a core template body expanded for a
/// user type is resolved under the user chunk, and a field default is evaluated under the chunk that writes the
/// initializer. Generated nodes without a source fall back to `c`.
pub fn access_chunk(c: *cy.Chunk, node: *ast.Node) *cy.Chunk {
    const src = node.src();
    if (src == cy.NullId) {
        return c;
    }
    return c.compiler.chunks.items[src];
}

/// Whether two chunks are one module. A `persist_main` session creates a new main chunk for every eval. These chunks
/// are one module (F-30), whether they have the same uri or not (`Chunk.session_main`, F-202).
pub fn sameModule(a: *cy.Chunk, b: *cy.Chunk) bool {
    if (a == b) return true;
    if (a.session_main and b.session_main) return true;
    return std.mem.eql(u8, a.srcUri, b.srcUri);
}

/// Whether the code at `node` can access `sym`. A `-` symbol is visible only to the module that declares it
/// (`sameModule`).
pub fn is_sym_visible(c: *cy.Chunk, sym: *cy.Sym, node: *ast.Node) bool {
    if (!sym.getMetadata().private or c.compiler_lookup) {
        return true;
    }
    // A `use` alias is always private so that `use *` does not re-export it, but the qualified path through it
    // (`libc.macos.Stat`) stays open as before.
    if (sym.type == .use_alias or sym.type == .module_alias) {
        return true;
    }
    const owner = sym.getRootChunk();
    const from = access_chunk(c, node);
    return sameModule(owner, from);
}

/// Reports an access to a `-` symbol from another module. Aliases are checked as themselves, not as their target,
/// so `use *` aliases and `persist_main` aliases of private symbols pass (they belong to the importing chunk).
pub fn check_sym_visible(c: *cy.Chunk, sym: *cy.Sym, node: *ast.Node) !void {
    if (is_sym_visible(c, sym, node)) {
        return;
    }
    const kind: []const u8 = if (sym.type == .field) "field" else "symbol";
    const parent_name = try cy.sym.formatSymName(c.sema, &cy.tempBuf, sym.parent.?, .{ .from = c });
    return c.reportErrorFmt("Cannot access the private {} `{}` in `{}`. A symbol declared with `-` is only visible to the module that declares it.", &.{v(kind), v(sym.name()), v(parent_name)}, node);
}

/// Note that resolved refers to a resolved symbol path and not the underlying symbol content.
/// `getResolvedSym` for a private symbol of a builtin module that the compiler calls itself: the `@lit_` functions of a
/// list, which move the elements of a literal (`sema_init`). A program that called them would move elements that it
/// keeps (N-251).
pub fn getCompilerSym(c: *cy.Chunk, modSym: *cy.Sym, name: []const u8, node: *ast.Node) anyerror!?*cy.Sym {
    const saved = c.compiler_lookup;
    c.compiler_lookup = true;
    defer c.compiler_lookup = saved;
    return getResolvedSym(c, modSym, name, node);
}

pub fn getResolvedSym(c: *cy.Chunk, modSym: *cy.Sym, name: []const u8, node: *ast.Node) anyerror!?*cy.Sym {
    const res = try getResolvedSym2(c, modSym, name, node);
    if (c.compiler.record_refs) {
        if (res) |sym| cy.refs.recordSym(c, node, name, sym);
    }
    return res;
}

fn getResolvedSym2(c: *cy.Chunk, mod_sym: *cy.Sym, name: []const u8, node: *ast.Node) anyerror!?*cy.Sym {
    var modSym = mod_sym;
    if (modSym.type == .type_const) {
        // `Al.f()` for `type Al const: return Foo` is `Foo.f()`, at runtime and at compile time.
        const type_const = modSym.cast(.type_const);
        try sema_type.resolve_type_const2(c, type_const, node);
        modSym = @ptrCast(type_const.type.sym());
    }
    const mod = modSym.getMod() orelse {
        return null;
    };
    if (mod.getSym(name)) |sym| {
        try check_sym_visible(c, sym, node);
        if (sym.type == .func and c.compiler.late_overloads) {
            // A later eval of the session declared an overload for the template of this instance (F-199).
            if (modSym.instance()) |variant| {
                try expandLateOverloads(c, modSym, mod, variant, sym.cast(.func), node);
            }
        }
        switch (sym.type) {
            .module_alias => {
                return sym.cast(.module_alias).sym;
            },
            .use_alias => {
                const alias = sym.cast(.use_alias);
                if (!alias.resolved) {
                    try sema_resolve.resolveUseAlias(c, alias);
                }
                return alias.sym;
            },
            .type_alias => {
                const alias = sym.cast(.type_alias);
                if (!alias.resolved) {
                    try sema_type.resolve_type_alias(c, alias);
                }
                return &alias.sym.head;
            },
            else => {
                return sym;
            }
        }
    }

    // Lazily load instance sym.
    if (modSym.instance()) |variant| {
        if (variant.getSymTemplate().getMod().getSym(name)) |sym| {
            if (sym.type == .variant_func) {
                const func_sym = sym.cast(.variant_func);
                try expandVariantFuncs(c, modSym, mod, variant, func_sym, 0, node);
                const res = mod.getSym(name) orelse return null;
                try check_sym_visible(c, res, node);
                return res;
            } else if (sym.type == .variant_member) {
                const member = sym.cast(.variant_member);
                try check_sym_visible(c, sym, node);
                if (member.decl.type() == .const_decl) {
                    return sema_resolve.reserveConst(c, modSym, sym.name(), member.decl.cast(.const_decl));
                } else if (member.decl.type() == .template) {
                    const template = member.decl.cast(.template);
                    if (template.child_decl.type() == .funcDecl) {
                        return @ptrCast(try sema_resolve.reserveFuncTemplateSym(c, modSym, sym.name(), template));
                    } else {
                        @panic("TODO");
                    }
                } else {
                    @panic("TODO");
                }
            }
        }
    }

    // An enum type has the functions of `EnumFns[E]` in core that it does not declare itself: `E.cases()`.
    if (modSym.getStaticType()) |type_| {
        if (type_.kind() == .enum_t and c.sema.enum_fns_tmpl.getMod().getSym(name) != null) {
            const fns = try cy.template.expand_template(c, c.sema.enum_fns_tmpl, &.{c.sema.type_t}, &.{cy.Value.initType(type_)});
            return getResolvedSym2(c, fns, name, node);
        }
    }

    return null;
}

/// Reserves and resolves the functions of the instance `modSym` from the declarations of the template method
/// `variant_sym`, starting with declaration `from` (0 is the first one, `i` is `rest()[i - 1]`).
fn expandVariantFuncs(
    c: *cy.Chunk, modSym: *cy.Sym, mod: *Module, variant: *cy.Instance, variant_sym: *cy.sym.VariantFunc, from: usize, node: *ast.Node,
) !void {
    const name = variant_sym.head.name();
    // The functions are reserved in the module of the instance before their signatures are resolved.
    // If one fails, the name is taken out again, and the next lookup fails here once more with its report.
    // Otherwise that lookup would find a function without a signature and crash, in a session that compiles
    // again or, with error recovery, in the next body that calls the function.
    var resolved = false;
    defer if (!resolved) {
        _ = mod.symMap.remove(name);
    };
    const num_decls = 1 + variant_sym.rest().items.len;
    var i = from;
    while (i < num_decls) : (i += 1) {
        const decl = if (i == 0) &variant_sym.decl else &variant_sym.rest().items[i - 1];
        try sema_resolve.ensure_resolved_instance_func_decl(c, decl);
        if (decl.with_cstrs.len > 0) {
            try sema_resolve.check_instance_func_cstr(c, variant, decl, node);
        }
        // An overload that is skipped by `#[cond]` does not hide the overloads that follow it.
        const func = (try c.reserveFunc(modSym, name, decl.decl)) orelse continue;
        try sema_resolve.ensure_resolved_func(c, func, true, node);
    }
    resolved = true;
    if (mod.getSym(name)) |res| {
        if (res.type == .func) res.cast(.func).variant_decls = @intCast(num_decls);
    }
}

/// Adds to `func_sym`, a method of the instance `modSym`, the overloads that the template got since the instance
/// expanded the method.
fn expandLateOverloads(
    c: *cy.Chunk, modSym: *cy.Sym, mod: *Module, variant: *cy.Instance, func_sym: *cy.sym.FuncSym, node: *ast.Node,
) !void {
    // Not expanded from a template method.
    if (func_sym.variant_decls == 0) return;
    const template_sym = variant.getSymTemplate().getMod().getSym(func_sym.head.name()) orelse return;
    if (template_sym.type != .variant_func) return;
    const variant_sym = template_sym.cast(.variant_func);
    if (func_sym.variant_decls >= 1 + variant_sym.rest().items.len) return;
    try expandVariantFuncs(c, modSym, mod, variant, variant_sym, func_sym.variant_decls, node);
}

/// Adds the overloads of the template method `variant_sym` that a later eval of the session declared to the instances
/// of `template` that expanded the method before (`Compiler.expandLateVariants`). A duplicate is then an error of the
/// eval that declares it.
pub fn expandLateOverloadsOf(c: *cy.Chunk, template: *cy.sym.Template, variant_sym: *cy.sym.VariantFunc, node: *ast.Node) !void {
    const name = variant_sym.head.name();
    // An expansion can add an instance.
    var i: usize = 0;
    while (i < template.instances.items.len) : (i += 1) {
        const inst = template.instances.items[i];
        if (inst.failed or inst.type != .sym) continue;
        const inst_sym = inst.data.sym.sym;
        const mod = inst_sym.getMod() orelse continue;
        const sym = mod.getSym(name) orelse continue;
        if (sym.type != .func) continue;
        try expandLateOverloads(c, inst_sym, mod, inst, sym.cast(.func), node);
    }
}

/// Lowers `FuncSym.variant_decls` of the methods of an instance to the number of declarations that the template still
/// has. Called after `dropDeclsFrom` on the module of the instance, when the template lost the overloads from `start`
/// on.
pub fn clampVariantDecls(inst_mod: *Module, template_mod: *Module) void {
    var iter = inst_mod.symMap.iterator();
    while (iter.next()) |e| {
        const sym = e.value_ptr.*;
        if (sym.type != .func) continue;
        const func_sym = sym.cast(.func);
        if (func_sym.variant_decls == 0) continue;
        const template_sym = template_mod.getSym(e.key_ptr.*) orelse continue;
        if (template_sym.type != .variant_func) continue;
        const num_decls = 1 + template_sym.cast(.variant_func).rest().items.len;
        if (func_sym.variant_decls > num_decls) func_sym.variant_decls = @intCast(num_decls);
    }
}

pub fn getResolvedSymOrFail(c: *cy.Chunk, modSym: *cy.Sym, name: []const u8, node: *ast.Node) !*cy.Sym {
    return (try c.getResolvedSym(modSym, name, node)) orelse {
        if (modSym.getMod() == null) {
            const mod_name = try cy.sym.formatSymName(c.sema, &cy.tempBuf, modSym, .{ .from = c });
            return c.reportErrorFmt("Cannot access `{}` from `{}`, which is not a module.", &.{v(name), v(mod_name)}, node);
        } else {
            const mod_name = try cy.sym.formatSymName(c.sema, &cy.tempBuf, modSym.resolved(), .{ .from = c });
            const hint = try sema_hint.suggestModuleSym(c, modSym, name, node);
            return c.reportErrorFix("Cannot find the symbol `{}` in `{}`.{}", &.{v(name), v(mod_name), v(hint)}, node, sema_hint.suggestedFix(c, name, node));
        }
    };
}

/// Assumes resolved symbol.
pub fn checkResolvedSymIsDistinct(c: *cy.Chunk, sym: *cy.Sym, node: *ast.Node) !void {
    if (sym.isDistinctAssumeResolved()) {
        return;
    }
    // More than one func for sym.
    return c.reportErrorFmt("The symbol `{}` is ambiguous. There are several functions with this name.", &.{v(sym.name())}, node);
}

pub fn accessResolvedSym(c: *cy.Chunk, rec_t: *cy.Type, name: []const u8, node: *ast.Node) !?*cy.Sym {
    if (try c.getResolvedSym(@ptrCast(rec_t.sym()), name, node)) |sym| {
        return sym;
    }
    if (try getRefLikeChildSym(c, rec_t, name, node)) |sym| {
        return sym;
    }
    if (cy.types.errSetOf(rec_t) != null) {
        // A value of an error set is an `error`: `err.sym()`.
        return c.getResolvedSym(@ptrCast(c.sema.error_t.sym()), name, node);
    }
    return null;
}

pub fn accessResolvedSymOrFail(c: *cy.Chunk, rec_t: *cy.Type, name: []const u8, node: *ast.Node) !*cy.Sym {
    return (try c.accessResolvedSym(rec_t, name, node)) orelse {
        const type_name = try c.sema.allocTypeName(rec_t);
        defer c.alloc.free(type_name);
        const hint = try cy.sema_hint.suggestMember(c, rec_t, name, node);
        return c.reportErrorFix("Cannot find the symbol `{}` for `{}`.{}", &.{v(name), v(type_name), v(hint)}, node, cy.sema_hint.suggestedFix(c, name, node));
    };
}

pub fn getRefLikeChildSym(c: *cy.Chunk, type_: *cy.Type, name_: []const u8, node: *ast.Node) !?*cy.Sym {
    if (type_.kind() == .pointer) {
        const ptr_t = type_.cast(.pointer);
        if (ptr_t.child_t.kind() != .pointer) {
            const child_sym = ptr_t.child_t.sym();
            if (try c.getResolvedSym(@ptrCast(child_sym), name_, node)) |sym| {
                return sym;
            }
        }
    } else if (type_.kind() == .borrow) {
        const child_t = type_.cast(.borrow).child_t;
        if (try c.getResolvedSym(@ptrCast(child_t.sym()), name_, node)) |sym| {
            return sym;
        }
    } else if (type_.kind() == .ex_borrow) {
        const child_t = type_.cast(.ex_borrow).child_t;
        if (try c.getResolvedSym(@ptrCast(child_t.sym()), name_, node)) |sym| {
            return sym;
        }
    } else if (type_.kind() == .borrow_trait) {
        const trait = type_.cast(.borrow_trait).generic;
        if (try c.getResolvedSym(@ptrCast(trait.base.sym()), name_, node)) |sym| {
            return sym;
        }
    } else if (type_.kind() == .ref_trait) {
        const trait = type_.cast(.ref_trait).generic;
        if (try c.getResolvedSym(@ptrCast(trait.base.sym()), name_, node)) |sym| {
            return sym;
        }
    }
    return null;
}

test "module internals" {
    try t.eq(@offsetOf(Module, "symMap"), @offsetOf(vmc.Module, "symMap"));
    try t.eq(@offsetOf(Module, "overloadedFuncMap"), @offsetOf(vmc.Module, "overloadedFuncMap"));
}
