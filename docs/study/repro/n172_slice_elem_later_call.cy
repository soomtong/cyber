-- N-172: 2가 두 번 나와야 한다. 관리형 슬라이스 원소의 빌림을 `scope` 호출 결과나 뒤 호출이 있는 리터럴로 받으면
-- 원소를 표시하기 전이거나 표시하지 않아, 슬라이스의 복사본으로 원소를 바꿔도 막지 않는다
global gr [][]int = {}
type P:
    p &int
    k int
fn pick(scope rs [][]int) -> scope &int: return &rs[0][1]
fn chg() -> int:
    gr[0] = {}
    return 1
fn call(rs [][]int):
    r := pick(rs)
    gr[0] = {}
    print(r.*)
fn lit(rs [][]int):
    p := P{p=&rs[0][1], k=chg()}
    print(p.p.*)
fn new() -> [][]int:
    a := []int{}
    for 0..64 |i|: a.append(i + 1)
    rs := [][]int{}
    rs.append(a)
    a = {}
    gr = rs
    return rs
call(new())
lit(new())
