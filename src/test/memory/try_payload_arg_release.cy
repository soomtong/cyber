-- The value of `first()!` is released when a later argument returns early with an error.
type Handle:
    with NoCopy
    n int

fn (&Handle) @deinit():
    print('release %{self.n}')

fn open(n int) -> !Handle:
    return Handle{n: n}

fn fail() -> !int:
    if true: return error.Failed
    return 1

fn take(h Handle, n int) -> int:
    return n

fn run() -> !int:
    return take(open(1)!, fail()!)

fn main():
    _ = run()
    print('end')

--cytest: pass
--release 1
--end
