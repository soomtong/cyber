-- A value that can not be copied is not copied out of the borrow for a method that takes it by value.
type R:
    a Array[int]

fn (R) val() -> int:
    return self.a.len()

fn f(p &R) -> int:
    return p.val()

--cytest: error
--CompileError: The method takes the receiver `R` by value, and it can not be copied out of the borrow. Declare the receiver as `&R`.
--
--@MainPath():9:12:
--    return p.val()
--           ^
--