-- A loop that borrows the elements of a slice (`for xs |&x|`) marks them while it runs (N-61).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    ys := xs
    for xs |&row|:
        ys[0] = {'z'}
        print(row.*[0])

f()

--cytest: panic
--panic: Cannot change `ys[0]` while a call or a loop up the stack borrows `xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:9 f:
--        ys[0] = {'z'}
--        ^
--@MainPath():9:1 main:
--f()
--^
