const std = @import("std");
const cy = @import("cyber.zig");
const bt = cy.types.BuiltinTypes;
const ast = cy.ast;
const sema = cy.sema;
const sema_resolve = cy.sema_resolve;
const sema_type = cy.sema_type;
const cte = cy.cte;
const v = cy.fmt.v;

const InstanceType = enum(u8) {
    sym,
    func,
};

pub const Instance = struct {
    type: InstanceType,

    param_types: []const *cy.Type,

    /// Owned params. Can be used to print params along with the template type.
    /// Separated from param names since `params` is used as a variant cache key.
    params: []const cy.Value,

    /// The expansion failed after the instance entered the cache. Its sym or func is reserved but not resolved
    /// and must not be handed out again. Only reached when a compile goes on after an error (`Compiler.recover`)
    /// or a session compiles again after a failed compile.
    failed: bool = false,

    /// `releaseValues` ran. The params are still there but own nothing.
    values_released: bool = false,

    /// The node that first asked for this instance, for the error trace of its body ("While specializing ...").
    /// Valid only in the compile `site_seq` (`Compiler.compile_seq`): an instance outlives the source of a session's
    /// earlier compile.
    site: ?*ast.Node = null,
    site_seq: u32 = 0,
    /// The instance whose body asked for this one.
    site_parent: ?*Instance = null,

    map: union {
        two: struct {
            first: []const u8,
            second: []const u8,
        },
        /// A map is created if more than 2 params.
        map: std.StringHashMapUnmanaged(usize),
    } = undefined,

    data: union {
        sym: struct {
            /// Back link to the template.
            /// Can be used to check what template the symbol comes from. Also used for pushing the variant context.
            template: *cy.sym.Template,
            sym: *cy.Sym,
        },
        func: struct {
            template: *cy.sym.FuncTemplate,
            func: *cy.Func,
        },
    },

    /// `site` if it belongs to the running compile.
    pub fn siteIn(self: *const Instance, compiler: *const cy.Compiler) ?*ast.Node {
        if (self.site_seq != compiler.compile_seq) return null;
        return self.site;
    }

    pub fn initFuncParams(self: *Instance, alloc: std.mem.Allocator, params: []const cy.Value, template_params: []const cy.sym.FuncTemplateParam) !void {
        self.params = params;
        if (self.params.len > 2) {
            self.map = .{ .map = .empty };
            for (0..params.len) |i| {
                try self.map.map.put(alloc, template_params[i].name, i);
            }
        } else {
            self.map = .{ .two = undefined };
            self.map.two.first = template_params[0].name;
            if (self.params.len == 2) {
                self.map.two.second = template_params[1].name;
            }
        }
    }

    pub fn initParams(self: *Instance, alloc: std.mem.Allocator, params: []const cy.Value, template_params: []const cy.sym.TemplateParam) !void {
        self.params = params;
        if (self.params.len > 2) {
            self.map = .{ .map = .empty };
            for (0..self.params.len) |i| {
                try self.map.map.put(alloc, template_params[i].name, i);
            }
        } else {
            self.map = .{ .two = undefined };
            self.map.two.first = template_params[0].name;
            if (self.params.len == 2) {
                self.map.two.second = template_params[1].name;
            }
        }
    }

    pub fn getParamAt(self: *Instance, idx: usize) cy.TypeValue {
        return cy.TypeValue.init(self.param_types[idx], self.params[idx]);
    }

    pub fn getParamValue(self: *Instance, name: []const u8) ?cy.Value {
        const res = self.getParam(name) orelse return null;
        return res.value;
    }

    pub fn getParam(self: *Instance, name: []const u8) ?cy.TypeValue {
        if (self.params.len > 2) {
            const idx = self.map.map.get(name) orelse return null;
            return cy.TypeValue.init(self.param_types[idx], self.params[idx]);
        } else {
            if (std.mem.eql(u8, self.map.two.first, name)) {
                return cy.TypeValue.init(self.param_types[0], self.params[0]);
            }
            if (self.params.len == 2) {
                if (std.mem.eql(u8, self.map.two.second, name)) {
                    return cy.TypeValue.init(self.param_types[1], self.params[1]);
                }
            }
            return null;
        }
    }

    pub fn getSymTemplate(self: *Instance) *cy.sym.Template {
        if (self.type == .sym) {
            return self.data.sym.template;
        } else {
            std.debug.panic("Unexpected {}.", .{self.type});
        }
    }

    /// Releases the values of the params and keeps the instance usable as a description of its type: a sweep
    /// of the heap still reads the type params of the objects it frees (the element type of an `EvalBuffer[T]`).
    pub fn releaseValues(heap: *cy.Heap, variant: *Instance) void {
        if (variant.values_released) return;
        variant.values_released = true;
        for (0..variant.params.len) |i| {
            const param = variant.getParamAt(i);
            heap.destructValue(param);
        }
    }

    pub fn deinitValues(heap: *cy.Heap, variant: *Instance) void {
        releaseValues(heap, variant);
        if (variant.params.len > 2) {
            variant.map.map.deinit(heap.table_alloc);
        }
        heap.table_alloc.free(variant.param_types);
        heap.table_alloc.free(variant.params);
        variant.params = &.{};
    }
};

