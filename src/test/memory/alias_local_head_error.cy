-- The head of an `if` that keeps a borrow of a place behind a reference in a local would mark it after the body.
type W:
    p &int

fn set(dst &&W, scope p &int) -> bool:
    dst.p = p
    return true

a := ^Array[int]{1, 2, 3}
x := 1
w := W{p: &x}
if set(&&w, &a.*[0]):
    print(w.p.*)

--cytest: error
--CompileError: `a.*[0]` borrows a place behind a reference, and the head of this statement keeps the borrow in a local. Take the borrow in a statement before it.
--
--@MainPath():12:13:
--if set(&&w, &a.*[0]):
--            ^~~~~~~
--
