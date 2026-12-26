-- A `sort` callback that resumes a fiber can leave the fiber stopped inside a loop over some of the elements. The sort
-- checks the borrows again before it moves the elements, so the move panics instead of taking an element out of the
-- slots that the loop marks.
type Box:
    n int

fn pause():
    suspend

fn worker(short []^Box, out ^Box):
    for short |x|:
        pause()
        out.n += x.n

fn main():
    all := []^Box{^Box{n: 1}, ^Box{n: 2}, ^Box{n: 3}}
    short := all
    _ = short.pop()
    out := ^Box{n: 0}
    f := fiber worker(short, out)
    fb := &f
    all.sort_by_key(fn(b ^Box) -> int:
        if b.n == 1:
            _ = fb.resume()
        return 0 - b.n
    )
    all[2] = ^Box{n: 100}
    print(out.n)

--cytest: panic
--panic: Cannot change `the order of the elements` while a call or a loop up the stack borrows `short`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():22:5 main:
--    all.sort_by_key(fn(b ^Box) -> int:
--    ^
--@MainPath(): main