pub const VariantKey = struct {
    /// Param types know how the params are interpreted.
    param_types: []const *cy.Type,
    params: []const cy.Value,
};

pub const VariantKeyContext = struct {
    pub fn hash(_: VariantKeyContext, key: VariantKey) u64 {
        var c = std.hash.Wyhash.init(0);
        const param_types = key.param_types;
        for (key.params, 0..) |val, i| {
            const param_t = param_types[i];
            switch (param_t.id()) {
                bt.Type => {
                    const typeId = val.asPtr(*cy.Type).id();
                    c.update(std.mem.asBytes(&typeId));
                },
                bt.PartialStructLayout => {
                    const typeId = val.asPtr(*sema.PartialStructLayout);
                    c.update(std.mem.asBytes(&typeId));
                },
                bt.FuncSig => {
                    c.update(std.mem.asBytes(&val.asPtr(*cy.FuncSig).id));
                },
                bt.Bool,
                bt.R8,
                bt.I8 => {
                    c.update(std.mem.asBytes(&val.asByte()));
                },
                bt.R16,
                bt.I16 => {
                    c.update(std.mem.asBytes(&val.asU16()));
                },
                bt.R32,
                bt.I32 => {
                    c.update(std.mem.asBytes(&val.asU32()));
                },
                bt.R64,
                bt.I64 => {
                    c.update(std.mem.asBytes(&val.asUint()));
                },
                bt.EvalInt => {
                    c.update(std.mem.asBytes(&val.as_eval_int()));
                },
                bt.EvalStr => {
                    c.update(val.as_eval_str());
                },
                else => {
                    switch (param_t.kind()) {
                        .func_sym => {
                            c.update(std.mem.asBytes(&val.asPtr(*cy.Func)));
                        },
                        .enum_t => {
                            c.update(std.mem.asBytes(&val.asInt()));
                        },
                        else => {
                            std.debug.panic("Unsupported value hash: {} {}", .{param_t.kind(), param_t.id()});
                        },
                    }
                }
            }
        }
        return c.final();
    }

    pub fn eql(_: VariantKeyContext, a: VariantKey, b: VariantKey) bool {
        if (a.params.len != b.params.len) {
            return false;
        }
        for (a.params, 0..) |av, i| {
            const param_t = a.param_types[i];
            if (param_t != b.param_types[i]) {
                return false;
            }
            switch (param_t.id()) {
                bt.Type => {
                    if (av.asPtr(*cy.Type) != b.params[i].asPtr(*cy.Type)) {
                        return false;
                    }
                },
                bt.PartialStructLayout => {
                    if (av.asPtr(*sema.PartialStructLayout) != b.params[i].asPtr(*sema.PartialStructLayout)) {
                        return false;
                    }
                },
                bt.FuncSig => {
                    if (av.asPtr(*cy.FuncSig) != b.params[i].asPtr(*cy.FuncSig)) {
                        return false;
                    }
                },
                bt.Bool,
                bt.R8,
                bt.I8 => {
                    if (av.asByte() != b.params[i].asByte()) {
                        return false;
                    }
                },
                bt.R16,
                bt.I16 => {
                    if (av.asU16() != b.params[i].asU16()) {
                        return false;
                    }
                },
                bt.R32,
                bt.I32 => {
                    if (av.asU32() != b.params[i].asU32()) {
                        return false;
                    }
                },
                bt.R64,
                bt.I64 => {
                    if (av.asUint() != b.params[i].asUint()) {
                        return false;
                    }
                },
                bt.EvalInt => {
                    if (av.as_eval_int() != b.params[i].as_eval_int()) {
                        return false;
                    }
                },
                bt.EvalStr => {
                    if (!std.mem.eql(u8, av.as_eval_str(), b.params[i].as_eval_str())) {
                        return false;
                    }
                },
                else => {
                    switch (param_t.kind()) {
                        .func_sym => {
                            if (av.asPtr(*cy.Func) != b.params[i].asPtr(*cy.Func)) {
                                return false;
                            }
                        },
                        .enum_t => {
                            if (av.asInt() != b.params[i].asInt()) {
                                return false;
                            }
                        },
                        else => {
                            std.debug.panic("Unsupported value comparison: {}", .{param_t.id()});
                        },
                    }
                },
            }
        }
        return true;
    }
};

