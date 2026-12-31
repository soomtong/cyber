const std = @import("std");
const builtin = @import("builtin");
const build_config = @import("build_config");
const test_config = @import("test_config");
const stdx = @import("stdx");
const t = stdx.testing;
const zeroInit = std.mem.zeroInit;

const cli = @import("cli.zig");
const log = std.log.scoped(.behavior_test);
const c = @import("capi.zig");
const setup = @import("test/setup.zig");
const eval = setup.eval;
const compile = setup.compile;
const evalPass = setup.evalPass;
const VMrunner = setup.VMrunner;
const Config = setup.Config;
const eqUserError = setup.eqUserError;
const EvalResult = setup.EvalResult;
const is_wasm = builtin.target.cpu.arch.isWasm();

// test_runner.zig links to `test_init` and `zpanic`, which test/setup.zig exports. A test filter can leave no test that
// uses `setup`, so the file is referenced here to keep the exports in the executable.
comptime {
    _ = setup;
}

const Case = struct {
    config: Config,
    skip: bool = false,
};

const Runner = struct {
    cases: std.ArrayList(Case),

    fn case(s: *Runner, path: []const u8) void {
        s.case2(.{ .uri = path });
    }

    fn case2(s: *Runner, config: Config) void {
        s.cases.append(t.alloc, Case{ .config = config }) catch @panic("error");
    }

    fn caseSkip(s: *Runner, path: []const u8) void {
        s.cases.append(t.alloc, Case{ .config = .{ .uri = path }, .skip = true }) catch @panic("error");
    }

    fn caseDebug(s: *Runner, path: []const u8) void {
        s.case2(.{ .debug=true, .uri=path});
    }
};

/// The cases to run when `CYBER_TEST_FILTER` is not set. `null` runs every case.
const caseFilter: ?[]const u8 = null;
// const caseFilter: ?[]const u8 = "meta.cy";
const failFast: bool = true;

/// One of the processes that share the cases of "Tests.": `index` of `count`.
const Shard = struct {
    index: usize,
    count: usize,
};

/// `zig build behavior-test` runs the test executable several times at once, each with `CYBER_TEST_SHARD=i/n`
/// (build.zig, `-Dtest-shards`). Every case belongs to one shard. Without the variable there is one shard.
fn testShard() Shard {
    const none: Shard = .{ .index = 0, .count = 1 };
    if (is_wasm) return none;
    const val = stdx.getEnvVarOwned(t.alloc, "CYBER_TEST_SHARD") catch return none;
    defer t.alloc.free(val);
    const slash = std.mem.indexOfScalar(u8, val, '/') orelse return none;
    const index = std.fmt.parseInt(usize, val[0..slash], 10) catch return none;
    const count = std.fmt.parseInt(usize, val[slash + 1 ..], 10) catch return none;
    if (count == 0 or index >= count) return none;
    return .{ .index = index, .count = count };
}

/// `zig build test -Dtest-filter=<text>` sets `CYBER_TEST_FILTER=<text>` (build.zig). "Tests." then runs the cases
/// whose path contains the text. The other tests of this file are selected by their name when the executable is built.
/// A wasm executable has the filter it was built with (`test_config.case_filter`). The caller owns the result.
fn testCaseFilter() ?[]const u8 {
    if (is_wasm) {
        const filter = test_config.case_filter orelse return null;
        return t.alloc.dupe(u8, filter) catch null;
    }
    const val = stdx.getEnvVarOwned(t.alloc, "CYBER_TEST_FILTER") catch return null;
    if (val.len == 0) {
        t.alloc.free(val);
        return null;
    }
    return val;
}

/// The tests that are not split into cases run in the first shard only.
fn inFirstShard() bool {
    return testShard().index == 0;
}

fn test_syntax(run: *Runner) void {
    run.case("syntax/adjacent_stmt_error.cy");
    run.case("syntax/range_no_end_error.cy");
    run.case("syntax/range_no_start_error.cy");
    run.case("syntax/range_decreasing_value_error.cy");
    run.case("syntax/slice_decreasing_range_error.cy");
    run.case("syntax/python_slice_error.cy");
    run.case("syntax/for_placeholder_capture_error.cy");
    run.case("syntax/option_chain_assign_error.cy");
    run.case("syntax/init_equal_error.cy");
    run.case("syntax/init_key_error.cy");
    run.case("syntax/init_infer_empty_error.cy");
    run.case("syntax/init_infer_pairs_error.cy");
    run.case("syntax/bracket_list_literal_error.cy");
    run.case("syntax/bracket_list_one_error.cy");
    run.case("control_flow/checked_index.cy");
    run.case("memory/reused_reads.cy");
    run.case("memory/str_copy_elide.cy");
    run.case("memory/str_param_lent.cy");
    run.case("memory/struct_param_lent.cy");
    run.case("memory/option_choice_param_lent.cy");
    run.case("memory/move_payload_member_error.cy");
    run.case("memory/sink_place_copy.cy");
    run.case("memory/consume_members.cy");
    run.case("memory/consume_borrow_alive_error.cy");
    run.case("memory/consume_use_after_error.cy");
    run.case("memory/sink_nocopy_ptr_error.cy");
    run.case("memory/sink_template_fn_type.cy");
    run.case("memory/sink_template_moved_error.cy");
    run.case("memory/sink_loop_move_error.cy");
    run.case("memory/sink_borrow_alive_error.cy");
    run.case("types/fn_type_sink_mismatch_error.cy");
    run.case("types/list_elem_copy_hook.cy");
    run.case("memory/elem_retain_elide.cy");
    run.case("memory/elem_reorder_loop_panic.cy");
    run.case("memory/alias_reorder_local_panic.cy");
    run.case("memory/alias_reorder_payload_panic.cy");
    run.case("memory/alias_reorder_pair_payload_panic.cy");
    run.case("memory/str_buf_private_error.cy");
    run.case("memory/elem_case_write_panic.cy");
    run.case("memory/elem_option_arg_write_panic.cy");
    run.case("memory/span_param_elems_panic.cy");
    run.case("memory/case_local_write_error.cy");
    run.case("memory/case_ref_field_write_panic.cy");
    run.case("memory/case_global_local_panic.cy");
    run.case("memory/case_shared_write_error.cy");
    run.case("memory/span_scope_result_panic.cy");
    run.case("memory/span_scope_pick_slice_panic.cy");
    run.case("memory/span_recursive_elem_panic.cy");
    run.case("memory/span_inner_call_arg_panic.cy");
    run.case("memory/index_copy_runs_program.cy");
    run.case("memory/index_panic_hold_copies.cy");
    run.case("memory/span_temp_elem_error.cy");
    run.case("memory/alias_reverse_copy_elem.cy");
    run.case("core/slice_reverse_moves.cy");
    run.case("core/slice_set_last_span_set.cy");
    run.case("core/index_store_panic_order.cy");
    run.case("core/index_operand_panic_order.cy");
    run.case("core/index_receiver_keys_arg.cy");
    run.case("core/index_receiver_panic_order.cy");
    run.case("core/index_value_receiver_panic_order.cy");
    run.case("core/index_args_panic_order.cy");
    run.case("core/index_lent_receiver_panic_order.cy");
    run.case("memory/elem_ptr_span_loop_panic.cy");
    run.case("concurrency/fiber_sort_callback_loop_panic.cy");
    run.case("concurrency/spawn_named_arg_error.cy");
    run.case("control_flow/for_step_jump.cy");
    run.case("control_flow/checked_index_negative_panic.cy");
    run.case("control_flow/cmp_jump.cy");
    run.case("control_flow/for_range_no_start_error.cy");
    run.case("control_flow/for_in_error.cy");
    run.case("control_flow/for_comma_error.cy");
    run.case("control_flow/for_capture_in_error.cy");
    run.case("control_flow/for_range_capture_in_error.cy");
    run.case("control_flow/for_range_step_zero_error.cy");
    run.case("control_flow/for_range_step_negative_error.cy");
    run.case("control_flow/for_range_step_paren_error.cy");
    run.case("control_flow/for_range_step_panic.cy");
    run.case("control_flow/range_step_by_panic.cy");
    run.case("syntax/typed_decl_colon_error.cy");
    run.case("syntax/typed_decl_no_var_error.cy");
    run.case("syntax/foreign_decl_let_error.cy");
    run.case("syntax/extern_without_c_error.cy");
    run.case("syntax/foreign_decl_typed_error.cy");
    run.case("syntax/foreign_decl_in_func_error.cy");
    run.case("syntax/foreign_decl_mut_error.cy");
    run.case("syntax/foreign_decl_no_value_error.cy");
    run.case("syntax/foreign_decl_infer_error.cy");
    run.case("syntax/for_enumerate_error.cy");
    run.case("syntax/func_return_no_arrow_error.cy");
    run.case("syntax/func_return_no_arrow_ident_error.cy");
    run.case("syntax/else_capture_value_error.cy");
    run.case("syntax/foreign_decl_dyn_typed_error.cy");
    run.case("syntax/foreign_class_error.cy");
    run.case("syntax/foreign_decl_dyn_error.cy");
    run.case("syntax/foreign_decl_my_error.cy");
    run.case("syntax/foreign_def_error.cy");
    run.case("syntax/foreign_from_import_error.cy");
    run.case("syntax/foreign_func_error.cy");
    run.case("syntax/foreign_import_error.cy");
    run.case("syntax/foreign_match_error.cy");
    run.case("syntax/foreign_raise_error.cy");
    run.case("syntax/foreign_throw_error.cy");
    // The errors that docs/agent-guide.md quotes. The cli test `doc: every error that the guide quotes has a case.` needs a case here for each.
    run.case("agent_guide/array_nocopy_error.cy");
    run.case("agent_guide/deinit_copy_error.cy");
    run.case("agent_guide/deinit_slice_error.cy");
    run.case("agent_guide/deinit_map_error.cy");
    run.case("agent_guide/comprehension_error.cy");
    run.case("agent_guide/default_param_error.cy");
    run.case("agent_guide/empty_list_error.cy");
    run.case("agent_guide/float_bitwise_error.cy");
    run.case("agent_guide/float_into_int_error.cy");
    run.case("agent_guide/fstring_error.cy");
    run.case("agent_guide/in_operator_error.cy");
    run.case("agent_guide/increment_error.cy");
    run.case("agent_guide/lambda_error.cy");
    run.case("agent_guide/len_builtin_error.cy");
    run.case("agent_guide/main_call_error.cy");
    run.case("agent_guide/list_map_error.cy");
    run.case("agent_guide/logical_and_error.cy");
    run.case("agent_guide/map_missing_key_panic.cy");
    run.case("agent_guide/missing_return_error.cy");
    run.case("agent_guide/negative_index_panic.cy");
    run.case("agent_guide/nested_fn_error.cy");
    run.case("agent_guide/outer_local_error.cy");
    run.case("agent_guide/print_two_args_error.cy");
    run.case("agent_guide/python_builtin_error.cy");
    run.case("agent_guide/python_true_error.cy");
    run.case("agent_guide/question_unwrap_error.cy");
    run.case("agent_guide/redeclare_error.cy");
    run.case("agent_guide/semicolon_error.cy");
    run.case("agent_guide/str_bound_panic.cy");
    run.case("agent_guide/ternary_question_error.cy");
    run.case("agent_guide/ternary_error.cy");
    run.case("agent_guide/top_return_error.cy");
    run.case("agent_guide/truthy_error.cy");
    run.case("agent_guide/try_except_error.cy");
    run.case("syntax/var_decl_no_type_error.cy");
    run.case("syntax/foreign_decl_name_ok.cy");
    run.case("syntax/vector_no_elem_type_error.cy");
    run.case("control_flow/switch_range_open_error.cy");
    run.case("control_flow/switch_range_negative.cy");
    run.case("control_flow/switch_range_after_locals.cy");
    run.case("control_flow/switch_range_bound_fit_error.cy");
    run.case("control_flow/switch_int_error_case_error.cy");
    run.case("control_flow/switch_symbol_int_case_error.cy");
    run.case("control_flow/switch_error_symbol_case_error.cy");
    run.case("control_flow/switch_symbol_range_error.cy");
    run.case("syntax/block_no_child_error.cy");
    run.case("syntax/change_to_spaces_error.cy");
    run.case("syntax/change_to_tabs_error.cy");
    run.case("syntax/next_line_spaces_error.cy");
    run.case("syntax/next_line_tabs_error.cy");
    run.case("syntax/root_tab_indent_error.cy");
    run.case("syntax/comment_first_line.cy");
    run.case("syntax/comment_last_line.cy");
    run.case("syntax/comment_multiple.cy");
    run.case("syntax/compact_block_error.cy");
    run.case("syntax/func_missing_param_type_error.cy");
    run.case("syntax/func_param_name_error.cy");
    run.case("syntax/float_exponent_separator_error.cy");
    run.case("syntax/oct_digit_separator_error.cy");
    run.case("syntax/dot_lit_space_error.cy");
    run.case("syntax/func_param_name_second_error.cy");
    run.case("syntax/func_type_inline_expr_error.cy");
    run.case("syntax/func_type_inline_lambda_error.cy");
    run.case("syntax/func_type_inline_paren_error.cy");
    run.case("syntax/func_type_inline_return_error.cy");
    run.case("syntax/func_type_inline_unnamed_param_error.cy");
    run.case("syntax/lambda_param_name_error.cy");
    run.case("syntax/func_param_group.cy");
    run.case("syntax/indentation.cy");
    run.case("syntax/last_line_empty_indent.cy");
    run.case("syntax/no_stmts.cy");
    run.case("syntax/parse_end_error.cy");
    run.case("syntax/parse_middle_error.cy");
    run.case("syntax/parse_skip_shebang_error.cy");
    run.case("syntax/parse_skip_shebang_panic.cy");
    run.case("syntax/parse_start_error.cy");
    run.case("syntax/skip_utf8_bom.cy");
    run.case("syntax/stmt_end_error.cy");
    run.case("syntax/tabs_spaces_error.cy");
    run.case("syntax/tuple_field_group.cy");
    run.case("syntax/type_decl_eof.cy");
    run.case("syntax/type_missing_colon_error.cy");
    run.case("syntax/visibility.cy");
    run.case("syntax/wrap_chain.cy");
    run.case("syntax/wrap_chain_case_error.cy");
    run.case("syntax/wrap_chain_indent_error.cy");
    run.case("syntax/wrap_stmts.cy");
}

