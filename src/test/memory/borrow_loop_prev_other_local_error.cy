-- The loop can not name another local declared before it that can hold a borrow: a statement before the assignment
-- could pass the borrow that the checker does not see yet to it (`keep = prev`).
fn f(xs []str):
    var prev ?&str = none
    var keep ?&str = none
    for xs |&x|:
        keep = prev
        prev = x
    print(keep.?.*)

f({'a', 'b'})

--cytest: error
--CompileError: `keep` gets a borrow of `prev` in this loop that it did not hold when the loop began, and the loop names `prev` elsewhere. The next iteration could change `prev` before the checker sees the borrow. Declare `keep` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():7:16:
--        keep = prev
--               ^~~~
--
