const std = @import("std");
const stdx = @import("stdx");
const cy = @import("cyber.zig");
const sema = cy.sema;
const sema_local = cy.sema_local;
const sema_resolve = cy.sema_resolve;
const sema_expr = cy.sema_expr;
const cte = cy.cte;
const ast = cy.ast;
const ct_inline = cy.ct_inline;
const C = @import("capi.zig");
const v = cy.fmt.v;
const bt = cy.types.BuiltinTypes;

const log = cy.log.scoped(.sema_type);

pub fn resolve_type_const(c: *cy.Chunk, sym: *cy.sym.TypeConst) !void {
    return resolve_type_const2(c, sym, @ptrCast(sym.decl));
}

/// Resolves a type const by running its body. `node` is where the type is used. The error for a type that is used in
/// its own body points there.
pub fn resolve_type_const2(c: *cy.Chunk, sym: *cy.sym.TypeConst, node: *ast.Node) !void {
    if (sym.resolved) {
        return;
    }
    if (sym.resolving) {
        // The type is what the body returns, so the body cannot refer to it.
        return c.reportErrorFmt("The type `{}` cannot be used before its `const` body returns it.", &.{v(sym.head.name())}, node);
    }
    sym.resolving = true;
    defer sym.resolving = false;
    try sema_resolve.pushSymResolveContext(c, @ptrCast(sym), @ptrCast(sym.decl));
    defer sema_resolve.popResolveContext(c);

    sema_resolve.getResolveContext(c).is_inline_eval = true;

    const syms_before = c.syms.items.len;
    const res = try cte.evalFuncBody(c, sym.decl.stmts.slice(), c.sema.type_t, @ptrCast(sym.decl));
    const res_t = res.asPtr(*cy.Type);
    sym.type = res_t;

    // Only a type the body created (an anonymous `meta.new_struct` result) takes the const's name.
    // An existing type is returned as it is: `type X const: return int` must not rename `int`.
    const res_sym = res_t.sym();
    // The body may have resolved another type const on the way (`return Gen` before `Gen` was resolved). That
    // const already gave the struct its own name and keeps it.
    const anonymous = std.mem.eql(u8, res_sym.head.name(), "Struct");
    if (res_sym.instance == null and anonymous and created_by(c, syms_before, @ptrCast(res_sym))) {
        res_sym.head.parent = sym.head.parent.?;
        res_sym.head.namePtr = sym.head.namePtr;
        res_sym.head.nameLen = sym.head.nameLen;
        res_sym.instance = sym.instance;
        sym.owns_type = true;
    }
    try move_type_const_members(c, sym, res_t);
    sym.resolved = true;
}

/// Moves the methods declared with the const's name (`fn (&Gen) m()`, `fn Gen::f()`) to the type that the body
/// created. They were reserved in the const's own module before the body ran. When the body returned an existing type,
/// they are an error: `fn (&Al) m()` for `type Al const: return Foo` must be declared on `Foo`.
fn move_type_const_members(c: *cy.Chunk, sym: *cy.sym.TypeConst, res_t: *cy.Type) !void {
    const src = sym.getMod();
    if (src.symMap.count() == 0) {
        return;
    }
    if (!sym.owns_type) {
        var iter = src.symMap.valueIterator();
        const first = iter.next().?.*;
        const type_n = try c.sema.allocTypeName(res_t);
        defer c.alloc.free(type_n);
        return c.reportErrorFmt("`{}` cannot be declared for `{}`: the `const` body returns the existing type `{}`. Declare it for `{}`.", &.{
            v(first.name()), v(sym.head.name()), v(type_n), v(type_n)}, first.declNodeOrNull() orelse @ptrCast(sym.decl));
    }
    const dst_sym: *cy.Sym = @ptrCast(res_t.sym());
    const dst = dst_sym.getMod().?;
    var iter = src.symMap.iterator();
    while (iter.next()) |e| {
        const member = e.value_ptr.*;
        try cy.module.addUniqueSym(c, dst, e.key_ptr.*, member, member.declNodeOrNull());
        member.parent = dst_sym;
    }
    var funcs = src.overloadedFuncMap.iterator();
    while (funcs.next()) |e| try dst.overloadedFuncMap.put(c.alloc, e.key_ptr.*, e.value_ptr.*);
    var params = src.overloadedParamsMap.iterator();
    while (params.next()) |e| try dst.overloadedParamsMap.put(c.alloc, e.key_ptr.*, e.value_ptr.*);
    src.symMap.clearRetainingCapacity();
    src.overloadedFuncMap.clearRetainingCapacity();
    src.overloadedParamsMap.clearRetainingCapacity();
}

/// Whether `sym` was appended to the chunk's symbols at or after `start`.
fn created_by(c: *cy.Chunk, start: usize, sym: *cy.Sym) bool {
    for (c.syms.items[start..]) |s| {
        if (s == sym) return true;
    }
    return false;
}

/// Explicit `decl` for specialization declarations.
pub fn resolve_custom_type(c: *cy.Chunk, decl: *ast.CustomTypeDecl, opt_variant: ?*cy.Instance) !*cy.Sym {
    var name: ?[]const u8 = null;
    var has_host_attr = false;
    if (ast.findAttr(decl.attrs.slice(), .bind)) |attr| {
        has_host_attr = true;
        name = try attr.getString();
    }
    if (!has_host_attr) {
        return c.reportErrorFmt("A custom type needs a `#[bind]` attribute.", &.{}, @ptrCast(decl));
    }

    var src_c = c;
    if (opt_variant) |variant| {
        src_c = c.compiler.chunks.items[variant.data.sym.template.head.declNode().src()];
    }

    const decl_name = decl.name.declName();
    const bind_name = name orelse decl_name;

    const type_sym = try c.createTypeSym(&src_c.sym.head, decl_name, null, @ptrCast(decl));
    type_sym.instance = opt_variant;
    if (opt_variant) |variant| {
        // An error from the type loader names the instance in its trace, so the sym is set before the loader runs.
        variant.data.sym.sym = &type_sym.head;
    }

    try sema_resolve.pushSymResolveContext(c, @ptrCast(type_sym), null);
    defer sema_resolve.popResolveContext(c);

    if (opt_variant) |variant| try requirePointee(c, variant, @ptrCast(decl));

    log.tracev("Invoke type loader for: {s}", .{bind_name});
    const binding = src_c.host_types.get(bind_name) orelse {
        return c.reportErrorFmt("Failed to load the custom type `{}`. The host does not provide it.", &.{v(bind_name)}, @ptrCast(decl));
    };
    const new_t = try resolveCustomTypeResult(c, decl, binding);
    type_sym.type = new_t;
    new_t.sym_ = type_sym;
    return @ptrCast(type_sym);
}

fn resolveCustomTypeResult(c: *cy.Chunk, decl: *ast.CustomTypeDecl, binding: C.BindType) !*cy.Type {
    switch (binding.type) {
        C.BindTypeCreate => {
            const ctype = binding.data.create.create_fn.?(@ptrCast(c.vm), c.sym.head.toC(), ast.Node.to_c(@ptrCast(decl))) orelse {
                return c.compiler.host_error orelse error.CompileError;
            };
            return @ptrCast(@alignCast(ctype));
        },
        else => return error.Unsupported,
    }
}

pub fn resolve_trait_type(c: *cy.Chunk, trait_t: *cy.types.GenericTrait, node: *ast.Node) !void {
    const sym = trait_t.base.sym();
    try sema_resolve.pushSymResolveContext(c, @ptrCast(sym), node);
    defer sema_resolve.popResolveContext(c);

    const decl = sym.decl.?.cast(.trait_decl);

    const members = try c.alloc.alloc(cy.types.TraitMember, decl.funcs.len);
    var num_members: u32 = 0;
    // The trait owns its funcs, and a reserved func is already linked into its func sym. When a later method
    // fails, the trait keeps the funcs reserved so far and destroys them with the type.
    errdefer {
        trait_t.members_ptr = members.ptr;
        trait_t.members_len = num_members;
        trait_t.members_cap = @intCast(members.len);
    }
    for (decl.funcs.slice(), 0..) |func_decl, i| {
        const func = try sema_resolve.reserveImplicitTraitMethod(c, @ptrCast(sym), func_decl, i);
        members[i] = .{
            .func = func,
        };
        num_members += 1;
        try sema_resolve.ensure_resolved_func(c, func, false, @ptrCast(func_decl));
    }

    if (sym.getMod().getSym("@predicate")) |func_sym| {
        trait_t.predicate = func_sym.cast(.func).first;
    }

    trait_t.members_ptr = members.ptr;
    trait_t.members_len = @intCast(members.len);
    trait_t.members_cap = @intCast(members.len);

    trait_t.base.info.managed = false;
    trait_t.base.info.copy_base = false;
    trait_t.base.info.copy_user = false;
    trait_t.base.info.resolved = true;
}

pub fn ensure_resolved_type(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) anyerror!void {
    if (type_.isResolved()) {
        return;
    }
    // This comes before the check for a struct that is still resolving, because a struct that failed looks like one.
    if (sema_resolve.declFailed(c, type_)) return error.CompileError;
    errdefer sema_resolve.markTypeFailed(c, type_);
    if (cy.Trace) {
        const name = try c.sema.allocTypeName(type_);
        defer c.alloc.free(name);
        log.tracev("resolve type: {s} {}", .{name, type_.id()});
    }
    switch (type_.kind()) {
        .never,
        .eval_int,
        .eval_ref,
        .void,
        .func_ptr,
        .func_sym,
        .c_variadic,
        .generic_vector,
        .generic => {
            type_.info.managed = false;
            type_.info.copy_base = false;
            type_.info.copy_user = false;
            type_.info.resolved = true;
        },
        .ex_borrow,
        .borrow => {
            type_.info.borrow_only = true;
            type_.info.ex_borrow = type_.kind() == .ex_borrow;
            type_.info.managed = false;
            type_.info.copy_base = false;
            type_.info.copy_user = false;
            type_.info.resolved = true;
        },
        .generic_trait => {
            try resolve_trait_type(c, type_.cast(.generic_trait), node);
        },
        .borrow_trait => {
            // A borrow of the value behind it, like `&T`: it cannot outlive the owner or let it move.
            type_.info.borrow_only = true;
            type_.info.managed = false;
            type_.info.copy_base = false;
            type_.info.copy_user = false;
            type_.info.resolved = true;
        },
        .dyn_trait,
        .ref_trait,
        .func => {
            type_.info.managed = true;
            type_.info.copy_base = true;
            type_.info.copy_user = false;
            type_.info.resolved = true;
        },
        .pointer => {
            const pointer = type_.cast(.pointer);
            var managed = false;
            if (pointer.ref) {
                managed = true;
            } else if (type_.sym().getMod().getSym("@deinit") != null) {
                managed = true;
            }
            type_.info.managed = managed;
            type_.info.copy_base = pointer.ref;
            type_.info.copy_user = false;
            type_.info.resolved = true;
        },
        .bool,
        .raw,
        .int,
        .float => {
            var managed = false;
            if (type_.sym().getMod().getSym("@deinit") != null) {
                managed = true;
            }
            type_.info.managed = managed;
            type_.info.copy_base = false;
            type_.info.copy_user = false;
            type_.info.resolved = true;
        },
        .result => {
            const result_t = type_.cast(.result);
            try resolveResultType(c, result_t, node);
        },
        .option => {
            const option_t = type_.cast(.option);
            try resolveOptionType(c, option_t, node);
        },
        .enum_t => {
            const enum_t = type_.cast(.enum_t);
            try resolve_enum_type(c, enum_t, node);
        },
        .choice => {
            const choice_t = type_.cast(.choice);
            try resolve_choice_type(c, choice_t, node);
        },
        .c_union => {
            const c_union = type_.cast(.c_union);
            try resolve_cunion_type(c, c_union, node);
        },
        .partial_vector => {
            const vector_t = type_.cast(.partial_vector);
            try resolvePartialVectorType(c, vector_t, node);
        },
        .vector => {
            const vector_t = type_.cast(.vector);
            try resolveVectorType(c, vector_t, node);
        },
        .struct_t => {
            const struct_t = type_.cast(.struct_t);
            if (struct_t.resolving_struct) {
                return c.reportError("A struct cannot contain itself, directly or through its fields.", node);
            }
            try resolveStructType(c, struct_t, node);
        },
        else => {
            return c.reportErrorFmt("TODO: {}", &.{v(type_.kind())}, node);
        },
    }
}

