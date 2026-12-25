-- The same through a borrow of the reference, in a struct literal (N-160 review).
type T trait:
    fn its() -> scope [&]str
    fn sel(scope o &^E) -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn (&E) sel(scope o &^E) -> scope [&]str: return o.*.its()
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}
fn go(scope d ^E) -> scope [&]str: return d.its()
fn viar(scope d &^E) -> scope [&]str: return d.*.its()
fn use2(s [&]str, h ^E) -> str:
    h.xs = {'zz', 'y'}
    return s[0]
type BX:
    d ^E
    h ^E
fn use1(s &str, h ^E) -> str:
    h.xs = {'zz', 'y'}
    return s.*
type W:
    p &str
fn usew(w W, h ^E) -> str:
    h.xs = {'zz', 'y'}
    return w.p.*
fn f(b BX, d ^E, h ^E):
    print(usew(W{p: &viar(&d)[0]}, h))
h := mk('q')
f(BX{d: h, h: h}, h, h)

--cytest: panic
--panic: Cannot change `h.xs` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():25:5 usew:
--    h.xs = {'zz', 'y'}
--    ^
--@MainPath():28:11 f:
--    print(usew(W{p: &viar(&d)[0]}, h))
--          ^
--@MainPath():30:1 main:
--f(BX{d: h, h: h}, h, h)
--^
