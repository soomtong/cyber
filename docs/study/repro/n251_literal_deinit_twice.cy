-- N-251: an element with `@deinit` and no `@copy` in a list literal runs `@deinit` twice (the temporary and the element).
type R:
    n int
fn (&R) @deinit():
    print('deinit %{self.n}')
fn mkR(n int) -> R:
    print('mkR %{n}')
    return R{n: n}
type H:
    rs []R
type HB:
    w [1]^H
fn work():
    print('a')
    h := ^H{rs: {mkR(1)}}
    print('b')
    b := HB{w: {^H{rs: {mkR(2)}}}}
    print('c')
work()