fn test_functions(run: *Runner) void {
    run.case("functions/runs_script_attr_error.cy");
    run.case("functions/assign_capture_local_error.cy");
    run.case("functions/assign_error.cy");
    run.case("functions/call_at_ct.cy");
    run.case("functions/infer_option_value.cy");
    run.case("functions/call_borrow_move_error.cy");
    run.case("functions/call_borrow_move_view_error.cy");
    run.case("memory/ref_func_release.cy");
    run.case("memory/borrow_dyn_move_error.cy");
    run.case("memory/borrow_nested_ex_arg_error.cy");
    run.case("memory/borrow_compare_move_error.cy");
    run.case("memory/borrow_literal_move_error.cy");
    run.case("memory/literal_borrow_overlap.cy");
    run.case("memory/literal_borrow_if_error.cy");
    run.case("memory/literal_borrow_index_error.cy");
    run.case("memory/literal_borrow_partial_error.cy");
    run.case("memory/literal_borrow_scope_error.cy");
    run.case("memory/literal_borrow_vector_error.cy");
    run.case("memory/borrow_arg_move_other_field.cy");
    run.case("control_flow/for_iter_cursor_overload.cy");
    run.case("functions/consteval_attr_error.cy");
    run.case("functions/unknown_hook_error.cy");
    run.case("functions/intrinsic_call_error.cy");
    run.case("meta/script_api.cy");
    run.case("core/symbol_at_lit_error.cy");
    run.case("core/error_to_int_error.cy");
    run.case("core/error_default_int_error.cy");
    run.case("core/symbol_to_int_error.cy");
    run.case("core/error_ptr_to_int_error.cy");
    run.case("core/int_ptr_to_symbol_error.cy");
    run.case("functions/call_block.cy");
    run.case("functions/call_incompat_param_error.cy");
    run.case("functions/call_closure.cy");
    run.case("functions/call_closure_param_error.cy");
    run.case("functions/call_excess_args_error.cy");
    run.case("functions/call_named_arg_error.cy");
    run.case("functions/call_named_arg_ct_error.cy");
    run.case("functions/call_named_arg_method_error.cy");
    run.case("functions/call_keyword_arg_error.cy");
    run.case("functions/call_excess_args_overloaded_error.cy");
    run.case("functions/call_overload_incompat_arg_error.cy");
    run.case("functions/call_overload_exact.cy");
    run.case("functions/call_overload_closure_error.cy");
    run.case("functions/call_overload_dot_lit_error.cy");
    run.case("functions/call_overload_literal.cy");
    run.case("functions/call_overload_ambiguous_error.cy");
    run.case("functions/call_overload_call_arg.cy");
    run.case("functions/call_overload_nested_deep.cy");
    run.case("functions/call_overload_literal_mismatch_error.cy");
    run.case("functions/call_overload_field_default_ambiguous_error.cy");
    run.case("functions/call_overload_call_arg_error.cy");
    run.case("functions/call_overload_call_arg_ct_error.cy");
    run.case("functions/call_overload_ct_param.cy");
    run.case("functions/param_modifier_result_type.cy");
    run.case("functions/lambda_sink_param.cy");
    run.case("functions/lambda_sink_param_moved_error.cy");
    run.case("functions/lambda_sink_param_mismatch_error.cy");
    run.case("functions/lambda_sink_param_lent.cy");
    run.case("functions/lambda_func_param.cy");
    run.case("functions/lambda_sink_param_closure.cy");
    run.case("functions/lambda_sink_param_generic.cy");
    run.case("functions/call_overload_if_expr_arg.cy");
    run.case("functions/call_overload_if_expr_literal_round.cy");
    run.case("functions/call_overload_if_expr_ambiguous_error.cy");
    run.case("functions/call_overload_neg_lit_ambiguous_error.cy");
    run.case("functions/call_overload_neg_arg.cy");
    run.case("functions/call_overload_neg_arg_ambiguous_error.cy");
    run.case("functions/call_overload_group_lit_ambiguous_error.cy");
    run.case("functions/func_ct_param_type_error.cy");
    run.case("functions/func_ct_param_dep_type_error.cy");
    run.case("functions/call_overload_ct_param_error.cy");
    run.case("functions/call_overload_ct_param_int_error.cy");
    run.case("functions/call_overload_ct_param_rt_error.cy");
    run.case("functions/call_overload_ct_param_eval_error.cy");
    run.case("functions/call_overload_ct_param_instance_error.cy");
    run.case("functions/call_overload_none_error.cy");
    run.case("functions/lambda_param_count_error.cy");
    run.case("functions/lambda_param_count_less_error.cy");
    run.case("functions/lambda_param_count_zero_error.cy");
    run.case("functions/cond_attr.cy");
    run.case("functions/cond_attr_skipped_error.cy");
    run.case("functions/cond_attr_skipped_method_error.cy");
    run.case("functions/call_overload_ret_only_error.cy");
    run.case("functions/call_overload_lambda_ambiguous_error.cy");
    run.case("functions/overload_template_arg.cy");
    run.case("functions/overload_template_arg_error.cy");
    run.case("functions/borrow_func_error.cy");
    run.case("functions/borrow_overload_func_error.cy");
    run.case("functions/ex_borrow_func_error.cy");
    run.case("functions/overload_visibility_error.cy");
    run.case("functions/call_float_param_error.cy");
    run.case("functions/call_method_missing_error.cy");
    run.case("functions/decl_parent_not_type_error.cy");
    run.case("functions/decl_method_parent_global_error.cy");
    run.case("functions/call_method_sig_error.cy");
    run.case("functions/call_host.cy");
    run.case("functions/call_host_param_error.cy");
    run.case("functions/call_op.cy");
    run.case("functions/free_op.cy");
    run.case("functions/free_op_compare_error.cy");
    run.case("functions/free_op_not_owned_error.cy");
    run.case("functions/free_op_params_error.cy");
    run.case("types/result_else_local_copy.cy");
    run.case("types/op_method_borrow.cy");
    run.case("types/op_method_ne.cy");
    run.case("types/op_method_ne_mask_error.cy");
    run.case("types/op_method_ne_bool_error.cy");
    run.case("types/op_method_ne_nocopy_error.cy");
    run.case("types/op_method_nocopy_value_error.cy");
    run.case("functions/call_recursive.cy");
    run.case("functions/call_static_lambda_incompat_arg_error.cy");
    run.case("functions/call_struct_param.cy");
    run.case("functions/call_struct_param_error.cy");
    run.case("functions/call_template_method_error.cy");
    run.case("functions/call_typed_param.cy");
    run.case("functions/call_undeclared_error.cy");   
    run.case("functions/call_missing_assignment_error.cy");
    run.case("functions/decl_over_builtin.cy");
    run.case("functions/funcsym_type.cy");
    run.case("functions/inline_leaf.cy");
    run.case("functions/inline_leaf_panic.cy");
    run.case("functions/inline_call.cy");
    run.case("functions/inline_call_panic.cy");
    run.case("functions/inline_nested.cy");
    run.case("functions/inline_nested_panic.cy");
    run.case("functions/inline_cancel.cy");
    run.case("functions/inline_loop.cy");
    run.case("functions/inline_loop_panic.cy");
    run.case("functions/inline_addr_param.cy");
    run.case("functions/func_type.cy");
    run.case("functions/func_type_closure_error.cy");
    run.case("functions/func_type_error.cy");
    run.case("functions/func_type_inline.cy");
    run.case("functions/func_type_inline_alias.cy");
    run.case("functions/func_type_inline_arg_error.cy");
    run.case("functions/func_type_inline_assign_error.cy");
    run.case("functions/func_type_inline_closure_error.cy");
    run.case("functions/func_type_closure_var_error.cy");
    run.case("functions/func_type_closure_return_error.cy");
    run.case("functions/func_type_closure_field_error.cy");
    run.case("functions/func_type_closure_local_error.cy");
    run.case("functions/func_type_pinned_closure_param_error.cy");
    run.case("functions/func_type_pinned_closure_func_error.cy");
    run.case("functions/func_type_pinned_by_opaque_func_error.cy");
    run.case("functions/func_type_inline_dup_error.cy");
    run.case("functions/lambda_block_infer_untyped_error.cy");
    run.case("functions/lambda_block_infer_missing_return_error.cy");
    run.case("functions/lambda_block_infer_result.cy");
    run.case("functions/lambda_infer_nested.cy");
    run.case("functions/func_type_dependent_param.cy");
    run.case("functions/func_borrow_sig_mismatch_error.cy");
    run.case("functions/func_type_inline_infer_param_only_error.cy");
    run.case("functions/func_type_inline_template.cy");
    run.case("functions/func_union_type.cy");
    run.case("functions/func_union_type_error.cy");
    run.case("functions/stack_grow_ptr_patch.cy");
    run.case("functions/stack_grow_local_borrow.cy");
    run.case("functions/call_no_inline_scalar.cy");
    run.case("functions/call_switch_scalar.cy");
    run.case("functions/call_ptr_place_order.cy");
    run.case("functions/call_dest_address.cy");
    run.case("functions/call_struct_places.cy");
    run.case("functions/call_managed_values.cy");
    run.case("functions/call_func_values.cy");
    run.case("functions/call_union_values.cy");
    run.case("functions/call_large_struct_frame.cy");
    run.case("functions/call_large_operand_frame.cy");
    run.case("functions/call_frame_limit.cy");
    run.case("functions/call_frame_policy_1.cy");
    run.case("functions/call_frame_policy_2.cy");
    run.case("functions/call_vector_values.cy");
    run.case("functions/call_globals.cy");
    run.case("functions/call_void_values.cy");
    run.case("vars/no_value_error.cy");
    run.case("vars/const_no_value_error.cy");
    run.case("functions/call_empty_values.cy");
    run.case("functions/call_never_assign.cy");
    run.case("functions/call_never_operands.cy");
    run.case("functions/call_never_compare.cy");
    run.case("functions/call_never_inline.cy");
    run.case("functions/call_never_both_sides.cy");
    run.case("functions/never_operand_errors.cy");
    run.case("functions/never_values.cy");
    run.case("functions/call_empty_reads.cy");
    run.case("functions/call_closure_values.cy");
    run.case("functions/call_trait_values.cy");
    run.case("functions/call_callee_replaced_by_arg.cy");
    run.case("functions/closure_capture_reg_high_error.cy");
    run.case("functions/closure_borrow_stack_grow.cy");
    run.case("functions/payload_borrow_stack_grow.cy");
    run.case("functions/packed_borrow_stack_grow.cy");
    run.case("functions/trait_borrow_stack_grow.cy");
    run.case("functions/call_return_borrow_stack_grow.cy");
    run.case("functions/too_many_locals_error.cy");
    run.case("functions/frame_too_large_error.cy");
    run.case("functions/frame_call_field_temps.cy");
    run.case("functions/lambda.cy");
    run.case("functions/lambda_incompat_arg_error.cy");
    run.case("functions/main_func_overload_error.cy");
    run.case("functions/eval_order.cy");
    run.case("functions/eval_order_place.cy");
    run.case("functions/eval_order_flushed_arg.cy");
    run.case("functions/main_func_panic.cy");
    run.case("functions/main_func_error_panic.cy");
    run.case("functions/main_func_error_ret_panic.cy");
    run.case("functions/main_func_result.cy");
    run.case("functions/main_func_sig_error.cy");
    run.case("functions/main_func_top_stmt_error.cy");
    run.case("functions/@init.cy");
    run.case("functions/opaque_func_borrow.cy");
    run.case("functions/opaque_func_borrow_arg_error.cy");
    run.case("functions/opaque_func_borrow_move_error.cy");
    run.case("functions/overload.cy");
    run.case("functions/unary_op_borrow_receiver.cy");
    run.case("functions/unary_op_ex_borrow_error.cy");
    run.case("functions/read_capture_local_error.cy");
    run.case("functions/closure_copy.cy");
    run.case("functions/closure_capture_func.cy");
    run.case("functions/closure_ref_field_ex_borrow.cy");
    run.case("functions/closure_copy_nocopy_error.cy");
    run.case("functions/closure_copy_assign_error.cy");
    run.case("functions/closure_ref_assign_error.cy");
    run.case("functions/closure_borrow_assign_error.cy");
    run.case("functions/closure_ref_borrow_error.cy");
    run.case("functions/closure_ref_shared_change.cy");
    run.case("functions/closure_default_global_assign.cy");
    run.case("functions/closure_copy_part_assign_error.cy");
    run.case("functions/closure_borrow_only_part_assign_error.cy");
    run.case("functions/closure_copy_borrow_container_error.cy");
    run.case("functions/closure_copy_ex_borrow.cy");
    run.case("functions/closure_copy_ex_borrow_error.cy");
    run.case("functions/closure_copy_slice_borrow_error.cy");
    run.case("functions/closure_copy_dropped_lambda_borrow.cy");
    run.case("functions/closure_copy_dropped_lambda_borrow_error.cy");
    run.case("functions/closure_copy_borrow_ends.cy");
    run.case("functions/static.cy");
    run.case("functions/struct_funcs.cy");
    run.case("functions/template_functions.cy");
    run.case("functions/func_const.cy");
    run.case("functions/func_const_type_error.cy");
    run.case("functions/func_name_own_ret_type_error.cy");
    run.case("functions/func_named_like_type.cy");
    run.case("functions/func_as_param_type_error.cy");
    run.case("functions/func_as_const_param_type_error.cy");
    run.case("functions/funcsym_param_error.cy");
    run.case("functions/funcsym_lambda_param_error.cy");
    run.case("functions/overload_func_value.cy");
    run.case("functions/overload_func_value_error.cy");
    run.case("functions/template_method_error.cy");
}

