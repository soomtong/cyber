-- N-159 (fixed after 0.5.14, a panic 'Cannot change ... borrows `d`, ...'): Debug panicked with "Retaining untracked heap object" or another invalid read.
type Fst trait:
    fn items() -> scope [&]str
    fn opt() -> scope ?[&]str
    fn first() -> scope &str
    fn res() -> scope ![&]str
    fn sel(scope o [&]str) -> scope [&]str
    fn cnt() -> int

type H:
    with Fst
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn (scope &H) opt() -> scope ?[&]str:
    return self.xs.span()
fn (scope &H) first() -> scope &str:
    return &self.xs[0]
fn (scope &H) res() -> scope ![&]str:
    return self.xs.span()
fn (&H) sel(scope o [&]str) -> scope [&]str:
    return o
fn (&H) cnt() -> int:
    return self.xs.len()

fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}

fn wipe(h ^H) -> str:
    h.xs = {'zz'}
    return 'w'
fn each(d ^Dyn[Fst], h2 ^H):
    print(d.first().* + wipe(h2))
h := mk('a')
each(h, h)
