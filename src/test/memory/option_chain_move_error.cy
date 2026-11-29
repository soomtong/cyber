fn take(xs Array[int]) -> int:
    return xs.len()

var xs Array[int] = {}
var o ?int = 1
r := o?.checked_add(take(xs))

--cytest: error
--CompileError: Cannot move `xs` inside a `?.` chain: a part of the expression is evaluated conditionally. Borrow it with `&xs`, or move it to a variable in a statement before this one.
--
--@MainPath():6:26:
--r := o?.checked_add(take(xs))
--                         ^~
--