fn test_memory(run: *Runner) void {
    run.case("memory/arc_cases.cy");
    run.case("memory/borrow.cy");
    run.case("memory/borrow_index_addr_error.cy");
    run.case("memory/alias_scope_place_write.cy");
    run.case("memory/alias_scope_place_write_loop_panic.cy");
    run.case("memory/alias_scope_place_write_call_panic.cy");
    run.case("memory/alias_scope_place_write_fiber_panic.cy");
    run.case("memory/alias_scope_place_write_self_panic.cy");
    run.case("memory/alias_scope_place_write_nested_panic.cy");
    run.case("memory/alias_scope_place_write_rhs_panic.cy");
    run.case("memory/call_with_ref_local.cy");
    run.case("memory/call_with_ref_rvalue.cy");
    run.case("memory/custom_deinit.cy");
    run.case("memory/host_str_params.cy");
    run.case("memory/if_expr_result_early_return.cy");
    run.case("memory/branch_results_many.cy");
    run.case("memory/slice_shared_buffer.cy");
    run.case("memory/deref_assign_local.cy");
    run.case("memory/assign_managed_place_once.cy");
    run.case("memory/set_index_ref_receiver_once.cy");
    run.case("memory/global_take_restore.cy");
    run.case("memory/global_take_after_args.cy");
    run.case("memory/future_resolver.cy");
    run.case("memory/return_local_move.cy");
    run.case("memory/release_expr_stmt_return.cy");
    run.case("memory/release_scope_end.cy");
    run.case("memory/lift_borrow_error.cy");
    run.case("memory/lift_borrow_container_error.cy");
    run.case("memory/lift_borrow_option_error.cy");
    run.case("memory/borrow_scope_release.cy");
    run.case("memory/borrow_last_use.cy");
    run.case("memory/borrow_last_use_loop_error.cy");
    run.case("memory/borrow_last_use_copy_error.cy");
    run.case("memory/move_implicit.cy");
    run.case("memory/move_branch.cy");
    run.case("memory/move_member_value.cy");
    run.case("memory/move_member_after_move.cy");
    run.case("memory/choice_hooks_plain_payload.cy");
    run.case("memory/move_member_partial_error.cy");
    run.case("memory/move_member_partial_implicit_error.cy");
    run.case("memory/deinit_no_copy_moves.cy");
    run.case("memory/move_branch_use_after_error.cy");
    run.case("memory/undef_local.cy");
    run.case("memory/undef_local_read_error.cy");
    run.case("memory/undef_local_branch_error.cy");
    run.case("memory/move_branch_locals.cy");
    run.case("memory/move_if_cond.cy");
    run.case("memory/move_and_error.cy");
    run.case("memory/move_if_expr_after_error.cy");
    run.case("memory/move_expr_branch.cy");
    run.case("memory/move_else_default_error.cy");
    run.case("memory/move_else_cond_error.cy");
    run.case("memory/move_else_cond_expr_error.cy");
    run.case("memory/move_cond_expr.cy");
    run.case("memory/move_loop_error.cy");
    run.case("memory/slice_reuse_last_use.cy");
    run.case("memory/slice_reuse_arg_error.cy");
    run.case("memory/move_assign.cy");
    run.case("memory/move_assign_outer_error.cy");
    run.case("memory/move_assign_break_error.cy");
    run.case("memory/move_assign_try_error.cy");
    run.case("memory/slice_reuse_assign.cy");
    run.case("memory/slice_reuse_assign_jump.cy");
    run.case("memory/slice_reuse_multi_assign.cy");
    run.case("memory/unwrap_else_nocopy.cy");
    run.case("memory/unwrap_else_nocopy_var.cy");
    run.case("memory/slice_reuse_member.cy");
    run.case("memory/move_branch_kinds.cy");
    run.case("memory/move_loop.cy");
    run.case("memory/move_loop_continue_error.cy");
    run.case("memory/option_chain_move_error.cy");
    run.case("memory/option_chain_borrow_temp_error.cy");
    run.case("memory/option_chain_borrow_assign_error.cy");
    run.case("memory/move_loop_breaks.cy");
    run.case("memory/move_loop_after_error.cy");
    run.case("memory/move_while_cond_error.cy");
    run.case("memory/move_while_unwrap_error.cy");
    run.case("memory/move_for_capture.cy");
    run.case("memory/move_try.cy");
    run.case("memory/move_try_after_error.cy");
    run.case("memory/move_try_loop_error.cy");
    run.case("memory/move_logic.cy");
    run.case("memory/move_logic_after_error.cy");
    run.case("memory/move_scope.cy");
    run.case("memory/move_scope_after_error.cy");
    run.case("memory/move_scope_self_error.cy");
    run.case("memory/move_overload_undo.cy");
    run.case("memory/move_overload_undo_loop_error.cy");
    run.case("memory/unwrap_nocopy_capture.cy");
    run.case("memory/option_chain_nocopy.cy");
    run.case("memory/move_unwrap_after_error.cy");
    run.case("memory/array_append_move.cy");
    run.case("memory/array_nocopy_elem.cy");
    run.case("memory/array_nocopy_sort.cy");
    run.case("memory/array_nocopy_index_copy_error.cy");
    run.case("memory/slice_nocopy_elem_error.cy");
    run.case("memory/slice_nocopy_elem_field_error.cy");
    run.case("memory/array_nocopy_for_copy_error.cy");
    run.case("memory/array_nocopy_last_error.cy");
    run.case("memory/array_nocopy_pop_error.cy");
    run.case("memory/array_nocopy_join_error.cy");
    run.case("memory/array_nocopy_sort_default_error.cy");
    run.case("memory/array_nocopy_literal_var_error.cy");
    run.case("memory/vector_nocopy_move.cy");
    run.case("memory/vector_nocopy_copy_error.cy");
    run.case("memory/borrow_outlive_error.cy");
    run.case("memory/borrow_while_exclusive_error.cy");
    run.case("memory/exclusive_borrow_arg_conflict_error.cy");
    run.case("memory/nested_ex_borrow_receiver_error.cy");
    run.case("memory/nested_ex_borrow_arg_error.cy");
    run.case("memory/nested_ex_borrow_self_error.cy");
    run.case("memory/nested_ex_borrow_ok.cy");
    run.case("memory/exclusive_borrow_twice_error.cy");
    run.case("memory/receiver_borrow_while_exclusive_error.cy");
    run.case("memory/lift_moves_rvalue.cy");
    run.case("memory/move_local_to_return.cy");
    run.case("memory/move_use_after_error.cy");
    run.case("memory/override_copy.cy");
    run.case("memory/partial_move.cy");
    run.case("memory/partial_move_use_after_error.cy");
    run.case("memory/partial_move_ref_child_error.cy");
    run.case("memory/partial_move_struct_fields.cy");
    run.case("memory/partial_move_deinit_member_error.cy");
    run.case("memory/partial_move_copy_error.cy");
    run.case("memory/partial_move_borrow_error.cy");
    run.case("memory/partial_move_whole_error.cy");
    run.case("memory/partial_move_member_assign_block_error.cy");
    run.case("memory/partial_move_ex_borrow_member_error.cy");
    run.case("memory/partial_move_borrow_member_error.cy");
    run.case("memory/alias_switch_capture_panic.cy");
    run.case("memory/alias_switch_capture_value_panic.cy");
    run.case("memory/alias_switch_capture_ok.cy");
    run.case("memory/slice_share_scope_call_panic.cy");
    run.case("memory/slice_share_scope_literal_panic.cy");
    run.case("memory/slice_share_scope_loop_panic.cy");
    run.case("memory/slice_share_later_call_error.cy");
    run.case("memory/slice_share_later_call_return_error.cy");
    run.case("memory/slice_share_scope_ok.cy");
    run.case("memory/alias_switch_capture_branch_panic.cy");
    run.case("memory/slice_share_scope_result_panic.cy");
    run.case("memory/slice_share_scope_field_panic.cy");
    run.case("memory/slice_share_later_arg_error.cy");
    run.case("memory/scope_return_value_elem_error.cy");
    run.case("memory/scope_return_value_local_error.cy");
    run.case("memory/scope_return_value_branch_error.cy");
    run.case("memory/scope_return_value_literal_error.cy");
    run.case("memory/scope_return_value_loop_error.cy");
    run.case("memory/partial_move_slot_reuse.cy");
    run.case("memory/program_deinit_order.cy");
    run.case("memory/global_deinit_order.cy");
    run.case("memory/global_deinit_order_panic.cy");
    run.case("memory/global_deinit_self_panic.cy");
    run.case("memory/return_moves_rvalue.cy");
    run.case("memory/return_borrow_scope_missing_error.cy");
    run.case("memory/return_borrow_container_scope_missing_error.cy");
    run.case("memory/return_borrow_choice_scope_missing_error.cy");
    run.case("memory/lift_borrow_choice_error.cy");
    run.case("memory/closure_borrow_return_error.cy");
    run.case("memory/closure_borrow_outlive_error.cy");
    run.case("memory/closure_borrow_scope.cy");
    run.case("memory/borrow_struct_lit_outlive_error.cy");
    run.case("memory/borrow_store_outlive.cy");
    run.case("memory/borrow_option_outlive_error.cy");
    run.case("memory/borrow_if_expr_outlive_error.cy");
    run.case("memory/borrow_branch_owner.cy");
    run.case("memory/borrow_switch_expr_owner_error.cy");
    run.case("memory/borrow_branch_store.cy");
    run.case("memory/borrow_branch_field_error.cy");
    run.case("memory/borrow_branch_elem_error.cy");
    run.case("memory/borrow_branch_arg_error.cy");
    run.case("memory/borrow_branch_arg_ex_error.cy");
    run.case("memory/borrow_generic_arg.cy");
    run.case("memory/borrow_generic_arg_ex_error.cy");
    run.case("memory/borrow_many_args_ex_error.cy");
    run.case("memory/borrow_many_args_generic_ex_error.cy");
    run.case("memory/borrow_many_args_scope.cy");
    run.case("memory/borrow_many_args_scope_error.cy");
    run.case("memory/borrow_generic_arg_branch_error.cy");
    run.case("memory/borrow_generic_method_arg_error.cy");
    run.case("memory/borrow_switch_capture.cy");
    run.case("memory/borrow_switch_capture_local_error.cy");
    run.case("memory/borrow_switch_capture_owner_error.cy");
    run.case("memory/borrow_unwrap_capture.cy");
    run.case("memory/borrow_unwrap_capture_owner_error.cy");
    run.case("memory/borrow_unwrap_capture_local_error.cy");
    run.case("memory/borrow_unwrap_capture_lend_error.cy");
    run.case("memory/borrow_while_capture_owner_error.cy");
    run.case("memory/borrow_for_vector.cy");
    run.case("memory/borrow_for_vector_owner_error.cy");
    run.case("memory/borrow_for_vector_lend_error.cy");
    run.case("memory/borrow_for_span_lend_error.cy");
    run.case("memory/borrow_vector_lit_outlive_error.cy");
    run.case("memory/borrow_vector_lit_lend_error.cy");
    run.case("memory/borrow_copy_loans_error.cy");
    run.case("memory/borrow_copy_loan_outlive_error.cy");
    run.case("memory/borrow_copy_out.cy");
    run.case("memory/borrow_copy_out_lend_error.cy");
    run.case("memory/borrow_copy_out_outlive_error.cy");
    run.case("memory/borrow_copy_out_slot_error.cy");
    run.case("memory/borrow_copy_out_place_error.cy");
    run.case("memory/borrow_copy_out_place_field_error.cy");
    run.case("memory/borrow_copy_out_place_ex_error.cy");
    run.case("memory/borrow_copy_out_loan_error.cy");
    run.case("memory/borrow_copy_out_index_error.cy");
    run.case("memory/borrow_copy_out_return_error.cy");
    run.case("memory/borrow_copy_out_field_error.cy");
    run.case("memory/borrow_place_valid.cy");
    run.case("memory/borrow_place_copy_error.cy");
    run.case("memory/borrow_place_field_copy_error.cy");
    run.case("memory/borrow_place_assign_error.cy");
    run.case("memory/borrow_via_place_error.cy");
    run.case("memory/borrow_via_copy_error.cy");
    run.case("memory/borrow_unwrap_place_error.cy");
    run.case("memory/borrow_last_use_via_error.cy");
    run.case("memory/borrow_last_use_via_lend_error.cy");
    run.case("memory/borrow_deref_store_outlive_error.cy");
    run.case("memory/borrow_deref_store_lend_error.cy");
    run.case("memory/borrow_return_place_error.cy");
    run.case("memory/borrow_return_place_field_error.cy");
    run.case("memory/borrow_return_param_place_error.cy");
    run.case("memory/borrow_param_store_error.cy");
    run.case("memory/borrow_scope_param_store_error.cy");
    run.case("memory/borrow_last_use_place.cy");
    run.case("memory/borrow_last_use_place_error.cy");
    run.case("memory/borrow_last_use_place_copy_error.cy");
    run.case("memory/borrow_last_use_place_through_error.cy");
    run.case("memory/borrow_last_use_place_late_error.cy");
    run.case("memory/borrow_last_use_place_late_call_error.cy");
    run.case("memory/borrow_last_use_place_late_chain_error.cy");
    run.case("memory/borrow_return_via_place_error.cy");
    run.case("memory/borrow_via_place_bind_error.cy");
    run.case("memory/borrow_switch_expr_ex_error.cy");
    run.case("memory/borrow_switch_expr_outlive_error.cy");
    run.case("memory/borrow_else_default_owner_error.cy");
    run.case("memory/borrow_else_option_owner_error.cy");
    run.case("memory/borrow_res_else_owner_error.cy");
    run.case("memory/borrow_if_expr_two_owners_error.cy");
    run.case("memory/borrow_result_payload_error.cy");
    run.case("memory/borrow_result_local_error.cy");
    run.case("memory/return_borrow_result_scope_missing_error.cy");
    run.case("memory/borrow_field_outlive_error.cy");
    run.case("memory/borrow_param_field_outlive_error.cy");
    run.case("memory/closure_borrow_field_outlive_error.cy");
    run.case("memory/reborrow_temp.cy");
    run.case("memory/alias_borrow_ends.cy");
    run.case("memory/alias_loop_write_panic.cy");
    run.case("memory/alias_call_global_write_panic.cy");
    run.case("memory/alias_call_span_global_panic.cy");
    run.case("memory/alias_call_span_implicit_panic.cy");
    run.case("memory/alias_template_method_global_panic.cy");
    run.case("memory/alias_template_set_index.cy");
    run.case("memory/alias_fiber_await_global_panic.cy");
    run.case("memory/alias_fiber_scope_replace_panic.cy");
    run.case("memory/alias_fiber_resume_global_error.cy");
    run.case("memory/alias_call_map_insert_panic.cy");
    run.case("memory/alias_print_view_panic.cy");
    run.case("memory/alias_ex_borrow_panic.cy");
    run.case("memory/alias_ex_receiver_loop_panic.cy");
    run.case("memory/alias_receiver_panic.cy");
    run.case("memory/alias_loop_ref_panic.cy");
    run.case("memory/alias_local_borrow.cy");
    run.case("memory/alias_loop_prebind.cy");
    run.case("memory/alias_loop_prebind_panic.cy");
    run.case("memory/alias_loop_capture_error.cy");
    run.case("memory/alias_loop_nested_capture_error.cy");
    run.case("memory/alias_option_payload.cy");
    run.case("memory/alias_loop_capture_ref_error.cy");
    run.case("memory/alias_loop_capture_lambda_error.cy");
    run.case("memory/store_place_after_right.cy");
    run.case("memory/store_place_deinit_cancel.cy");
    run.case("memory/alias_local_borrow_panic.cy");
    run.case("memory/alias_local_container_panic.cy");
    run.case("memory/alias_local_scope_panic.cy");
    run.case("memory/alias_local_later_decl.cy");
    run.case("memory/alias_local_multi_panic.cy");
    run.case("memory/alias_local_outer_error.cy");
    run.case("memory/alias_local_index_error.cy");
    run.case("memory/borrow_unwrap_ref_error.cy");
    run.case("memory/alias_local_branch_panic.cy");
    run.case("memory/alias_local_capture_panic.cy");
    run.case("memory/alias_local_head_error.cy");
    run.case("memory/alias_local_later_call_error.cy");
    run.case("memory/alias_local_later_change_error.cy");
    run.case("memory/borrow_branch_reassign_error.cy");
    run.case("memory/borrow_of_ref_member.cy");
    run.case("memory/borrow_of_ref_member_panic.cy");
    run.case("memory/borrow_of_ref_method_hint_error.cy");
    run.case("memory/alias_scope_ref_panic.cy");
    run.case("memory/alias_scope_ref_target_panic.cy");
    run.case("memory/scope_return_deep_ref_error.cy");
    run.case("memory/scope_return_deep_local_error.cy");
    run.case("memory/scope_return_deep_if_error.cy");
    run.case("memory/scope_return_deep_field_error.cy");
    run.case("memory/scope_return_deep_option_error.cy");
    run.case("memory/scope_return_deep_for_error.cy");
    run.case("memory/scope_return_ref.cy");
    run.case("memory/alias_scope_ref_arg_panic.cy");
    run.case("memory/alias_scope_ref_borrow_arg_panic.cy");
    run.case("memory/alias_scope_ref_elem_panic.cy");
    run.case("memory/alias_scope_ref_elem_error.cy");
    run.case("memory/alias_scope_ref_nested_error.cy");
    run.case("memory/alias_scope_if_expr_panic.cy");
    run.case("memory/alias_capture_panic.cy");
    run.case("memory/alias_capture_scope_panic.cy");
    run.case("memory/scope_return_deep_branch_error.cy");
    run.case("memory/scope_return_deep_branch_join_error.cy");
    run.case("memory/scope_return_deep_borrow_of_borrow_error.cy");
    run.case("memory/scope_return_deep_loop_error.cy");
    run.case("memory/scope_return_deep_else_local_error.cy");
    run.case("memory/scope_return_deep_if_value_error.cy");
    run.case("memory/scope_return_deep_multi_assign_error.cy");
    run.case("memory/scope_return_deep_option_conv_error.cy");
    run.case("memory/scope_return_deep_reassign.cy");
    run.case("memory/scope_return_deep_result_else_error.cy");
    run.case("memory/scope_return_deep_struct_borrow_error.cy");
    run.case("memory/scope_return_deep_switch_capture_error.cy");
    run.case("memory/scope_return_deep_vector_error.cy");
    run.case("memory/scope_return_deep_while_capture_error.cy");
    run.case("memory/borrow_loop_gain.cy");
    run.case("memory/borrow_loop_gain_copy_error.cy");
    run.case("memory/borrow_loop_gain_field_error.cy");
    run.case("memory/borrow_loop_gain_field_of_owner_error.cy");
    run.case("memory/borrow_loop_gain_owner_error.cy");
    run.case("memory/borrow_loop_gain_owner_write_error.cy");
    run.case("memory/borrow_loop_gain_user_len_error.cy");
    run.case("memory/borrow_loop_gain_owner_op_error.cy");
    run.case("memory/borrow_loop_gain_owner_slice_error.cy");
    run.case("memory/borrow_loop_interp_string_error.cy");
    run.case("memory/borrow_last_use_interp_string_error.cy");
    run.case("memory/borrow_loop_owner_reads.cy");
    run.case("memory/borrow_loop_gain_nested_error.cy");
    run.case("memory/borrow_loop_gain_none_error.cy");
    run.case("memory/borrow_loop_gain_scope_error.cy");
    run.case("memory/borrow_loop_gain_while_error.cy");
    run.case("memory/alias_scope_ref_ok.cy");
    run.case("memory/alias_scope_later_call_error.cy");
    run.case("memory/alias_scope_later_arg_error.cy");
    run.case("memory/alias_branch_later_arg_error.cy");
    run.case("memory/alias_local_outer_option_error.cy");
    run.case("memory/alias_local_outer_capture_error.cy");
    run.case("memory/alias_struct_later_arg_error.cy");
    run.case("memory/alias_local_outer_branch_error.cy");
    run.case("memory/alias_else_kept_later_error.cy");
    run.case("memory/alias_trait_scope_error.cy");
    run.case("memory/alias_trait_span_elem_error.cy");
    run.case("memory/alias_trait_span_loop_panic.cy");
    run.case("memory/alias_trait_res_span_loop_panic.cy");
    run.case("memory/alias_trait_span_elem_loop_panic.cy");
    run.case("memory/alias_trait_borrow_arg_panic.cy");
    run.case("memory/alias_trait_self_loop_panic.cy");
    run.case("memory/alias_trait_later_operand_panic.cy");
    run.case("memory/alias_trait_arg_order.cy");
    run.case("memory/option_capture_order.cy");
    run.case("memory/arg_replaced_by_later_arg.cy");
    run.case("memory/ref_as_borrow.cy");
    run.case("memory/ref_as_borrow_arg_error.cy");
    run.case("memory/ref_as_borrow_copy_error.cy");
    run.case("memory/ref_as_borrow_ex_if_error.cy");
    run.case("memory/ref_as_borrow_ex_value_error.cy");
    run.case("memory/ref_as_borrow_local_error.cy");
    run.case("memory/ref_as_borrow_one_value_error.cy");
    run.case("memory/ref_as_borrow_through_error.cy");
    run.case("memory/arg_replaced_by_later_arg_error.cy");
    run.case("memory/alias_trait_branch_args.cy");
    run.case("memory/alias_trait_scope_other_arg_panic.cy");
    run.case("memory/alias_trait_scope_value_error.cy");
    run.case("memory/scope_return_trait_field_error.cy");
    run.case("memory/scope_return_trait_arg_error.cy");
    run.case("memory/scope_return_trait_ref_arg_error.cy");
    run.case("memory/scope_return_trait_conv_error.cy");
    run.case("memory/scope_return_trait_method_arg_error.cy");
    run.case("memory/alias_trait_scope_ref_error.cy");
    run.case("memory/alias_trait_scope_ref_arg_error.cy");
    run.case("memory/scope_return_trait_args.cy");
    run.case("memory/scope_return_trait_field_local_error.cy");
    run.case("memory/alias_trait_scope_elem_error.cy");
    run.case("memory/alias_scope_elem_panic.cy");
    run.case("memory/alias_scope_elem_wrapped_panic.cy");
    run.case("memory/alias_scope_result_span_arg_panic.cy");
    run.case("memory/alias_scope_result_span_wrapped_panic.cy");
    run.case("memory/alias_scope_result_deep_panic.cy");
    run.case("memory/alias_result_payload_local_panic.cy");
    run.case("memory/alias_loop_scope_ref_param_panic.cy");
    run.case("memory/alias_loop_scope_value_param_panic.cy");
    run.case("memory/alias_loop_scope_trait_param_panic.cy");
    run.case("memory/alias_loop_builtin_span_panic.cy");
    run.case("memory/alias_index_scope_call_error.cy");
    run.case("memory/alias_index_replaces_owner_error.cy");
    run.case("memory/alias_index_grows_list_error.cy");
    run.case("memory/alias_branch_later_index_error.cy");
    run.case("memory/scope_return_payload_behind_ref_error.cy");
    run.case("memory/scope_return_elem_behind_ref_error.cy");
    run.case("memory/alias_scope_result_field_local_panic.cy");
    run.case("memory/alias_scope_result_field_arg_panic.cy");
    run.case("memory/alias_scope_elem_later_arg_error.cy");
    run.case("memory/alias_builtin_span_elem_panic.cy");
    run.case("memory/alias_global_ref_span_elem.cy");
    run.case("memory/alias_global_ref_span_elem_panic.cy");
    run.case("memory/alias_global_ref_span_elem_int_panic.cy");
    run.case("memory/alias_global_ref_span_nested_panic.cy");
    run.case("memory/alias_global_ref_span_loop_panic.cy");
    run.case("memory/alias_global_ref_span_wrapped_panic.cy");
    run.case("memory/alias_ref_span_index_error.cy");
    run.case("memory/alias_ref_span_key_error.cy");
    run.case("memory/alias_ref_span_hash_error.cy");
    run.case("memory/alias_span_map_hash_later_error.cy");
    run.case("memory/alias_span_init_later_error.cy");
    run.case("memory/alias_span_option_eq_later_error.cy");
    run.case("memory/alias_span_str_later_error.cy");
    run.case("memory/alias_span_copy_later_error.cy");
    run.case("memory/alias_span_copy_later.cy");
    run.case("memory/alias_kept_set_literal_later_error.cy");
    run.case("memory/alias_span_option_payload_later_error.cy");
    run.case("memory/alias_global_ref_index_ops.cy");
    run.case("memory/alias_ref_map_key_scope.cy");
    run.case("memory/alias_ref_map_key_scope_panic.cy");
    run.case("memory/alias_ref_map_key_scope_hash_panic.cy");
    run.case("memory/alias_scope_computed_index.cy");
    run.case("memory/alias_scope_computed_index_panic.cy");
    run.case("memory/alias_scope_ref_target_local_panic.cy");
    run.case("memory/scope_arg_not_first_shared_write_error.cy");
    run.case("memory/scope_arg_not_first_shared_append_error.cy");
    run.case("memory/scope_arg_literal_shared_write_error.cy");
    run.case("memory/scope_arg_local_value_shared_write_error.cy");
    run.case("memory/scope_arg_option_shared_write_error.cy");
    run.case("memory/scope_arg_borrowed_value_shared_write_error.cy");
    run.case("memory/scope_arg_call_value_shared_write_error.cy");
    run.case("memory/scope_arg_ex_borrow_holder_shared_write_error.cy");
    run.case("memory/scope_arg_literal_ex_write.cy");
    run.case("memory/alias_scope_call_valid.cy");
    run.case("memory/alias_loop_scope_trait_held.cy");
    run.case("memory/alias_loop_scope_trait_method_held.cy");
    run.case("memory/func_value_borrow_result_error.cy");
    run.case("memory/func_value_borrow_result_elem_error.cy");
    run.case("memory/func_value_borrow_result_generic_error.cy");
    run.case("memory/func_value_borrow_result_method_error.cy");
    run.case("memory/func_value_borrow_result_valid.cy");
    run.case("memory/alias_local_temp_deinit_panic.cy");
    run.case("memory/alias_local_temp_deinit_assign_panic.cy");
    run.case("memory/alias_local_temp_deinit_branch_error.cy");
    run.case("memory/alias_local_temp_deinit_valid.cy");
    run.case("memory/alias_local_temp_ref_deinit_panic.cy");
    run.case("memory/alias_loop_branch_temp_deinit_error.cy");
    run.case("memory/alias_return_deinit_panic.cy");
    run.case("memory/alias_return_local_deinit_panic.cy");
    run.case("memory/alias_return_later_change_error.cy");
    run.case("memory/alias_return_deinit_valid.cy");
    run.case("memory/alias_return_own_object_valid.cy");
    run.case("memory/alias_return_slice_deinit_panic.cy");
    run.case("memory/alias_return_span_elem_deinit_panic.cy");
    run.case("memory/alias_return_moved_deinit_panic.cy");
    run.case("memory/alias_return_trait_lit_deinit_panic.cy");
    run.case("memory/alias_return_trait_branch_deinit_panic.cy");
    run.case("memory/alias_return_span_branch_deinit_panic.cy");
    run.case("memory/alias_return_loop_copy_deinit_panic.cy");
    run.case("memory/alias_return_branch_lit_deinit_panic.cy");
    run.case("memory/alias_hold_copied_value_valid.cy");
    run.case("memory/global_take_user_type_len.cy");
    run.case("memory/global_take_hook_change_panic.cy");
    run.case("memory/global_take_hook_read.cy");
    run.case("memory/global_take_elem_change_panic.cy");
    run.case("syntax/interp_space_bracket.cy");
    run.case("core/option_default_hint_error.cy");
    run.case("memory/alias_branch_field_later_index_error.cy");
    run.case("memory/scope_return_local_elem_behind_ref_error.cy");
    run.case("memory/scope_return_trait_elem_error.cy");
    run.case("memory/scope_return_trait_local_error.cy");
    run.case("memory/scope_return_trait_stack_error.cy");
    run.case("memory/scope_return_trait.cy");
    run.case("memory/alias_trait_struct_arg_panic.cy");
    run.case("memory/alias_trait_scope_arg_panic.cy");
    run.case("memory/alias_trait_struct_iter_panic.cy");
    run.case("memory/alias_trait_option_iter_panic.cy");
    run.case("memory/alias_trait_receiver_replaced.cy");
    run.case("memory/alias_trait_borrow_values.cy");
    run.case("memory/alias_trait_span_loop.cy");
    run.case("memory/alias_trait_option_conv_error.cy");
    run.case("memory/alias_scope_span_elem_panic.cy");
    run.case("memory/alias_scope_option_conv_panic.cy");
    run.case("memory/alias_scope_span_elem.cy");
    run.case("memory/alias_scope_option_elem_panic.cy");
    run.case("memory/alias_scope_option_struct_panic.cy");
    run.case("memory/alias_scope_branch_elem_panic.cy");
    run.case("memory/alias_branch_span_elem_panic.cy");
    run.case("memory/alias_branch_span_loop_panic.cy");
    run.case("memory/alias_global_branch_loop_panic.cy");
    run.case("memory/alias_branch_span_path_loop_panic.cy");
    run.case("memory/alias_global_map_span_loop_panic.cy");
    run.case("memory/alias_global_local_borrow_panic.cy");
    run.case("memory/alias_global_vector_local_panic.cy");
    run.case("memory/alias_global_loop_place.cy");
    run.case("memory/alias_global_elem_set_panic.cy");
    run.case("memory/alias_global_elem_set_loop_panic.cy");
    run.case("memory/alias_global_branch_local_panic.cy");
    run.case("memory/alias_global_place_branch_loop_panic.cy");
    run.case("memory/alias_global_multi_decl_panic.cy");
    run.case("memory/alias_global_out_param_panic.cy");
    run.case("memory/alias_ref_list_elem_set.cy");
    run.case("memory/alias_ref_list_elem_panic.cy");
    run.case("memory/alias_ref_list_local_panic.cy");
    run.case("memory/span_call_assign_managed_error.cy");
    run.case("memory/alias_global_cond_borrow.cy");
    run.case("memory/alias_global_literal_branch_panic.cy");
    run.case("memory/borrow_loop_prev_held.cy");
    run.case("memory/borrow_loop_prev_other_local_error.cy");
    run.case("memory/borrow_loop_gain_break.cy");
    run.case("memory/borrow_loop_gain_break_outer_error.cy");
    run.case("memory/alias_ref_field_slot_borrow.cy");
    run.case("memory/borrow_loop_prev_two_owners_error.cy");
    run.case("memory/slice_share.cy");
    run.case("memory/slice_share_range_panic.cy");
    run.case("memory/slice_share_copy_panic.cy");
    run.case("memory/slice_share_arg_panic.cy");
    run.case("memory/slice_share_arg_copy_panic.cy");
    run.case("memory/slice_share_arg_exclusive_panic.cy");
    run.case("memory/slice_share_arg_holder_panic.cy");
    run.case("memory/slice_share_arg_if_exclusive_panic.cy");
    run.case("memory/slice_share_arg_if_field_panic.cy");
    run.case("memory/slice_share_arg_if_panic.cy");
    run.case("memory/slice_share_arg_index_panic.cy");
    run.case("memory/slice_share_arg_literal_panic.cy");
    run.case("memory/slice_share_arg_local_panic.cy");
    run.case("memory/slice_share_arg_one_value_panic.cy");
    run.case("memory/slice_share_arg_order.cy");
    run.case("memory/slice_share_arg_param_panic.cy");
    run.case("memory/slice_share_arg_range_panic.cy");
    run.case("memory/slice_share_arg_row_panic.cy");
    run.case("memory/slice_share_arg_same_elem_panic.cy");
    run.case("memory/slice_share_arg_scope_panic.cy");
    run.case("memory/slice_share_arg_vector_panic.cy");
    run.case("memory/slice_share_arg_early_borrow_order.cy");
    run.case("memory/slice_share_arg_early_borrow_panic.cy");
    run.case("memory/slice_share_arg_idle_borrow_panic.cy");
    run.case("memory/slice_share_arg_index_held.cy");
    run.case("memory/slice_share_arg_lambda_local_panic.cy");
    run.case("memory/slice_share_arg_len_panic.cy");
    run.case("memory/slice_share_arg_nested_order.cy");
    run.case("memory/slice_share_arg_literal_value_panic.cy");
    run.case("memory/slice_share_loop_value_panic.cy");
    run.case("memory/slice_share_loop_global_panic.cy");
    run.case("memory/slice_share_arg_by_value_panic.cy");
    run.case("memory/slice_share_arg_by_value.cy");
    run.case("memory/slice_share_ex_param_panic.cy");
    run.case("memory/slice_share_call_result_panic.cy");
    run.case("memory/slice_share_map_key_write_panic.cy");
    run.case("memory/slice_share_inner_block_panic.cy");
    run.case("memory/slice_share_inner_block_loop_panic.cy");
    run.case("memory/slice_share_inner_block.cy");
    run.case("memory/slice_share_inner_block_copy_panic.cy");
    run.case("memory/slice_share_loop_capture_copy_panic.cy");
    run.case("memory/scope_call_shared_slice_write_error.cy");
    run.case("memory/slice_share_hold_copy.cy");
    run.case("memory/slice_share_hold_copy_inner_panic.cy");
    run.case("memory/slice_share_hold_copy_panic.cy");
    run.case("memory/slice_share_map_write_order.cy");
    run.case("memory/slice_share_ex_loop_inline_arg_panic.cy");
    run.case("memory/slice_share_param_hold_panic.cy");
    run.case("memory/slice_share_param_hold.cy");
    run.case("memory/slice_share_arg_index_code_panic.cy");
    run.case("memory/slice_share_field_borrow_write_panic.cy");
    run.case("memory/slice_share_map_op_assign_panic.cy");
    run.case("memory/map_key_op_assign_hash.cy");
    run.case("memory/slice_share_arg_moved_borrow_panic.cy");
    run.case("memory/slice_share_arg_outer_index_panic.cy");
    run.case("memory/slice_share_arg_outer_panic.cy");
    run.case("memory/slice_share_arg.cy");
    run.case("memory/slice_share_arg_stored_borrow_panic.cy");
    run.case("memory/slice_share_arg_decl_panic.cy");
    run.case("memory/slice_share_arg_decl_local_panic.cy");
    run.case("memory/slice_share_arg_pointer_index_panic.cy");
    run.case("memory/slice_share_arg_receiver_index_panic.cy");
    run.case("memory/slice_share_arg_other_index.cy");
    run.case("memory/slice_free_through_borrow.cy");
    run.case("memory/slice_free_through_borrow_panic.cy");
    run.case("memory/slice_free_if_arg_panic.cy");
    run.case("memory/slice_grow_through_borrow_panic.cy");
    run.case("memory/slice_free_receiver_field_panic.cy");
    run.case("memory/slice_remove_through_borrow_panic.cy");
    run.case("memory/slice_shrink_case_through_borrow_panic.cy");
    run.case("memory/scope_slice_in_option.cy");
    run.case("memory/scope_slice_in_option_panic.cy");
    run.case("memory/scope_slice_in_choice_panic.cy");
    run.case("memory/scope_slice_nested_struct_panic.cy");
    run.case("memory/scope_slice_case_borrow.cy");
    run.case("memory/map_scan_empty_mark.cy");
    run.case("memory/write_check_case_payload_pointer_panic.cy");
    run.case("memory/literal_borrow_ok.cy");
    run.case("memory/switch_literal_borrow_panic.cy");
    run.case("memory/switch_literal_slice_elem_panic.cy");
    run.case("memory/loop_literal_borrow_panic.cy");
    run.case("memory/loop_literal_vector_borrow_panic.cy");
    run.case("memory/switch_literal_global_elem_panic.cy");
    run.case("memory/loop_literal_span_panic.cy");
    run.case("memory/switch_literal_global_span_panic.cy");
    run.case("memory/loop_literal_two_globals_panic.cy");
    run.case("memory/switch_literal_nested_panic.cy");
    run.case("memory/switch_literal_beside_branch_panic.cy");
    run.case("memory/switch_literal_inner_span_panic.cy");
    run.case("memory/loop_literal_inner_span_panic.cy");
    run.case("memory/map_str_key_elem.cy");
    run.case("memory/map_str_key_elem_panic.cy");
    run.case("memory/map_str_key_loop_panic.cy");
    run.case("memory/map_str_key_scope_panic.cy");
    run.case("memory/map_str_field_key_panic.cy");
    run.case("memory/map_str_key_branch.cy");
    run.case("memory/slice_share_local_computed_index.cy");
    run.case("memory/slice_share_local_computed_index_panic.cy");
    run.case("memory/slice_share_local_computed_index_lit_panic.cy");
    run.case("memory/slice_share_local_computed_index_capture_panic.cy");
    run.case("memory/slice_share_local_computed_index_two_panic.cy");
    run.case("memory/slice_share_local_computed_index_after_code_error.cy");
    run.case("memory/try_payload_arg_release.cy");
    run.case("memory/slice_share_ex_elem_panic.cy");
    run.case("memory/slice_share_after_ex_panic.cy");
    run.case("memory/slice_share_nested_panic.cy");
    run.case("memory/slice_share_loop_panic.cy");
    run.case("memory/slice_share_ex_loop_panic.cy");
    run.case("memory/slice_share_loop_outer_panic.cy");
    run.case("memory/slice_share_loop_index_panic.cy");
    run.case("memory/slice_share_lambda_loop_panic.cy");
    run.case("memory/slice_share_index_expr_panic.cy");
    run.case("memory/slice_share_map_panic.cy");
    run.case("memory/slice_share_option_panic.cy");
    run.case("memory/slice_share_index_change_error.cy");
    run.case("memory/multi_decl_temp_borrow_error.cy");
    run.case("memory/alias_scope_else_elem_panic.cy");
    run.case("memory/alias_scope_switch_elem_panic.cy");
    run.case("memory/alias_scope_call_deref_panic.cy");
    run.case("memory/alias_scope_call_field_panic.cy");
    run.case("memory/alias_scope_elem_span_panic.cy");
    run.case("memory/alias_scope_branch_cond.cy");
    run.case("memory/alias_res_else_later_arg_error.cy");
    run.case("memory/borrow_unwrap_ref_addr.cy");
    run.case("memory/borrow_unwrap_ref_addr_none_panic.cy");
    run.case("memory/alias_unwrap_ref_addr_panic.cy");
    run.case("memory/alias_ref_conv_arg_panic.cy");
    run.case("memory/alias_scope_ref_conv_panic.cy");
    run.case("memory/alias_unwrap_global_panic.cy");
    run.case("memory/alias_unwrap_fn_option_panic.cy");
    run.case("memory/alias_ref_conv_local_panic.cy");
    run.case("memory/alias_wrapped_arg_panic.cy");
    run.case("memory/alias_wrapped_conv_arg_panic.cy");
    run.case("memory/alias_option_arg_panic.cy");
    run.case("memory/alias_wrapped_arg_ok.cy");
    run.case("memory/alias_wrapped_after_call_error.cy");
    run.case("memory/alias_branch_arg_error.cy");
    run.case("memory/alias_wrapped_conv_call_panic.cy");
    run.case("memory/alias_wrapped_field_arg_panic.cy");
    run.case("memory/alias_wrapped_field_local_panic.cy");
    run.case("memory/map_index_hash_key.cy");
    run.case("memory/map_entry_drops.cy");
    run.case("memory/map_index_key_deinit_change_panic.cy");
    run.case("memory/map_get_or_put_key_deinit_change_panic.cy");
    run.case("memory/map_index_hash_fn_change_panic.cy");
    run.case("memory/map_index_hash_panic_vm.cy");
    run.case("memory/map_get_or_put_deinit_change_panic.cy");
    run.case("memory/coalesce_ptr_stack_move.cy");
    run.case("functions/inline_arg_order.cy");
    run.case("functions/call_void_arg_order.cy");
    run.case("functions/inline_ptr_args_stack_move.cy");
    run.case("memory/map_index_hash_change_panic.cy");
    run.case("memory/map_index_hash_change_list_panic.cy");
    run.case("memory/map_get_or_put_eq_change_panic.cy");
    run.case("memory/alias_wrapped_field_error.cy");
    run.case("memory/alias_wrapped_field_after_call_error.cy");
    run.case("memory/alias_ref_conv_call_ok.cy");
    run.case("memory/alias_ref_conv_call_local_error.cy");
    run.case("memory/alias_wrapped_field_span_error.cy");
    run.case("memory/alias_lit_unwrap_panic.cy");
    run.case("memory/alias_lit_receiver_panic.cy");
    run.case("memory/alias_lit_lent_place_panic.cy");
    run.case("memory/alias_lit_index_panic.cy");
    run.case("memory/alias_lit_index_var_panic.cy");
    run.case("memory/alias_lit_scope_span_panic.cy");
    run.case("memory/alias_lit_branch_field_error.cy");
    run.case("memory/alias_scope_ref_swap_panic.cy");
    run.case("memory/alias_scope_ref_swap_wrapped_panic.cy");
    run.case("memory/alias_lit_conv_option_panic.cy");
    run.case("memory/alias_lit_index_value_panic.cy");
    run.case("memory/alias_lit_branch_receiver_error.cy");
    run.case("memory/alias_scope_ref_outer_panic.cy");
    run.case("memory/alias_scope_ref_func_value_panic.cy");
    run.case("memory/alias_lit_ok.cy");
    run.case("memory/ref_cycle_panic.cy");
    run.case("memory/reborrow_bind_error.cy");
    run.case("memory/reborrow_ex_bind_error.cy");
    run.case("memory/reborrow_scope_result_bind_error.cy");
    run.case("memory/ex_borrow_use.cy");
    run.case("memory/ex_borrow_use_while_borrowed_error.cy");
    run.case("memory/ex_borrow_use_in_loop_error.cy");
    run.case("memory/ex_borrow_generic_use_error.cy");
    run.case("memory/ex_borrow_container_use_error.cy");
    run.case("memory/ex_borrow_container_owner_use_error.cy");
    run.case("memory/assign_field_while_borrowed_error.cy");
    run.case("memory/assign_local_while_borrowed_error.cy");
    run.case("memory/borrow_span_elem_error.cy");
    run.case("memory/borrow_span_call_elem_error.cy");
    run.case("memory/borrow_span_elem.cy");
    run.case("memory/assign_index_while_borrowed_error.cy");
    run.case("memory/borrow_container_outlive_error.cy");
    run.case("memory/move_while_borrowed_error.cy");
    run.case("memory/ex_borrow_container_pass_error.cy");
    run.case("memory/ex_borrow_option_error.cy");
    run.case("memory/ex_borrow_through_shared_error.cy");
    run.case("memory/span_assign_managed_error.cy");
    run.case("memory/const_span.cy");
    run.case("memory/const_span_write_error.cy");
    run.case("memory/func_template_ret_borrow.cy");
    run.case("memory/func_template_ret_borrow_error.cy");
    run.case("memory/func_const_ret_borrow_error.cy");
    run.case("memory/span_lit_elem_temp.cy");
    run.case("memory/span_lit_field_temp_error.cy");
    run.case("memory/span_lit_scope_ret_temp_error.cy");
    run.case("memory/span_lit_branch_temp_error.cy");
    run.case("memory/span_lit_elem_borrow_temp_error.cy");
    run.case("memory/span_lit_inner_block_assign_error.cy");
    run.case("memory/span_lit_field_read_temp_error.cy");
    run.case("memory/str_span_write_error.cy");
    run.case("memory/span_ex_receiver_error.cy");
    run.case("memory/span_ex_borrow_elem_error.cy");
    run.case("memory/span_ex_borrow_whole.cy");
    run.case("memory/span_ex_borrow_elem_write_error.cy");
    run.case("memory/span_write.cy");
    run.case("memory/span_arg.cy");
    run.case("memory/span_arg_ex_borrow_error.cy");
    run.case("memory/span_arg_temp_escape_error.cy");
    run.case("memory/span_arg_generic_scope_error.cy");
    run.case("memory/borrow_container_two_owners_error.cy");
    run.case("memory/borrow_container_field_store_error.cy");
    run.case("memory/borrow_in_buffer_error.cy");
    run.case("memory/borrow_in_buffer_recursive_error.cy");
    run.case("memory/shared_borrow_append_error.cy");
    run.case("memory/shared_borrow_assign_error.cy");
    run.case("memory/shared_borrow_index_assign_error.cy");
    run.case("memory/shared_borrow_deref_assign_error.cy");
    run.case("memory/shared_borrow_write.cy");
    run.case("memory/assign_in_loop_while_borrowed_error.cy");
    run.case("memory/global_borrow_error.cy");
    run.case("memory/global_ex_borrow.cy");
    run.case("memory/global_ex_borrow_managed_error.cy");
    run.case("memory/global_init_copy.cy");
    run.case("memory/global_init_nocopy_error.cy");
    run.case("memory/deinit_no_copy_error.cy");
    run.case("memory/deinit_no_copy_slice_error.cy");
    run.case("memory/deinit_no_copy_map_error.cy");
    run.case("memory/deinit_no_copy_explicit_error.cy");
    run.case("memory/ref_target_ex_borrow.cy");
    run.case("memory/ex_borrow_deref.cy");
    run.case("functions/value_receiver_borrow.cy");
    run.case("functions/value_receiver_borrow_nocopy_error.cy");
    run.case("memory/scope_param_missing_error.cy");
    run.case("memory/scope_too_many_params_error.cy");
    run.case("memory/scope_return_error.cy");
    run.case("memory/scope_return_too_ephemeral_error.cy");
    run.case("memory/scope_return.cy");
    run.case("memory/scope_return_branch.cy");
    run.case("memory/scope_return_branch_error.cy");
    run.case("memory/scope_return_else_error.cy");
    run.case("memory/scope_return_local_error.cy");
    run.case("memory/scope_return_option_error.cy");
    run.case("memory/scope_return_result_error.cy");
    run.case("memory/scope_return_container_error.cy");
    run.case("memory/lambda_return_borrow_error.cy");
    run.case("memory/lambda_return_borrow_infer_error.cy");
    run.case("memory/lambda_return_borrow_container_error.cy");
    run.case("memory/func_type_return_borrow_error.cy");
    run.case("memory/scope_assign_shorter_span_lifetime_error.cy");
    run.case("memory/scope_assign_shorter_borrow_lifetime_error.cy");
    run.case("memory/sink_use_rec_after_error.cy");
    run.case("memory/sink_use_arg_after_error.cy");
}

