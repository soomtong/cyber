-- Nor one through a `&Dyn[T]` of a value of the function (N-160).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
fn f(scope o &H) -> scope [&]str:
    a := H{xs: {'z'.repeat(30)}}
    var d &Dyn[Fst] = &a
    return d.items()
h := mk('a')
print(f(&h.*)[0])

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `o` borrows.
--
--@MainPath():14:5:
--    return d.items()
--    ^~~~~~~~~~~~~~~~
--
