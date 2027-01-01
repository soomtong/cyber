-- A receiver that is a branch expression of literals (`(if (k == 1) V{r: &xs[0].ns[0]} else V{r: &d}).show()`) marks
-- the list that the branch that ran borrows into while the call runs (N-363 review).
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
type O:
    o ?V
fn (&&V) showx():
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(self.r.*)
type P:
    a V
    n int
type T2:
    v V
type Ch enum:
    case a V
    case b int
fn idv(scope v V) -> scope V:
    return v
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    (if (k == 1) V{r: &xs[0].ns[0]} else V{r: &d}).show()

--cytest: panic
--panic: Cannot change `gx[0]` while a call or a loop up the stack borrows `(if (k == 1) V{r: &xs[0].ns[0]} else V{r: &d})`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():23:5 V.show:
--    gx[0] = mk(100)
--    ^
--@MainPath():47:5 main:
--    (if (k == 1) V{r: &xs[0].ns[0]} else V{r: &d}).show()
--    ^
--@MainPath(): main
