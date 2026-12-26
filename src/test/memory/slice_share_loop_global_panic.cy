-- A loop over a borrowed list marks its elements while it runs. A global that shares the buffer cannot replace one (N-56).
global G []Func[fn(int) -> int] = {}

fn run(steps &[]Func[fn(int) -> int]) -> int:
    x := 0
    for steps |step|:
        x = step(x)
    return x

fn first(x int) -> int:
    G[0] = fn(b int) -> int => b + 100
    return x + 18

fn main():
    G += fn(a int) -> int => first(a)
    G += fn(a int) -> int => a
    ys := G
    print(run(&ys))

--cytest: panic
--panic: Cannot change `G[0]` while a call or a loop up the stack borrows `steps`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 first:
--    G[0] = fn(b int) -> int => b + 100
--    ^
--@MainPath():15:30 lambda:
--    G += fn(a int) -> int => first(a)
--                             ^
--@MainPath():7:13 run:
--        x = step(x)
--            ^
--@MainPath():18:11 main:
--    print(run(&ys))
--          ^
--@MainPath(): main
