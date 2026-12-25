-- What the check of N-169 leaves alone: names of the function, and results that are not borrows.
type E:
    xs []str
fn go(scope d ^E) -> scope [&]str: return d.xs.span()
fn first(scope xs &[]str) -> scope &str: return &xs[0]
fn copy1(d ^E) -> str: return go(d)[0]
fn ap(f %F, d ^E) -> str: return f(d)
use alias = go
d := ^E{xs: {'a', 'b'}}
print(alias(d)[1])
for alias(d) |x|: print(x)
g := copy1
print(g(d))
print(ap(copy1, d))
h := go
_ = h

--cytest: pass
--b
--a
--b
--a
--a
