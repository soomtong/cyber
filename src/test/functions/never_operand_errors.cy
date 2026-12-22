-- Where a value is needed, an expression of type `never` is reported as such (N-103).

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

fn no_value(op str) -> str:
    return 'CompileError: This operand of `%{op}` has the type `never`, which has no value. Write an expression that does not return as a statement of its own.'

for {'+', '-', '*', '/', '%', '**', '&&', '||', '~', '<<', '==', '!=', '<'} |op|:
    test.eq(no_value(op), run(&vm, "_ = panic('x') %{op} 1"))
for {'+', '-', '*', '/', '%', '**'} |op|:
    test.eq(no_value(op), run(&vm, "_ = 1 %{op} panic('x')"))
    test.eq(no_value(op), run(&vm, "_ = 1.5 %{op} panic('x')"))
test.eq(no_value('-'), run(&vm, "_ = -panic('x')"))
test.eq(no_value('!'), run(&vm, "_ = !panic('x')"))
test.eq(no_value('~'), run(&vm, "_ = ~panic('x')"))
test.eq(no_value('+'), run(&vm, "x := 1\nx += panic('x')"))

test.eq(no_value('+'), run(&vm, "_ = 's' + panic('x')"))
test.eq(no_value('<'), run(&vm, "_ = 's' < panic('x')"))

-- A type that is compared by a call.
test.eq(no_value('=='), run(&vm, "_ = 's' == panic('x')"))
test.eq(no_value('!='), run(&vm, "_ = 's' != panic('x')"))
test.eq(no_value('=='), run(&vm, "var o ?int = 1\n_ = o == panic('x')"))
test.eq(no_value('=='), run(&vm, "fn g() -> !int:\n    return 1\n_ = g() == panic('x')"))

-- Conversions.
for {'float', 'f32', 'int', 'i32', 'byte', 'r64', 'bool', 'str'} |name|:
    test.eq('CompileError: Can not convert `never` to `%{name}`.', run(&vm, "_ = %{name}(panic('x'))"))

test.eq('CompileError: `undef` can not have the type `never`, which has no value.', run(&vm, 'var x never = undef'))

-- A `cunion` in a struct has no `==`.
test.eq('CompileError: `U` has no `==` operator.', run(&vm, """
type U cunion:
    case a int
    case b float
type H:
    u U
h := H{u=U.a(1)}
_ = h == h
"""))

--cytest: pass
