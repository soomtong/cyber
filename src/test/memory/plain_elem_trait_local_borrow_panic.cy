-- A borrow into a list behind a local borrow upcast to a trait object (`var d &Dyn[Sh] = &q.*[0]`) marks the list like
-- the borrow itself (N-372). It read freed memory.
type Sh trait:
    fn area() -> int
type Sq:
    with Sh
    n int
fn (&Sq) area() -> int:
    return self.n * self.n
fn show(o &[][]Sq, p &&[]Sq):
    q := &o.*[1]
    var d &Dyn[Sh] = &q.*[0]
    p.* = {}
    junk := []Sq{Sq{n: 77}}
    print(d.area())
fn main():
    xs := [][]Sq{{Sq{n: 2}}, {Sq{n: 3}}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `q.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2092:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5661:9 @destruct[[]Sq]:
--        val.@deinit()
--        ^
--@MainPath():13:5 show:
--    p.* = {}
--    ^
--@MainPath():19:5 main:
--    show(&ys, &&xs[1])
--    ^
--@MainPath(): main
