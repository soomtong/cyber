-- A local cannot keep a borrow of a trait object that a `scope` function returns when an element of a list inside
-- an element of the list it is lent implements the trait (`one(o)` of `&o.*[1][0]` for `o &[][]Sq`): what it points to
-- cannot be marked (security review of N-343).
type Sh trait:
    fn area() -> int

type Sq:
    with Sh
    n int

fn (&Sq) area() -> int:
    return self.n * self.n

fn one(scope o &[][]Sq) -> scope &Dyn[Sh]:
    return &o.*[1][0]

fn show(o &[][]Sq, p &&[]Sq):
    d := one(o)
    p.* = {}
    junk := []Sq{Sq{n: 77}}
    print(d.area())

fn main():
    xs := [][]Sq{{Sq{n: 2}}, {Sq{n: 3}}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `d` keeps a borrow of a trait object that `one` returns, which can point into a list inside an element of a list that it is lent. What such a borrow points to cannot be marked. Keep a borrow of the type itself, or call the method before the list can change.
--
--@MainPath():18:10:
--    d := one(o)
--         ^~~~~~
--
