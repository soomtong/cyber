-- An exclusive argument in a list inside an element (`setN(&&xs[0].ns[0])`) marks the element of the outer list
-- while the call runs: replacing it through a copy would free the list (N-354).
type It:
    ns []int
global gi []It = {}
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn setN(r &&int):
    gi[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
    print(junk[0])
fn main():
    xs := []It{mk(1), mk(2)}
    gi = xs
    setN(&&xs[0].ns[0])

--cytest: panic
--panic: Cannot change `gi[0]` while a call or a loop up the stack borrows `xs[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 setN:
--    gi[0] = mk(100)
--    ^
--@MainPath():16:5 main:
--    setN(&&xs[0].ns[0])
--    ^
--@MainPath(): main