pub fn reserve_type_const(c: *cy.Chunk, node: *ast.TypeConstDecl) !*cy.sym.TypeConst {
    const name = node.name.as_name();
    return c.reserve_type_const(&c.sym.head, name, node);
}

pub fn reserve_type_alias(c: *cy.Chunk, node: *ast.TypeAliasDecl) !*cy.sym.TypeAlias {
    const name = node.name.as_name();
    const decl_path = try sema_resolve.ensureDeclNamePath(c, @ptrCast(c.sym), node.parent, node.name);
    return c.reserveTypeAlias(decl_path.parent, name, node);
}

pub fn resolve_type_alias(c: *cy.Chunk, sym: *cy.sym.TypeAlias) anyerror!void {
    if (sym.resolved) {
        return;
    }
    if (sema_resolve.declFailed(c, sym)) return error.CompileError;
    errdefer sema_resolve.markTypeFailed(c, sym);
    try sema_resolve.pushSymResolveContext(c, @ptrCast(sym), @ptrCast(sym.decl));
    defer sema_resolve.popResolveContext(c);

    if (sym.decl.?.target.type() != .void_lit) {
        const type_ = try cte.evalType(c, sym.decl.?.target);
        sym.sym = type_.sym();
        sym.resolved = true;
        if (cy.types.errSetOf(type_)) |set| {
            // An unnamed union prints with the first alias that names it.
            if (!set.named and set.alias == null) set.alias = @ptrCast(sym);
        }
    } else {
        try resolveCustomTypeAlias(c, sym);
    }
}

pub fn resolveCustomTypeAlias(c: *cy.Chunk, sym: *cy.sym.TypeAlias) anyerror!void {
    const decl = sym.decl.?;
    var name: ?[]const u8 = null;
    var has_host_attr = false;
    if (ast.findAttr(decl.attrs.slice(), .bind)) |attr| {
        has_host_attr = true;
        name = try attr.getString();
    }
    if (!has_host_attr) {
        return c.reportErrorFmt("A custom type alias needs a `#[bind]` attribute.", &.{}, @ptrCast(decl));
    }

    const bind_name = name orelse b: {
        c.tempBufU8.clearRetainingCapacity();
        const w = stdx.listWriter(&c.tempBufU8, c.alloc);
        try sema_resolve.writeBindName(w, &sym.head);
        break :b c.tempBufU8.items;
    };

    const src_id = @as(*ast.Node, @ptrCast(sym.decl)).src();
    const src_chunk = c.compiler.chunks.items[src_id];
    const binding = src_chunk.host_types.get(bind_name) orelse {
        return c.reportErrorFmt("Failed to load the host type `{}`. The host does not provide it.", &.{v(bind_name)}, @ptrCast(decl));
    };

    if (binding.type != C.BindTypeAlias) {
        return c.reportErrorFmt("Expected the host to bind `{}` as a type alias.", &.{v(bind_name)}, @ptrCast(decl));
    }
    const res = binding.data.alias.resolve_fn.?(@ptrCast(c.vm), sym.head.toC()) orelse {
        return error.CompileError;
    };
    sym.sym = @ptrCast(@alignCast(res));
    sym.resolved = true;
}

pub fn reserve_enum(c: *cy.Chunk, decl: *ast.EnumDecl) !*cy.sym.TypeSym {
    const name = decl.name.declName();

    const type_id = try resolveTypeIdFromDecl(c, c, name, &.{}, @ptrCast(decl));
    const new_t = try c.sema.createTypeWithId(.enum_t, type_id, .{});
    const sym = try c.reserveTypeSym(@ptrCast(c.sym), name, new_t, @ptrCast(decl));
    return sym;
}

/// Reserves the type of `type E error:`. The type is already complete then, because its names are symbols, which need
/// no other declaration. A union with the same names (`A || B`) is this same type (`sema.unionErrorSets`).
pub fn reserve_error_set(c: *cy.Chunk, decl: *ast.EnumDecl) !*cy.sym.TypeSym {
    const name = decl.name.declName();

    var names: std.ArrayListUnmanaged(u32) = .empty;
    defer names.deinit(c.alloc);
    for (decl.members.slice()) |member| {
        const case_name = member.name.as_name();
        const id: u32 = @intCast(try c.sema.ensureSymbol(case_name));
        for (names.items) |prev| {
            if (prev == id) {
                return c.reportErrorFmt("The error set `{}` lists `{}` twice.", &.{v(name), v(case_name)}, @ptrCast(member));
            }
        }
        try names.append(c.alloc, id);
    }
    std.mem.sort(u32, names.items, {}, std.sort.asc(u32));

    const set = try c.alloc.create(cy.types.ErrorSet);
    // The type owns the set once it is created, and `Type.destroy` frees it.
    var owned_by_type = false;
    errdefer if (!owned_by_type) c.alloc.destroy(set);
    set.* = .{ .names = try c.alloc.dupe(u32, names.items), .named = true };
    errdefer if (!owned_by_type) c.alloc.free(set.names);

    const new_t = try c.sema.createType(.raw, .{ .bits = 64, .distinct = true, .err_set = set });
    owned_by_type = true;
    const sym = try c.reserveTypeSym(@ptrCast(c.sym), name, new_t, @ptrCast(decl));
    try cy.sema.registerErrorSet(c.sema, new_t);
    return sym;
}

/// Reports a `@deinit` or a `@copy` of a type whose values are copied as bits and never destructed: an enum without
/// payloads (each use of a case copies it) and a `cunion` (N-262). The hook would never run, or crash the compiler.
/// An error set is checked where the hook is declared (`sema_resolve.ensureDeclNamePath`).
fn checkNoValueHooks(c: *cy.Chunk, sym: *cy.sym.TypeSym, what: []const u8, node: *ast.Node) !void {
    const mod = if (sym.instance) |inst| inst.getSymTemplate().getMod() else sym.getMod();
    for ([_][]const u8{ "@deinit", "@copy" }) |hook| {
        const hook_sym = mod.getSym(hook) orelse continue;
        var at = node;
        switch (hook_sym.type) {
            .func => if (hook_sym.cast(.func).first.decl) |decl| {
                at = @ptrCast(decl);
            },
            .func_template => at = hook_sym.cast(.func_template).decl,
            else => {},
        }
        return c.reportErrorFmt("{} cannot have a `{}`: {}", &.{v(what), v(hook), v(noValueHookReason(hook))}, at);
    }
}

pub fn noValueHookReason(hook: []const u8) []const u8 {
    return if (std.mem.eql(u8, hook, "@copy")) "its values are copied as bits." else "its values are copied as bits and never destructed.";
}

pub fn resolve_enum_type(c: *cy.Chunk, enum_t: *cy.types.Enum, node: *ast.Node) !void {
    const sym = enum_t.base.sym();
    try sema_resolve.pushSymResolveContext(c, @ptrCast(sym), node);
    defer sema_resolve.popResolveContext(c);

    const decl = sym.decl.?.cast(.enumDecl);
    if (!enum_t.base.isResolved()) {
        try checkNoValueHooks(c, sym, "An enum without payloads", node);
        try resolve_type_impls(c, &enum_t.base, decl.impls.slice());
        // A case of an enum is a constant that each use copies (`Side.heads`), so `NoCopy` would refuse every use.
        if (enum_t.base.info.no_copy) {
            cy.types.freeImpls(c.alloc, enum_t.impls());
            enum_t.impls_len = 0;
            enum_t.base.info.no_copy = false;
            for (decl.impls.slice()) |impl| {
                const trait_t = try cte.eval_type2(c, false, impl.trait);
                if (trait_t.id() == bt.NoCopy) {
                    return c.reportError("An enum without payloads cannot implement `NoCopy`: each use of a case copies it.", @ptrCast(impl.trait));
                }
            }
        }
    }
    errdefer if (!enum_t.base.isResolved()) {
        cy.types.freeImpls(c.alloc, enum_t.impls());
        enum_t.impls_len = 0;
    };
    try declare_enum_cases(c, enum_t, decl);
}

/// Explicit `decl` node for distinct type declarations. Must belong to `c`.
pub fn declare_enum_cases(c: *cy.Chunk, enum_t: *cy.types.Enum, decl: *ast.EnumDecl) !void {
    if (enum_t.base.isResolved()) {
        return;
    }
    const cases = try c.alloc.alloc(*cy.sym.EnumCase, decl.members.len);
    // The case syms belong to the type's module. Only the list is lost when a case fails to declare.
    errdefer c.alloc.free(cases);
    for (decl.members.slice(), 0..) |member, i| {
        const mName = member.name.as_name();
        cases[i] = try c.declareEnumCase(@ptrCast(enum_t.base.sym()), mName, @ptrCast(enum_t), @intCast(i), member);
    }
    enum_t.cases_ptr = cases.ptr;
    enum_t.cases_len = @intCast(cases.len);

    var managed = false;
    if (enum_t.base.sym().getMod().getSym("@deinit") != null) {
        managed = true;
    }
    enum_t.base.info.managed = managed;
    enum_t.base.info.copy_base = false;
    enum_t.base.info.copy_user = false;
    enum_t.base.info.resolved = true;
}

pub fn reserve_choice(c: *cy.Chunk, decl: *ast.EnumDecl) !*cy.sym.TypeSym {
    const name = decl.name.declName();

    const tag_t = try c.sema.createType(.enum_t, .{});

    const type_id = try resolveTypeIdFromDecl(c, c, name, &.{}, @ptrCast(decl));
    const new_t = try c.sema.createTypeWithId(.choice, type_id, .{ .tag_t = tag_t });
    const sym = try c.reserveTypeSym(@ptrCast(c.sym), name, new_t, @ptrCast(decl));

    // `Tag` is a member of the choice. A `-` choice is private as a whole, so `T.Tag` stays reachable to core
    // templates expanded for it (`@destruct`, `@copy`).
    const tag_sym = try c.reserveTypeSym(&sym.head, "Tag", tag_t, @ptrCast(decl));
    tag_sym.head.getMetadata().private = false;
    return sym;
}

pub fn resolve_cunion_type(c: *cy.Chunk, c_union: *cy.types.CUnion, node: *ast.Node) !void {
    if (c_union.base.isResolved()) {
        return;
    }

    const sym = c_union.base.sym();
    try sema_resolve.pushSymResolveContext(c, @ptrCast(sym), node);
    defer sema_resolve.popResolveContext(c);
    try checkNoValueHooks(c, sym, "A `cunion`", node);

    var alignment: u8 = 1;
    var max_payload_size: usize = 0;
    var max_payload_t: *cy.Type = c.sema.void_t;

    const decl = sym.decl.?.cast(.cunion_decl);
    const cases = try c.alloc.alloc(cy.types.CUnionCase, decl.cases.len);
    var cases_owned = false;
    errdefer if (!cases_owned) c.alloc.free(cases);
    for (decl.cases.slice(), 0..) |case, i| {
        const case_name = case.name.as_name();
        const payload_t = try cte.eval_type2(c, true, case.payload_t);
        try ensure_resolved_type(c, payload_t, @ptrCast(case.payload_t));
        try requireSize(c, payload_t, "the payload of a case", @ptrCast(case.payload_t));

        if (payload_t.isManaged()) {
            return c.reportError("A `cunion` type cannot contain a managed type.", case.payload_t);
        }
        if (payload_t.has_copy_ctor()) {
            return c.reportError("A `cunion` type cannot contain a managed type.", case.payload_t);
        }
        if (payload_t.info.borrow_only) {
            // A union case is not checked as a borrow: its constructor and its assignment would let a borrow outlive
            // what it points to.
            const type_name = try c.sema.allocTypeName(payload_t);
            defer c.alloc.free(type_name);
            return c.reportErrorFmt("A `cunion` type cannot contain the borrow type `{}`. Use `Ptr[T]`.", &.{v(type_name)}, case.payload_t);
        }

        const payload_size = payload_t.size();
        if (payload_size > max_payload_size) {
            max_payload_size = payload_size;
            max_payload_t = payload_t;
        }

        if (payload_t.alignment() > alignment) {
            alignment = payload_t.alignment();
        }

        const case_sym = try c.declareUnionCase(@ptrCast(c_union.base.sym()), case_name,
            @ptrCast(c_union), @intCast(i), payload_t, @ptrCast(case));
        cases[i] = .{
            .sym = case_sym,
            .name_ptr = case_name.ptr,
            .name_len = @intCast(case_name.len),
            .payload_t = payload_t,
        };
    }
    c_union.cases_ptr = cases.ptr;
    c_union.cases_len = @intCast(cases.len);
    cases_owned = true;

    var size = max_payload_size;
    const rem = size % alignment;
    if (rem > 0) {
        size += alignment - rem;
    }

    try checkValueSize(c, @ptrCast(c_union), size, node);
    c_union.size = @intCast(size);
    c_union.alignment = alignment;
    c_union.fields_arr[0] = .{ .sym = undefined, .type = c.sema.void_t, .offset = 0 };

    c_union.base.info.managed = false;
    c_union.base.info.copy_base = false;
    c_union.base.info.copy_user = false;
    c_union.base.info.resolved = true;
}

