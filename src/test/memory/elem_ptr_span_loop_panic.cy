-- A write through a `PtrSpan` is checked against the borrows like a write through a `Ptr`. The value capture holds its
-- element without a reference of its own, so the write would free it.
type Box:
    n int

fn main():
    all := []^Box{^Box{n: 1}, ^Box{n: 2}, ^Box{n: 3}}
    ys := all
    s := 0
    for all |x|:
        p := *ys[0]
        ps := p[0..3]
        ps[1] = ^Box{n: 5}
        s += x.n
    print(s)

--cytest: panic
--panic: Cannot change `a PtrSpan element` while a call or a loop up the stack borrows `all`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 main:
--        ps[1] = ^Box{n: 5}
--        ^
--@MainPath(): main
