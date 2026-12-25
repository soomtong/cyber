-- N-162 (fixed after 0.5.14, now a panic): Debug panicked with "Retaining untracked heap object" or another invalid read.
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

fn its(scope d &^H) -> scope [&]str:
    return d.*.items()
fn each(d ^H, h2 ^H):
    for its(&d) |x|:
        h2.xs = {'zz'}
        print(x)
h := mk('a')
each(h, h)