pub fn resolve_choice_type(c: *cy.Chunk, choice_t: *cy.types.Choice, node: *ast.Node) !void {
    const sym = choice_t.base.sym();
    try sema_resolve.pushSymResolveContext(c, @ptrCast(sym), node);
    defer sema_resolve.popResolveContext(c);

    const decl = sym.decl.?.cast(.enumDecl);
    const tag_t = sym.getMod().getSym("Tag").?.cast(.type).type;
    // The tag has the same cases. If it were resolved on its own after a failure, it would report the same error again.
    errdefer sema_resolve.markTypeFailed(c, tag_t);
    // The traits belong to the choice. Its `Tag` has the cases only.
    if (!choice_t.base.isResolved()) {
        try resolve_type_impls(c, &choice_t.base, decl.impls.slice());
    }
    errdefer if (!choice_t.base.isResolved()) {
        cy.types.freeImpls(c.alloc, choice_t.impls());
        choice_t.impls_len = 0;
    };
    try declare_choice_cases(c, choice_t, decl);
    try declare_enum_cases(c, tag_t.cast(.enum_t), decl);
}

pub fn declare_choice_cases(c: *cy.Chunk, choice_t: *cy.types.Choice, decl: *ast.EnumDecl) !void {
    if (choice_t.base.isResolved()) {
        return;
    }

    const alignment: u8 = 8;
    var max_payload_size: usize = 0;
    var max_payload_t: *cy.Type = c.sema.void_t;

    var has_managed_payload = false;
    var has_copy_payload = false;
    var has_no_copy_payload = false;
    var has_ct_child = false;
    // A borrow in a payload makes the choice a borrow, like a field does for a struct.
    var has_borrow_payload = false;
    var has_ex_borrow_payload = false;
    // The bytecode names a case in one byte (`unwrap_addr`).
    if (decl.members.len > 256) {
        return c.reportErrorFmt("The choice has {} cases. A choice can have at most 256 cases. Group them in nested choices, or use an enum with a struct.", &.{v(decl.members.len)}, @ptrCast(decl.members.ptr[256]));
    }
    const cases = try c.alloc.alloc(cy.types.Case, decl.members.len);
    // The list is freed here until the type takes it. `resolve_type_info` can still fail after that.
    var cases_owned = false;
    errdefer if (!cases_owned) c.alloc.free(cases);
    for (decl.members.slice(), 0..) |member, i| {
        const mName = member.name.as_name();
        var payload_t: *cy.Type = undefined;
        if (member.typeSpec != null) {
            payload_t = try cte.eval_type2(c, true, member.typeSpec.?);
            try ensure_resolved_type(c, payload_t, @ptrCast(member.typeSpec));
            try requireSize(c, payload_t, "the payload of a case", @ptrCast(member.typeSpec));
        } else {
            payload_t = c.sema.void_t;
            try ensure_resolved_type(c, payload_t, member.name);
        }
        if (payload_t.isManaged()) {
            has_managed_payload = true;
        }
        if (payload_t.has_copy_ctor()) {
            has_copy_payload = true;
        }
        if (payload_t.info.ct) {
            has_ct_child = true;
        }
        if (payload_t.info.no_copy) {
            has_no_copy_payload = true;
        }
        if (payload_t.info.borrow_only) {
            has_borrow_payload = true;
        }
        if (payload_t.info.ex_borrow) {
            has_ex_borrow_payload = true;
        }

        const payload_size = payload_t.size();
        if (payload_size > max_payload_size) {
            max_payload_size = payload_size;
            max_payload_t = payload_t;
        }

        if (payload_t.alignment() > alignment) {
            std.debug.panic("Unsupported alignment.", .{});
        }

        const case_sym = try c.declareChoiceCase(@ptrCast(choice_t.base.sym()), mName, @ptrCast(choice_t), @intCast(i), @intCast(i), payload_t, @ptrCast(member));
        cases[i] = .{
            .sym = case_sym,
            .name_ptr = mName.ptr,
            .name_len = @intCast(mName.len),
            .payload_t = payload_t,
            .val = @intCast(i),
        };
    }
    choice_t.cases_ptr = cases.ptr;
    choice_t.cases_len = @intCast(cases.len);
    cases_owned = true;

    var size = 8 + max_payload_size;
    const rem = size % alignment;
    if (rem > 0) {
        size += alignment - rem;
    }

    const sym = choice_t.base.sym();
    try checkValueSize(c, @ptrCast(choice_t), size, @ptrCast(decl));
    choice_t.size = @intCast(size);
    choice_t.alignment = alignment;
    choice_t.fields_arr[0] = .{ .sym = undefined, .type = c.sema.i64_t, .offset = 0 };
    choice_t.fields_arr[1] = .{ .sym = undefined, .type = c.sema.void_t, .offset = 8 };

    // A `@deinit` of the program runs also when no payload owns memory (`case id int`), as for a struct (N-264).
    choice_t.base.info.managed = has_managed_payload or sym.has_decl("@deinit");
    choice_t.base.info.borrow_only = has_borrow_payload;
    choice_t.base.info.ex_borrow = has_ex_borrow_payload;

    try resolve_type_info(c, sym, &choice_t.base.info, has_copy_payload, has_no_copy_payload, decl.name);

    if (has_ct_child) {
        choice_t.base.info.ct = true;
    }
    choice_t.base.info.resolved = true;
}

fn resolveTypeIdFromDecl(c: *cy.Chunk, src_chunk: *cy.Chunk, default_name: []const u8, attrs: []const *ast.Attribute, decl: ?*ast.Node) !cy.TypeId {
    if (ast.findAttr(attrs, .bind)) |attr| {
        const name = (try attr.getString()) orelse default_name;
        return load_type(c, src_chunk, name, decl);
    }
    return c.sema.reserveType();
}

const PreTypeInfo = struct {
    type_id: cy.TypeId,
    host_t: ?C.BindType,
};

/// Only allows binding a predefined host type id (BIND_TYPE_DECL).
pub fn load_type(c: *cy.Chunk, src_chunk: *cy.Chunk, bind_name: []const u8, node: ?*ast.Node) !cy.TypeId {
    log.tracev("Invoke type loader for: {s}", .{bind_name});
    const binding = src_chunk.host_types.get(bind_name) orelse {
        return c.reportErrorFmt("Failed to load the host type `{}`. The host does not provide it.", &.{v(bind_name)}, node);
    };

    if (binding.type != C.BindTypeDecl) {
        return error.Unsupported;
    }

    var type_id: cy.TypeId = undefined;
    if (binding.data.decl.type_id != cy.NullId) {
        type_id = binding.data.decl.type_id;
    } else {
        type_id = try c.sema.reserveType();
    }
    return type_id;
}

/// Allow an explicit `opt_header_decl` so that template specialization can use it to override @host attributes.
pub fn reserve_template_instance(c: *cy.Chunk, template: *cy.sym.Template, opt_header_decl: ?*ast.Node, instance: *cy.Instance) !*cy.sym.Sym {
    const name = template.head.name();

    switch (template.kind) {
        .struct_t => {
            const decl = template.decl.child_decl.cast(.struct_decl);
            const src_chunk = c.compiler.chunks.items[template.head.declNode().src()];

            const header_decl = opt_header_decl orelse template.decl.child_decl;
            const type_id = try resolveTypeIdFromDecl(c, src_chunk, name, header_decl.cast(.struct_decl).attrs.slice(), header_decl);
            const new_t = try c.sema.createTypeWithId(.struct_t, type_id, .{ .cstruct = false, .opaque_t = false, .tuple = decl.is_tuple });
            const sym = try c.createTypeSym(@ptrCast(template), name, new_t, @ptrCast(decl));
            sym.instance = instance;
            return &sym.head;
        },
        .custom_t => {
            const header_decl = opt_header_decl orelse template.decl.child_decl;
            const custom_t = try resolve_custom_type(c, header_decl.cast(.custom_type_decl), instance);
            return custom_t;
        },
        .trait_t => {
            const decl = template.decl.child_decl;
            const header_decl = opt_header_decl orelse template.decl.child_decl;

            const type_id = try resolveTypeIdFromDecl(c, c, name, header_decl.cast(.trait_decl).attrs.slice(), header_decl);
            const new_t = try c.sema.createTypeWithId(.generic_trait, type_id, .{
                .impls = undefined,
            });
            new_t.cast(.generic_trait).zimpls().* = .{};
            new_t.info.generic = true;
            const sym = try c.createTypeSym(@ptrCast(template), name, new_t, decl);
            sym.instance = instance;
            return &sym.head;
        },
        .enum_t => {
            const decl = template.decl.child_decl.cast(.enumDecl);
            var sym: *cy.sym.TypeSym = undefined;
            if (decl.isChoiceType) {
                const tag_t = try c.sema.createType(.enum_t, .{});
                const new_t = try c.sema.createType(.choice, .{ .tag_t = tag_t });
                sym = try c.createTypeSym(@ptrCast(template), name, new_t, @ptrCast(decl));

                // `Tag` is a member of the choice. A `-` choice is private as a whole, so `T.Tag` stays reachable to core
                // templates expanded for it (`@destruct`, `@copy`).
                const tag_sym = try c.reserveTypeSym(&sym.head, "Tag", tag_t, @ptrCast(decl));
                tag_sym.head.getMetadata().private = false;
            } else {
                const new_t = try c.sema.createType(.enum_t, .{});
                sym = try c.createTypeSym(@ptrCast(template), name, new_t, @ptrCast(decl));
            }
            sym.instance = instance;

            return @ptrCast(sym);
        },
        .type_alias => {
            const decl = template.decl.child_decl.cast(.type_alias_decl);
            const sym = try c.createTypeAlias(@ptrCast(template), name, decl.hidden, decl);
            sym.instance = instance;
            return @ptrCast(sym);
        },
        .type_const => {
            const decl = template.decl.child_decl.cast(.type_const_decl);
            const sym = try c.createTypeConst(@ptrCast(template), name, decl.hidden, decl);
            sym.instance = instance;
            return @ptrCast(sym);
        },
    }
}

pub fn resolve_all_types_after(c: *cy.Chunk, start: usize, node: *ast.Node) !void {
    var idx = start;
    while (idx < c.syms.items.len) : (idx += 1) {
        const sym = c.syms.items[idx];
        switch (sym.type) {
            .type => {
                const type_sym = sym.cast(.type);
                try ensure_resolved_type(c, type_sym.type, node);
            },
            .type_alias => {
                try resolve_type_alias(c, @ptrCast(sym));
            },
            .type_const => {
                try resolve_type_const2(c, sym.cast(.type_const), node);
            },
            else => {},
        }
    }
}

pub fn resolve_type_sym(c: *cy.Chunk, sym: *cy.Sym, node: *ast.Node) anyerror!void {
    switch (sym.type) {
        .type => {
            const type_sym = sym.cast(.type);
            try ensure_resolved_type(c, type_sym.type, node);
        },
        .type_alias => {
            try resolve_type_alias(c, @ptrCast(sym));
        },
        .type_const => {
            try resolve_type_const2(c, sym.cast(.type_const), node);
        },
        else => {
            return error.Unsupported;
        },
    }
}

pub fn reserveCUnion(c: *cy.Chunk, node: *ast.CUnionDecl) !*cy.sym.TypeSym {
    const name = node.name.as_name();
    const type_id = try resolveTypeIdFromDecl(c, c, name, node.attrs.slice(), @ptrCast(node));
    const new_t = try c.sema.createTypeWithId(.c_union, type_id, .{
    });
    const sym = try c.reserveTypeSym(@ptrCast(c.sym), name, new_t, @ptrCast(node));
    return @ptrCast(sym);
}