fn test_types(run: *Runner) void {
    run.case("types/cast.cy");
    run.case("types/cast_error.cy");
    run.case("types/int_unsupported_bits_error.cy");
    run.case("types/float_unsupported_bits_error.cy");
    // // Failed to cast to abstract type at runtime.
    // try eval(.{ .silent = true },
    //     \\let a = 123
    //     \\print(a as string)
    // , struct { fn func(run: *VMrunner, res: EvalResult) !void {
    //     try run.expectErrorReport(res, error.Panic,
    //         \\panic: Can not cast `int` to `string`.
    //         \\
    //         \\main:2:9 main:
    //         \\print(a as string)
    //         \\        ^
    //         \\
    //     );
    // }}.func);
    run.case("types/choice_access_error.cy");
    run.case("types/choice_dup_case_error.cy");
    run.case("types/choice_eq.cy");
    run.case("types/choice_type.cy");
    run.case("types/choice_unwrap_panic.cy");
    run.case("types/cstructs.cy");
    run.case("types/cstruct_fn_field_zero.cy");
    run.case("types/cunion_borrow_case_error.cy");
    run.case("types/cunion_case_assign_type_error.cy");
    run.case("types/cunion_dup_case_error.cy");
    run.case("types/cunion_deinit_error.cy");
    run.case("types/enum_deinit_error.cy");
    run.case("types/enum_copy_error.cy");
    run.case("types/error_set_deinit_error.cy");
    run.case("types/cunion_eq_error.cy");
    run.case("types/partial_vector_eq_error.cy");
    run.case("types/partial_vector_ptr.cy");
    run.case("types/zero_size_values.cy");
    run.case("types/cunion_ref.cy");
    run.case("types/cunion_values.cy");
    run.case("types/cunion_call_case.cy");
    run.case("types/cunion_stack_grow.cy");
    run.case("types/partial_vector_stack_grow.cy");
    run.case("types/assign_temp_struct_field_error.cy");
    run.case("types/assign_temp_deinit_field_error.cy");
    run.case("types/assign_temp_managed_part_error.cy");
    run.case("types/assign_temp_vector_elem_error.cy");
    run.case("memory/assign_moved_member_field_error.cy");
    run.case("types/assign_temp_nested_field_error.cy");
    run.case("types/assign_temp_element_error.cy");
    run.case("types/assign_temp_cunion_field_error.cy");
    run.case("types/enum_dup_case_error.cy");
    run.case("types/enums.cy");
    run.case("types/enum_cases.cy");
    run.case("types/enum_value_name.cy");
    run.case("types/enum_keyword_case.cy");
    run.case("types/func_return_type_error.cy");
    run.case("types/func_param_type_undeclared_error.cy");
    run.case("types/method_implicit_self_assign_error.cy");
    run.case("types/method_mut_self_array_field.cy");
    run.case("types/method_shadow_member.cy");
    run.case("types/objects.cy");
    run.case("types/object_downcast_panic.cy");
    run.case("types/object_init_object_field.cy");
    run.case("types/object_init_field.cy");
    run.case("types/object_init_field_error.cy");
    run.case("types/object_set_field.cy");
    run.case("types/object_set_field_error.cy");
    run.case("types/pointers.cy");
    run.case("types/PtrSpan.cy");
    run.case("types/Span.cy");
    run.case("types/Self.cy");
    run.case("types/struct_circular_dep_error.cy");
    run.case("types/struct_dup_field_error.cy");
    run.case("types/struct_init_field_name_error.cy");
    run.case("types/struct_init_mixed_error.cy");
    run.case("types/struct_init_mixed_const_error.cy");
    run.case("types/dot_lit_option.cy");
    run.case("types/option_chain.cy");
    run.case("types/structs.cy");
    run.case("types/struct_default_initializer.cy");
    run.case("types/struct_default_nocopy_global_error.cy");
    run.case("types/struct_init_undeclared_field_error.cy");
    run.case("types/struct_set_undeclared_field_error.cy");
    run.case("types/struct_too_many_fields_error.cy");
    run.case("types/struct_too_large_error.cy");
    run.case("types/vector_too_large_error.cy");
    run.case("types/value_size_limit.cy");
    run.case("types/struct_require_field_error.cy");
    run.case("types/struct_nested.cy");
    run.case("types/struct_padding_zeroed.cy");
    run.case("types/choice_const.cy");
    run.case("types/const_option_str.cy");
    run.case("types/cunion_const_error.cy");
    run.case("types/template_choices.cy");
    run.case("types/template_dep_param_type.cy");
    run.case("types/template_dep_param_type_error.cy");
    run.case("types/template_object_init_noexpand_error.cy");
    run.case("types/template_object_spec_noexpand_error.cy");
    run.case("types/template_object_expand_error.cy");
    run.case("types/template_structs.cy");
    run.case("types/template_const_params.cy");
    run.case("types/template_const_param_kinds.cy");
    run.case("types/template_const_param_type_error.cy");
    run.case("types/trait_error.cy");
    run.case("types/trait_param_type_error.cy");
    run.case("types/trait_param_count_error.cy");
    run.case("types/template_trait_constraint_error.cy");
    run.case("types/trait_param_extra_error.cy");
    run.case("types/trait.cy");
    run.case("types/trait_enum.cy");
    run.case("types/dot_lit_call.cy");
    run.case("types/dot_lit_call_error.cy");
    run.case("core/const_string.cy");
    run.case("core/range_within_oob_panic.cy");
    run.case("core/const_option_target.cy");
    run.case("core/str_escape_lossy.cy");
    run.case("core/op_assign_element_in_place.cy");
    run.case("core/op_assign_place_key_once.cy");
    run.case("core/const_local.cy");
    run.case("core/const_local_reads_local_error.cy");
    run.case("core/const_local_scope_error.cy");
    run.case("core/const_local_dup_error.cy");
    run.case("types/trait_enum_missing_error.cy");
    run.case("types/trait_enum_after_case_error.cy");
    run.case("types/trait_enum_no_copy_error.cy");
    run.case("types/trait_default.cy");
    run.case("types/trait_default_field_error.cy");
    run.case("types/trait_default_clash_error.cy");
    run.case("types/trait_default_other_trait_error.cy");
    run.case("types/trait_default_sig_error.cy");
    run.case("types/trait_default_generator_error.cy");
    run.case("types/trait_constraint_forward_type.cy");
    run.case("types/trait_default_overload.cy");
    run.case("types/trait_default_overload_clash_error.cy");
    run.case("types/trait_receiver.cy");
    run.case("types/trait_ex_receiver_error.cy");
    run.case("types/trait_default_ex_receiver_error.cy");
    run.case("types/trait_value_receiver_dyn_error.cy");
    run.case("types/dyn_ref_local.cy");
    run.case("types/dyn_option.cy");
    run.case("types/index_multi.cy");
    run.case("types/index_multi_count_error.cy");
    run.case("types/index_multi_range.cy");
    run.case("types/index_multi_range_error.cy");
    run.case("types/index_multi_range_type_error.cy");
    run.case("types/trait_ref_receiver_dyn_error.cy");
    run.case("types/trait_value_receiver_default_error.cy");
    run.case("types/tuple.cy");
    run.case("types/type_alias.cy");
    run.case("types/type_alias_member_template.cy");
    run.case("types/type_alias_member_template_dup_error.cy");
    run.case("types/type_alias_template_recursive.cy");
    run.case("types/type_alias_template_self_error.cy");
    run.case("types/type_alias_template_mutual_error.cy");
    run.case("types/type_alias_template_value_cycle_error.cy");
    run.case("types/type_alias_template_field_error.cy");
    run.case("types/type_alias_path_decl_error.cy");
    run.case("types/field_assign_hint_error.cy");
    run.case("types/field_assign_method_error.cy");
    run.case("types/type_embedding.cy");
    run.case("types/type_embedding_ambiguous_error.cy");
    run.case("types/type_embedding_generic_hint_error.cy");
    run.case("types/type_embedding_hint_error.cy");
    run.case("types/type_embedding_nested.cy");
    run.case("types/type_embedding_ref.cy");
    run.case("types/newtype.cy");
    run.case("types/newtype_const.cy");
    run.case("types/newtype_const_count_error.cy");
    run.case("types/newtype_const_elem_error.cy");
    run.case("types/newtype_const_empty_error.cy");
    run.case("types/newtype_const_init_sequence_error.cy");
    run.case("types/list_literal_moves_elems.cy");
    run.case("types/list_lit_fn_private_error.cy");
    run.case("types/const_record_positional_error.cy");
    run.case("types/const_record_positional_lit_error.cy");
    run.case("types/newtype_ops_declared_error.cy");
    run.case("types/newtype_ops_eq_error.cy");
    run.case("types/newtype_ops_fields_error.cy");
    run.case("types/newtype_ops_missing_op_error.cy");
    run.case("types/newtype_ops_no_ops_error.cy");
    run.case("types/newtype_ops_not_number_error.cy");
    run.case("types/newtype_ops_error_set_error.cy");
    run.case("types/newtype_ops_number_error.cy");
    run.case("types/newtype_ops_other_type_error.cy");
    run.case("types/newtype_ops_raw_neg_error.cy");
    run.case("types/newtype_ops_twice_error.cy");
    run.case("types/newtype_ops_unknown_op_error.cy");
    run.case("types/newtype_convert_other_error.cy");
    run.case("types/newtype_convert_private_error.cy");
    run.case("types/newtype_field_index_error.cy");
    run.case("types/type_spec.cy");
    run.case("types/void.cy");
}

