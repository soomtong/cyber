-- `q[0] = v` through a reference (`q ^[]T`, `b ^Box`) calls `@set_index` once (N-74). The call that marks the
-- receiver was emitted again, which wrote the value twice and destructed the moved one.
use t 'test'

global log []str = {}

type Res:
    id int
fn (&Res) @deinit():
    log << 'drop %{self.id}'

type Pair:
    r ^Res
    k int
fn mkp(i int) -> Pair:
    return Pair{r=^Res{id=i}, k=i}

type Box:
    n int
    calls int
fn (&Box) @set_index(i int, v int):
    self.calls += 1
    self.n = v

fn refList():
    q := ^[]Pair{mkp(1)}
    q[0] = mkp(9)
    log << 'set'
    p := mkp(7)
    q.*[0] = p
    log << 'end %{q[0].k}'

fn refBox():
    b := ^Box{n=0, calls=0}
    b[0] = 5
    t.eq(b.calls, 1)
    t.eq(b.n, 5)

refList()
t.eq_slice(log, {'drop 1', 'set', 'drop 9', 'end 7', 'drop 7'})
refBox()

--cytest: pass