pub fn reserveStruct(c: *cy.Chunk, node: *ast.StructDecl, cstruct: bool) !*cy.sym.TypeSym {
    const name = node.name.as_name();
    const type_id = try resolveTypeIdFromDecl(c, c, name, node.attrs.slice(), @ptrCast(node));
    const new_t = try c.sema.createTypeWithId(.struct_t, type_id, .{
        .cstruct = cstruct,
        .opaque_t = false,
        .tuple = node.is_tuple,
    });
    const sym = try c.reserveTypeSym(@ptrCast(c.sym), name, new_t, @ptrCast(node));
    return @ptrCast(sym);
}

pub const StructField = extern struct {
    name_ref: u64,
    type: *cy.Type,
    offset: i64,
    state_offset: i64,
    /// Same layout as `meta.StructField`, which ends with `private bool`.
    private: bool,

    pub fn name(self: *const StructField) *cy.heap.EvalStr {
        const addr: usize = @intCast(self.name_ref);
        return @ptrFromInt(addr);
    }
};

/// Number of partial-move states a field of type `field_t` occupies in its parent struct.
/// A struct field without a custom `@deinit` exposes the states of its own fields so its members can be moved out one by one.
/// Any other field is a single state. That includes a struct with `@deinit`, which can only be destructed as a whole.
pub fn fieldStateLen(field_t: *cy.Type) usize {
    if (field_t.kind() != .struct_t) {
        return 1;
    }
    if (field_t.sym().has_decl("@deinit")) {
        return 1;
    }
    return field_t.cast(.struct_t).field_state_len;
}

pub fn reifyStructType(c: *cy.Chunk, struct_t: *cy.types.Struct, user_fields: []const StructField, node: *ast.Node) !void {
    // Alignment follows C-ABI rules.
    var has_managed_child = false;
    var alignment: u8 = 1;
    var field_state_len: usize = 0;
    try sema_local.checkFieldLimit(c, user_fields.len, node);
    const fields = try c.alloc.alloc(cy.types.Field, user_fields.len);
    errdefer c.alloc.free(fields);

    for (user_fields, 0..) |field, i| {
        const field_name = field.name().slice();
        const field_t = field.type;
        try ensure_resolved_type(c, field_t, node);
        if (field_t.isManaged()) {
            has_managed_child = true;
        }

        if (!field_t.has_size()) {
            const name = try c.sema.allocTypeName(field_t);
            defer c.alloc.free(name);
            return c.reportErrorFmt("The type `{}` has no size. It cannot be the type of a field.", &.{cy.fmt.v(name)}, node);
        }
        const member_alignment = field_t.alignment();
        if (member_alignment > alignment) {
            alignment = member_alignment;
        }

        const name_dup = try c.alloc.dupe(u8, field_name);
        c.parser.ast.strs.append(c.alloc, name_dup) catch |err| {
            c.alloc.free(name_dup);
            return err;
        };
        const sym = try c.declareField(@ptrCast(struct_t.base.sym()), name_dup, i, field_t, node);
        fields[i] = .{
            .sym = @ptrCast(sym),
            .type = field_t,
            .offset = 0,
            .state_offset = @intCast(field_state_len),
        };
        // if (field.init) |init| {
        //     // Ensure compile-time value.
        //     const init_val = try cte.evalCheck(c, init, field_t);
        //     defer c.heap.destructValue(init_val);

        //     // Generate reusable IR.
        //     const expr = try ct_inline.value(c, init_val, null, init);
        //     fields[i].init = expr.ir;
        //     fields[i].init_n = init;
        // }

        field_state_len += fieldStateLen(field_t);
    }

    // After alignment is determined, compute size and field offsets.
    var offset: usize = 0;
    for (fields) |*field| {
        const field_alignment = field.type.alignment();
        const rem = offset % field_alignment;
        if (rem != 0) {
            // Align forward.
            offset += field_alignment - rem;
        }
        field.offset = @intCast(offset);
        offset += field.type.size();
    }

    const rem = offset % alignment;
    if (rem > 0) {
        offset += alignment - rem;
    }

    try checkValueSize(c, @ptrCast(struct_t), offset, node);
    struct_t.alignment = alignment;
    struct_t.size = @intCast(offset);
    struct_t.fields_ptr = fields.ptr;
    struct_t.fields_len = @intCast(fields.len);
    struct_t.field_state_len = field_state_len;
    struct_t.resolving_struct = false;

    const mod = struct_t.base.sym().getMod();
    const has_user_deinit = mod.getSym("@deinit") != null;
    struct_t.base.info.managed = has_managed_child or has_user_deinit;

    const has_user_copy = mod.getSym("@copy") != null;
    struct_t.base.info.copy_base = has_managed_child;
    struct_t.base.info.copy_user = has_user_copy;

    struct_t.impls_ptr = undefined;
    struct_t.impls_len = 0;

    struct_t.base.info.resolved = true;
}

pub fn resolveStructType(c: *cy.Chunk, struct_t: *cy.types.Struct, node: *ast.Node) !void {
    if (struct_t.base.isResolved()) {
        return;
    }
    const sym = struct_t.base.sym();
    try sema_resolve.pushSymResolveContext(c, @ptrCast(sym), node);
    defer sema_resolve.popResolveContext(c);

    var decl: *ast.StructDecl = undefined;
    if (struct_t.cstruct) {
        decl = sym.decl.?.cast(.cstruct_decl);
    } else {
        decl = sym.decl.?.cast(.struct_decl);
    }
    // This comes before the impls: `AsSpan[T]` asks for `[&]T`, which would report itself instead of the type that
    // was written.
    if (sym.instance) |inst| try requireHeldTypes(c, inst, @ptrCast(decl));
    try resolve_type_impls(c, &struct_t.base, decl.impls.slice());
    {
        // An unresolved struct does not free its impls.
        errdefer {
            c.alloc.free(struct_t.impls());
            struct_t.impls_len = cy.NullId;
        }
        try resolveStructFields(c, struct_t, decl); 
    }
    struct_t.base.info.resolved = true;
    // After `resolved`, so that the fields and impls are freed with the type when the check fails.
    try checkOpsField(c, struct_t, decl);

    // TODO: Create builtin @default_ctor that accepts non-default fields as a tuple.
}

fn indexOfTypedField(fields: []const *ast.Field, start: usize) ?usize {
    for (fields[start..], start..) |field, i| {
        if (field.typeSpec != null) {
            return i;
        }
    }
    return null;
}

/// Returns the function type that `Func`, `OpaqueFunc` or `Generator` takes as its argument. Any other argument is an
/// error, reported where the type is asked for and not at the template in core.
pub fn requireFuncTypeArg(c: *cy.Chunk, inst: *cy.Instance, fallback: *ast.Node) !*cy.types.FuncPtr {
    const arg_t = inst.params[0].asPtr(*cy.Type);
    if (arg_t.kind() == .func_ptr) return arg_t.cast(.func_ptr);
    const name = inst.data.sym.template.head.name();
    if (arg_t.id() == bt.Infer) {
        // `f Func[%F]` with a lambda. The lambda has no type before the parameter gives it one.
        return c.reportErrorFmt("`{}` takes a function type, and it cannot be inferred as a whole here. Write its form, such as `{}[fn(%A) -> %B]`.", &.{v(name), v(name)}, inst.siteIn(c.compiler) orelse fallback);
    }
    const arg_name = try c.sema.allocTypeName(arg_t);
    defer c.alloc.free(arg_name);
    return c.reportErrorFmt("`{}` takes a function type, such as `{}[fn() -> int]`, but found `{}`.", &.{v(name), v(name), v(arg_name)}, inst.siteIn(c.compiler) orelse fallback);
}

/// Reports that `inst_t`, a template instance without a borrow field, has the borrow type `arg_t` as a type argument.
fn reportBorrowInBuffer(c: *cy.Chunk, inst_t: *cy.Type, arg_t: *cy.Type, fallback: *ast.Node) anyerror {
    // Reported where the type is asked for, not at the template in another module.
    const at: *ast.Node = inst_t.sym().instance.?.siteIn(c.compiler) orelse fallback;
    const name = try c.sema.allocTypeName(inst_t);
    defer c.alloc.free(name);
    const arg_name = try c.sema.allocTypeName(arg_t);
    defer c.alloc.free(arg_name);
    return c.reportErrorFmt("`{}` keeps values of the borrow type `{}` in a buffer, where a borrow is not checked. Use an owned type, `^T` or a vector `[N]T`.", &.{cy.fmt.v(name), cy.fmt.v(arg_name)}, at);
}

/// Reports that `inst_t` is a `Slice` whose element type `arg_t` cannot be copied. Before 2026-11-22 the error came
/// from a function body of `PtrSpan[T]` in core, and only when such a body was checked.
fn reportNoCopyInSlice(c: *cy.Chunk, inst_t: *cy.Type, arg_t: *cy.Type, fallback: *ast.Node) anyerror {
    // Reported where the type is asked for, not at the template in another module.
    const at: *ast.Node = inst_t.sym().instance.?.siteIn(c.compiler) orelse fallback;
    const name = try c.sema.allocTypeName(inst_t);
    defer c.alloc.free(name);
    const arg_name = try c.sema.allocTypeName(arg_t);
    defer c.alloc.free(arg_name);
    if (deinitWithoutCopyIn(c, arg_t)) |cause| {
        const cause_name = try c.sema.allocTypeName(cause);
        defer c.alloc.free(cause_name);
        return c.reportErrorFmt("A slice `{}` copies its elements, so the element type `{}` cannot be `NoCopy`. `{}` has a `@deinit` and no `@copy`: give it a `@copy`, or use `Array[{}]`, which moves the elements.", &.{cy.fmt.v(name), cy.fmt.v(arg_name), cy.fmt.v(cause_name), cy.fmt.v(arg_name)}, at);
    }
    return c.reportErrorFmt("A slice `{}` copies its elements, so the element type `{}` cannot be `NoCopy`. Use `Array[{}]`, which moves them.", &.{cy.fmt.v(name), cy.fmt.v(arg_name), cy.fmt.v(arg_name)}, at);
}

/// Whether `type_` is `NoCopy` only because it has a `@deinit` and no `@copy` (`resolve_type_info`, N-260). Not a type
/// that implements `NoCopy` or has a `NoCopy` member besides: a `@copy` would not make it copyable.
pub fn deinitWithoutCopy(type_: *cy.Type) bool {
    return type_.info.no_copy_deinit;
}

/// The type in `type_` or its members (fields, payloads, elements of a fixed array) that has a `@deinit` and no `@copy`,
/// for the message of a copy that `NoCopy` rejects. `null` when a `@copy` there would not make `type_` copyable: the
/// type or another member is `NoCopy` for another reason.
pub fn deinitWithoutCopyIn(c: *cy.Chunk, type_: *cy.Type) ?*cy.Type {
    return deinitWithoutCopyIn2(c.sema.types.items[bt.NoCopy].cast(.generic_trait), type_, 0);
}

fn deinitWithoutCopyIn2(no_copy: *cy.types.GenericTrait, type_: *cy.Type, depth: u32) ?*cy.Type {
    if (depth > 16 or !type_.info.no_copy) return null;
    if (deinitWithoutCopy(type_)) return type_;
    // A type with a `@deinit` of its own is `NoCopy` through its members, and its own `@copy` is the way out.
    if (type_.sym().has_decl("@deinit") or type_.sym().has_decl("@copy")) return null;
    var cause: ?*cy.Type = null;
    if (type_.kind() == .vector) return deinitWithoutCopyIn2(no_copy, type_.cast(.vector).elem_t, depth + 1);
    if (type_.implementsTrait(no_copy)) return null;
    if (type_.fields()) |fields| for (fields) |field| {
        if (!field.type.info.no_copy) continue;
        const t = deinitWithoutCopyIn2(no_copy, field.type, depth + 1) orelse return null;
        if (cause == null) cause = t;
    };
    if (type_.cases()) |cases| for (cases) |case| {
        if (!case.payload_t.info.no_copy) continue;
        const t = deinitWithoutCopyIn2(no_copy, case.payload_t, depth + 1) orelse return null;
        if (cause == null) cause = t;
    };
    return cause;
}