// /// Only certain types can be used as template parameter values.
// pub fn checkTemplate(c: *cy.Chunk, value: cy.TypeValue) !ParamValue {
//     switch (value.type.id()) {
//         bt.Type => {
//             const type_ = value.value.asPtr(*cy.Type);
//             return ParamValue.initType(type_);
//         },
//         bt.Str => {
//             const new = try c.heap.alloc.dupe(u8, value.value.asString());
//             return ParamValue.initStr(new);
//         },
//         bt.I64 => {
//             return ParamValue.initInt(value.value.asInt());
//         },
//         bt.I32 => {
//             return ParamValue.initI32(value.value.asI32());
//         },
//         bt.GenericInt => {
//             return ParamValue.initGenericInt(value.value.asGenericInt());
//         },
//         else => {
//             switch (value.type.kind()) {
//                 .func_sym => {
//                     return ParamValue.initFnsym(value.value.asPtr(*cy.Func));
//                 },
//                 .enum_t => {
//                     return ParamValue.initInt(value.value.asInt());
//                 },
//                 else => {
//                     const name = try c.sema.allocTypeName(value.type);
//                     std.debug.panic("TODO: {s}", .{name});
//                 },
//             }
//         },
//     }
// }

/// Copies the arguments into a new instance. The caller sets `type` and `data`, and adds the instance to the
/// `instances` of a template. A caller that fails before that releases the instance with `destroyInstance`.
fn createInstance(c: *cy.Chunk, arg_types: []const *cy.Type, args: []const cy.Value, site: ?*ast.Node) !*Instance {
    const params = try c.alloc.alloc(cy.Value, args.len);
    errdefer c.alloc.free(params);
    var ncopied: usize = 0;
    errdefer for (params[0..ncopied], 0..) |param, i| {
        c.heap.destructValue2(arg_types[i], param);
    };
    for (0..params.len) |i| {
        params[i] = try c.heap.copyValue2(arg_types[i], args[i]);
        ncopied += 1;
    }
    const param_types = try c.alloc.dupe(*cy.Type, arg_types);
    errdefer c.alloc.free(param_types);

    const instance = try c.alloc.create(Instance);
    instance.* = .{
        .type = undefined,
        .param_types = param_types,
        .params = params,
        // What `deinitValues` expects for this number of params.
        .map = if (params.len > 2) .{ .map = .empty } else .{ .two = undefined },
        .site = site,
        .site_seq = c.compiler.compile_seq,
        .site_parent = if (site != null) cy.sema_borrow.bodyInstance(c) else null,
        .data = undefined,
    };
    return instance;
}

fn destroyInstance(c: *cy.Chunk, instance: *Instance) void {
    Instance.deinitValues(c.heap, instance);
    c.alloc.destroy(instance);
}

