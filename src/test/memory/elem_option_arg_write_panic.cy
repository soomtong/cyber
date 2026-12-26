-- A borrow into the payload of an option field of an element, given to a call, is marked while the call runs (N-229).
fn one() -> int:
    return 1
type Pt:
    f fn() -> int
    n int
type H:
    o ?Pt
fn use2(f &fn() -> int, ys []H):
    ys[0] = H{o: none}
    print(f.*())
fn main():
    xs := []H{{o: Pt{f: one, n: 1}}, {o: none}}
    use2(&xs[0].o.?.f, xs)

--cytest: panic
--panic: Cannot change `ys[0]` while a call or a loop up the stack borrows `xs[0].o.?.f`, which shares its memory, because the borrow would point to the payload of another case. Change it after that call or loop ends.
--
--[trace]
--@MainPath():10:5 use2:
--    ys[0] = H{o: none}
--    ^
--@MainPath():14:5 main:
--    use2(&xs[0].o.?.f, xs)
--    ^
--@MainPath(): main
