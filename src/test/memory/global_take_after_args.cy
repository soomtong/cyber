-- A call that takes a list or a map out of a place finds the place after its arguments: an argument that replaces a
-- reference on the way to it leaves the new object, and the value goes there (N-133).
use test

type E:
    m Map[str, int] = {}

type N:
    m  Map[str, int] = {}
    mm Map[str, ^Map[str, int]] = {}
    es Array[E] = {}
    xs []int = {}
    o  ?[]int = none

fn mk() -> ^N:
    n := ^N{}
    n.es << E{}
    n.mm['k'] = ^Map[str, int]{}
    n.o = {0}
    return n

global R ^N = mk()
global calls []str = {}

fn swap(v int) -> int:
    R = mk()
    calls << 'swap'
    return v

fn key(s str) -> str:
    calls << s
    return s

R.m['a'] = swap(5)
test.eq(5, R.m['a'])
R.m[key('a')] = swap(6)
test.eq(6, R.m['a'])

R.xs << swap(1)
test.eq(1, R.xs.len())
R.xs.append(swap(2))
test.eq(1, R.xs.len())
test.eq(2, R.xs[0])
R.xs.insert(0, swap(3))
test.eq(3, R.xs[0])

R.es[0].m['a'] = swap(4)
test.eq(4, R.es[0].m['a'])
R.mm['k'].*['z'] = swap(7)
test.eq(7, R.mm['k'].*['z'])
R.mm[key('k')].*[key('z')] = swap(8)
test.eq(8, R.mm['k'].*['z'])
R.o.? << swap(9)
test.eq(2, R.o.?.len())

-- The keys run before the right side, each once.
test.eq({'swap', 'a', 'swap', 'swap', 'swap', 'swap', 'swap', 'swap', 'k', 'z', 'swap', 'swap'}, calls)

-- An argument that reads the place sees the value from before the call.
R.xs << R.xs.len()
test.eq({0}, R.xs)

--cytest: pass
