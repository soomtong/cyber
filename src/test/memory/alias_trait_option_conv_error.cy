-- A borrow that a method of a trait object returns, converted to an option, can not be kept in a local (N-43).
type Fst trait:
    fn fst() -> scope &str

type H3:
    with Fst
    xs []str

fn (scope &H3) fst() -> scope &str:
    return &self.xs[0]

fn viadyn(d ^Dyn[Fst], h2 ^H3):
    o := ?&str(d.fst())
    h2.xs = {'zz'}
    print(o.?.*)

h := ^H3{xs: {'a'.repeat(30)}}
viadyn(h, h)

--cytest: error
--CompileError: A method of the trait object `d` returns a borrow. The borrow cannot be kept by a local, or by a call that can change the object, because the object behind the reference cannot be checked while the borrow lives. Read the value in the same expression (`print(d.fst().*)`), or call the method on the concrete type.
--
--@MainPath():13:16:
--    o := ?&str(d.fst())
--               ^
--