/// Resolves the fields of `struct_t` from its declaration `decl`, which must belong to `c`. Sets the layout of the
/// struct and what follows from its fields (`managed`, `borrow_only`, `no_copy`).
pub fn resolveStructFields(c: *cy.Chunk, struct_t: *cy.types.Struct, decl: *ast.StructDecl) !void {
    struct_t.resolving_struct = true;
    // Clear the mark when the resolve fails. Otherwise a later resolve would report a circular dependency.
    errdefer struct_t.resolving_struct = false;
    std.debug.assert(!struct_t.base.isResolved());

    if (struct_t.base.isInstanceOf(c.sema.generator_tmpl)) {
        _ = try requireFuncTypeArg(c, struct_t.base.sym().instance.?, @ptrCast(decl));
    }

    // Load fields.

    // Alignment follows C-ABI rules.
    var has_borrow_child = false;
    var has_ex_borrow_child = false;
    var has_managed_child = false;
    var has_copy_child = false;
    var has_no_copy_child = false;
    var has_ct_child = false;
    var alignment: u8 = 1;
    var field_state_len: usize = 0;
    if (decl.fields.len > sema_local.max_struct_fields) {
        try sema_local.checkFieldLimit(c, decl.fields.len, @ptrCast(decl.fields.ptr[sema_local.max_struct_fields]));
    }
    const fields = try c.alloc.alloc(cy.types.Field, decl.fields.len);
    errdefer c.alloc.free(fields);

    // Track embedded fields separately
    var embedded_i: usize = 0;
    var embedded_fields = try c.alloc.alloc(cy.types.EmbeddedFieldInfo, decl.num_embedded_fields);
    errdefer c.alloc.free(embedded_fields);

    var field_group_t: ?*cy.Type = null;
    var field_group_end: usize = undefined;
    for (decl.fields.slice(), 0..) |field, i| {
        const fieldName = field.name.as_name();
        var field_t: *cy.Type = undefined;

        if (field.typeSpec == null) {
            if (field_group_t == null or i > field_group_end) {
                // Attempt to find group type.
                field_group_end = indexOfTypedField(decl.fields.slice(), i + 1) orelse {
                    return c.reportError("Expected a field type.", @ptrCast(field));
                };
                const type_field = decl.fields.ptr[field_group_end];
                field_group_t = try cte.eval_type2(c, true, type_field.typeSpec.?);
                try ensure_resolved_type(c, field_group_t.?, @ptrCast(type_field.typeSpec));
            }
            field_t = field_group_t.?;
        } else {
            field_t = try cte.eval_type2(c, true, field.typeSpec.?);
            try ensure_resolved_type(c, field_t, @ptrCast(field.typeSpec));
        }

        if (field_t.isManaged()) {
            has_managed_child = true;
        }
        if (field_t.has_copy_ctor()) {
            has_copy_child = true;
        }
        if (field_t.info.no_copy) {
            has_no_copy_child = true;
        }
        if (field_t.info.ct) {
            has_ct_child = true;
        }
        if (field_t.info.borrow_only) {
            has_borrow_child = true;
        }
        if (field_t.info.ex_borrow) {
            has_ex_borrow_child = true;
        }

        if (!field_t.has_size()) {
            const name = try c.sema.allocTypeName(field_t);
            defer c.alloc.free(name);
            return c.reportErrorFmt("The type `{}` has no size. It cannot be the type of a field.", &.{cy.fmt.v(name)}, @ptrCast(decl));
        }
        const member_alignment = field_t.alignment();
        if (member_alignment > alignment) {
            alignment = member_alignment;
        }

        // Validate embedded type is an object type
        if (field.embedded) {
            if (field_t.kind() != .struct_t) {
                return c.reportErrorFmt(
                    "An embedded field must be of a struct type, found {}.",
                    &.{v(@tagName(field_t.kind()))},
                    @ptrCast(field)
                );
            }
            
            embedded_fields[embedded_i] = .{
                .field_idx = @intCast(i),
                .embedded_type = field_t,
            };
            embedded_i += 1;
        }

        const sym = try c.declareField(@ptrCast(struct_t.base.sym()), fieldName, i, field_t, @ptrCast(field));
        fields[i] = .{
            .sym = @ptrCast(sym),
            .type = field_t,
            .offset = 0,
            .state_offset = @intCast(field_state_len),
            .init_n = field.init,
        };

        field_state_len += fieldStateLen(field_t);
    }

    // After alignment is determined, compute size and field offsets.
    var offset: usize = 0;
    for (fields) |*field| {
        const field_alignment = field.type.alignment();
        const rem = offset % field_alignment;
        if (rem != 0) {
            // Align forward.
            offset += field_alignment - rem;
        }
        field.offset = @intCast(offset);
        offset += field.type.size();
    }

    const rem = offset % alignment;
    if (rem > 0) {
        offset += alignment - rem;
    }

    try checkValueSize(c, @ptrCast(struct_t), offset, @ptrCast(decl));
    struct_t.alignment = alignment;
    struct_t.size = @intCast(offset);
    struct_t.fields_ptr = fields.ptr;
    struct_t.fields_len = @intCast(fields.len);
    struct_t.field_state_len = field_state_len;
    struct_t.embedded_fields_ptr = embedded_fields.ptr;
    struct_t.embedded_fields_len = @intCast(embedded_fields.len);
    struct_t.resolving_struct = false;

    if (!has_borrow_child) {
        // When a type argument is a borrow but no field is one, the borrows are behind a pointer (`[]&int`,
        // `Array[Holder]`), where their lifetime and exclusivity are not checked.
        if (struct_t.base.sym().instance) |inst| {
            for (inst.params, 0..) |param, i| {
                if (inst.param_types[i].id() != bt.Type) continue;
                const arg_t = param.asPtr(*cy.Type);
                if (arg_t.kind() == .struct_t and !arg_t.isResolved()) {
                    // Not known yet (`type Tree: kids []Tree`). Checked when the argument is resolved.
                    try c.compiler.pending_buffer_args.append(c.alloc, .{ .inst_t = &struct_t.base, .arg_t = arg_t });
                    continue;
                }
                const is_borrow = arg_t.kind() == .borrow or arg_t.kind() == .ex_borrow or
                    (arg_t.isResolved() and arg_t.info.borrow_only);
                if (!is_borrow) continue;
                return reportBorrowInBuffer(c, &struct_t.base, arg_t, @ptrCast(decl));
            }
        }
    } else {
        // The last one is the outermost (`Map[int, Tree]`, not the `HashMap` it is made of).
        var i = c.compiler.pending_buffer_args.items.len;
        while (i > 0) {
            i -= 1;
            const pending = c.compiler.pending_buffer_args.items[i];
            if (pending.arg_t != &struct_t.base) continue;
            return reportBorrowInBuffer(c, pending.inst_t, &struct_t.base, @ptrCast(decl));
        }
    }
    struct_t.base.info.borrow_only = has_borrow_child;
    struct_t.base.info.ex_borrow = has_ex_borrow_child;

    const sym = struct_t.base.sym();
    const has_user_deinit = sym.has_decl("@deinit");
    struct_t.base.info.managed = has_managed_child or has_user_deinit;

    try resolve_type_info(c, sym, &struct_t.base.info, has_copy_child, has_no_copy_child, decl.name);

    // A slice copies its elements: a resize of a shared slice clones the buffer.
    if (sym.instance) |inst| {
        if (inst.data.sym.template == c.sema.slice_tmpl) {
            const arg_t = inst.params[0].asPtr(*cy.Type);
            if (arg_t.kind() == .struct_t and !arg_t.isResolved()) {
                // Not known yet (`type Tree: kids []Tree`). Checked when the argument is resolved.
                try c.compiler.pending_slice_args.append(c.alloc, .{ .inst_t = &struct_t.base, .arg_t = arg_t });
            } else if (arg_t.isResolved() and arg_t.info.no_copy) {
                return reportNoCopyInSlice(c, &struct_t.base, arg_t, @ptrCast(decl));
            }
        }
    }
    if (struct_t.base.info.no_copy) {
        for (c.compiler.pending_slice_args.items) |pending| {
            if (pending.arg_t != &struct_t.base) continue;
            return reportNoCopyInSlice(c, pending.inst_t, &struct_t.base, @ptrCast(decl));
        }
    }

    if (has_ct_child) {
        struct_t.base.info.ct = true;
    }
}

/// For Option/Result.
fn resolve_type_info2(c: *cy.Chunk, info: *cy.types.TypeInfo, has_copy_child: bool, has_no_copy_child: bool) !void {
    _ = c;
    if (has_no_copy_child) {
        info.no_copy = true;
    }

    if (!info.no_copy) {
        info.copy_base = has_copy_child;
        info.copy_user = false;
    }
}

fn resolve_type_info(c: *cy.Chunk, sym: *cy.sym.TypeSym, info: *cy.types.TypeInfo, has_copy_child: bool, has_no_copy_child: bool, node: *ast.Node) !void {
    const has_user_copy = sym.has_decl("@copy");

    if (info.no_copy) {
        if (has_user_copy) {
            return c.reportError("Cannot override `@copy` for a type that implements `NoCopy`.", node);
        }
    } else {
        if (has_no_copy_child) {
            info.no_copy = true;
        }
        // A copy byte for byte would destruct the same resource twice: a type with a `@deinit` copies only with its own
        // `@copy`, and without one it moves like a `NoCopy` type (N-260). The types of core (`Slice`, `RtBorrow`) copy
        // their members by design and their `@deinit` releases what each copy holds. Other builtin modules get the rule
        // (`cy.VM`, whose copy freed the VM twice).
        if (!has_user_copy and sym.has_decl("@deinit") and sym.head.getRootChunk() != c.compiler.builtins_chunk) {
            info.no_copy_deinit = !info.no_copy;
            info.no_copy = true;
        }
    }

    if (!info.no_copy) {
        info.copy_base = has_copy_child;
        info.copy_user = has_user_copy;
    }
}

pub fn resolve_type_impls(c: *cy.Chunk, type_: *cy.Type, impl_decls: []*ast.ImplDecl) !void {
    const impls = try c.alloc.alloc(cy.types.Impl, impl_decls.len);
    errdefer c.alloc.free(impls);

    var no_copy = false;
    var n: usize = 0;
    for (impl_decls) |impl| {
        if (try resolveOpsImpl(c, type_, impl)) {
            // Not a trait: the operators are recorded on the type.
            continue;
        }
        const i = n;
        n += 1;
        const trait_t = try cte.eval_type2(c, false, impl.trait);
        if (trait_t.kind() != .generic_trait) {
            return c.reportErrorFmt("Expected `{}` to be a trait, found {}.", &.{v(trait_t.name()), v(trait_t.kind())}, @ptrCast(impl.trait));
        }
        if (trait_t.id() == bt.NoCopy) {
            no_copy = true;
        }

        impls[i] = .{
            .trait = trait_t.cast(.generic_trait),
            .funcs = &.{},
        };

        // Ensure the methods are reserved if this is a template type instance.
        if (type_.sym().instance != null) {
            try ensure_resolved_type(c, trait_t, impl.trait);
            for (trait_t.cast(.generic_trait).members()) |member| {
                _ = try c.getResolvedSym(&type_.sym().head, member.func.name(), impl.trait);
            }
        }
        try reserveDefaultMethods(c, type_, trait_t.cast(.generic_trait), impl.trait);
    }

    type_.info.no_copy = no_copy;
    const impls_len = n;
    // `with Ops` takes no entry: the array keeps the length that `freeImpls` gives back.
    const final_impls = if (n == impls.len) impls else try c.alloc.realloc(impls, n);

    switch (type_.kind()) {
        .struct_t => {
            const struct_t = type_.cast(.struct_t);
            struct_t.impls_ptr = final_impls.ptr;
            struct_t.impls_len = @intCast(impls_len);
        },
        .enum_t => {
            const enum_t = type_.cast(.enum_t);
            enum_t.impls_ptr = final_impls.ptr;
            enum_t.impls_len = @intCast(impls_len);
        },
        .choice => {
            const choice_t = type_.cast(.choice);
            choice_t.impls_ptr = final_impls.ptr;
            choice_t.impls_len = @intCast(impls_len);
        },
        else => {
            return error.TODO;
        },
    }
}

