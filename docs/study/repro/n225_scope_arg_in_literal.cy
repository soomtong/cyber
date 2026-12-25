-- N-225: `pw2(1, W{p: h}).xs = ...`가 컴파일 오류여야 한다. 공유 빌림을 구조체 리터럴에 싸서 `scope` 인자로 넘기면 그 빌림으로 쓰는 것을 막지 않는다
type H:
    xs []str
    n int
type W:
    p &H
fn pw2(n int, scope w W) -> scope &H:
    return w.p
fn pw1(scope w W, n int) -> scope &H:
    return w.p
fn f(h &H):
    pw2(1, W{p: h}).xs = {'zz%{3}'}
fn main():
    h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
    s := &h.xs[0]
    f(&h)
    print(s.*)
