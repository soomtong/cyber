-- N-160 (fixed after 0.5.14, the compile error 'Can not return a borrow of a place behind ...'): Debug panicked with "Retaining untracked heap object" or another invalid read.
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

type Box:
    d ^Dyn[Fst]
fn (scope &Box) its() -> scope [&]str:
    return self.d.items()
fn each(b ^Box, h ^H):
    for b.its() |x|:
        h.xs = {'z'}
        print(x)
h := mk('a')
each(^Box{d: h}, h)
