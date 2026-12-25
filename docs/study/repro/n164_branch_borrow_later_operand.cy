-- N-164 (fixed after 0.5.14, now a compile error): Debug panicked with "Retaining untracked heap object" or another invalid read.
type H:
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn set(h ^H) -> int:
    h.xs = {'zz', 'y'}
    return 0
fn f(d ^H, h ^H, c bool):
    print((if (c) d.items() else d.items()[1..])[set(h)])
h := ^H{xs: {'a' + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}
f(h, h, true)
