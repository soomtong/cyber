-- A borrow argument of an inlined call is still checked against an exclusive loop up the stack (`check_only` mark).
fn n(s &str) -> int:
    return s.len()

fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    ys := xs
    for xs |&&row|:
        print(n(&ys[0][0]))
        row.* = {'z'}

f()

--cytest: panic
--panic: Cannot borrow `ys[0][0]` while a call or a loop up the stack borrows `xs` exclusively, which shares its memory.
--
--[trace]
--@MainPath():9:17 f:
--        print(n(&ys[0][0]))
--                ^
--@MainPath():12:1 main:
--f()
--^
