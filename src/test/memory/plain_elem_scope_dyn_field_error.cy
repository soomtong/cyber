-- Nor can a field of a value that such a call returns (`W{a: &o.*[0][0], d: &o.*[1][0]}` for `d &Dyn[Sh]`), though
-- the other borrow can be marked (security review of N-343).
type Sh trait:
    fn area() -> int

type Sq:
    with Sh
    n int

fn (&Sq) area() -> int:
    return self.n * self.n

type W:
    a &Sq
    d &Dyn[Sh]

fn pair(scope o &[][]Sq) -> scope W:
    return W{a: &o.*[0][0], d: &o.*[1][0]}

fn show(o &[][]Sq, p &&[]Sq):
    w := pair(o)
    p.* = {}
    junk := []Sq{Sq{n: 77}}
    print(w.d.area())

fn main():
    xs := [][]Sq{{Sq{n: 2}}, {Sq{n: 3}}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `w` keeps a borrow of a trait object that `pair` returns, which can point into a list inside an element of a list that it is lent. What such a borrow points to cannot be marked. Keep a borrow of the type itself, or call the method before the list can change.
--
--@MainPath():21:10:
--    w := pair(o)
--         ^~~~~~~
--