/// Handles `with Ops[`+`, `<`]`: records in `Struct.field_ops` the operators that the newtype `type_` takes from the
/// type of its field. Returns false for any other impl. `Ops` is a marker trait of core that a type does not
/// implement. The field is checked once the fields are resolved (`checkOpsField`).
fn resolveOpsImpl(c: *cy.Chunk, type_: *cy.Type, impl: *ast.ImplDecl) !bool {
    const name_n = switch (impl.trait.type()) {
        .index_expr => impl.trait.cast(.index_expr).left,
        .ident => impl.trait,
        else => return false,
    };
    if (name_n.type() != .ident or !std.mem.eql(u8, name_n.cast(.ident).name.slice(), "Ops")) return false;
    // A trait of the script named `Ops` is an ordinary trait.
    const sym = try cte.evalSym(c, name_n);
    if (sym != c.sema.ops_sym) return false;

    if (impl.trait.type() != .index_expr or impl.trait.cast(.index_expr).args.len == 0) {
        return c.reportError("Expected operators: `with Ops[`+`, `<`]`.", impl.trait);
    }
    if (type_.kind() != .struct_t) {
        return c.reportError("`with Ops` is for a newtype, a tuple with one field: `type Meters(float)`.", impl.trait);
    }
    const struct_t = type_.cast(.struct_t);
    for (impl.trait.cast(.index_expr).args.slice()) |arg| {
        const op_name = switch (arg.type()) {
            .raw_string_lit => arg.cast(.raw_string_lit).asRawString(),
            else => return c.reportError("Expected an operator in backquotes: `with Ops[`+`, `<`]`.", arg),
        };
        const op = fieldOp(op_name) orelse {
            if (std.mem.eql(u8, op_name, "==") or std.mem.eql(u8, op_name, "!=")) {
                return c.reportError("A newtype compares with `==` and `!=` without `Ops`.", arg);
            }
            return c.reportErrorFmt("`{}` is not an operator of `Ops`, which takes the arithmetic, bitwise and ordering operators: `+ - * / % ** && || ~ << >> < <= > >=`.", &.{v(op_name)}, arg);
        };
        if (struct_t.takesOp(op)) {
            return c.reportErrorFmt("`{}` is listed twice.", &.{v(op_name)}, arg);
        }
        struct_t.field_ops |= @as(u32, 1) << @as(u5, @intCast(@intFromEnum(op)));
    }
    return true;
}

fn fieldOp(name: []const u8) ?cy.BinaryExprOp {
    const ops = [_]cy.BinaryExprOp{
        .plus, .minus, .star, .slash, .percent, .pow, .bitwiseAnd, .bitwiseOr, .bitwiseXor,
        .bitwiseLeftShift, .bitwiseRightShift, .less, .less_equal, .greater, .greater_equal,
    };
    for (ops) |op| {
        if (std.mem.eql(u8, op.name(), name)) return op;
    }
    return null;
}

/// Checks that the newtype of `with Ops` has one field of a number type and declares no method for an operator it
/// lists.
fn checkOpsField(c: *cy.Chunk, struct_t: *cy.types.Struct, decl: *ast.StructDecl) !void {
    if (struct_t.field_ops == 0) return;
    var borrow_n: *ast.Node = @ptrCast(decl);
    for (decl.impls.slice()) |impl| {
        if (impl.trait.type() == .index_expr) borrow_n = impl.trait;
    }
    const fields = struct_t.fields();
    if (fields.len != 1) {
        return c.reportErrorFmt("`with Ops` is for a newtype, a tuple with one field: `type Meters(float)`. `{}` has {} fields.", &.{v(struct_t.base.name()), v(fields.len)}, borrow_n);
    }
    // An error set is a `.raw` type too, but its values are names, not numbers.
    const is_number = switch (fields[0].type.kind()) {
        .int, .float => true,
        .raw => cy.types.errSetOf(fields[0].type) == null,
        else => false,
    };
    if (!is_number) {
        const field_name = try c.sema.allocTypeName(fields[0].type);
        defer c.alloc.free(field_name);
        return c.reportErrorFmt("`with Ops` takes the operators of a number type, and `{}` wraps `{}`. Declare the operator as a method.", &.{v(struct_t.base.name()), v(field_name)}, borrow_n);
    }
    const mod = struct_t.base.sym().getMod();
    for (0..@intFromEnum(cy.BinaryExprOp.dummy)) |i| {
        const op: cy.BinaryExprOp = @enumFromInt(i);
        if (!struct_t.takesOp(op)) continue;
        if (mod.getSym(op.name()) != null) {
            return c.reportErrorFmt("`{}` declares the operator `{}` and also lists it in `Ops`.", &.{v(struct_t.base.name()), v(op.name())}, borrow_n);
        }
    }
}

/// Gives `type_` the default methods of `trait_t` that it does not define. Each one becomes a method of `type_`
/// with the receiver `&type_` and the body of the trait's method. A direct call and the vtable of the type
/// (`Compiler.resolveImplFuncs`) then find it like a method that the type declares. Inside the body `self` is
/// the receiver as `&Dyn[Trait]` (`sema_local.semaMethodBody2`).
///
/// What a member of the type with the same name does to the default:
/// - A method with the same parameter types keeps the default out. It is the type's own version. When its return
///   type differs, the usual `does not implement` error follows.
/// - A method with other parameters is another overload, and the default is added next to it.
/// - A member that is not a method (a field, a function without a receiver) keeps the default out whatever its
///   signature.
fn reserveDefaultMethods(c: *cy.Chunk, type_: *cy.Type, trait_t: *cy.types.GenericTrait, node: *ast.Node) !void {
    const trait_decl = trait_t.base.sym().decl orelse return;
    if (trait_decl.type() != .trait_decl) return;
    const has_default = for (trait_decl.cast(.trait_decl).funcs.slice()) |func_decl| {
        if (func_decl.hasBody()) break true;
    } else false;
    if (!has_default) return;

    try ensure_resolved_type(c, &trait_t.base, node);
    const sym = type_.sym();
    for (trait_t.members()) |member| {
        const decl = member.func.decl.?.cast(.funcDecl);
        if (!decl.hasBody()) continue;
        // A method with a template parameter was resolved as a function template. It has no signature to copy.
        if (member.func.type != .trait) {
            return c.reportError("A default method of a trait cannot have a template parameter.", @ptrCast(decl));
        }
        const name = member.func.name();
        const trait_sig = member.func.sig;
        if (sym.getMod().getSym(name)) |existing| {
            if (existing.type != .func) continue;
            // The methods of the type are compared by their parameters, so their signatures are needed now.
            // The default is added to the same list, which is why the taken overload is looked up first.
            var taken = false;
            var next: ?*cy.Func = existing.cast(.func).first;
            while (next) |func| : (next = func.next) {
                if (!func.isMethod()) {
                    taken = true;
                    break;
                }
                try sema_resolve.ensure_resolved_func(c, func, false, node);
                // A function template has no signature to compare.
                if (func.type == .generic) continue;
                if (!sameMethodParams(trait_sig, func.sig)) continue;
                taken = true;
                const other = func.default_trait orelse break;
                // The same trait listed again. Its default is already there.
                if (other == trait_t) break;
                const type_name = try c.sema.allocTypeName(type_);
                defer c.alloc.free(type_name);
                const other_name = try c.sema.allocTypeName(&other.base);
                defer c.alloc.free(other_name);
                const trait_name = try c.sema.allocTypeName(&trait_t.base);
                defer c.alloc.free(trait_name);
                return c.reportErrorFmt("`{}` gets the default method `{}` from both `{}` and `{}`. Declare `{}` for `{}` to say what it does.", &.{
                    v(type_name), v(name), v(other_name), v(trait_name), v(name), v(type_name),
                }, node);
            }
            if (taken) continue;
        }

        const start = c.func_param_stack.items.len;
        defer c.func_param_stack.items.len = start;
        try c.func_param_stack.append(c.alloc, sema.FuncParam.init(try sema.getBorrowType(c, type_)));
        try c.func_param_stack.appendSlice(c.alloc, trait_sig.params()[1..]);
        // A trait method returns what it borrows from its receiver unless another parameter is `scope`
        // (`fn via() -> scope &It`). The copy names that receiver, so a call marks what it lends (N-335).
        const scope_param_idx: ?u8 = if (trait_sig.scope_param_idx != cy.NullU8)
            trait_sig.scope_param_idx
        else if (decl.scope_ret)
            0
        else
            null;
        const sig = try c.sema.ensureFuncSig2(c.func_param_stack.items[start..], trait_sig.ret, false, scope_param_idx);

        const func = try cy.module.reserveDefaultMethod(c, &sym.head, name, decl, trait_t);
        try c.resolveUserFunc(func, sig);
    }
}

/// Whether two method signatures take the same parameters after the receiver. The return type is not compared,
/// because overloads cannot differ only in their return type (`module.resolveFunc`).
fn sameMethodParams(a: *cy.FuncSig, b: *cy.FuncSig) bool {
    const a_params = a.params()[1..];
    const b_params = b.params()[1..];
    if (a_params.len != b_params.len) return false;
    for (a_params, b_params) |a_param, b_param| {
        if (a_param.get_type() != b_param.get_type()) return false;
    }
    return true;
}

pub fn resolveFuncType(c: *cy.Chunk, func_type: *ast.FuncType) !*cy.FuncSig {
    if (func_type.extern_) |attr| {
        // A `none` of an extern function type is a null address that a call jumps to.
        if (c.compiler.config.deny_ffi and !sema_expr.isBuiltinModuleNode(c, @ptrCast(func_type))) {
            return sema_resolve.reportDenyFfi(c, @ptrCast(attr));
        }
    }
    const start = c.func_param_stack.items.len;
    defer c.func_param_stack.items.len = start;

    for (func_type.params.slice()) |param| {
        var param_t: *cy.Type = undefined;
        if (param.type) |type_spec| {
            param_t = try cte.eval_type2(c, false, type_spec);
        } else {
            param_t = try cte.eval_type2(c, false, param.name_type);
        }
        try requireValueType(c, param_t, param_type_what, param.type orelse param.name_type);

        // `fn(sink str) -> int`: the function owns the argument, so its value has another type than `fn(str) -> int`.
        try c.func_param_stack.append(c.alloc, .init2(param_t, param.sink_param));
    }

    // Get return type. A return type may name a template parameter that is not bound yet (`op fn() -> T` after
    // `%T type`). It then makes the whole function type dependent, as a parameter type does in `fn(T) -> T`.
    // `resolveAnyParamType` evaluates the function type again once the arguments before it are bound.
    const ret_t = if (func_type.ret) |ret| try cte.evalType(c, ret) else c.sema.void_t;
    if (func_type.ret) |ret| try requireValueType(c, ret_t, "a return type", ret);
    if (ret_t.info.borrow_only) {
        // A call of a function value does not tie its result to an argument (`module.resolveUserLambda`).
        const what: []const u8 = if (ret_t.kind() == .borrow) "a borrow" else "a borrow container";
        return c.reportErrorFmt("A function type cannot return {}. Only a named function with a `scope` parameter and a `scope` return type can.", &.{v(what)}, func_type.ret orelse @ptrCast(func_type));
    }
    try sema_local.checkParamLimit(c, c.func_param_stack.items.len - start, @ptrCast(func_type));
    return c.sema.ensureFuncSig2(@ptrCast(c.func_param_stack.items[start..]), ret_t, func_type.extern_ != null, null);
}

/// The size limit of a value type in bytes. Bytecode operands that hold the size of a value or a byte offset into it
/// (`new`, `load_n`, `store_n`, field offsets) are 16 bits wide (N-24).
pub const max_value_size: usize = std.math.maxInt(u16);

/// Reports an error when `type_` has no size. A trait or a function symbol (`fnsym`) is not a value, and a layout that
/// holds one would panic in `Type.size`.
pub fn requireSize(c: *cy.Chunk, type_: *cy.Type, what: []const u8, node: *ast.Node) !void {
    if (type_.has_size()) return;
    const name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(name);
    return c.reportErrorFmt("The type `{}` has no size. It cannot be {}.", &.{v(name), v(what)}, node);
}

/// The `what` argument of `requireValueType` for a parameter.
pub const param_type_what = "the type of a parameter";

/// Reports an error when `type_` is a trait, `Any` or `Dyn[T]`. These only name what a value implements or constrain a
/// type, so a parameter, a return slot or a variable of such a type has no layout (N-101, N-102). A trait as the type
/// of a parameter of a named function is not checked here, because it makes the function generic.
pub fn requireValueType(c: *cy.Chunk, type_: *cy.Type, what: []const u8, node: *ast.Node) !void {
    if (!isValueless(type_)) return;
    // The compile-time functions of `meta` (`access`, `eval`, `field_default`) declare `-> Any`.
    if (type_.id() == bt.Any and node.type() == .ident and std.mem.eql(u8, node.as_name(), "Any") and c.compiler.chunks.items[node.src()].is_builtin) return;
    const name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(name);
    switch (type_.kind()) {
        .dyn_trait => return c.reportErrorFmt("The type `{}` has no size. It cannot be {}. Use a reference `^{}` or a borrow `&{}`.", &.{v(name), v(what), v(name), v(name)}, node),
        .generic_trait => return c.reportErrorFmt("The trait `{}` is not the type of a value. It cannot be {}. Use a reference `^Dyn[{}]` or a borrow `&Dyn[{}]`.", &.{v(name), v(what), v(name), v(name)}, node),
        else => {
            const hint: []const u8 = if (std.mem.eql(u8, what, param_type_what)) " A function parameter of any type is written `x %T`." else "";
            return c.reportErrorFmt("`Any` is not the type of a value. It cannot be {}. It only constrains a template parameter, such as `[T Any]`.{}", &.{v(what), v(hint)}, node);
        },
    }
}

