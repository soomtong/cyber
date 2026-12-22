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

vm := cy.VM()
_ = run(&vm, """
type Named trait:
    fn name() -> str
type Bad[T Any]:
    bad T.Missing
type Outer[T Any]:
    with Named
    list []T
    bad  Bad[T]
fn (&Outer[]) name() -> str:
    return self.other()
fn (&Outer[]) other() -> str:
    return 'x'
type K:
    x int
a := 1
""")
missing := 'CompileError: Can not find the symbol `Missing` in `K`.'
for 0..3:
    -- `Outer[K]` expands `Bad[K]`, which does not resolve.
    test.eq(missing, run(&vm, """
fn f(x Outer[K]) -> int:
    return 3
"""))
    test.eq('`int` 2', run(&vm, 'a + 1'))
    test.eq('`int` 3', run(&vm, 'a + 2'))

-- Failures in a row, each with its own error. A template that failed expands with another type.
for 0..2:
    test.eq(missing, run(&vm, """
fn f(x Outer[K]) -> int:
    return 3
"""))
test.eq('`int` 2', run(&vm, """
s := Set[int]{}
s.add(4)
s.add(5)
s.size()
"""))
test.eq('`bool` true', run(&vm, 's.contains(4)'))

-- The input stops at another error, before `Outer[K]` is resolved: its methods do not fail the next input either.
for 0..2:
    test.eq('CompileError: Could not find the symbol `Nope`.', run(&vm, """
fn g(y Outer[K]) -> int:
    return 3
fn h(x Nope) -> int:
    return 1
"""))
    test.eq('`int` 2', run(&vm, 'a + 1'))

--cytest: pass
