fn pick() -> int:
    x := 1
    y := 2
    b := &x
    f := fn() -> int:
        a := 0
        a, b = 3, &y
        return a + b.*
    return f()
print(pick())

--cytest: error
--CompileError: Cannot assign to `b` in the lambda. The lambda keeps its own copy of the borrow `b`, so the assignment would not change the local outside. Change the place that it borrows instead: `b.* = v`.
--
--@MainPath():7:12:
--        a, b = 3, &y
--           ^
--