/// Reports an error when `^T`, `&T`, `&&T` or `Ptr[T]` points to `Any` or a trait, because no value has such a type
/// (N-132). `Dyn[Shape]` is allowed: it is what a trait reference points to. A trait in `&&T` is reported by the loader
/// of that type (`core.zig` `createExBorrowType`).
fn requirePointee(c: *cy.Chunk, inst: *cy.Instance, fallback: *ast.Node) !void {
    const template = inst.data.sym.template;
    const what = if (template == c.sema.ref_tmpl)
        "the target of a reference"
    else if (template == c.sema.borrow_tmpl or template == c.sema.ex_borrow_tmpl)
        "the target of a borrow"
    else if (template == c.sema.ptr_tmpl)
        "the element of a pointer"
    else
        return;
    const child_t = inst.params[0].asPtr(*cy.Type);
    if (child_t.kind() == .dyn_trait) return;
    if (child_t.kind() == .generic_trait and template == c.sema.ex_borrow_tmpl) return;
    try requireValueType(c, child_t, what, inst.siteIn(c.compiler) orelse fallback);
}

/// Reports a type argument that no value has (`isValueless`) in an instance of a struct template of core. These
/// templates (`Slice`, `Map`, `Set`, `Future`, ...) hold values of their type arguments. The fields alone do not show
/// it: `Slice[T]` has a `Ptr[T]`, and `Map` reads a value only in its methods (N-132).
fn requireHeldTypes(c: *cy.Chunk, inst: *cy.Instance, fallback: *ast.Node) !void {
    const template = inst.data.sym.template;
    if (template.head.declNode().src() != c.compiler.builtins_chunk.id) return;
    for (inst.params, inst.param_types) |param, param_t| {
        if (param_t.id() != bt.Type) continue;
        const arg_t = param.asPtr(*cy.Type);
        // The template only points to the value.
        if (arg_t.kind() == .dyn_trait and template == c.sema.ref_child_tmpl) continue;
        if (!isValueless(arg_t)) continue;
        const node = inst.siteIn(c.compiler) orelse fallback;
        const name = try c.sema.allocTypeName(inst.data.sym.sym.cast(.type).type);
        defer c.alloc.free(name);
        const arg_name = try c.sema.allocTypeName(arg_t);
        defer c.alloc.free(arg_name);
        // Not `requireValueType`, which also suggests a borrow: these types do not hold one.
        switch (arg_t.kind()) {
            .dyn_trait => return c.reportErrorFmt("The type `{}` has no size. It cannot be held by `{}`. Use a reference `^{}`.", &.{v(arg_name), v(name), v(arg_name)}, node),
            .generic_trait => return c.reportErrorFmt("The trait `{}` is not the type of a value. It cannot be held by `{}`. Use a reference `^Dyn[{}]`.", &.{v(arg_name), v(name), v(arg_name)}, node),
            else => return c.reportErrorFmt("`Any` is not the type of a value. It cannot be held by `{}`. It only constrains a template parameter, such as `[T Any]`.", &.{v(name)}, node),
        }
    }
}

/// Whether no value has the type `type_`: `Any`, a trait or `Dyn[T]`.
fn isValueless(type_: *cy.Type) bool {
    return type_.kind() == .dyn_trait or type_.kind() == .generic_trait or type_.id() == bt.Any;
}

fn checkValueSize(c: *cy.Chunk, type_: *cy.Type, size: usize, node: *ast.Node) !void {
    if (size <= max_value_size) {
        return;
    }
    const name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(name);
    if (size == std.math.maxInt(usize)) {
        return c.reportErrorFmt("The type `{}` is too large. A value can have at most 65535 bytes. Keep large data in a slice (`[]T`).", &.{v(name)}, node);
    }
    return c.reportErrorFmt("The type `{}` is too large: it has {} bytes, and a value can have at most 65535. Keep large data in a slice (`[]T`).", &.{v(name), v(size)}, node);
}

pub fn resolvePartialVectorType(c: *cy.Chunk, array_t: *cy.types.PartialVector, decl: *ast.Node) !void {
    if (array_t.base.isResolved()) {
        return;
    }

    try ensure_resolved_type(c, array_t.elem_t, decl);
    try requireSize(c, array_t.elem_t, "the element of a vector", decl);
    const has_managed_child = array_t.elem_t.isManaged();
    const has_copy_child = array_t.elem_t.has_copy_ctor();
    const elem_size = array_t.elem_t.size();
    const size = std.math.add(usize, 8, std.math.mul(usize, elem_size, array_t.n) catch std.math.maxInt(usize)) catch std.math.maxInt(usize);
    try checkValueSize(c, @ptrCast(array_t), size, decl);
    array_t.size = size;

    array_t.base.info.managed = has_managed_child;
    array_t.base.info.copy_base = has_copy_child;
    array_t.base.info.copy_user = false;
    // A vector of elements that cannot be copied (`[2]R` with `R` `NoCopy`) cannot be copied either: it moves.
    array_t.base.info.no_copy = array_t.elem_t.info.no_copy;
    // A vector of borrows (`[2]&int`) holds the borrows like a struct with borrow fields.
    array_t.base.info.borrow_only = array_t.elem_t.info.borrow_only;
    array_t.base.info.ex_borrow = array_t.elem_t.info.ex_borrow;
    array_t.base.info.resolved = true;
}

pub fn resolveVectorType(c: *cy.Chunk, array_t: *cy.types.Vector, decl: *ast.Node) !void {
    if (array_t.base.isResolved()) {
        return;
    }

    try ensure_resolved_type(c, array_t.elem_t, decl);
    try requireSize(c, array_t.elem_t, "the element of a vector", decl);
    const has_managed_child = array_t.elem_t.isManaged();
    const has_copy_child = array_t.elem_t.has_copy_ctor();
    const elem_size = array_t.elem_t.size();
    const size = std.math.mul(usize, elem_size, array_t.n) catch std.math.maxInt(usize);
    try checkValueSize(c, @ptrCast(array_t), size, decl);
    array_t.size = size;

    array_t.base.info.managed = has_managed_child;
    array_t.base.info.copy_base = has_copy_child;
    array_t.base.info.copy_user = false;
    // A vector of elements that cannot be copied (`[2]R` with `R` `NoCopy`) cannot be copied either: it moves.
    array_t.base.info.no_copy = array_t.elem_t.info.no_copy;
    // A vector of borrows (`[2]&int`) holds the borrows like a struct with borrow fields.
    array_t.base.info.borrow_only = array_t.elem_t.info.borrow_only;
    array_t.base.info.ex_borrow = array_t.elem_t.info.ex_borrow;
    array_t.base.info.resolved = true;
}

pub fn resolveResultType(c: *cy.Chunk, res_t: *cy.types.Result, decl: *ast.Node) !void {
    if (res_t.base.isResolved()) {
        return;
    }
    // `Infer` stands for `%E` of `%E!%T` while a parameter type is evaluated before `E` is bound.
    if (!cy.types.isErrorValueType(res_t.err_t) and !(res_t.err_t.id() == bt.Infer and c.infer_hint)) {
        const name = try c.sema.allocTypeName(res_t.err_t);
        defer c.alloc.free(name);
        return c.reportErrorFmt("The error type of a result (`Result[T, E]`) must be `error` or an error set, found `{}`.", &.{v(name)}, decl);
    }

    // Tag field.
    const alignment: u8 = 8;
    var size: usize = 8;

    // Payload field.
    try ensure_resolved_type(c, res_t.child_t, decl);
    try requireSize(c, res_t.child_t, "the payload of a result", decl);
    const has_managed_payload = res_t.child_t.isManaged();
    const has_copy_payload = res_t.child_t.has_copy_ctor();
    const has_no_copy_payload = res_t.child_t.info.no_copy;
    var payload_size = res_t.child_t.size();
    if (payload_size < 8) {
        payload_size = 8;
    }
    size += payload_size;

    if (res_t.child_t.alignment() > alignment) {
        std.debug.panic("Unsupported alignment.", .{});
    }

    const rem = size % alignment;
    if (rem > 0) {
        size += alignment - rem;
    }

    const sym = res_t.base.sym();
    _ = sym;
    // _ = try c.declareChoiceCase(@ptrCast(sym), "none", @ptrCast(res_t), 0, c.sema.void_t, decl);
    // _ = try c.declareChoiceCase(@ptrCast(sym), "some", @ptrCast(res_t), 1, res_t.child_t, decl);

    try checkValueSize(c, @ptrCast(res_t), size, decl);
    res_t.size = @intCast(size);
    res_t.alignment = alignment;
    res_t.fields_arr[0] = .{ .sym = undefined, .type = c.sema.i64_t, .offset = 0 };
    res_t.fields_arr[1] = .{ .sym = undefined, .type = res_t.child_t, .offset = 8 };

    res_t.cases_arr[0] = .{ .sym=null, .name_ptr="error", .name_len="error".len, .payload_t = res_t.err_t, .val = 0 };
    res_t.cases_arr[1] = .{ .sym=null, .name_ptr="result", .name_len="result".len, .payload_t = res_t.child_t, .val = 1 };

    res_t.base.info.managed = has_managed_payload;
    // `!&T` holds the borrow like `?&T` (`resolve_option_type`).
    res_t.base.info.borrow_only = res_t.child_t.info.borrow_only;
    res_t.base.info.ex_borrow = res_t.child_t.info.ex_borrow;

    try resolve_type_info2(c, &res_t.base.info, has_copy_payload, has_no_copy_payload);

    res_t.base.info.resolved = true;
}

pub fn resolveOptionType(c: *cy.Chunk, option_t: *cy.types.Option, decl: *ast.Node) !void {
    if (option_t.base.isResolved()) {
        return;
    }

    if (option_t.zero_union) {
        // Payload field.
        try ensure_resolved_type(c, option_t.child_t, decl);
        std.debug.assert(option_t.child_t.size() == 8 or option_t.child_t.size() == 4);
        option_t.size = @intCast(option_t.child_t.size());
        option_t.alignment = option_t.child_t.alignment();
    } else {
        // Tag field.
        const alignment: u8 = 8;
        var size: usize = 8;

        // Payload field.
        try ensure_resolved_type(c, option_t.child_t, decl);
        if (!option_t.child_t.has_size()) {
            const name = try c.sema.allocTypeName(option_t.child_t);
            defer c.alloc.free(name);
            return c.reportErrorFmt("The type `{}` has no size, so an option cannot hold it.", &.{cy.fmt.v(name)}, decl);
        }
        size += option_t.child_t.size();

        if (option_t.child_t.alignment() > alignment) {
            std.debug.panic("Unsupported alignment.", .{});
        }

        const rem = size % alignment;
        if (rem > 0) {
            size += alignment - rem;
        }
        try checkValueSize(c, @ptrCast(option_t), size, decl);
        option_t.size = @intCast(size);
        option_t.alignment = alignment;
        option_t.fields_arr[0] = .{ .sym = undefined, .type = c.sema.i64_t, .offset = 0 };
        option_t.fields_arr[1] = .{ .sym = undefined, .type = option_t.child_t, .offset = 8 };
    }
    const has_managed_child = option_t.child_t.isManaged();
    const has_copy_child = option_t.child_t.has_copy_ctor();
    const has_no_copy_payload = option_t.child_t.info.no_copy;

    option_t.base.info.managed = has_managed_child;
    // `?&T` holds the borrow, so it is bound to the borrowed value's lifetime like `&T`. It cannot be lifted,
    // returned without `scope`, carried over by the REPL or taken by a generator.
    option_t.base.info.borrow_only = option_t.child_t.info.borrow_only;
    option_t.base.info.ex_borrow = option_t.child_t.info.ex_borrow;

    try resolve_type_info2(c, &option_t.base.info, has_copy_child, has_no_copy_payload);

    option_t.base.info.resolved = true;
}

