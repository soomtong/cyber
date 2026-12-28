-- A write through an `@index_addr` of the program on a global still meets the mark of a loop of another fiber (N-249).
type Box:
    v []str
fn (scope &Box) @index_addr(i int) -> scope &str:
    return &self.v[i]

global GB Box = Box{v: {'a', 'b'}}

fn looper():
    for GB.v |&x|:
        suspend
        print(x.*)

f := fiber looper()
_ = f.resume()
GB[0] = 'x%{1}'
_ = f.resume()

--cytest: panic
--panic: Cannot change `GB[0]` while a call or a loop up the stack borrows `GB.v`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():16:1 main:
--GB[0] = 'x%{1}'
--^
