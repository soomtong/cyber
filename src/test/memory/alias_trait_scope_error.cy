-- A borrow that a method of a trait object returns borrows the object behind the reference, whose type and size
-- are not known to check it: it can not be kept past the call (N-16).
type Fst trait:
    fn fst() -> scope &str

type H3:
    with Fst
    xs []str

fn (scope &H3) fst() -> scope &str:
    return &self.xs[0]

fn viadyn(d ^Dyn[Fst], h2 ^H3):
    print(d.fst().*)
    r := d.fst()
    h2.xs = {'zz'}
    print(r.*)

h := ^H3{xs: {'a'.repeat(30)}}
viadyn(h, h)

--cytest: error
--CompileError: A method of the trait object `d` returns a borrow. The borrow cannot be kept by a local, or by a call that can change the object, because the object behind the reference cannot be checked while the borrow lives. Read the value in the same expression (`print(d.fst().*)`), or call the method on the concrete type.
--
--@MainPath():15:10:
--    r := d.fst()
--         ^
--