pub fn reserve_trait_type(c: *cy.Chunk, decl: *ast.TraitDecl) !*cy.sym.TypeSym {
    const name = decl.name.as_name();

    const type_id = try resolveTypeIdFromDecl(c, c, name, decl.attrs.slice(), @ptrCast(decl));
    const new_t = try c.sema.createTypeWithId(.generic_trait, type_id, .{
        .impls = undefined,
    });
    new_t.info.generic = true;
    new_t.cast(.generic_trait).zimpls().* = .{};
    const sym = try c.reserveTypeSym(@ptrCast(c.sym), name, new_t, @ptrCast(decl));
    return sym;
}

fn findInferParams(c: *cy.Chunk, node: *ast.Node) !void {
    switch (node.type()) {
        .infer_param => {
            const name = node.cast(.infer_param).name.as_name();
            const ctx = sema_resolve.getResolveContext(c);
            if (ctx.hasCtParam(name)) {
                return c.reportErrorFmt("The template parameter `{}` is already declared. Write `{}` without `%` to use it.", &.{cy.fmt.v(name), cy.fmt.v(name)}, node);
            }

            // Building template params for `resolveFuncSig`.
            try c.func_template_param_stack.append(c.alloc, .{
                .anonymous = false,
                .name = name,
                .type_idx = undefined,
            });

            const value = cy.TypeValue.init(c.sema.type_t, cy.Value.initPtr(c.sema.dependent_t));
            try ctx.initCtParam(c.alloc, name, value);
        },
        .index_expr => {
            const index_expr = node.cast(.index_expr);
            for (index_expr.args.slice()) |arg| {
                try findInferParams(c, arg);
            }
        },
        .ref => {
            const ref = node.cast(.ref);
            try findInferParams(c, ref.child);
        },
        .borrow => {
            const borrow = node.cast(.borrow);
            try findInferParams(c, borrow.child);
        },
        .ex_borrow => {
            try findInferParams(c, node.cast(.ex_borrow).child);
        },
        .option_type => {
            try findInferParams(c, node.cast(.option_type).child);
        },
        .error_union => {
            // `E!%T` and `%E!%T`.
            const eu = node.cast(.error_union);
            try findInferParams(c, eu.err);
            try findInferParams(c, eu.child);
        },
        .unary_expr => {
            // `!%T`. The result type is parsed as a unary expression.
            const unary = node.cast(.unary_expr);
            if (unary.op == .lnot) {
                try findInferParams(c, unary.child);
            }
        },
        .span_type => {
            const span_type = node.cast(.span_type);
            try findInferParams(c, span_type.child);
        },
        .slice_type => {
            const slice_type = node.cast(.slice_type);
            try findInferParams(c, slice_type.child);
        },
        .vector_type => {
            const vector_t = node.cast(.vector_type);
            try findInferParams(c, vector_t.child);
            try findInferParams(c, vector_t.n);
        },
        .partial_vector_type => {
            const vector_t = node.cast(.partial_vector_type);
            try findInferParams(c, vector_t.child);
            try findInferParams(c, vector_t.n);
        },
        .fn_type => {
            // `f fn(T) -> %U`. Inferred from the function type of the argument.
            const func_type = node.cast(.fn_type);
            for (func_type.params.slice()) |param| {
                try findInferParams(c, param.type orelse param.name_type);
            }
            if (func_type.ret) |ret| {
                try findInferParams(c, ret);
            }
        },
        .binExpr => {
            // `[%N + 1]T`. Declared here so that a call says which parameter it cannot infer.
            const bin = node.cast(.binExpr);
            try findInferParams(c, bin.left);
            try findInferParams(c, bin.right);
        },
        else => {
        },
    }
}

/// Handles generic and dependent types. `template_param` is for a parameter in brackets (`[T Any]`), where `node` is the
/// constraint.
pub fn resolveAnyParamType(c: *cy.Chunk, param_idx: usize, resolve_new_type: bool, node: *ast.Node, template_param: bool, comptime variant: bool) !*cy.Type {
    const res = evalTypeInferMode(c, .param, resolve_new_type, node) catch |err| {
        if (err == error.FoundDependentType) {
            try findInferParams(c, node);
            return c.sema.dependent_t;
        } else if (err == error.FoundInferParam) {
            try findInferParams(c, node);
            return c.sema.infer_t;
        } else {
            return err;
        }
    };
    if (!template_param and res.kind() != .generic_trait) {
        try requireValueType(c, res, param_type_what, node);
    }
    if (res.is_generic()) {
        if (!variant) {
            // Push a canonical name based on the param index.
            const anonymous_name = try c.alloc.print("{}", .{param_idx});
            c.func_template_param_stack.append(c.alloc, .{
                .anonymous = true,
                .name = anonymous_name,
                .type_idx = undefined,
            }) catch |err| {
                c.alloc.free(anonymous_name);
                return err;
            };
        } else {
            // Lookup anonymous parameter.
            var buf: [20]u8 = undefined;
            const anonymous_name = try std.mem.print(&buf, "{}", .{param_idx});
            const ctx = sema_resolve.getResolveContext(c);
            const param = b: {
                if (ctx.type == .func) {
                    if (ctx.data.func.instance) |instance| {
                        if (instance.getParam(anonymous_name)) |param| break :b param;
                    }
                }
                // The function was not declared as a template: a type argument of its parent made this parameter
                // a trait (`Map[SomeTrait, int]`).
                const name = try c.sema.allocTypeName(res);
                defer c.alloc.free(name);
                return c.reportErrorFmt("Expected the type of a value for the parameter. `{}` is a trait.", &.{cy.fmt.v(name)}, node);
            };
            return param.value.asPtr(*cy.Type);
        }
    }
    return res;
}

pub fn resolveReturnType(c: *cy.Chunk, node: ?*ast.Node) anyerror!*cy.Type {
    const n = node orelse {
        return c.sema.void_t;
    };
    const type_ = cte.evalType(c, n) catch |err| {
        if (err == error.FoundDependentType) {
            return c.sema.dependent_t;
        } else {
            return err;
        }
    };
    try checkSigType(c, type_, true, n);
    return type_;
}

/// Handles generic and dependent types.
pub fn resolve_return_type_spec(c: *cy.Chunk, node: ?*ast.Node, resolve_new_type: bool) anyerror!*cy.Type {
    const n = node orelse {
        return c.sema.void_t;
    };
    return evalTypeInferMode(c, .ret, resolve_new_type, n) catch |err| {
        if (err == error.FoundDependentType) {
            return c.sema.dependent_t;
        } else {
            return err;
        }
    };
}

/// Evaluates a type specifier of a function signature. `mode` tells `cte` what an infer parameter (`%T`) means there.
fn evalTypeInferMode(c: *cy.Chunk, mode: sema_resolve.InferParamMode, resolve_new_type: bool, node: *ast.Node) !*cy.Type {
    const prev = sema_resolve.getResolveContext(c).infer_param;
    sema_resolve.getResolveContext(c).infer_param = mode;
    // The resolve stack can grow during the eval. Get the context again.
    defer sema_resolve.getResolveContext(c).infer_param = prev;
    const type_ = try cte.eval_type2(c, resolve_new_type, node);
    try checkSigType(c, type_, mode == .ret, node);
    return type_;
}

/// Reports an error when a parameter or return type is a function symbol. A function symbol only exists at compile
/// time, so a slot for it has no layout (N-27). A return type must also be the type of a value (`requireValueType`).
pub fn checkSigType(c: *cy.Chunk, type_: *cy.Type, ret: bool, node: *ast.Node) !void {
    if (ret) try requireValueType(c, type_, "a return type", node);
    if (type_.kind() != .func_sym) return;
    const name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(name);
    const what = if (ret) "returned" else "passed";
    return c.reportErrorFmt("The type `{}` is a function symbol that exists only at compile time. It cannot be {} at run time. Take it as a `const` template parameter, `type W[const F fnsym(int) -> int]`, or use a function type `fn(int) -> int`.", &.{cy.fmt.v(name), cy.fmt.v(what)}, node);
}

fn resolveCopiedType(c: *cy.Chunk, sym: *cy.sym.TypeSym, src_t: *cy.Type, node: *ast.Node) !void {
    switch (src_t.kind()) {
        .partial_vector,
        .vector,
        .pointer,
        .hostobj,
        .int => {},
        .struct_t => {
            const struct_t = src_t.cast(.struct_t);
            // Declare fields in new sym's module.
            for (struct_t.fields(), 0..) |field, i| {
                const field_name = field.sym.head.name();
                const new_field = try c.declareField(@ptrCast(sym), field_name, i, field.type, node);
                new_field.head.getMetadata().private = field.sym.head.getMetadata().private;
            }

            const copy_t = sym.type.cast(.struct_t);
            copy_t.impls_len = 0;
        },
        else => {
            return c.reportErrorFmt("TODO: {}", &.{v(src_t.kind())}, node);
        },
    }
}

/// Reports a method of `impl_t` that a call through `Dyn[Trait]` cannot use. Such a call passes the address of the
/// implementing value as the receiver, which is a shared borrow `&T`. A method that takes the receiver by value, as
/// `^T` or as a pointer would read the address as something else. An exclusive receiver `&&T` is not reported here but
/// for the type (`Compiler.resolveImplFuncs`).
pub fn checkDynReceivers(c: *cy.Chunk, impl_t: *cy.Type, trait: *cy.types.GenericTrait, node: *ast.Node) !void {
    for (trait.members()) |member| {
        const func = impl_t.get_trait_method_impl(member) orelse continue;
        const receiver = func.sig.params()[0];
        const receiver_t = receiver.get_type();
        if (receiver_t.kind() == .ex_borrow) continue;
        if (receiver_t.kind() == .borrow and !receiver.sink) continue;
        const type_name = try c.sema.allocTypeName(impl_t);
        defer c.alloc.free(type_name);
        const receiver_name = try c.sema.allocTypeName(receiver_t);
        defer c.alloc.free(receiver_name);
        const trait_name = try c.sema.allocTypeName(&trait.base);
        defer c.alloc.free(trait_name);
        const sink: []const u8 = if (receiver.sink) "sink " else "";
        return c.reportErrorFmt("`{}` cannot be used as `Dyn[{}]`. The method `{}` takes the receiver as `{}{}`, but a call through `Dyn` passes a shared borrow `&{}`. Declare the method as `fn (&{}) {}(...)`.", &.{
            v(type_name), v(trait_name), v(func.name()), v(sink), v(receiver_name), v(type_name), v(type_name), v(func.name()),
        }, node);
    }
}

pub fn implements(c: *cy.Chunk, impl_t: *cy.Type, trait: *cy.types.GenericTrait, node: *ast.Node) !bool {
    const impls = trait.zimpls();
    if (impls.contains(impl_t)) {
        return true;
    }

    var res = false;
    switch (impl_t.kind()) {
        .struct_t => {
            const struct_t = impl_t.cast(.struct_t);
            // The traits of a struct are set when it is resolved. A struct that is declared later than its use
            // (a field `w Wrap[I]` above `type I`, with `Wrap[T Num]`) is resolved here, because its list of
            // traits would otherwise be read before it is set. A struct that failed to resolve ends the check.
            if (struct_t.impls_len == cy.NullId) {
                try ensure_resolved_type(c, impl_t, node);
            }
            res = struct_t.implements(trait);
        },
        .enum_t, .choice => {
            try ensure_resolved_type(c, impl_t, node);
            res = impl_t.implementsTrait(trait);
        },
        else => {
        },
    }

    if (!res) {
        if (trait.members_len == 0) {
            // Check implicit trait.
            if (trait.predicate) |predicate| {
                const ct_res = try cte.evalCall(c, predicate, &.{cy.Value.initPtr(impl_t)}, node);
                if (ct_res.resType != .ct_value) {
                    return c.reportErrorFmt("Expected a compile-time value.", &.{}, node);
                }
                if (ct_res.data.ct_value.value.asBool()) {
                    res = true;
                }
            }
        }
    }
    if (res) {
        try impls.put(c.alloc, impl_t, {});
    }
    return res;
}

pub fn ensure_eval_eligible_type(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !void {
    // A type const at the top level is evaluated while declarations are still being resolved, so the
    // argument type (`meta.StructConfig` for `new_struct`) may not be resolved yet.
    try ensure_resolved_type(c, type_, node);
    if (!type_.isConstExpandable()) {
        const name = try c.sema.allocTypeName(type_);
        defer c.alloc.free(name);
        return cte.reportUnevaluable(c, "Expected a type whose values can be made at compile time, found `{}`.", &.{v(name)}, node);
    }
}
