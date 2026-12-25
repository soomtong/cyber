-- N-169 (fixed after 0.5.14, now a compile error): Debug panicked with "Retaining untracked heap object" or another invalid read.
type T trait:
    fn its() -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
fn set(h ^E) -> int:
    h.xs = {'zz', 'y'}
    return 0
fn go(scope d ^E) -> scope [&]str: return d.its()
fn f(d ^E, h ^E):
    g := go
    for g(d) |x|:
        _ = set(h)
        print(x)
h := mk('q')
f(h, h)
