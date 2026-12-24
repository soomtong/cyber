-- A generic call with more arguments than `ArgBorrows` keeps inline checks them all, like
-- `borrow_generic_arg_ex_error.cy`.
fn f(%T type, r &T, b int, c int, d int, e int, f2 int, g int, h int, i int, arr &&Array[T]) -> T:
    arr << 4
    return r.*

a := Array[int]{1, 2, 3}
print(f(int, &a[0], 2, 3, 4, 5, 6, 7, 8, 9, &&a))

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `a` together with another argument that borrows `a`.
--
--@MainPath():8:45:
--print(f(int, &a[0], 2, 3, 4, 5, 6, 7, 8, 9, &&a))
--                                            ^~~
--