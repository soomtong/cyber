-- N-174: `gr[0] = {}`에서 panic해야 한다. 옵션 안의 관리형 슬라이스를 빌려 준 `scope` 호출의 결과는 원소를 표시하지 않는다
global gr [][]int = {}
type T:
    rows ?[][]int
fn (scope &T) fst() -> scope &int:
    return &self.rows.?[0][1]
fn f(rs [][]int):
    t := T{rows: rs}
    r := t.fst()
    gr[0] = {}
    print(r.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
f(rs)