pub fn expand_template(c: *cy.Chunk, template: *cy.sym.Template, arg_types: []const *cy.Type, args: []const cy.Value) anyerror!*cy.Sym {
    return expand_template2(c, template, arg_types, args, true, null);
}

pub fn expand_template2(c: *cy.Chunk, template: *cy.sym.Template, arg_types: []const *cy.Type, args: []const cy.Value, resolve_new_types: bool, node: ?*ast.Node) !*cy.Sym {
    try sema_resolve.ensureResolvedTemplate(c, template);

    // Ensure variant type.
    const key = VariantKey{ .param_types = arg_types, .params = args };
    var res = try template.instance_cache.getOrPutContext(c.alloc, key, .{});
    if (res.found_existing and failedEarlier(c, res.value_ptr.*)) {
        template.instance_cache.removeByPtr(res.key_ptr);
        res = try template.instance_cache.getOrPutContext(c.alloc, key, .{});
    }
    if (!res.found_existing) {
        // Generate type instance.
        const instance = blk: {
            // The new slot's key still points at the caller's arguments. It leaves the cache unless an instance fills it.
            errdefer template.instance_cache.removeByPtr(res.key_ptr);
            try sema_resolve.countTemplateInstance(c, node orelse template.decl.child_decl);
            try template.instances.ensureUnusedCapacity(c.alloc, 1);
            const instance = try createInstance(c, arg_types, args, node);
            errdefer destroyInstance(c, instance);
            instance.type = .sym;
            instance.data = .{ .sym = .{
                .template = template,
                .sym = undefined,
            }};
            try instance.initParams(c.alloc, instance.params, template.params);
            break :blk instance;
        };
        res.key_ptr.* = .{ .param_types = instance.param_types, .params = instance.params };
        res.value_ptr.* = instance;
        template.instances.appendAssumeCapacity(instance);
        errdefer instance.failed = true;

        const new_sym = try sema_type.reserve_template_instance(c, template, template.decl.child_decl, instance);

        // Allow circular reference by resolving after the new symbol has been added to the cache.
        instance.data.sym.sym = new_sym;

        // When expanded inside a function body, the type is expected to be resolved.
        // Declaration sites only need the type handle and therefore don't need to be fully resolved.
        if (resolve_new_types) {
            const i = c.syms.items.len;
            try sema_type.resolve_type_sym(c, new_sym, node orelse template.decl.child_decl);
            if (c.syms.items.len > i) {
                try sema_type.resolve_all_types_after(c, i, node orelse template.decl.child_decl);
            }
        } else if (new_sym.type == .type_alias) {
            // Always resolve type alias so it points to a valid type.
            // This doesn't resolve the type itself.
            try sema_type.resolve_type_sym(c, new_sym, node orelse template.decl.child_decl);
        }

        return new_sym;
    } 

    const variant = res.value_ptr.*;
    if (variant.failed) return failedInstance(c, node orelse template.decl.child_decl);
    const sym = variant.data.sym.sym;
    if (sym.type == .type_alias and !sym.cast(.type_alias).resolved) {
        // A new alias is resolved as soon as it is made, and one that failed is `failed` above, so one that is not
        // resolved yet is being resolved. Its target uses it, itself (`type L[K Any] = ?^L[K]`) or through a field of
        // a type that the target makes and resolves (`next L[K]` in `Node[K]` for `type L[K Any] = ?^Node[K]`). Its
        // type is not known yet, and returning it crashed the compiler (N-278, N-279).
        return c.reportError("The type alias is used before its target is known: the target uses the alias, directly or through a field of a type that it makes. Write the target type in its place.", node orelse template.decl.child_decl);
    }
    return sym;
}

/// Whether `instance` failed to expand in an earlier compile of the session. The reports of that compile are
/// gone, so the caller removes the instance from the cache and expands it again. The source that asks then gets the
/// error itself, not 'because of an earlier error'. The instance stays in `instances`, which owns it.
fn failedEarlier(c: *cy.Chunk, instance: *Instance) bool {
    return instance.failed and instance.site_seq != c.compiler.compile_seq;
}

