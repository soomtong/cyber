-- N-190: `pick2(1, h).xs = ...`가 컴파일 오류여야 한다. `scope` 인자가 첫 인자가 아니면 공유 빌림으로 쓰는 것을 막지 않는다
type H:
    xs []str
    n int

fn pick2(n int, scope h &H) -> scope &H:
    return h

fn f(h &H):
    pick2(1, h).xs = {'zz%{3}'}

h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
s := &h.xs[0]
f(&h)
print(s.*)
