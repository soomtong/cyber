-- A call with more arguments than `ArgBorrows` keeps inline still checks them all: the exclusive borrow of `a` is the
-- tenth argument and an element of `a` is the first.
fn f(e &int, b int, c int, d int, e2 int, f2 int, g int, h int, i int, arr &&Array[int]):
    arr.append(e.* + b + c + d + e2 + f2 + g + h + i)

a := Array[int]{1, 2, 3}
f(&a[0], 2, 3, 4, 5, 6, 7, 8, 9, &&a)

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `a` together with another argument that borrows `a`.
--
--@MainPath():7:34:
--f(&a[0], 2, 3, 4, 5, 6, 7, 8, 9, &&a)
--                                 ^~~
--