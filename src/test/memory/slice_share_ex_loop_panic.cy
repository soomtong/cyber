-- `for xs |&&x|` marks the elements of the slice exclusively while it runs (N-61).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    ys := xs
    for xs |&&row|:
        t := &ys[0][0]
        row.* = {'z'}
        print(t.*)

f()

--cytest: panic
--panic: Cannot borrow `ys[0][0]` while a call or a loop up the stack borrows `xs` exclusively, which shares its memory.
--
--[trace]
--core:7475:16 @borrow_mark:
--    return {id=@borrow_push(addr, size, ex, local, what, entry)}
--               ^
--@MainPath():6:14 f:
--        t := &ys[0][0]
--             ^
--@MainPath():10:1 main:
--f()
--^