fn test_modules(run: *Runner) void {
    if (!is_wasm) {
        run.case("modules/type_spec.cy");
        run.case("modules/type_alias.cy");
        run.case("modules/import_not_found_error.cy");
        run.case("modules/import_missing_sym_error.cy");
        run.case("modules/import_rel_path.cy");
    run.case("modules/import_const_type_type_error.cy");
        run.case("modules/frame_too_large_template_error.cy");
        run.case("modules/free_op_import.cy");
        run.case("modules/import_template_take.cy");
        run.case("modules/import_implied_rel_path.cy");
        // Spawns threads.
        run.case("modules/random_spawn.cy");
        run.case("modules/import_stmt_error.cy");
        run.case("modules/import_unresolved_rel_path.cy");
        
        // Import when running main script in the cwd.
        run.case2(Config.init("./import_rel_path.cy").withChdir("./src/test/modules"));
        // Import when running main script in a child directory.
        run.case2(Config.init("../import_rel_path.cy").withChdir("./src/test/modules/test_mods"));

        run.case("modules/import.cy");
        run.case("modules/import_all.cy");
        run.case("modules/import_destructure.cy");
        run.case("modules/import_destructure_cycle.cy");
        run.case("modules/import_destructure_missing_error.cy");
        run.case("modules/import_destructure_private_error.cy");
        run.case("modules/import_destructure_reexport_error.cy");
        run.case("modules/import_destructure_duplicate_error.cy");
        run.case("modules/import_destructure_clash_error.cy");
        run.case("modules/import_destructure_from_error.cy");
        run.case("modules/import_destructure_comma_error.cy");
        run.case("modules/import_sym_alias.cy");
        run.case("modules/use_dotted_name_error.cy");
        run.case("modules/visibility.cy");
        run.case("modules/visibility_import_all.cy");
        run.case("modules/trait_default_overload_import.cy");
        run.case("modules/trait_default_overload_import_all.cy");
        run.case("modules/trait_default_overload_import_clash_error.cy");
        run.case("modules/private_field_meta.cy");
        run.case("modules/private_choice.cy");
        run.case("modules/private_func_error.cy");
        run.case("modules/private_method_error.cy");
        run.case("modules/private_field_error.cy");
        run.case("modules/private_field_init_error.cy");
        run.case("modules/private_field_tuple_init_error.cy");
        run.case("modules/private_field_tuple_infer_error.cy");
        run.case("modules/newtype_import.cy");
        run.case("modules/newtype_private_field_error.cy");
        run.case("modules/newtype_private_init_error.cy");
        run.case("modules/newtype_private_const_error.cy");
        run.case("modules/newtype_private_const_lit_error.cy");
        run.case("modules/private_field_assign_error.cy");
        run.case("modules/private_field_borrow_error.cy");
        run.case("modules/private_type_error.cy");
        run.case("modules/private_type_template_error.cy");
        run.case("modules/private_global_error.cy");
        run.case("modules/private_const_error.cy");
        run.case("modules/const_ex_borrow_error.cy");
        run.case("modules/private_variant_func_error.cy");
        run.case("modules/private_variant_field_error.cy");
        run.case("modules/import_all_private_error.cy");
        run.case("modules/core_private_error.cy");
        run.case("modules/decl_method_other_module_error.cy");
    }
    run.case("modules/core.cy");
    run.case("modules/cy.cy");
    run.case("modules/cy_session_methods.cy");
    run.case("modules/cy_session_failed_template.cy");
    run.case("modules/cy_vm_moves.cy");
    run.case("modules/cli.cy");
    run.case("modules/path_basename_error.cy");

    run.case("modules/math.cy");
    run.case("modules/math_abs_int_min_panic.cy");
    run.case("modules/meta.cy");
    run.case("modules/test_eq_panic.cy");
    run.case("modules/test_eq_near_nan_panic.cy");
    run.case("modules/test_eq_near_nan_nan_panic.cy");
    run.case("modules/test.cy");
    run.case("modules/json.cy");
    run.case("modules/json_scan_edges.cy");
    run.case("modules/peg.cy");
    run.case("modules/regex.cy");
    run.case("modules/regex_error_typo_error.cy");
    run.case("modules/peg_error_switch_missing_error.cy");
    run.case("modules/peg_error_propagate_error.cy");
    run.case("modules/json_error_set.cy");
    run.case("modules/json_error_set_typo_error.cy");
    run.case("modules/json_error_set_propagate_error.cy");
    run.case("modules/time_error_set.cy");
    run.case("modules/time_error_set_typo_error.cy");
    run.case("modules/time.cy");
    run.case("modules/toon.cy");
    run.case("modules/coap.cy");
    run.case("modules/cbor.cy");
    run.case("modules/cbor_rfc.cy");
    run.case("modules/numeric.cy");
    run.case("modules/numeric_dot_shape_panic.cy");
    run.case("modules/numeric_matmul.cy");
    run.case("modules/numeric_matmul_shape_panic.cy");
    run.case("modules/numeric_col_shape_panic.cy");
    run.case("modules/numeric_histogram_panic.cy");
    run.case("modules/numeric_row_shape_panic.cy");
    run.case("modules/numeric_stack_panic.cy");
    run.case("modules/numeric_table.cy");
    run.case("modules/numeric_filter_rows_panic.cy");
    run.case("modules/numeric_mask_bool_error.cy");
    run.case("modules/numeric_mask_shape_panic.cy");
    run.case("modules/numeric_min_empty_panic.cy");
    run.case("modules/numeric_quantile_panic.cy");
    run.case("modules/numeric_stats.cy");
    run.case("modules/numeric_axis_panic.cy");
    run.case("modules/numeric_index_panic.cy");
    run.case("modules/numeric_negative_index_panic.cy");
    run.case("modules/numeric_private_error.cy");
    run.case("modules/numeric_range_panic.cy");
    run.case("modules/numeric_rank_error.cy");
    run.case("modules/numeric_reshape_view_panic.cy");
    run.case("modules/numeric_rows_panic.cy");
    run.case("modules/numeric_shape_panic.cy");
    run.case("modules/numeric_too_large_panic.cy");
    run.case("modules/encoding.cy");
    run.case("modules/hash.cy");
    run.case("modules/hash_blake3_hmac_panic.cy");
    run.case("modules/hash_pbkdf2_rounds_panic.cy");
    run.case("modules/hash_hasher_copy_error.cy");
    run.case("modules/url.cy");
    run.case("modules/glob.cy");
    run.case("modules/csv.cy");
    run.case("modules/csv_options_panic.cy");
    run.case("modules/toml.cy");
    run.case("modules/binary.cy");
    run.case("modules/binary_range_panic.cy");
    run.case("modules/binary_endian_error.cy");
    run.case("modules/compress.cy");
    run.case("modules/compress_pack_zstd_panic.cy");
    run.case("modules/path.cy");
    run.case("modules/random.cy");
    run.case("modules/random_empty_range_panic.cy");
    run.case("modules/random_sample_panic.cy");
    run.case("modules/random_weighted_panic.cy");
    run.case("modules/retry.cy");
    run.case("modules/retry_jitter_panic.cy");
    run.case("modules/retry_error_set_error.cy");
    run.case("modules/io_scanner_limit.cy");
    run.case("modules/math_random_moved_error.cy");
    if (!is_wasm) {
        // Both call libc through extern functions, which need FFI.
        if (test_config.ffi and builtin.target.os.tag != .windows) {
            run.case("modules/libc.cy");
        }
        if (test_config.ffi and builtin.target.abi != .msvc) {
            run.case("modules/os.cy");
            run.case("modules/os_files.cy");
            run.case("modules/os_signal.cy");
            run.case("modules/os_watch.cy");
            run.case("modules/hash_file.cy");
            run.case("modules/term.cy");
            run.case("modules/term_display_width.cy");
            run.case("modules/glob_files.cy");
            run.case("modules/net.cy");
            run.case("modules/net_ip.cy");
            run.case("modules/net_unix_udp.cy");
            run.case("modules/net_multicast.cy");
            run.case("modules/http_server.cy");
            run.case("modules/http_server_parallel.cy");
            run.case("modules/http_server_parallel_unsendable_panic.cy");
            run.case("modules/net_thread_panic.cy");
            run.case("modules/net_stop_blocked.cy");
            run.case("modules/net_fiber.cy");
            run.case("modules/coap_client.cy");
            run.case("modules/coap_server.cy");
            run.case("modules/coap_observe.cy");
            run.case("modules/redis_client.cy");
            run.case("modules/postgres.cy");
            run.case("modules/tls.cy");
            run.case("modules/postgres_tx.cy");
            run.case("modules/mysql.cy");
            run.case("modules/mysql_tx.cy");
            run.case("modules/fiber_offload.cy");
            run.case("concurrency/future_outcome.cy");
            run.case("concurrency/future_resolver_void.cy");
            run.case("modules/cbor_thread.cy");
            run.case("modules/numeric_thread.cy");
            run.case("modules/numeric_empty_long.cy");
            run.case("concurrency/spawn_static_panic_msg.cy");
            run.case("concurrency/spawn_long_panic_msg.cy");
            run.case("concurrency/scope_spawn_nocopy.cy");
            run.case("concurrency/spawn_unstarted_thread.cy");
            run.case("concurrency/fiber_move_nocopy.cy");
            run.case("concurrency/scope_spawn_cancel_cmd.cy");
            run.case("modules/http.cy");
            run.case("modules/http_proxy.cy");
            // They wait on sockets of `net`.
            run.case("concurrency/spawn_back_to_back.cy");
            run.case("concurrency/spawn_blocking_pool.cy");
            run.case("concurrency/await_queued_server.cy");
            // `os` on a worker thread.
            run.case("concurrency/spawn_errno.cy");
            run.case("concurrency/spawn_panic_cleanup.cy");
            run.case("concurrency/ref_cycle_live_thread.cy");
            run.case("concurrency/spawn_send_file.cy");
            run.case("modules/os_cmd.cy");
            run.case("modules/os_cmd_pipe.cy");
            run.case("modules/cli_os.cy");
            // The error sets of `os` (os.Error, os.CmdError, os.RunError).
            run.case("modules/os_error_set.cy");
            run.case("modules/os_parse_args.cy");
            run.case("modules/os_error_compare_old_name_error.cy");
            run.case("modules/os_error_propagate_utf8_error.cy");
            run.case("modules/os_error_propagate_exit_error.cy");
            // Reads the fixtures with `os.read_file`.
            run.case("modules/regex_spec.cy");
            run.case("modules/time_zone.cy");
            run.case("modules/toon_spec.cy");
            run.case("modules/toml_suite.cy");
        }
    }
}

fn test_meta(run: *Runner) void {
    run.case("meta/ct_eval_loop.cy");
    run.case("meta/type_const.cy");
    run.case("meta/type_const_template_init.cy");
    run.case("meta/type_info_struct_top_level.cy");
    run.case("meta/ct_call_depth.cy");
    run.case("meta/ct_call_depth_error.cy");
    run.case("meta/ct_call_global_func_error.cy");
    run.case("meta/ct_local_method.cy");
    run.case("meta/ct_assign_type_error.cy");
    run.case("meta/ct_overload_option.cy");
    run.case("meta/ct_overload_not_ambiguous.cy");
    run.case("meta/ct_overload_ambiguous_error.cy");
    run.case("meta/ct_overload_ambiguous_local_error.cy");
    run.case("meta/ct_overload_nested_option_ambiguous_error.cy");
    run.case("meta/ct_overload_call_arg_once.cy");
    run.case("meta/ct_overload_call_arg_ambiguous_error.cy");
    run.case("meta/ct_eval_steps_overload_call_arg_error.cy");
    run.case("meta/ct_overload_call_arg_error_once.cy");
    run.case("meta/ct_overload_call_arg_mismatch_error.cy");
    run.case("meta/ct_overload_neg_arg_ambiguous_error.cy");
    run.case("meta/ct_overload_eval_str_arg.cy");
    run.case("meta/ct_overload_eval_str_arg_error.cy");
    run.case("meta/ct_eval_str_arg_deep_error.cy");
    run.case("meta/ct_struct_i16_field.cy");
    run.case("meta/ct_struct_raw_field.cy");
    run.case("meta/ct_option_lit_compare.cy");
    run.case("meta/ct_ex_borrow_method.cy");
    run.case("meta/ct_scope_temp_recv.cy");
    run.case("meta/ct_ex_borrow_const_error.cy");
    run.case("meta/ct_str_method_error.cy");
    run.case("meta/ct_eval_steps_error.cy");
    run.case("meta/ct_eval_steps_overload.cy");
    run.case("meta/ct_eval_work_error.cy");
    run.case("meta/ct_eval_memory_error.cy");
    run.case("meta/ct_eval_alloc_error.cy");
    run.case("meta/ct_eval_memory_convert_error.cy");
    run.case("meta/type_const_self_error.cy");
    run.case("meta/type_const_members.cy");
    run.case("meta/type_const_member_error.cy");
    run.case("meta/type_const_template_member_error.cy");
    run.case("meta/type_const_hook_error.cy");
    run.case("meta/ct_if.cy");
    run.case("meta/load.cy");
    run.case("meta/load_outside_error.cy");
    run.case("meta/load_missing_error.cy");
    run.case("meta/ct_op_assign.cy");
    run.case("meta/type_of_no_eval.cy");
    run.case("meta/type_of_move_error.cy");
    run.case("meta/ct_var_decl.cy");
    run.case("meta/ct_var_decl_type_error.cy");
    run.case("meta/ct_var_assign_error.cy");
    run.case("meta/ct_vector_index_error.cy");
    run.case("meta/ct_borrow_arg.cy");
    run.case("meta/ct_ex_borrow_const_arg_error.cy");
    run.case("meta/ct_span_fields_error.cy");
    run.case("meta/ct_span_index_error.cy");
    run.case("meta/ct_ptr_deref_error.cy");
    run.case("meta/ct_ptr_assign_error.cy");
    run.case("meta/ct_ptr_recv_error.cy");
    run.case("meta/meta_eval_error.cy");
    run.case("meta/get_panic.cy"); 
    run.case("meta/get_set.cy"); 
    run.case("meta/init_record.cy"); 
    run.case("meta/log.cy");
    run.case("meta/init_record_error.cy"); 
    run.case("meta/set_panic.cy"); 
    run.case("meta/type.cy");
}

