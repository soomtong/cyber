use test

-- A trait may declare a comparison operator that borrows `Self`. It is checked where a type implements it.
type Less trait:
    fn `<`(o &Self) -> bool

type R:
    with NoCopy
    n int

fn (&R) `<`(o &R) -> bool:
    return self.n < o.n

a := R{n=1}
b := R{n=2}
test.eq(true, a < b)

--cytest: pass
