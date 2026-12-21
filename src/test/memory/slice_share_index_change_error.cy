-- A statement that changes the index of a borrow it keeps: the slice can not be read again after it (N-61).
fn f():
    rows := [][][]str{{{'a'.repeat(30)}}, {{'b'}}}
    i := 0
    var t &str = &rows[1][0][0]
    t, i = &rows[i][0][0], 1
    print(t.*)

f()

--cytest: error
--CompileError: `rows[i][0][0]` keeps a borrow into the elements of a list at an index that the same statement changes, and the list can not be checked after it. Change the index in another statement.
--
--@MainPath():6:12:
--    t, i = &rows[i][0][0], 1
--           ^~~~~~~~~~~~~~
--