/// Returns the error for an instance whose expansion failed and that is asked for again. The first error was reported
/// where the expansion failed, so with error recovery the body that asks is given up without another report.
pub fn failedInstance(c: *cy.Chunk, node: *ast.Node) anyerror {
    if (c.compiler.recover and c.compiler.reports.items.len > 0) {
        return error.CompileError;
    }
    return c.reportError("The template could not be expanded with these arguments because of an earlier error.", node);
}

/// Whether `type_` is built from the placeholder of an infer parameter that is not bound (`Sema.infer_t`).
/// Such a type only exists while the type of a parameter is looked at before its argument is analysed
/// (`sema_func.evalParamTypeHint`).
pub fn usesInferPlaceholder(type_: *cy.Type) bool {
    if (type_.id() == bt.Infer) {
        return true;
    }
    if (cy.sema_func.funcSigOfType(type_)) |sig| {
        for (sig.params()) |param| {
            if (usesInferPlaceholder(param.get_type())) return true;
        }
        return usesInferPlaceholder(sig.ret);
    }
    if (type_.kind() == .null) {
        return false;
    }
    const instance = type_.sym().instance orelse return false;
    for (instance.params, 0..) |param, i| {
        if (instance.param_types[i].id() == bt.Type) {
            if (usesInferPlaceholder(param.asPtr(*cy.Type))) return true;
        }
    }
    return false;
}

/// Whether `val` is a type that is built from the placeholder of an infer parameter.
pub fn isInferPlaceholder(val: cy.TypeValue) bool {
    return val.type.id() == bt.Type and usesInferPlaceholder(val.value.asPtr(*cy.Type));
}

/// Whether `template` only names or wraps the type of its argument, so that the parts of the argument
/// can be read back from the instance: a type alias, `Func[fn(T) -> U]`, `OpaqueFunc[fn(T) -> U]`, `&T`.
/// Such a template is expanded with the placeholder of an infer parameter.
fn keepsInferPlaceholder(c: *cy.Chunk, template: *cy.sym.Template) bool {
    if (isTypeAlias(template)) {
        return true;
    }
    return template == c.sema.func_tmpl or template == c.sema.opaque_func_tmpl or template == c.sema.borrow_tmpl;
}

/// Whether `template` is a type alias template (`type VecFn[const N int, T Any] = fn(T) -> [N]T`).
fn isTypeAlias(template: *cy.sym.Template) bool {
    return template.kind == .type_alias and template.decl.child_decl.type() == .type_alias_decl;
}

