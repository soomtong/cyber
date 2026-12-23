-- A type that no value has (`Any`, a trait, `Dyn[T]`) as an argument of a core template is refused where the type is
-- written, also when nothing calls the function or makes the value (N-132).

use cy
use test

fn run(src str) -> str:
    vm := cy.VM()
    res := vm.eval('eval', """
type Shape trait:
    fn area() -> int
type Sq:
    with Shape
    w int
fn (&Sq) area() -> int:
    return self.w
type Box[T Any]:
    v ^T

""" + src, {persist_main=true})
    if res.code == cy.Success:
        return 'ok'
    summary := vm.compile_error_summary()
    end := summary.index('\n') ?else summary.len()
    return summary[0..end]

fn param(type_s str) -> str:
    return run('fn f(x %{type_s}) -> int:\n    return 3\n')

fn field(type_s str) -> str:
    return run('type Q:\n    m %{type_s}\n')

any_s := 'CompileError: `Any` is not the type of a value. It can not be %. It only constrains a template parameter, such as `[T Any]`.'
trait_s := 'CompileError: The trait `Shape` is not the type of a value. It can not be %. Use a reference `^Dyn[Shape]`'
dyn_s := 'CompileError: The type `Dyn[Shape]` has no size. It can not be held by `%`. Use a reference `^Dyn[Shape]`.'

-- Containers.
for {'[]%', '[&]%', 'Array[%]', 'Map[str, %]', 'Set[%]', 'Heap[%]', 'Future[%]', 'Buffer[%]'} |form|:
    name := form.replace('%', 'Any')
    test.eq(any_s.replace('%', 'held by `%{name}`'), param(name))
    name = form.replace('%', 'Shape')
    test.eq(trait_s.replace('%', 'held by `%{name}`') + '.', param(name))
    name = form.replace('%', 'Dyn[Shape]')
    test.eq(dyn_s.replace('%', name), param(name))
    test.eq('ok', param(form.replace('%', 'int')))
test.eq(any_s.replace('%', 'held by `Map[str, Any]`'), field('Map[str, Any]'))
test.eq(trait_s.replace('%', 'held by `[]Shape`') + '.', field('Map[str, []Shape]'))
test.eq(any_s.replace('%', 'held by `[]Any`'), field('^[]Any'))

-- This used to crash the compiler.
test.eq(trait_s.replace('%', 'held by `[]Shape`') + '.', run('xs := []Shape{Sq{w=1}}'))

-- Pointers. `Dyn[Shape]` is what a trait reference points to.
test.eq(any_s.replace('%', 'the target of a reference'), field('^Any'))
test.eq(any_s.replace('%', 'the target of a borrow'), param('&Any'))
test.eq(any_s.replace('%', 'the element of a pointer'), param('Ptr[Any]'))
test.eq(trait_s.replace('%', 'the target of a reference') + ' or a borrow `&Dyn[Shape]`.', param('^Shape'))
test.eq(trait_s.replace('%', 'the target of a borrow') + ' or a borrow `&Dyn[Shape]`.', param('&Shape'))
test.eq(trait_s.replace('%', 'the target of a reference') + ' or a borrow `&Dyn[Shape]`.', param('Box[Shape]'))
for {'^Dyn[Shape]', '&Dyn[Shape]', 'Ptr[Dyn[Shape]]', '[]^Dyn[Shape]', 'Map[str, ^Dyn[Shape]]', 'Box[Dyn[Shape]]'} |name|:
    test.eq('ok', param(name))

test.eq(any_s.replace('%', 'the target of a borrow'), param('&&Any'))

-- `Self` in a trait is the trait. A method that takes another value of the trait takes a `&Dyn[Shape]`.
for {'&Self', '^Self'} |name|:
    got := run('type Less trait:\n    fn less(o %{name}) -> bool\n')
    test.eq(true, got.starts_with('CompileError: The trait `Less` is not the type of a value.'))
test.eq('CompileError: The trait `Many` is not the type of a value. It can not be held by `[]Many`. Use a reference `^Dyn[Many]`.', run('type Many trait:\n    fn all() -> []Self\n'))

-- A session reports the same input the same way each time, and goes on with the next one.
vm := cy.VM()
_ = vm.eval('eval', 'type Plain trait:\n    fn n() -> int\na := 1', {persist_main=true})
for {'fn g(x []Plain) -> int:\n    return 3', 'fn g(x []Plain) -> int:\n    return 3', 'fn Plain :: mk(x []Plain) -> int:\n    return 3'} |src|:
    test.eq(cy.ErrorCompile, vm.eval('eval', src, {persist_main=true}).code)
    test.eq(true, vm.compile_error_summary().starts_with('CompileError: The trait `Plain` is not the type of a value. It can not be held by `[]Plain`.'))
    test.eq(cy.Success, vm.eval('eval', 'a + 1', {persist_main=true}).code)

--cytest: pass
