-- The statement keeps its mark of the receiver while its `@index_addr` runs, so an `@index_addr` that replaces the
-- global panics: the borrow that it returns would point into the freed value (N-249).
type Box:
    v []str

global GB Box = Box{v: {'a', 'b'}}

fn (scope &Box) @index_addr(i int) -> scope &str:
    GB = Box{v: {'n'}}
    return &self.v[i]

GB[0] = 'x%{1}'

--cytest: panic
--panic: Cannot change `GB` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 Box.@index_addr:
--    GB = Box{v: {'n'}}
--    ^
--@MainPath():12:1 main:
--GB[0] = 'x%{1}'
--^
