-- An exclusive borrow of an element of a list of plain data behind a local borrow (`&&q.*[0]` of `q := &&o.*[1]`),
-- passed with an exclusive borrow that can replace the list, is compared with it: the place of the list is the other
-- argument's (N-372). It read freed memory.
fn usr(r &&int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn show(o &&[][]int, p &&[]int):
    q := &&o.*[1]
    usr(&&q.*[0], p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&&ys, &&xs[1])

--cytest: panic
--panic: Cannot pass an exclusive borrow of `p` together with a borrow of `q.*[0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():10:19 show:
--    usr(&&q.*[0], p)
--                  ^
--@MainPath():14:5 main:
--    show(&&ys, &&xs[1])
--    ^
--@MainPath(): main
