-- N-255: a map literal destructs a value with `@deinit` and no `@copy` three times (twice before `in`).
type R:
    n int
fn (&R) @deinit():
    print('deinit %{self.n}')
fn m1():
    m := Map[str, R]{'a': R{n: 1}}
    print('in')
m1()
