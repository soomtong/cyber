-- N-181: 새지 않아야 한다. `hash`를 정의하고 메모리를 소유하는 키로 전역이나 참조 뒤의 맵에 `+=`를 하면 키의 복사가 하나씩 샌다
type K:
    s str
fn (&K) hash() -> int:
    return self.s.len()
global G Map[K, int] = {}
for 0..5 |i|:
    k := K{s: 'key%{i}'}
    G[k] = 1
    G[k] += 1
print('ok')
