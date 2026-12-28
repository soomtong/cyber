-- N-181: 새지 않아야 한다. `hash`를 정의하고 메모리를 소유하는 키로 맵에 `+=`를 하면 키의 복사가 하나씩 샌다.
-- 처음 재현은 `str` 필드 하나짜리 키였다. 12d265af부터 그런 키는 매개변수에 빌려 주므로 새지 않았고, 빌려 줄 수 없는
-- `[]int` 필드가 있는 키에서 그대로 샜다. `G[k].n += 1`도 같다.
type K:
    s str
    t []int
fn (&K) hash() -> int:
    return self.s.len()
type V:
    n int
global G Map[K, int] = {}
global GV Map[K, V] = {}
for 0..5 |i|:
    k := K{s: 'key%{i}', t: {i}}
    G[k] = 1
    G[k] += 1
    GV[k] = V{n: 1}
    GV[k].n += 1
print('ok')
