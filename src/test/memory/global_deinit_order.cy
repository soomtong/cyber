-- The globals of a module are deinitialized in the reverse order of their declarations, so a `@deinit` can write to a
-- global that is declared before the one that holds the value (N-134).

type End:
    with NoCopy
    n int
fn (&&End) @deinit():
    if done != {3, 2, 1}:
        panic('Wrong order: %{done}')

type D:
    with NoCopy
    id int
fn (&&D) @deinit():
    done << self.id

global done []int = {}
global last End = End{n: 0}
global a D = D{id: 1}
global b ^D = ^D{id: 2}
global c Array[D] = {}

c << D{id: 3}

--cytest: pass