/// Evaluates the template arguments onto the value and type stacks.
/// Returns `false` when an argument is built from the placeholder of an infer parameter and the template
/// cannot be expanded with it: a type with a layout (`Map[Infer, int]`), or a parameter that is not a type
/// (`[Infer]T`). The stacks are then incomplete and the caller must not expand the template.
/// A type alias is expanded with the placeholder for a value parameter too (`VecFn[Infer, T]`). Its
/// declaration only passes the parameter on, and the template that it reaches decides again.
pub fn resolveTemplateArgs(c: *cy.Chunk, args: []const *ast.Node, template: *cy.sym.Template, template_ctx: *sema_resolve.ResolveContext, node: *ast.Node) !bool {
    if (args.len != template.params.len) {
        return c.reportErrorFmt("Expected {} template arguments.", &.{v(template.params.len)}, node);
    }

    var param_group_t: ?*cy.Type = null;
    var param_group: *ast.FuncParam = undefined;
    var param_group_end: usize = undefined;
    for (args, 0..) |arg, i| {
        var param_t: *cy.Type = undefined;
        var eff_param: *ast.FuncParam = undefined;
        {
            try sema_resolve.pushSavedResolveContext(c, template_ctx.*);
            defer template_ctx.* = sema_resolve.saveResolveContext(c);

            const param = template.decl.params[i];
            if (param.type == null) {
                if (param_group_t == null or i > param_group_end) {
                    // Attempt to find group type.
                    param_group_end = sema_resolve.indexOfTypedParam(template.decl.params, i + 1) orelse {
                        return c.reportError("Expected a type for the parameter.", @ptrCast(param));
                    };
                    param_group_t = try cte.eval_type2(c, false, template.decl.params[param_group_end].type.?);
                    param_group = template.decl.params[param_group_end];
                }
                param_t = param_group_t.?;
                eff_param = param_group;
            } else {
                param_t = try cte.eval_type2(c, false, param.type.?);
                eff_param = param;
            }
        }

        if (!eff_param.const_param and !param_t.is_generic()) {
            const name = try c.sema.allocTypeName(param_t);
            defer c.alloc.free(name);
            return c.reportErrorFmt("Expected a generic type, found `{}`.", &.{v(name)}, eff_param.type);
        }

        if (eff_param.const_param) {
            try check_const_param_type(c, param_t, eff_param.type.?);
        }

        // Both slots are reserved first. The caller's cleanup walks the two stacks as pairs, and a value that
        // fails to land on its stack would not be destructed.
        try c.valueStack.ensureUnusedCapacity(c.alloc, 1);
        try c.typeStack.ensureUnusedCapacity(c.alloc, 1);
        const res = try evalParamValue(c, arg, param_t, eff_param.const_param, true);
        var placeholder_value = false;
        if (isInferPlaceholder(res)) {
            const type_param = !eff_param.const_param or param_t.id() == bt.Type;
            if (!keepsInferPlaceholder(c, template) or (!type_param and !isTypeAlias(template))) {
                c.heap.destructValue(res);
                return false;
            }
            placeholder_value = !type_param;
        }

        c.valueStack.appendAssumeCapacity(res.value);

        if (placeholder_value) {
            // A value parameter of a type alias (`VecFn[%N, T]`). The argument is the placeholder type, and
            // the instance is keyed with it as a type so that it never meets an instance of a value.
            c.typeStack.appendAssumeCapacity(c.sema.type_t);
        } else if (eff_param.const_param) {
            c.typeStack.appendAssumeCapacity(param_t);
        } else {
            c.typeStack.appendAssumeCapacity(c.sema.type_t);
        }

        // Persist for subsequent parameters that depend on previously resolved parameters.
        // The context owns its copy; the value stack entry is destructed by the caller.
        const name = template.params[i].name;
        const ctx_value = try c.heap.copyValue2(res.type, res.value);
        try template_ctx.initCtParam(c.alloc, name, cy.TypeValue.init(res.type, ctx_value));
    }
    return true;
}

/// Whether a `const` template parameter can have this type.
/// The set must match what `VariantKeyContext` hashes and compares and what
/// `sym.writeTemplateParam` prints, so an unsupported type is a compile error at the
/// parameter instead of a compiler panic at the instance cache or the type name.
pub fn is_const_param_type(type_: *cy.Type) bool {
    switch (type_.id()) {
        bt.Type,
        bt.PartialStructLayout,
        bt.FuncSig,
        bt.Bool,
        bt.R8,
        bt.I8,
        bt.R16,
        bt.I16,
        bt.R32,
        bt.I32,
        bt.R64,
        bt.I64,
        bt.EvalInt,
        bt.EvalStr => return true,
        else => {
            return switch (type_.kind()) {
                .func_sym, .enum_t => true,
                else => false,
            };
        },
    }
}

pub fn check_const_param_type(c: *cy.Chunk, param_t: *cy.Type, node: *ast.Node) !void {
    if (is_const_param_type(param_t)) {
        return;
    }
    const name = try c.sema.allocTypeName(param_t);
    defer c.alloc.free(name);
    return c.reportErrorFmt("Unsupported `const` parameter type `{}`. A `const` template parameter can be a type, an integer, a `bool`, an enum, an `EvalStr`, or a function symbol.", &.{v(name)}, node);
}

/// `check_const_param_type` for a compile-time parameter of a function (`fn h(%N int)`), whose arguments key the instances
/// of the function in the same cache (N-189: `%S str`, `%F float` and `%N ?int` panicked there).
pub fn check_ct_param_type(c: *cy.Chunk, param_t: *cy.Type, node: *ast.Node) !void {
    if (is_const_param_type(param_t)) {
        return;
    }
    const name = try c.sema.allocTypeName(param_t);
    defer c.alloc.free(name);
    return c.reportErrorFmt("Unsupported compile-time parameter type `{}`. A compile-time parameter can be a type, an integer, a `bool`, an enum, or an `EvalStr`.", &.{v(name)}, node);
}

