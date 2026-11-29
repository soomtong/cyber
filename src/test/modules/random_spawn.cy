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

--cytest: pass
