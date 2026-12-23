-- A borrow of an element can not be taken while a local borrows it exclusively through a copy of the slice (N-61).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    v := xs[0..1]
    r := &&v[0]
    t := &xs[0][0]
    r.* = {'z'}
    print(t.*)

f()

--cytest: panic
--panic: Cannot borrow `xs[0][0]` while a local borrows `v[0]` exclusively, which shares its memory.
--
--[trace]
--core:7425:16 @borrow_mark:
--    return {id=@borrow_push(addr, size, ex, local, what, entry)}
--               ^
--@MainPath():6:10 f:
--    t := &xs[0][0]
--         ^
--@MainPath():10:1 main:
--f()
--^
