-- A write through an `@index_addr` of the program on a global passes the mark of its own statement (N-249), and still
-- meets the mark of a loop up the stack.
type Box:
    v []str
fn (scope &Box) @index_addr(i int) -> scope &str:
    return &self.v[i]

global GB Box = Box{v: {'a', 'b'}}

fn work():
    GB[0] = 'x%{1}'

fn outer():
    for GB.v |&x|:
        work()
        print(x.*)

outer()

--cytest: panic
--panic: Cannot change `GB[0]` while a call or a loop up the stack borrows `GB.v`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 work:
--    GB[0] = 'x%{1}'
--    ^
--@MainPath():15:9 outer:
--        work()
--        ^
--@MainPath():18:1 main:
--outer()
--^