pub fn evalParamValueCheck(c: *cy.Chunk, node: *ast.Node, target_t: *cy.Type, const_param: bool) !cy.TypeValue {
    return evalParamValue(c, node, target_t, const_param, false);
}

/// Evaluates a template argument for a parameter of type `target_t`. With `pass_infer_placeholder`, a type that is
/// built from the placeholder of an infer parameter is returned as it is, whatever the parameter expects.
fn evalParamValue(c: *cy.Chunk, node: *ast.Node, target_t: *cy.Type, const_param: bool, pass_infer_placeholder: bool) !cy.TypeValue {
    var cstr: cte.ExprCstr = if (const_param) .init_check(target_t) else .init_check_generic(target_t);
    cstr.pass_infer_placeholder = pass_infer_placeholder;
    const expr = try cte.evalExpr(c, node, cstr);
    switch (expr.kind) {
        .ct_var,
        .sym,
        .func => {
            return error.Unexpected;
        },
        .value => {
            return expr.data.value;
        },
    }
}

pub fn expand_template_ast(c: *cy.Chunk, template: *cy.sym.Template, args: []const *ast.Node, node: *ast.Node) !*cy.Sym {
    return expand_template_ast2(c, template, args, true, node);
}

pub fn expand_template_ast2(c: *cy.Chunk, template: *cy.sym.Template, args: []const *ast.Node, resolve_new_type: bool, node: *ast.Node) !*cy.Sym {
    try sema_resolve.ensureResolvedTemplate(c, template);

    // Prepare template context.
    try sema_resolve.pushSymResolveContext(c, @ptrCast(template), @ptrCast(template.decl));
    var template_ctx = sema_resolve.saveResolveContext(c);
    template_ctx.has_ct_params = true;
    template_ctx.prefer_ct_type = true;
    defer template_ctx.deinit(c);

    // Accumulate params.
    const param_start = c.valueStack.items.len;
    const param_type_start = c.typeStack.items.len;
    defer {
        const values = c.valueStack.items[param_start..];
        const param_types = c.typeStack.items[param_type_start..];
        for (values, 0..) |val, i| {
            c.heap.destructValue2(param_types[i], val);
        }
        c.valueStack.items.len = param_start;
        c.typeStack.items.len = param_type_start;
    }

    if (!try resolveTemplateArgs(c, args, template, &template_ctx, node)) {
        // The instance would be built from the placeholder too, so the placeholder itself stands for it.
        return @ptrCast(c.sema.infer_t.sym());
    }

    const arg_types = c.typeStack.items[param_type_start..];
    const arg_vals = c.valueStack.items[param_start..];
    return expand_template2(c, template, arg_types, arg_vals, resolve_new_type, node);
}

pub fn expandTemplateFuncForArgs(c: *cy.Chunk, template: *cy.sym.FuncTemplate, args: []const *ast.Node, node: *ast.Node) !*cy.Func {
    try sema_resolve.ensureResolvedFuncTemplate(c, template);

    if (template.params.len != args.len) {
        return c.reportErrorFmt("Expected {} template arguments, found {}.", &.{v(template.params.len), v(args.len)}, node);
    }

    // Accumulate compile-time args.
    const value_start = c.valueStack.items.len;
    const param_type_start = c.typeStack.items.len;
    defer {
        const values = c.valueStack.items[value_start..];
        const param_types = c.typeStack.items[param_type_start..];
        for (values, 0..) |val, i| {
            c.heap.destructValue2(param_types[i], val);
        }
        c.valueStack.items.len = value_start;
        c.typeStack.items.len = param_type_start;
    }

    if (template.callable) {
        return c.reportErrorFmt("Cannot expand the generic function.", &.{}, node);
    }
    const decl = template.decl.cast(.template);
    for (args, 0..) |arg, i| {
        const type_idx = template.params[i].type_idx;
        const param_t = try cte.eval_type2(c, false, decl.params[type_idx].type.?);
        if (decl.params[type_idx].const_param) {
            try check_const_param_type(c, param_t, decl.params[type_idx].type.?);
        }
        // Both slots are reserved first, see `resolveTemplateArgs`.
        try c.valueStack.ensureUnusedCapacity(c.alloc, 1);
        try c.typeStack.ensureUnusedCapacity(c.alloc, 1);
        const res = try evalParamValueCheck(c, arg, param_t, decl.params[type_idx].const_param);
        c.valueStack.appendAssumeCapacity(res.value);

        if (decl.params[type_idx].const_param) {
            c.typeStack.appendAssumeCapacity(param_t);
        } else {
            c.typeStack.appendAssumeCapacity(c.sema.type_t);
        }
    }

    const arg_types = c.typeStack.items[param_type_start..];
    const arg_vals = c.valueStack.items[value_start..];
    return expandResolvedFuncTemplate(c, template, arg_types, arg_vals, true, node);
}

