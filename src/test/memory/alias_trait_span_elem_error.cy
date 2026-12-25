-- An element of the span that a method of a trait object returns borrows the object, which can not be checked: it
-- can not be kept in a local (N-43).
type Fst trait:
    fn items() -> scope [&]str

type H3:
    with Fst
    xs []str

fn (scope &H3) items() -> scope [&]str:
    return self.xs.span()

fn viadyn(d ^Dyn[Fst], h2 ^H3):
    print(d.items()[0])
    r := &d.items()[0]
    h2.xs = {'zz'}
    print(r.*)

h := ^H3{xs: {'a'.repeat(30)}}
viadyn(h, h)

--cytest: error
--CompileError: A method of the trait object `d` returns a borrow. The borrow cannot be kept by a local, or by a call that can change the object, because the object behind the reference cannot be checked while the borrow lives. Read the value in the same expression (`print(d.fst().*)`), or call the method on the concrete type.
--
--@MainPath():15:11:
--    r := &d.items()[0]
--          ^
--
