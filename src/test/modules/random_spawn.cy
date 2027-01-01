-- Each thread has its own generator: seeding one thread does not repeat the values of another.
use random
use t 'test'

fn draw(seed int) -> int:
    if seed >= 0:
        random.seed(seed)
    return random.int(0..1000000000)

random.seed(5)
mine := random.int(0..1000000000)
a := spawn draw(-1)
b := spawn draw(-1)
av := a.await()
bv := b.await()
t.assert(av != mine and bv != mine and av != bv)

-- A seed in a spawned thread repeats there.
c := spawn draw(5)
t.eq(mine, c.await())

fn uuid7s(n int) -> []str:
    var ids []str = {}
    for 0..n:
        ids += random.uuid7()
    return ids

-- Threads share the counter, so their UUIDs are all different and each thread's increase.
a7 := spawn uuid7s(500)
b7 := spawn uuid7s(500)
var all Set[str] = {}
for {a7.await(), b7.await()} |ids|:
    for 1..ids.len() |i|:
        t.assert(ids[i] > ids[i - 1])
    for ids |u|:
        all.add(u)
t.eq(1000, all.size())

--cytest: pass
