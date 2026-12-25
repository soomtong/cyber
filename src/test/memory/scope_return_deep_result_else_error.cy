-- A `scope` function can not return the value of a result local that holds a borrow behind another reference
-- (N-42).
type H:
    xs []str
    next ?^H

fn (scope &H) res() -> scope !&str:
    return &self.xs[0]

fn pick(scope hr &^H) -> scope &str:
    o := hr.next.?.res()
    return o !else |e|: panic('no')

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `o`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():12:5:
--    return o !else |e|: panic('no')
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
