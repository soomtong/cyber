-- N-172(고침): 컴파일 오류여야 한다(`pick`은 값으로 받은 목록의 원소를 반환하고, `lit`은 빌림 뒤에 호출이 있다).
-- 고치기 전에는 둘 다 해제된 메모리를 읽었다. `pick(scope rs &[][]int)`와 `pick(&rs)`로 고친 `call`은 실행 중 panic한다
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
    p := P{p: &rs[0][1], k: chg()}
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
