-- A write through an `@index_addr` of the program on a global still meets the mark of a `scope` call up the stack that
-- borrows the global (N-249).
type Box:
    v []str
fn (scope &Box) @index_addr(i int) -> scope &str:
    return &self.v[i]

global GB Box = Box{v: {'a', 'b'}}

fn show(s &str):
    GB[1] += 'z'
    print(s.*)

show(&GB[0])

--cytest: panic
--panic: Cannot change `GB[1]` while a call or a loop up the stack borrows `GB`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 show:
--    GB[1] += 'z'
--    ^
--@MainPath():14:1 main:
--show(&GB[0])
--^
