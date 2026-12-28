-- N-238: panic하지 않아야 한다. 사용자 'hash'가 suspend한 동안 취소한 뒤 같은 키로 'G[k] = G[k] + 1'을 하면 키를 찾지 못한다
use t 'test'

type K:
    s str
    t []int

fn (&K) hash() -> int:
    suspend
    return self.s.len()

type V:
    n int
    xs []int
    s str

global G Map[K, int] = {}
global GV Map[K, V] = {}
global GL Map[K, []int] = {}

fn mk(i int) -> K:
    return K{s: 'key%{i}', t: {i}}

fn sus(k int) -> int:
    suspend
    return k

fn work(c int):
    k := mk(1)
    G[k] = G[k] + 1

fn init():
    k := mk(1)
    G[k] = 1
    GV[k] = V{n: 1, xs: {1}, s: 'a'}
    GL[k] = {1}

fi := fiber init()
while fi.status() != .done: _ = fi.resume()

for 0..1 |c|:
    done := false
    steps := 0
    while !done:
        f := fiber work(c)
        for 0..steps + 1:
            if f.status() != .done: _ = f.resume()
        if f.status() == .done:
            done = true
        else:
            t.eq(true, f.cancel())
        steps += 1
    print(steps)
