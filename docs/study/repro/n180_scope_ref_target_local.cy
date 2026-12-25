-- N-180: `j2.n.xs = {}`에서 panic해야 한다. 지역이 담은 `via(&j.n)`은 `j.n`만 표시하고 그 대상은 표시하지 않는다
type N:
    xs []str
type J:
    n ^N
fn via(scope n &^N) -> scope &str:
    return &n.xs[0]
j := ^J{n: ^N{xs: {'v%{1}'.repeat(9)}}}
j2 := j
r := via(&j.n)
j2.n.xs = {}
print(r.*)
