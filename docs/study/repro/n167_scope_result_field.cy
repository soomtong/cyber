-- N-167 (fixed after 0.5.14, now a panic): a borrow read out of the struct that a `scope` call returned was not marked. It read freed memory.
type E:
    xs []str
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}
type W:
    p &str
fn rw(scope d ^E) -> scope W: return W{p: &d.xs[0]}
fn f(d ^E, h ^E):
    k := rw(d).p
    h.xs = {'zz'}
    print(k.*)
h := mk('q')
f(h, h)
