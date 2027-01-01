-- A literal as the borrowed receiver of a method (`V{r: &xs[0].ns[0]}.show()` of `fn (&V) show()`) marks the element
-- while the call runs (N-363).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
type V:
    r &int
fn gv(v V):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.r.*)
fn gr(r &int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
fn gov(v ?V):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.?.r.*)
fn (&V) show():
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(self.r.*)
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    V{r: &xs[0].ns[0]}.show()

--cytest: panic
--panic: Cannot change `gx[0]` while a call or a loop up the stack borrows `V{r: &xs[0].ns[0]}`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():23:5 V.show:
--    gx[0] = mk(100)
--    ^
--@MainPath():31:5 main:
--    V{r: &xs[0].ns[0]}.show()
--    ^
--@MainPath(): main
