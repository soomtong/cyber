-- N-165 (fixed after 0.5.14, now a compile error): Debug panicked with "Retaining untracked heap object" or another invalid read.
type H:
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
type BX:
    ds []^H
fn (scope &BX) go() -> scope [&]str:
    for self.ds |&q|: return q.*.items()
    panic('empty')
fn f(b BX, h ^H):
    k := b.go()
    h.xs = {'zz', 'y'}
    print(k[0])
h := ^H{xs: {'a' + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}
f(BX{ds: {h}}, h)
