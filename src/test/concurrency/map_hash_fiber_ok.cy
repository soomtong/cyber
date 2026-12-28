-- A `hash` of a map key can start and resume a fiber of its own, which suspends, and a wait of a standard module
-- (`time.sleep`) blocks the thread there instead of suspending the fiber that runs the map (N-245).
use t 'test'
use time

fn inner():
    suspend

type K:
    s str

fn (&K) hash() -> int:
    g := fiber inner()
    _ = g.resume()
    _ = g.resume()
    time.sleep(time.millis(1))
    return self.s.len()

fn work():
    m := Map[K, int]{}
    m[K{s: 'a'}] = 1
    suspend
    t.eq(1, m[K{s: 'a'}])

f := fiber work()
_ = f.resume()
_ = f.resume()
t.eq(true, f.status() == .done)

--cytest: pass