fn test_concurrency(run: *Runner) void {
    run.case("concurrency/await.cy");
    run.case("concurrency/map_hash_suspend_panic.cy");
    run.case("concurrency/map_eq_suspend_panic.cy");
    run.case("concurrency/map_hash_fiber_ok.cy");
    run.case("concurrency/list_deinit_suspend_panic.cy");
    run.case("concurrency/map_copy_suspend_panic.cy");
    run.case("concurrency/generator.cy");
    run.case("concurrency/generator_func_param.cy");
    run.case("concurrency/generator_method.cy");
    run.case("concurrency/generator_take.cy");
    run.case("concurrency/generator_take_negative_panic.cy");
    run.case("concurrency/generator_collect.cy");
    run.case("concurrency/generator_values.cy");
    run.case("concurrency/generator_returned_by_func.cy");
    run.case("concurrency/yield_outside_generator_error.cy");
    run.case("concurrency/generator_borrow_param_error.cy");
    run.case("concurrency/generator_borrow_across_yield_error.cy");
    run.case("concurrency/generator_for_borrow_yield_error.cy");
    run.case("concurrency/generator_borrow_before_yield.cy");
    run.case("concurrency/generator_borrow_option_param_error.cy");
    run.case("concurrency/fiber.cy");
    run.case("concurrency/fiber_generator_entry_error.cy");
    run.case("concurrency/fiber_entry_ret_error.cy");
    run.case("concurrency/fiber_borrow_param_error.cy");
    run.case("concurrency/suspend_value_error.cy");
    run.case("concurrency/fiber_await.cy");
    run.case("concurrency/fiber_await_list_change_panic.cy");
    run.case("concurrency/fiber_sleep.cy");
    run.case("concurrency/scope_timeout.cy");
    run.case("concurrency/scope_timeout_set_error.cy");
    run.case("concurrency/scope_timeout_duration_error.cy");
    run.case("concurrency/fiber_cancel.cy");
    run.case("concurrency/fiber_cancel_move.cy");
    run.case("concurrency/fiber_cancel_deinit.cy");
    run.case("concurrency/fiber_cancel_init_branch_result.cy");
    run.case("concurrency/fiber_cancel_replaced_arg.cy");
    run.case("concurrency/fiber_cancel_lent_str.cy");
    run.case("concurrency/fiber_cancel_place_late.cy");
    run.case("concurrency/fiber_cancel_place_global.cy");
    run.case("concurrency/global_refind_suspend_panic.cy");
    run.case("concurrency/fiber_cancel_place_clone.cy");
    run.case("concurrency/fiber_cancel_member_move.cy");
    run.case("concurrency/fiber_cancel_deinit_suspend.cy");
    run.case("concurrency/fiber_cancel_deinit_panic.cy");
    run.case("concurrency/fiber_cancel_deinit_panic_vm.cy");
    run.case("concurrency/fiber_cancel_stack_grow.cy");
    run.case("concurrency/fiber_entry_stack_grow.cy");
    run.case("concurrency/fiber_stop_sites.cy");
    run.case("concurrency/scope.cy");
    run.case("concurrency/scope_join_cancelled.cy");
    run.case("concurrency/scope_block.cy");
    run.case("concurrency/scope_block_no_result_error.cy");
    run.case("concurrency/scope_block_borrow.cy");
    run.case("concurrency/scope_block_borrow_cancel.cy");
    run.case("concurrency/scope_block_borrow_inner_error.cy");
    run.case("concurrency/scope_block_borrow_exclusive_error.cy");
    run.case("concurrency/scope_start_borrow_error.cy");
    run.case("concurrency/scope_reentry_panic.cy");
    run.case("concurrency/scope_block_exit.cy");
    run.case("concurrency/scope_nested_wait.cy");
    run.case("concurrency/scope_ready_queue.cy");
    run.case("concurrency/scope_error_set.cy");
    run.case("concurrency/scope_error_set_fiber_error.cy");
    run.case("concurrency/scope_error_set_borrow_error.cy");
    run.case("concurrency/fiber_wait_owner.cy");
    run.case("concurrency/fiber_method_entry_error.cy");
    run.case("concurrency/fiber_borrow_receiver_error.cy");
    run.case("concurrency/fiber_no_call_error.cy");
    run.case("concurrency/fiber_block_capture_copy.cy");
    run.case("concurrency/fiber_running_panic.cy");
    run.case("concurrency/fiber_in_progress_panic.cy");
    run.case("concurrency/fiber_panic.cy");
    run.case("concurrency/future_wait_any.cy");
    run.case("concurrency/future_wait_any_empty_panic.cy");
    // The test sleeps with `os.sleep`, which calls an extern function.
    if (!is_wasm and test_config.ffi) {
        run.case("concurrency/fiber_await_spawn.cy");
    }
    if (!is_wasm) {
        run.case("concurrency/spawn.cy");
        run.case("concurrency/fiber_sleep_spawn.cy");
        run.case("concurrency/await_timeout.cy");
        run.case("concurrency/scope_ready_spawn.cy");
        run.case("concurrency/scope_spawn.cy");
        run.case("concurrency/spawn_undef_future.cy");
        run.case("concurrency/scope_spawn_error.cy");
        run.case("concurrency/scope_spawn_panic.cy");
        run.case("concurrency/scope_spawn_timeout.cy");
        if (test_config.ffi) {
            // Their threads leave files in a directory of `os.make_temp_dir`, which calls extern functions on Windows.
            run.case("concurrency/scope_spawn_cancel.cy");
            run.case("concurrency/scope_spawn_cancel_deep.cy");
        }
        run.case("concurrency/scope_spawn_cancel_panic.cy");
        run.case("concurrency/spawn_send.cy");
        run.case("concurrency/spawn_nocopy_send.cy");
        run.case("concurrency/spawn_send_map.cy");
        run.case("concurrency/spawn_send_map_void_error.cy");
        run.case("concurrency/spawn_send_array.cy");
        run.case("concurrency/spawn_send_array_res_error.cy");
        run.case("concurrency/spawn_send_type_ring.cy");
        run.case("concurrency/spawn_send_type_ring_void_error.cy");
        run.case("concurrency/spawn_send_type_ring_later_field_error.cy");
        run.case("concurrency/spawn_send_type_ring_deinit_error.cy");
        run.case("concurrency/spawn_send_box.cy");
        run.case("concurrency/spawn_send_box_nested.cy");
        run.case("concurrency/spawn_send_dyn.cy");
        run.case("concurrency/spawn_send_closure.cy");
        run.case("concurrency/spawn_send_closure_unsendable_panic.cy");
        run.case("concurrency/spawn_send_closure_mix_panic.cy");
        run.case("concurrency/spawn_send_closure_box_func_panic.cy");
        run.case("concurrency/spawn_send_closure_escape_panic.cy");
        run.case("concurrency/spawn_send_dyn_unsendable_panic.cy");
        run.case("concurrency/spawn_send_dyn_unsendable_result_panic.cy");
        run.case("concurrency/spawn_send_dyn_mix_panic.cy");
        run.case("concurrency/spawn_send_dyn_escape_panic.cy");
        run.case("concurrency/spawn_send_ref_child_error.cy");
        run.case("concurrency/spawn_send_outside_panic.cy");
        run.case("concurrency/spawn_send_drop_copy.cy");
        run.case("concurrency/spawn_send_escape_panic.cy");
        run.case("concurrency/spawn_send_escape_choice_panic.cy");
        run.case("concurrency/spawn_send_result_mix_panic.cy");
        run.case("concurrency/spawn_send_result_mix_box_panic.cy");
        run.case("concurrency/spawn_send_result_keep_panic.cy");
        run.case("concurrency/spawn_send_result_change_panic.cy");
        run.case("concurrency/spawn_send_result_verify.cy");
        run.case("concurrency/spawn_send_vector.cy");
        run.case("concurrency/spawn_send_vector_res_error.cy");
        run.case("concurrency/spawn_send_vector_mix_panic.cy");
        run.case("concurrency/spawn_send_vector_result_mix_panic.cy");
        run.case("concurrency/spawn_send_escape_payload_panic.cy");
        run.case("concurrency/spawn_send_mix_panic.cy");
        run.case("concurrency/spawn_send_mix_box_panic.cy");
        run.case("concurrency/spawn_send_mutate_panic.cy");
        run.case("concurrency/spawn_send_verify.cy");
        run.case("concurrency/spawn_send_escape_buffer_panic.cy");
        run.case("concurrency/spawn_send_mix_empty_panic.cy");
        run.case("concurrency/spawn_large_args.cy");
        run.case("concurrency/spawn_await_twice_nocopy_panic.cy");
        run.case("concurrency/spawn_overload.cy");
        run.case("concurrency/spawn_overload_error.cy");
        run.case("concurrency/spawn_send_unicode_str.cy");
        run.case("concurrency/spawn_send_records.cy");
        run.case("concurrency/spawn_send_nocopy_error.cy");
        run.case("concurrency/spawn_send_closure_field.cy");
        run.case("concurrency/spawn_send_deinit_error.cy");
        run.case("concurrency/spawn_drop.cy");
        run.case("concurrency/ref_cycle_spawn_panic.cy");
        run.case("concurrency/spawn_global_read_panic.cy");
        run.case("concurrency/spawn_global_unused_panic.cy");
        run.case("concurrency/spawn_global_write_panic.cy");
        run.case("concurrency/spawn_global_plain.cy");
        run.case("concurrency/spawn_global_deinit_panic.cy");
        run.case("concurrency/spawn_unstarted_main_panic.cy");
        run.case("concurrency/spawn_send_suspend_panic.cy");
        run.case("concurrency/scope_spawn_send_suspend_panic.cy");
        run.case("concurrency/spawn_send_await_panic.cy");
        run.case("concurrency/spawn_send_option.cy");
        run.case("concurrency/spawn_send_choice.cy");
        run.case("concurrency/spawn_send_choice_res_error.cy");
        run.case("concurrency/spawn_send_choice_deinit_error.cy");
        run.case("concurrency/spawn_send_choice_nocopy_error.cy");
        run.case("concurrency/spawn_send_choice_value_deinit_error.cy");
        run.case("types/error_set_spawn.cy");
        run.case("functions/call_empty_spawn.cy");
    }
    run.case("concurrency/spawn_old_form_error.cy");
    run.case("concurrency/spawn_method_entry_error.cy");
    run.case("concurrency/spawn_borrow_param_error.cy");
    run.case("concurrency/scope_spawn_borrow_error.cy");
    run.case("concurrency/scope_nested_borrow_stack_grow.cy");
    run.case("concurrency/scope_return_borrow_cancel.cy");
    run.case("concurrency/spawn_closure_error.cy");
}

fn test_core(run: *Runner) void {
    run.case("core/Array.cy");
    run.case("core/ArrayStore.cy");
    run.case("core/Array_ensure_unused_cap.cy");
    run.case("core/Array_ensure_unused_cap_panic.cy");
    run.case("core/Array_oob_panic.cy");
    run.case("core/Array_neg_oob_panic.cy");
    run.case("core/arithmetic_ops.cy");
    run.case("core/arithmetic_unsupported_error.cy");
    run.case("core/bool.cy");
    run.case("core/byte.cy");
    run.case("core/raw_from_float_panic.cy");
    run.case("core/raw_from_wider_raw_panic.cy");
    run.case("core/int_overflow.cy");
    run.case("core/int_overflow_add_panic.cy");
    run.case("core/int_overflow_mul_narrow_panic.cy");
    run.case("core/int_overflow_mul_const_panic.cy");
    run.case("core/int_overflow_sub_const_panic.cy");
    run.case("core/const_operands.cy");
    run.case("core/int_overflow_neg_panic.cy");
    run.case("core/int_overflow_div_panic.cy");
    run.case("core/int_overflow_const_error.cy");
    run.case("core/compare_eq.cy");
    run.case("core/compare_neq.cy");
    run.case("core/error_values.cy");
    run.case("core/escape_sequences.cy");
    run.case("core/floats.cy");
    run.case("core/float_op_assign_wider_error.cy");
    run.case("core/float_op_bool_error.cy");
    run.case("core/float_op_str_error.cy");
    run.case("core/float_op_symbol_error.cy");
    run.case("core/symbol_op_float_error.cy");
    run.case("core/error_eq_float_error.cy");
    run.case("core/number_signed_raw_compare_error.cy");
    run.case("core/number_mixed_bitwise_error.cy");
    run.case("core/int_shift_count.cy");
    run.case("core/number_mixed_compare_str_error.cy");
    run.case("core/number_mixed_op_assign_error.cy");
    run.case("core/number_mixed_ops.cy");
    run.case("core/number_literal_expr.cy");
    run.case("core/number_literal_narrow.cy");
    run.case("core/number_literal_narrow_error.cy");
    run.case("core/number_literal_narrow_const_error.cy");
    run.case("core/number_literal_narrow_left_error.cy");
    run.case("core/number_literal_negative_raw_error.cy");
    run.case("core/number_const_ops.cy");
    run.case("core/number_const_div_zero_error.cy");
    run.case("core/float_to_str.cy");
    run.case("core/float_fmt_config.cy");
    run.case("core/ints.cy");
    run.case("core/int_unsupported_notation_error.cy");
    run.case("core/int_literal_overflow_error.cy");
    run.case("core/literal_many_elems.cy");
    run.case("core/object_to_string.cy");
    run.case("core/logic_ops.cy");
    run.case("core/map_index_panic.cy");
    run.case("core/map_place.cy");
    run.case("core/map_place_borrow_error.cy");
    run.case("core/map_get_or_put_borrow_error.cy");
    run.case("core/map_place_order.cy");
    run.case("core/map_place_removed_panic.cy");
    run.case("core/global_place_borrow_error.cy");
    run.case("core/global_scope_span_elem_error.cy");
    run.case("core/global_scope_option_conv_error.cy");
    run.case("core/global_branch_buffer_error.cy");
    run.case("core/global_capture_buffer_error.cy");
    run.case("core/global_capture_branch_buffer_error.cy");
    run.case("core/global_branch_arg_buffer_error.cy");
    run.case("core/global_take_res_arg_error.cy");
    run.case("core/global_branch_span_elem_error.cy");
    run.case("core/global_branch_place_arg_error.cy");
    run.case("core/global_branch_option_arg_error.cy");
    run.case("core/lambda_capture_global_borrow_error.cy");
    run.case("core/global_out_param_store_error.cy");
    run.case("core/global_out_param_reborrow_error.cy");
    run.case("core/global_multi_assign_rebind.cy");
    run.case("core/global_multi_assign_rebind_panic.cy");
    run.case("core/global_multi_assign_buffer_error.cy");
    run.case("core/global_out_param_multi_error.cy");
    run.case("core/global_field_buffer_borrow_error.cy");
    run.case("core/global_scope_later_param_error.cy");
    run.case("core/global_scope_shared_recv_error.cy");
    run.case("core/global_take_res_loop_error.cy");
    run.case("core/global_else_buffer_error.cy");
    run.case("core/global_struct_lit_buffer_error.cy");
    run.case("core/global_get_or_put_borrow_error.cy");
    run.case("core/global_get_or_put_arg_error.cy");
    run.case("core/global_element_ex_borrow_error.cy");
    run.case("core/heap.cy");
    run.case("core/vector_slice_methods.cy");
    run.case("core/rune_class.cy");
    run.case("core/heap_no_less_error.cy");
    run.case("core/heap_nocopy_error.cy");
    run.case("core/Map.cy");
    run.case("core/map_object_key.cy");
    run.case("core/map_eq.cy");
    run.case("core/map_eq_no_eq_error.cy");
    run.case("core/map_key_eq_no_hash_error.cy");
    run.case("core/map_key_unsupported_error.cy");
    run.case("core/set.cy");
    run.case("core/set_remove_panic.cy");
    run.case("core/set_elem_unsupported_error.cy");
    run.case("core/op_precedence.cy");
    run.case("core/sort_by_key.cy");
    run.case("core/sort_by_key_no_less_error.cy");
    run.case("core/sort_merge.cy");
    run.case("core/std_fast_paths.cy");
    run.case("core/slice_clone.cy");
    run.case("core/slice_eq.cy");
    run.case("core/slice_eq_no_eq_error.cy");
    run.case("core/slice_max_min.cy");
    run.case("core/slice_first_get_count.cy");
    run.case("core/slice_any_all_index_by.cy");
    run.case("core/slice_max_no_less_error.cy");
    run.case("core/slice_max_no_copy_error.cy");
    run.case("core/append_aliases.cy");
    run.case("core/str_init_struct_error.cy");
    run.case("core/optionals_incompat_value_error.cy");
    run.case("core/optionals_unwrap_panic.cy");
    run.case("core/Option.cy");
    run.case("core/unwrap_temp_release.cy");
    run.case("core/option_unwrap_block_reachable_error.cy");
    run.case("core/panic_panic.cy");
    run.case("core/PartialVector.cy");
    run.case("core/raw_string_single_quote_error.cy");
    run.case("core/raw_string_new_line_error.cy");
    run.case("core/Result.cy");
    run.case("core/print_result_error.cy");
    run.case("core/print_borrows_nocopy.cy");
    run.case("core/print_span.cy");
    run.case("core/interpolate_result_error.cy");
    run.case("core/method_suggest_camel_error.cy");
    run.case("core/method_suggest_alias_error.cy");
    run.case("core/method_suggest_join_error.cy");
    run.case("core/method_suggest_pop_map_error.cy");
    run.case("core/method_suggest_none_error.cy");
    run.case("core/result_unwrap_block_reachable_error.cy");
    run.case("core/result_unwrap_block_stmt.cy");
    run.case("core/result_unwrap_block_stmt_set_error.cy");
    run.case("core/result_unwrap_block_stmt_move_error.cy");
    run.case("core/result_infer_return.cy");
    run.case("core/rune_empty_lit_error.cy");
    run.case("core/rune_multiple_lit_error.cy");
    run.case("core/rune_grapheme_cluster_lit_error.cy");
    run.case("core/set_index_unsupported_error.cy");
    run.case("core/Slice.cy");
    run.case("core/Slice_resize_receiver.cy");
    run.case("core/Slice_removed_discard_error.cy");
    run.case("core/Slice_appended_unused_error.cy");
    run.case("core/Slice_append_assign_error.cy");
    run.case("core/Slice_append_decl_error.cy");
    run.case("core/Slice_global_take_arg_error.cy");
    run.case("core/Slice_global_take_arg_chain_error.cy");
    run.case("core/Slice_global_take_arg_paren_error.cy");
    run.case("core/Slice_append_other_assign_error.cy");
    run.case("core/Slice_in_place_names_other_types.cy");
    run.case("core/Slice_oob_panic.cy");
    run.case("core/Array_remove_oob_panic.cy");
    run.case("core/Array_size_up_neg_panic.cy");
    run.case("core/Array_init_neg_len_panic.cy");
    run.case("core/Array_init_overflow_len_panic.cy");
    run.case("core/Array_slice_neg_panic.cy");
    run.case("core/Slice_open_start_neg_panic.cy");
    run.case("core/Slice_remove_oob_panic.cy");
    run.case("core/Slice_size_up_neg_panic.cy");
    run.case("core/Slice_init_neg_len_panic.cy");
    run.case("core/Slice_slice_neg_panic.cy");
    run.case("core/Span_slice_neg_panic.cy");
    run.case("core/Buffer.cy");
    run.case("core/Buffer_slice_neg_panic.cy");
    run.case("core/str_repeat_overflow_panic.cy");
    run.case("core/str_init_rune_invalid_panic.cy");
    run.case("core/str_init_rune_surrogate_panic.cy");
    run.case("core/str_seek_pos_neg_panic.cy");
    run.case("core/raw_fmt_neg_width_panic.cy");
    run.case("core/int_fmt_bad_sep_panic.cy");
    run.case("core/int_parse_ch_panic.cy");
    run.case("core/float_fmt_bad_digits_panic.cy");
    run.case("core/float_fmt_places_digits_panic.cy");
    run.case("core/float_fmt_bad_places_panic.cy");
    run.case("core/float_to_int_range_panic.cy");
    run.case("core/Slice_neg_oob_panic.cy");
    run.case("core/str_new_line_error.cy");
    run.case("core/str_interpolation.cy");
    run.case("core/str_index_char_blocks.cy");
    run.case("core/str_runeAt_neg_oob_panic.cy");
    run.case("core/str_runeAt_oob_panic.cy");
    run.case("core/str_index_neg_oob_panic.cy");
    run.case("core/str_index_oob_panic.cy");
    run.case("core/strings.cy");
    run.case("core/strings_ascii.cy");
    run.case("core/strings_utf8.cy");
    run.case("core/symbols.cy");
    run.case("core/Vector.cy");
    run.case("core/Vector_count_error.cy");
    run.case("core/Vector_count_empty_error.cy");
    run.case("core/Vector_count_nested_error.cy");
    run.case("core/Vector_repeat_hint.cy");
    run.case("core/Vector_neg_oob_panic.cy");
    run.case("core/Vector_oob_panic.cy");
    run.case("core/wyhash.cy");
    run.case("core/empty_span_end.cy");
    run.case("core/field_suggest_method_error.cy");
    run.case("core/method_suggest_rfind_error.cy");
    run.case("core/method_suggest_unwrap_error.cy");
    run.case("core/method_suggest_to_prefix_error.cy");
    run.case("core/field_suggest_same_name_error.cy");
    run.case("core/field_suggest_str_method_error.cy");
    run.case("core/not_option_error.cy");
    run.case("core/not_option_target_error.cy");
    run.case("core/unary_option_target.cy");
    run.case("core/list_infer_str_elem_error.cy");
    run.case("core/list_infer_int_elem_error.cy");
    run.case("syntax/string_escape_error.cy");
    run.case("syntax/string_escape_hex_error.cy");
    run.case("syntax/string_escape_rune_error.cy");
    run.case("syntax/string_escape_rune_range_error.cy");
    run.case("syntax/string_escape_rune_byte_error.cy");
    run.case("control_flow/elif_error.cy");
    run.case("core/and_option_unwrap_error.cy");
    run.case("core/list_infer_bool_elem_error.cy");
    run.case("core/list_infer_str_first_error.cy");
    run.case("core/method_suggest_trim_start_error.cy");
    run.case("modules/module_suggest_snake_error.cy");
    run.case("modules/os_read_file_str_error.cy");
    run.case("modules/os_write_file_bytes_arg_error.cy");
    run.case("modules/os_read_file_bytes_hint_error.cy");
    run.case("modules/os_read_file_text_hint_error.cy");
    run.case("modules/os_dirname_moved_error.cy");
    run.case("core/result_unwrap_block_reachable_loop_error.cy");
    run.case("syntax/string_interp_backslash_error.cy");
    run.case("syntax/string_interp_nested_error.cy");
    run.case("syntax/comment_pound_error.cy");
    run.case("syntax/bang_else_space_error.cy");
    run.case("syntax/comment_pound_line_end_error.cy");
    run.case("syntax/comment_slash_error.cy");
    run.case("syntax/comment_slash_operand_error.cy");
    run.case("syntax/comment_slash_quote_error.cy");
    run.case("syntax/comment_block_error.cy");
    run.case("syntax/comment_block_operand_error.cy");
    run.case("syntax/dot_bang_without_case_error.cy");
    run.case("control_flow/for_each_swapped_error.cy");
    run.case("syntax/func_return_tuple_error.cy");
    run.case("syntax/return_multiple_error.cy");
    run.case("core/slice_bound_option_error.cy");
    run.case("core/slice_pop_dropped_error.cy");
    run.case("core/index_option_error.cy");
    run.case("core/set_index_value_error.cy");
    run.case("core/set_index_value_option_error.cy");
    run.case("core/op_assign_method_value_error.cy");
}

