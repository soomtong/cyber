-- A user `@index_addr` of the payload of an option that holds borrows (`&w.?[0]`) borrows the payload in place, an
-- error (N-232 review).
type Row:
    a &int
    b &int
fn (scope &Row) @index_addr(i int) -> scope &(&int):
    return &self.a
fn main():
    n := 5
    var w ?Row = Row{a: &n, b: &n}
    p := &w.?[0]
    w = none
    print(p.*.*)

--cytest: error
--CompileError: Cannot borrow `w.?` in place: it is in the payload of an option or a choice that holds borrows and no managed value, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.
--
--@MainPath():11:11:
--    p := &w.?[0]
--          ^~~
--