pub fn expandFuncTemplate(c: *cy.Chunk, template: *cy.sym.FuncTemplate, param_types: []const *cy.Type, args: []const cy.Value, node: ?*ast.Node) !*cy.Func {
    try sema_resolve.ensureResolvedFuncTemplate(c, template);
    return expandResolvedFuncTemplate(c, template, param_types, args, true, node);
}

pub fn expandResolvedFuncTemplate(
    c: *cy.Chunk, template: *cy.sym.FuncTemplate,
    arg_types: []const *cy.Type, args: []const cy.Value, resolve_new_types: bool, node: ?*ast.Node,
) !*cy.Func {
    // Ensure variant func.
    const key = VariantKey{ .param_types = arg_types, .params = args };
    var res = try template.instance_cache.getOrPutContext(c.alloc, key, .{});
    if (res.found_existing and failedEarlier(c, res.value_ptr.*)) {
        template.instance_cache.removeByPtr(res.key_ptr);
        res = try template.instance_cache.getOrPutContext(c.alloc, key, .{});
    }
    if (!res.found_existing) {
        const variant = blk: {
            // The new slot's key still points at the caller's arguments. It leaves the cache unless a variant fills it.
            errdefer template.instance_cache.removeByPtr(res.key_ptr);
            try sema_resolve.countTemplateInstance(c, node orelse @ptrCast(template.decl));
            try template.instances.ensureUnusedCapacity(c.alloc, 1);

            // Generate variant type.
            const variant = try createInstance(c, arg_types, args, node);
            errdefer destroyInstance(c, variant);

            if (template.with_cstrs.len > 0) {
                for (template.with_cstrs, 0..) |cstr, i| {
                    _ = cstr;
                    _ = i;
                    return error.TODO;
                    // if (!param_types[i].implements(cstr.cast(.generic_trait))) {
                    //     const impl_name = try c.sema.allocTypeName(param_types[i]);
                    //     defer c.alloc.free(impl_name);
                    //     const trait_name = try c.sema.allocTypeName(cstr);
                    //     defer c.alloc.free(trait_name);
                    //     return c.reportErrorFmt("Expected `{}` to implement `{}`.", &.{v(impl_name), v(trait_name)}, node);
                    // }
                }
            }

            variant.type = .func;
            variant.data = .{ .func = .{
                .template = template,
                .func = undefined,
            }};
            try variant.initFuncParams(c.alloc, variant.params, template.params);

            variant.data.func.func = try sema_resolve.reserve_func_instance(c, template, variant);
            break :blk variant;
        };
        const new_func = variant.data.func.func;

        // Allow circular reference by resolving after the new symbol has been added to the cache.
        res.key_ptr.* = .{ .param_types = variant.param_types, .params = variant.params };
        res.value_ptr.* = variant;
        template.instances.appendAssumeCapacity(variant);
        errdefer variant.failed = true;

        try sema_resolve.resolveFuncVariant(c, new_func, resolve_new_types, node);

        return new_func;
    } 

    const variant = res.value_ptr.*;
    if (variant.failed) return failedInstance(c, node orelse @as(*ast.Node, @ptrCast(template.decl)));
    return variant.data.func.func;
}
