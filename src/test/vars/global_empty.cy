use test

-- Globals with no size: `void`, a struct of a `void` field and `[0]int`. Before, the compiler stopped with 'integer
-- does not fit in destination type' (N-82).

global Count int = 0

fn tick():
    Count += 1

type Empty:
    nothing void

global GV void = tick()
global GE Empty = Empty{nothing: tick()}
global GZ [0]int = {}

GV = tick()
GE = Empty{nothing: tick()}
test.eq(Count, 4)
test.eq(GZ.len(), 0)
--cytest: pass
