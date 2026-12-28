-- The statement marks the receiver of its `@index_addr` before the right side runs, so a right side that replaces the
-- global panics (N-249).
type Box:
    v []str
fn (scope &Box) @index_addr(i int) -> scope &str:
    return &self.v[i]

global GB Box = Box{v: {'a', 'b'}}

fn chg() -> str:
    GB = Box{v: {'n'}}
    return 'r'

GB[0] = chg()

--cytest: panic
--panic: Cannot change `GB` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 chg:
--    GB = Box{v: {'n'}}
--    ^
--@MainPath():14:9 main:
--GB[0] = chg()
--        ^
