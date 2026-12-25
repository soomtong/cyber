-- N-168 (fixed after 0.5.14, now a compile error): a later argument frees what an earlier one borrows through a `scope` call. It read freed memory.
type E:
    xs []str
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}
fn go(scope d ^E) -> scope [&]str: return d.xs.span()
fn wipes(h ^E) -> str:
    h.xs = {'zz'}
    return 'w'
fn two(s &str, t str) -> str: return s.* + t
fn f(d ^E, h ^E):
    print(two(&go(d)[0], wipes(h)))
h := mk('q')
f(h, h)
