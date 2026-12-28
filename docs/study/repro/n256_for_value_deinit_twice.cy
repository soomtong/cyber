-- N-256: a value capture of an element with `@deinit` and no `@copy` runs `@deinit` twice in each iteration.
type R:
    n int
fn (&R) @deinit():
    print('deinit %{self.n}')
fn f():
    xs := []R{R{n: 7}}
    for xs |r|:
        print('loop %{r.n}')
    print('end')
f()
