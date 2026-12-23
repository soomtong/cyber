-- N-150 (open): Debug panics with "Retaining untracked heap object" or another invalid read.
type Fst trait:
    fn items() -> scope [&]str
    fn wipe()
    fn walk():
        for self.items() |x|:
            self.wipe()
            print(x)
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn (&H) wipe():
    g.xs = {'zz'}
global g ^H = ^H{xs={'a'.repeat(30), 'b'.repeat(30)}}
fn go(d ^Dyn[Fst]): d.walk()
go(g)
