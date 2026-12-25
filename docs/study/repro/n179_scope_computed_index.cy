-- N-179: `es = {}`에서 panic해야 한다. 계산한 인덱스의 원소를 빌려 준 `scope` 호출은 리스트를 표시하지 않는다
type N:
    xs []str
global es []^N = {^N{xs: {'v%{1}'.repeat(9)}}}
fn swap(scope n &^N) -> scope &str:
    es = {}
    return &n.xs[0]
i := 1
print(swap(&es[i - 1]).*)
