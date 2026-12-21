use test

-- The future of a spawned thread assigned to a local declared with `undef`: the assignment destructs no old value
-- (N-120).

fn build(n int) -> Map[str, int]:
    m := Map[str, int]{}
    m['a'] = n
    return m

fn future() -> int:
    var fut Future[Map[str, int]] = undef
    fut = spawn build(3)
    return fut.await()['a']

test.eq(future(), 3)

--cytest: pass
