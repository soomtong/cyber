-- A template that a failed input could not expand does not fail the next input (N-131).

use cy
use test

fn run(vm &cy.VM, src str) -> str:
    res := vm.eval('eval', src, {persist_main=true})
    if res.code == cy.Success:
        return vm.value_desc(res.val_t, res.value)
    summary := vm.compile_error_summary()
    end := summary.index('\n') ?else summary.len()
    return summary[0..end]

any_param := 'CompileError: `Any` is not the type of a value. It can not be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.'

vm := cy.VM()
_ = run(&vm, 'a := 1')
for 0..3:
    -- `Set[Any]` expands `Map[Any, bool]`, which does not resolve.
    test.eq(any_param, run(&vm, """
fn f(x Set[Any]) -> int:
    return 3
"""))
    test.eq('`int` 2', run(&vm, 'a + 1'))
    test.eq('`int` 3', run(&vm, 'a + 2'))

-- Two failures in a row, then the same templates with types that do resolve.
test.eq(any_param, run(&vm, """
fn f(x Set[Any]) -> int:
    return 3
"""))
test.eq(any_param, run(&vm, """
fn f(x Set[Any]) -> int:
    return 3
"""))
test.eq('`int` 2', run(&vm, """
s := Set[int]{}
s.add(4)
s.add(5)
s.size()
"""))
test.eq('`bool` true', run(&vm, 's.contains(4)'))

-- The input stops at another error, before `Set[Any]` is resolved: its methods do not fail the next input either.
for 0..2:
    test.eq('CompileError: Could not find the symbol `Nope`.', run(&vm, """
fn g(y Set[Any]) -> int:
    return 3
fn h(x Nope) -> int:
    return 1
"""))
    test.eq('`int` 2', run(&vm, 'a + 1'))

--cytest: pass