fn test_vars(run: *Runner) void {
    run.case("vars/const.cy");
    run.case("vars/const_shadowed_by_local.cy");
    run.case("vars/const_shadowed_by_local_ct_param_error.cy");
    run.case("vars/const_shadowed_by_local_const_error.cy");
    run.case("vars/const_shadowed_by_local_array_len_error.cy");
    run.case("vars/const_init_rtval_error.cy");
    run.case("vars/const_init_ctval_error.cy");
    run.case("vars/const_type_type_error.cy");
    run.case("vars/const_type_type_ns_error.cy");
    run.case("vars/const_type_type_local_error.cy");
    run.case("vars/const_typed_before_type.cy");
    run.case("vars/const_typed_self_cycle_error.cy");
    run.case("vars/const_write_error.cy");
    run.case("vars/const_struct_str.cy");
    run.case("vars/const_slice_error.cy");
    run.case("vars/const_slice_typed_error.cy");
    run.case("vars/const_part_write_error.cy");
    run.case("vars/const_ex_borrow_method_error.cy");
    run.case("vars/const_ex_borrow_arg_error.cy");
    run.case("vars/const_ex_borrow_part_error.cy");
    run.case("vars/const_ex_borrow_elem_error.cy");
    run.case("vars/const_ex_borrow_group_error.cy");
    run.case("vars/const_number_conv.cy");
    run.case("vars/const_float_to_int_error.cy");
    run.case("vars/local_assign_error.cy");
    run.case("vars/local_assign.cy");
    run.case("vars/local_attr_error.cy");
    run.case("vars/local_dup_error.cy");
    run.case("vars/local_init.cy");
    run.case("vars/local_shadow.cy");
    run.case("vars/local_no_shadow_for_capture.cy");
    run.case("vars/op_assign.cy");
    run.case("vars/op_assign_deref.cy");
    run.case("vars/op_assign_ref_error.cy");
    run.case("vars/ref_slice_append_error.cy");
    run.case("vars/ref_slice_insert_error.cy");
    run.case("vars/op_assign_ref_int_error.cy");
    run.case("vars/ref_operand_error.cy");
    run.case("vars/ref_unary_operand_error.cy");
    run.case("vars/ref_unary_not_error.cy");
    run.case("vars/read_undeclared_error.cy");
    run.case("vars/read_undeclared_diff_scope_error.cy");
    run.case("vars/read_outside_if_var_error.cy");
    run.case("vars/read_outside_for_iter_error.cy");
    run.case("vars/read_outside_for_var_error.cy");
    run.case("vars/set_undeclared_error.cy");
    run.case("vars/global_assign.cy");
    run.case("vars/global_init.cy");
    run.case("vars/global_empty.cy");
    if (!is_wasm) {
        run.case("vars/global_init_call.cy");
    }
    run.case("vars/global_init_call_error.cy");
    run.case("vars/global_init_call_self_error.cy");
    run.case("vars/global_init_call_lambda_error.cy");
    run.case("vars/global_init_call_trait_error.cy");
    run.case("vars/global_init_call_deinit_error.cy");
    run.case("vars/global_init_capture_error.cy");
    run.case("vars/global_init_ref_error.cy");
    run.case("vars/global_init_ref_self_error.cy");
    run.case("vars/global_init_type_error.cy");
    run.case("vars/assign_undeclared_hint_error.cy");
}

fn test_control_flow(run: *Runner) void {
    run.case("control_flow/for_iter.cy");
    run.case("control_flow/for_iter_cursor.cy");
    run.case("control_flow/for_iter_unsupported_error.cy");
    run.case("control_flow/for_iter_borrow_unsupported_error.cy");
    run.case("control_flow/for_iter_ex_borrow.cy");
    run.case("control_flow/for_iter_ex_borrow_call_error.cy");
    run.case("control_flow/for_iter_ex_borrow_push_error.cy");
    run.case("control_flow/for_iter_copy_field_error.cy");
    run.case("control_flow/for_iter_copy_vector_error.cy");
    run.case("control_flow/for_iter_copy_list_field_error.cy");
    run.case("control_flow/for_iter_ex_borrow_shrink_error.cy");
    run.case("control_flow/for_iter_ex_borrow_global_error.cy");
    run.case("control_flow/for_iter_ex_borrow_map_error.cy");
    run.case("control_flow/for_iter_borrowed_iterable.cy");
    run.case("control_flow/for_iter_else.cy");
    run.case("control_flow/multi_assign.cy");
    run.case("control_flow/multi_assign_locals.cy");
    run.case("control_flow/multi_assign_const.cy");
    run.case("control_flow/multi_assign_ex_borrow_error.cy");
    run.case("control_flow/multi_assign_count_error.cy");
    run.case("control_flow/multi_assign_op_error.cy");
    run.case("control_flow/multi_decl_name_error.cy");
    run.case("control_flow/multi_assign_moved_error.cy");
    run.case("control_flow/else_jump.cy");
    run.case("control_flow/else_return_bare.cy");
    run.case("control_flow/one_line_body_comma.cy");
    run.case("control_flow/one_line_body_comma_assign_error.cy");
    run.case("control_flow/for_iter_else_missing_error.cy");
    run.case("control_flow/for_iter_else_not_failing_error.cy");
    run.case("control_flow/for_iter_else_continue_error.cy");
    run.case("control_flow/for_iter_index_borrow_error.cy");
    run.case("meta/infer_param_dependent.cy");
    run.case("meta/infer_param_dependent_ct_error.cy");
    run.case("meta/infer_param_dependent_error.cy");
    run.case("meta/infer_param_dependent_mismatch_error.cy");
    run.case("meta/infer_param_dup_error.cy");
    run.case("meta/infer_param_func_body_error.cy");
    run.case("meta/infer_param_func_type.cy");
    run.case("meta/infer_param_func_type_alias.cy");
    run.case("meta/infer_param_func_type_alias_error.cy");
    run.case("meta/infer_param_func_type_arity_error.cy");
    run.case("meta/infer_param_func_type_closure_error.cy");
    run.case("meta/infer_param_alias_closure_error.cy");
    run.case("meta/infer_param_func_pinned_closure_error.cy");
    run.case("meta/infer_param_func_type_explicit_lambda_error.cy");
    run.case("meta/infer_param_func_type_later_arg_error.cy");
    run.case("meta/infer_param_func_type_mismatch_error.cy");
    run.case("meta/infer_param_func_type_value_error.cy");
    run.case("meta/infer_param_lambda.cy");
    run.case("meta/infer_param_lambda_alias_value.cy");
    run.case("meta/infer_param_lambda_alias_value_expr_error.cy");
    run.case("meta/infer_param_lambda_expr_error.cy");
    run.case("meta/infer_param_func_type_expr_error.cy");
    run.case("meta/infer_param_lambda_alias_value_param_error.cy");
    run.case("meta/infer_param_lambda_arity_error.cy");
    run.case("meta/infer_param_lambda_bang.cy");
    run.case("meta/infer_param_lambda_body_error.cy");
    run.case("meta/infer_param_lambda_no_func_error.cy");
    run.case("meta/infer_param_lambda_param_error.cy");
    run.case("meta/infer_param_lambda_reuse_error.cy");
    run.case("meta/infer_param_lambda_template_ret.cy");
    run.case("meta/infer_param_method.cy");
    run.case("meta/infer_param_overload.cy");
    run.case("meta/infer_param_overload_lambda.cy");
    run.case("meta/infer_param_overload_lambda_bang.cy");
    run.case("meta/infer_param_overload_lambda_bang_error.cy");
    run.case("meta/infer_param_overload_lambda_block.cy");
    run.case("meta/infer_param_overload_lambda_block_body_error.cy");
    run.case("meta/infer_param_overload_lambda_block_error.cy");
    run.case("meta/infer_param_overload_lambda_block_missing_return_error.cy");
    run.case("meta/infer_param_overload_lambda_body_error.cy");
    run.case("meta/infer_param_overload_lambda_branch.cy");
    run.case("meta/infer_param_overload_lambda_branch_body_error.cy");
    run.case("meta/infer_param_overload_lambda_branch_error.cy");
    run.case("meta/infer_param_overload_lambda_capture.cy");
    run.case("meta/infer_param_overload_lambda_capture_missing_return_error.cy");
    run.case("meta/infer_param_overload_lambda_error.cy");
    run.case("meta/infer_param_overload_lambda_switch.cy");
    run.case("meta/infer_param_overload_lambda_switch_error.cy");
    run.case("meta/infer_param_overload_lambda_template.cy");
    run.case("meta/infer_param_overload_lambda_template_body_error.cy");
    run.case("meta/infer_param_overload_lambda_template_error.cy");
    run.case("meta/infer_param_overload_closure.cy");
    run.case("meta/infer_param_overload_closure_error.cy");
    run.case("meta/infer_param_overload_template.cy");
    run.case("meta/infer_param_overload_form.cy");
    run.case("meta/infer_param_overload_form_error.cy");
    run.case("meta/infer_param_overload_template_arg_error.cy");
    run.case("meta/infer_param_overload_template_form_body_error.cy");
    run.case("meta/infer_param_overload_template_form_error.cy");
    run.case("meta/infer_param_overload_template_form_func_error.cy");
    run.case("meta/infer_param_outside_func_error.cy");
    run.case("meta/infer_param_result_type.cy");
    run.case("meta/infer_param_result_type_error.cy");
    run.case("meta/infer_param_return_type_error.cy");
    run.case("meta/infer_param_template_body_error.cy");
    run.case("meta/infer_param_template_body_new_error.cy");
    run.case("meta/infer_param_type_arg_error.cy");
    run.case("meta/type_size_str_arg_error.cy");
    run.case("meta/type_size_trait_error.cy");
    run.case("functions/template_func_value_error.cy");
    run.case("functions/builtin_func_value_error.cy");
    run.case("functions/func_sym_lift_error.cy");
    run.case("functions/func_sym_addr_error.cy");
    run.case("functions/func_template_infer_error.cy");
    run.case("syntax/func_parent_no_name_error.cy");
    run.case("syntax/global_parent_no_name_error.cy");
    run.case("syntax/if_expr_no_paren_error.cy");
    run.case("types/trait_option_child_error.cy");
    run.case("types/funcsym_vector_elem_error.cy");
    run.case("types/trait_field_error.cy");
    run.case("concurrency/generator_copy_error.cy");
    run.case("types/trait_func_type_arg_error.cy");
    run.case("types/dyn_value_param_error.cy");
    run.case("types/dyn_value_return_error.cy");
    run.case("types/dyn_value_method_param_error.cy");
    run.case("types/dyn_value_lambda_param_error.cy");
    run.case("types/dyn_value_local_error.cy");
    run.case("types/dyn_value_global_error.cy");
    run.case("types/dyn_value_fn_type_error.cy");
    run.case("types/any_value_param_error.cy");
    run.case("types/any_value_return_error.cy");
    run.case("types/any_value_field_error.cy");
    run.case("types/any_value_template_arg_error.cy");
    run.case("types/trait_value_return_error.cy");
    run.case("types/trait_value_local_error.cy");
    run.case("types/trait_value_deref_error.cy");
    run.case("types/trait_ex_borrow_error.cy");
    run.case("types/dyn_value_ptr_index_error.cy");
    run.case("types/trait_value_deref_assign_error.cy");
    run.case("types/generator_type_arg_error.cy");
    run.case("types/func_type_arg_error.cy");
    run.case("types/opaque_func_type_arg_error.cy");
    run.case("types/any_value_set_error.cy");
    run.case("types/unsized_type_args.cy");
    run.case("types/receiver_dyn_error.cy");
    run.case("types/receiver_instance_error.cy");
    run.case("types/receiver_slice_error.cy");
    run.case("types/receiver_ptr.cy");
    run.case("types/receiver_ptr_index_error.cy");
    run.case("types/func_type_infer_error.cy");
    run.case("types/func_template_specialize_trace_error.cy");
    run.case("types/type_template_specialize_trace_error.cy");
    run.case("meta/type_info_trait.cy");
    run.case("meta/type_info_in_decl.cy");
    run.case("meta/ct_switch_top_level_error.cy");
    run.case("control_flow/for_iter_borrow_mutate_error.cy");
    run.case("control_flow/for_range.cy");
    run.case("control_flow/for_range_step.cy");
    run.case("control_flow/if_expr.cy");
    run.case("control_flow/none_default.cy");
    run.case("control_flow/if_expr_error.cy");
    run.case("control_flow/if_expr_never.cy");
    run.case("control_flow/none_default_target_error.cy");
    run.case("control_flow/if_stmt.cy");
    run.case("control_flow/if_unwrap.cy");
    run.case("control_flow/return.cy");
    run.case("control_flow/return_no_value.cy");
    run.case("control_flow/return_no_value_error.cy");
    run.case("control_flow/return_no_value_option_error.cy");
    run.case("control_flow/return_no_value_result_error.cy");
    run.case("control_flow/return_no_value_infer_ret_lambda_error.cy");
    run.case("control_flow/return_no_value_trait_default_error.cy");
    run.case("control_flow/switch.cy");
    run.case("control_flow/switch_fallthrough_last_error.cy");
    run.case("control_flow/switch_fallthrough_else_error.cy");
    run.case("control_flow/switch_error.cy");
    run.case("control_flow/switch_expr_lambda.cy");
    run.case("control_flow/switch_expr_jump.cy");
    run.case("control_flow/switch_expr_block_error.cy");
    run.case("control_flow/switch_capture_non_choice_error.cy");
    run.case("control_flow/switch_choice_else_error.cy");
    run.case("control_flow/switch_choice_dup_case_error.cy");
    run.case("control_flow/switch_choice_many_cases.cy");
    run.case("control_flow/switch_choice_capture_types_error.cy");
    run.case("control_flow/switch_choice_fall_capture_error.cy");
    run.case("control_flow/switch_choice_unhandled_error.cy");
    run.case("control_flow/switch_many_cases.cy");
    run.case("control_flow/try_error.cy");
    run.case("control_flow/try.cy");
    run.case("control_flow/try_block.cy");
    run.case("control_flow/try_block_else_error.cy");
    run.case("control_flow/try_block_capture_error.cy");
    run.case("control_flow/try_panic.cy");
    run.case("control_flow/unreachable.cy");
    // Disabled: statements after an unreachable statement are allowed (sema_stmt.zig `semaStmt`).
    // run.case("control_flow/unreachable_error.cy");
    run.case("control_flow/while_cond.cy");
    run.case("control_flow/while_inf.cy");
    run.case("control_flow/while_unwrap.cy");
    run.case("control_flow/else_default_prec_error.cy");
    run.case("control_flow/else_if_error.cy");
    run.case("control_flow/result_unhandled_error.cy");
    run.case("control_flow/unwrap_not_result_error.cy");
    run.case("control_flow/unwrap_option_with_bang_error.cy");
    run.case("control_flow/bang_in_infer_ret_lambda.cy");
    run.case("control_flow/bang_in_if_expr.cy");
    run.case("control_flow/return_in_infer_ret_lambda.cy");
    run.case("control_flow/bang_in_non_result_func_error.cy");
    run.case("control_flow/bang_in_non_result_lambda_error.cy");
    run.case("control_flow/return_in_infer_ret_lambda_error.cy");
    run.case("control_flow/else_not_option_error.cy");
    run.case("control_flow/else_block_not_option_error.cy");
    run.case("types/none_compare_not_option_error.cy");
    run.case("types/option_chain_not_option_error.cy");
    run.case("types/option_chain_result_error.cy");
    run.case("types/compare_str_int_error.cy");
    run.case("types/str_plus_int_error.cy");
    run.case("types/str_lit_plus_int_error.cy");
    run.case("types/type_prefix_bang_callee.cy");
    run.case("types/type_prefix_bang_callee_arg_error.cy");
    run.case("types/option_type_record_init_error.cy");
    // Error set types (docs/decisions/project_error_sets.md).
    run.case("types/error_set.cy");
    run.case("types/error_set_compare_left_error.cy");
    run.case("types/error_set_compare_typo_error.cy");
    run.case("types/error_set_duplicate_error.cy");
    run.case("types/error_set_redeclare_error.cy");
    run.case("types/trait_compare_op.cy");
    run.case("types/error_set_empty_error.cy");
    run.case("types/error_set_fn_type_error.cy");
    run.case("types/error_set_fn_param_error.cy");
    run.case("types/error_set_variance.cy");
    run.case("types/error_set_int_parse_typo_error.cy");
    run.case("types/error_set_member_error.cy");
    run.case("types/error_set_main_panic.cy");
    run.case("types/error_set_switch_other_set_error.cy");
    run.case("types/error_set_switch_const_error.cy");
    run.case("types/error_set_switch_int_error.cy");
    run.case("types/error_set_switch_symbol_error.cy");
    run.case("types/enum_switch_other_enum_error.cy");
    run.case("types/error_set_compare_left_field_error.cy");
    run.case("types/error_set_result_err_type_error.cy");
    run.case("types/error_set_template_error.cy");
    run.case("types/error_set_shadow_core_error.cy");
    run.case("types/error_set_unwrap_parse.cy");
    run.case("types/error_set_payload_set.cy");
    run.case("types/error_set_payload_set_error.cy");
    run.case("types/error_set_infer_type_arg.cy");
    run.case("types/error_set_infer_type_arg_error.cy");
    run.case("types/error_set_infer_param.cy");
    run.case("types/error_set_infer_placeholder_error.cy");
    run.case("types/error_set_unwrap_type_arg_error.cy");
    run.case("control_flow/if_expr_else_if_result.cy");
    run.case("types/error_set_not_set_error.cy");
    run.case("types/error_set_payload_error.cy");
    run.case("types/error_set_propagate_error.cy");
    run.case("types/error_set_propagate_open_error.cy");
    run.case("types/error_set_result_open_error.cy");
    run.case("types/error_set_return_name_error.cy");
    run.case("types/error_set_return_open_error.cy");
    run.case("types/error_set_subset_error.cy");
    run.case("types/error_set_switch_case_error.cy");
    run.case("types/error_set_switch_else_error.cy");
    run.case("types/error_set_switch_missing_error.cy");
    run.case("types/choice_brace_init_error.cy");
    run.case("types/dot_brace_error.cy");
    run.case("types/error_set_trait_error.cy");
    run.case("types/error_set_try_capture_error.cy");
    run.case("types/error_set_union_open_error.cy");
    run.case("types/error_set_union_operand_error.cy");
    run.case("types/error_set_union_parens_alias_error.cy");
    run.case("types/error_set_union_parens_error.cy");
    run.case("types/error_set_value_open_error.cy");
    run.case("types/error_set_dot_lit.cy");
    run.case("types/error_set_dot_lit_typo_error.cy");
    run.case("types/error_set_dot_lit_open_error.cy");
    run.case("types/error_set_dot_lit_ambiguous_error.cy");
    run.case("types/error_set_dot_lit_result_error.cy");
    run.case("types/literal_large.cy");
    run.case("types/literal_large_nocopy_error.cy");
    run.case("types/literal_large_span_local_error.cy");
    run.case("types/choice_too_many_cases_error.cy");
}

