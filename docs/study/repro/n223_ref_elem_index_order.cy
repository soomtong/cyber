-- N-223의 다른 꼴: `^N` 원소를 빌려 주는 `scope` 인자의 인덱스 `pr(0)`이 뒤 인자 `pr(1)`보다 늦게 계산된다. `[]N`은 순서가 맞다
type N:
    xs []str
fn twof(scope n &N, a int) -> scope &str:
    return &n.xs[0]
fn twor(scope n &^N, a int) -> scope &str:
    return &n.xs[0]
fn pr(i int) -> int:
    print('pr %{i}')
    return i
fn main():
    es := []N{N{xs: {'w%{1}'}}}
    print(twof(&es[pr(0)], pr(1)).*)
    rs := []^N{^N{xs: {'w%{1}'}}}
    print(twor(&rs[pr(0)], pr(1)).*)
    j := 0
    print(twor(&rs[j], pr(1)).*)