// TODO: This could be split into compiler only tests and backend tests.
//       Compiler tests would only need to be run once.
//       Right now we just run everything again since it's not that much.
test "Tests." {
    var run = Runner{ .cases = .empty };
    defer run.cases.deinit(t.alloc);

    test_syntax(&run);
    test_functions(&run);
    test_memory(&run);
    test_types(&run);
    test_modules(&run);
    test_meta(&run);
    test_concurrency(&run);
    test_core(&run);
    test_vars(&run);
    test_control_flow(&run);

    run.case("../tokenizer.cy");

    const shard = testShard();
    const env_filter = testCaseFilter();
    defer if (env_filter) |filter| t.alloc.free(filter);
    const case_filter = env_filter orelse caseFilter;
    var numPassed: u32 = 0;
    var skipped: u32 = 0;
    var num_cases: u32 = 0;
    defer std.debug.print("Tests passed: {}/{}, skipped: {} (shard {}/{})\n", .{numPassed, num_cases, skipped, shard.index + 1, shard.count});
    for (run.cases.items, 0..) |run_case, case_idx| {
        if (case_idx % shard.count != shard.index) continue;
        if (case_filter) |filter| {
            if (std.mem.find(u8, run_case.config.uri, filter) == null) {
                continue;
            }
        }
        // A filter that selects no case leaves 0 of 0 passed, which is not a failure.
        num_cases += 1;
        std.debug.print("test: {s}\n", .{run_case.config.uri});

        if (run_case.skip) {
            skipped += 1;
            continue;
        }

        errdefer std.debug.print("failed test: {s}\n", .{run_case.config.uri});
        case2(run_case.config) catch |err| {
            std.debug.print("Failed: {}\n", .{err});
            if (failFast) {
                return err;
            } else {
                continue;
            }
        };
        numPassed += 1;
    }
    if (numPassed < num_cases) {
        return error.Failed;
    }
}

test "Compile." {
    if (!inFirstShard()) return;
    // A filter that names this test ("Compile") compiles every example. Any other filter compiles the paths that
    // contain it.
    const filter = testCaseFilter();
    defer if (filter) |f| t.alloc.free(f);
    compile_filter = if (filter) |f| (if (std.mem.find(u8, "test.Compile.", f) != null) null else f) else null;
    defer compile_filter = null;
    // examples.
    // try compileCase(.{}, "../examples/fiber.cy");
    try compileCase("../examples/fizzbuzz.cy");
    try compileCase("../examples/hello.cy");
    if (!is_wasm) {
        try compileCase("../examples/ffi.cy");
        try compileCase("../examples/commands.cy");
        try compileCase("../examples/stream_lines.cy");
        try compileCase("../examples/build_log.cy");
        try compileCase("../examples/background_job.cy");
        try compileCase("../examples/parallel_jobs.cy");
    }
    try compileCase("../examples/account.cy");
    try compileCase("../examples/calculator.cy");
    try compileCase("../examples/fibonacci.cy");
    try compileCase("../examples/pi_digits.cy");
    try compileCase("../examples/e_digits.cy");
    try compileCase("../examples/fibonacci_sequence.cy");
    try compileCase("../examples/prime_factors.cy");
    try compileCase("../examples/next_prime.cy");
    try compileCase("../examples/tile_cost.cy");
    try compileCase("../examples/mortgage.cy");
    try compileCase("../examples/change.cy");
    try compileCase("../examples/binary.cy");
    try compileCase("../examples/units.cy");
    try compileCase("../examples/alarm.cy");
    try compileCase("../examples/distance.cy");
    try compileCase("../examples/card_check.cy");
    try compileCase("../examples/tax.cy");
    try compileCase("../examples/factorial.cy");
    try compileCase("../examples/complex.cy");
    try compileCase("../examples/happy.cy");
    try compileCase("../examples/number_names.cy");
    try compileCase("../examples/coin_flip.cy");
    try compileCase("../examples/limit.cy");
    try compileCase("../examples/fast_pow.cy");
    try compileCase("../examples/collatz.cy");
    try compileCase("../examples/sieve.cy");
    try compileCase("../examples/closest_pair.cy");
    try compileCase("../examples/sorting.cy");
    try compileCase("../examples/inverted_index.cy");
    try compileCase("../examples/connected.cy");
    try compileCase("../examples/shortest_path.cy");
    try compileCase("../examples/spanning_tree.cy");
    try compileCase("../examples/euler_path.cy");
    try compileCase("../examples/reverse.cy");
    try compileCase("../examples/pig_latin.cy");
    try compileCase("../examples/vowels.cy");
    try compileCase("../examples/palindrome.cy");
    try compileCase("../examples/word_count.cy");
    try compileCase("../examples/ciphers.cy");
    try compileCase("../examples/regex_query.cy");
    try compileCase("../examples/shapes.cy");
    try compileCase("../examples/vending_machine.cy");
    try compileCase("../examples/matrix.cy");
    try compileCase("../examples/family_tree.cy");
    try compileCase("../examples/library.cy");
    try compileCase("../examples/linked_list.cy");
    try compileCase("../examples/binary_tree.cy");
    try compileCase("../examples/trie.cy");
    try compileCase("../examples/lru_cache.cy");
    try compileCase("../examples/ring_buffer.cy");
    try compileCase("../examples/copy_tree.cy");
    try compileCase("../examples/bulk_rename.cy");
    try compileCase("../examples/dup_finder.cy");
    try compileCase("../examples/tree_size.cy");
    try compileCase("../examples/whois.cy");
    try compileCase("../examples/port_scanner.cy");
    try compileCase("../examples/site_checker.cy");
    try compileCase("../examples/sensor_gateway.cy");
    try compileCase("../examples/api_cache.cy");
    try compileCase("../examples/tasks_api.cy");
    try compileCase("../examples/ip_country.cy");
    try compileCase("../examples/monads.cy");
    try compileCase("../examples/parser_monad.cy");
    try compileCase("../examples/typed_errors.cy");
    try compileCase("../examples/table_convert.cy");
    try compileCase("../examples/log_stats.cy");
    try compileCase("../examples/table_join.cy");
    try compileCase("../examples/text_diff.cy");
    try compileCase("../examples/json_query.cy");
    try compileCase("../examples/csv_check.cy");
    try compileCase("../examples/col_stats.cy");
    // The domain versions. `task test:examples` compares what they do with the originals.
    try compileCase("../examples/data/col_stats.cy");
    try compileCase("../examples/data/csv_check.cy");
    try compileCase("../examples/data/domain_test.cy");
    try compileCase("../examples/data/log_stats.cy");
    try compileCase("../examples/data/table_convert.cy");
    try compileCase("../examples/data/table_join.cy");
    try compileCase("../examples/files/bulk_rename.cy");
    try compileCase("../examples/files/copy_tree.cy");
    try compileCase("../examples/files/domain_test.cy");
    try compileCase("../examples/files/dup_finder.cy");
    try compileCase("../examples/measure/alarm.cy");
    try compileCase("../examples/measure/distance.cy");
    try compileCase("../examples/measure/domain_test.cy");
    try compileCase("../examples/measure/units.cy");
    try compileCase("../examples/money/account.cy");
    try compileCase("../examples/money/card_check.cy");
    try compileCase("../examples/money/change.cy");
    try compileCase("../examples/money/domain_test.cy");
    try compileCase("../examples/money/mortgage.cy");
    try compileCase("../examples/money/tax.cy");
    try compileCase("../examples/money/vending_machine.cy");
    try compileCase("../examples/network/domain_test.cy");
    try compileCase("../examples/network/ip_country.cy");
    try compileCase("../examples/network/port_scanner.cy");
    try compileCase("../examples/network/site_checker.cy");
    try compileCase("../examples/network/whois.cy");
    try compileCase("../examples/records/domain_test.cy");
    try compileCase("../examples/records/family_tree.cy");
    try compileCase("../examples/records/library.cy");

    // tools.
    try compileCase("tools/bench.cy");
    try compileCase("tools/bench_compare.cy");
    if (!is_wasm) {
        // TODO: Temporary skipping these tests because they involve ffi binding. However, compilation shouldn't involve any binding.
        try compileCase("tools/clang_bs.cy");
        try compileCase("tools/llvm.cy");
        try compileCase("tools/md4c.cy");
        try compileCase("tools/cbindgen.cy");
        try compileCase("../docs/gen-docs.cy");
    }

    // benchmarks.
    try compileCase("test/bench/alloc/alloc.cy");
    try compileCase("test/bench/branch/collatz.cy");
    try compileCase("test/bench/call/closure.cy");
    try compileCase("test/bench/fib/fib.cy");
    try compileCase("test/bench/fiber/fiber.cy");
    try compileCase("test/bench/file/filter.cy");
    try compileCase("test/bench/float/nbody.cy");
    try compileCase("test/bench/for/for.cy");
    try compileCase("test/bench/heap/heap.cy");
    try compileCase("test/bench/http_server/fiber.cy");
    try compileCase("test/bench/http_server/fiber_spawn.cy");
    try compileCase("test/bench/http_server/thread.cy");
    try compileCase("test/bench/json/roundtrip.cy");
    try compileCase("test/bench/map/count.cy");
    try compileCase("test/bench/regex/log.cy");
    try compileCase("test/bench/sort/records.cy");
    try compileCase("test/bench/string/append.cy");
    try compileCase("test/bench/string/build.cy");
    try compileCase("test/bench/string/index.cy");
    try compileCase("test/bench/string/index_rare.cy");
    try compileCase("test/bench/struct/particles.cy");
    try compileCase("test/bench/text/lines.cy");
    try compileCase("test/bench/trait/shapes.cy");
}

/// The path filter of "Compile.", `null` for every path.
var compile_filter: ?[]const u8 = null;

fn compileCase(path: []const u8) !void {
    if (compile_filter) |filter| {
        if (std.mem.find(u8, path, filter) == null) return;
    }
    std.debug.print("test: {s}\n", .{path});
    const fpath = try std.mem.concat(t.alloc, u8, &.{ "src/", path });
    defer t.alloc.free(fpath);
    try compile(.{ .uri = fpath, .silent = false }, null);
}

test "FFI." {
    if (is_wasm or !test_config.ffi or builtin.target.abi == .msvc or !inFirstShard()) {
        return;
    }

    // TODO: Test callback failure and verify stack trace.
    // Currently, the VM aborts when encountering a callback error.
    // A config could be added to make the initial FFI call detect an error and throw a panic instead.

    try case("ffi/ffi.cy");
    try case("ffi/extern_body_entry_error.cy");
    // Binds libc functions of the host executable by name (`#c.bind_lib(none)`), like `modules/libc.cy`.
    if (builtin.target.os.tag != .windows) {
        try case("ffi/session.cy");
        try case("ffi/variadic.cy");
    }
}

test "windows new lines" {
    if (!inFirstShard()) return;
    try eval(.{ .silent = true }, "a = 123\r\nb = 234\r\nc =",
    struct { fn func(run: *VMrunner, res: EvalResult) !void {
        try run.expectErrorReport(res, c.ErrorCompile,
            \\ParseError: Expected a value to assign.
            \\
            \\@MainPath():3:4:
            \\c =
            \\   ^
            \\
        );
    }}.func);
}

test "typed declaration error at the end of the source" {
    if (!inFirstShard()) return;
    // No new line follows the last token.
    try eval(.{ .silent = true }, "x: int = 5",
    struct { fn func(run: *VMrunner, res: EvalResult) !void {
        try run.expectErrorReport(res, c.ErrorCompile,
            \\ParseError: To declare a typed variable, write `var x int = 5` or `x := int(5)`.
            \\
            \\@MainPath():1:1:
            \\x: int = 5
            \\^
            \\
        );
    }}.func);
    try eval(.{ .silent = true }, "x: int =",
    struct { fn func(run: *VMrunner, res: EvalResult) !void {
        try run.expectErrorReport(res, c.ErrorCompile,
            \\ParseError: To declare a typed variable, write `var x int = value`.
            \\
            \\@MainPath():1:1:
            \\x: int =
            \\^
            \\
        );
    }}.func);
}

// test "Function named parameters call." {
//     const run = VMrunner.create();
//     defer run.destroy();

//     var val = try run.eval(
//         \\func foo(a, b):
//         \\  return a - b
//         \\foo(a: 3, b: 1)
//     );
//     try t.eq(val.asF64toI32(), 2);
//     run.deinitValue(val);

//     val = try run.eval(
//         \\func foo(a, b):
//         \\  return a - b
//         \\foo(a: 1, b: 3)
//     );
//     try t.eq(val.asF64toI32(), -2);
//     run.deinitValue(val);

//     // New line as arg separation.
//     val = try run.eval(
//         \\func foo(a, b):
//         \\  return a - b
//         \\foo(
//         \\  a: 3
//         \\  b: 1
//         \\)
//     );
//     try t.eq(val.asF64toI32(), 2);
//     run.deinitValue(val);
// }

// test "@name" {
//     const run = VMrunner.create();
//     defer run.destroy();

//     const parse_res = try run.parse(
//         \\@name foo
//     );
//     try t.eqStr(parse_res.name, "foo");

//     if (build_options.cyEngine == .qjs) {
//         // Compile step skips the statement.
//         const compile_res = try run.compile(
//             \\@name foo
//         );
//         try t.eqStr(compile_res.output, "(function () {});");
//     }
// }

fn case(path: []const u8) !void {
    try case2(Config.init(path));
}

fn seekCommentEnd(str: []const u8, start: usize) usize {
    var idx = start;
    while (true) {
        if (str[idx..].len >= 3 and str[idx] == '\n' and str[idx+1] == '-' and str[idx+2] == '-') {
            idx += 1;
            if (std.mem.findScalarPos(u8, str, idx, '\n')) |nl| {
                idx = nl;
            } else {
                idx = str.len;
            }
        } else {
            break;
        }
    }
    return idx;
}

fn case2(config: Config) !void {
    var contents: []const u8 = undefined;
    var final_path: []const u8 = undefined;
    if (config.chdir) |chdir| {
        const path = try t.alloc.print("{s}/{s}", .{chdir, config.uri});
        defer t.alloc.free(path);
        contents = try std.Io.Dir.cwd().readFileAlloc(stdx.io(), path, t.alloc, .limited(1e9));
        final_path = try t.alloc.dupe(u8, config.uri);
    } else {
        final_path = try std.mem.concat(t.alloc, u8, &.{"src/test/", config.uri});
        contents = try std.Io.Dir.cwd().readFileAlloc(stdx.io(), final_path, t.alloc, .limited(1e9));
    }
    defer t.alloc.free(final_path);
    defer t.alloc.free(contents);

    var idx = std.mem.find(u8, contents, "cytest:") orelse {
        return error.MissingTestDefinition;
    };

    var rest = contents[idx+7..];
    idx = std.mem.findScalar(u8, rest, '\n') orelse rest.len;
    const test_t = std.mem.trim(u8, rest[0..idx], " ");

    if (std.mem.eql(u8, test_t, "error")) {
        const start = idx+1;
        const end = seekCommentEnd(rest, idx);
        const exp = rest[start..end];

        // Strip the `--` that starts each line. A `--` inside a line is part of the message.
        var buf: [4096]u8 = undefined;
        var len: usize = 0;
        var lines = std.mem.splitScalar(u8, exp, '\n');
        var first = true;
        while (lines.next()) |line| {
            if (!first) {
                buf[len] = '\n';
                len += 1;
            }
            first = false;
            const body = if (std.mem.startsWith(u8, line, "--")) line[2..] else line;
            @memcpy(buf[len..len+body.len], body);
            len += body.len;
        }

        const Context = struct {
            exp: []const u8,
        };
        var ctx = Context{ .exp = buf[0..len]};
        var fconfig: Config = config;
        fconfig.uri = final_path;
        fconfig.silent = true;
        fconfig.ctx = &ctx;
        try eval(fconfig, null
        , struct { fn func(run: *VMrunner, res: EvalResult) !void {
            const ctx_: *Context = @ptrCast(@alignCast(run.ctx));
            try run.expectErrorReport2(res, ctx_.exp, false);
        }}.func);
    } else if (std.mem.eql(u8, test_t, "panic")) {
        const start = idx;
        var buf: [4096]u8 = undefined;
        const len = std.mem.replacementSize(u8, rest[start..], "\n--", "\n");
        if (len > buf.len) return error.ExpectedPanicTooLong;
        _ = std.mem.replace(u8, rest[start..], "\n--", "\n", &buf);
        const cur = buf[0..len];
        _ = cur;

        const trace_idx = std.mem.find(u8, buf[0..len], "[trace]") orelse {
            return error.MissingExpectedTrace;
        };
        const starts_with = buf[1..trace_idx];
        const ends_with = buf[trace_idx+8..len];
        const Context2 = struct {
            exp_start: []const u8,
            exp_end: []const u8,
        };
        var ctx = Context2{ .exp_start = starts_with, .exp_end = ends_with };
        var fconfig: Config = config;
        fconfig.uri = final_path;
        fconfig.ctx = &ctx;
        try eval(fconfig, null
        , struct { fn func(run: *VMrunner, res: EvalResult) !void {
            const ctx_: *Context2 = @ptrCast(@alignCast(run.ctx));
            try run.expectErrorReport3(res, ctx_.exp_start, ctx_.exp_end);
        }}.func);
    } else if (std.mem.eql(u8, test_t, "pass")) {
        var fconfig: Config = config;
        fconfig.silent = false;
        fconfig.uri = final_path;
        try evalPass(fconfig, null);
    } else {
        return error.UnsupportedTestType;
    }
}
