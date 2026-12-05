use t 'test'

-- A string with other than ASCII is copied to the heap of the spawned thread, as an ASCII one is. It was
-- retained on the spawning thread, whose heap does not have it, and panicked.
fn size(s str) -> int:
    return s.len()

fn echo(s str) -> str:
    return s + '!'

t.eq(6, spawn size('abécd').await())
t.eq(4, spawn size('\xb5\x00\xff\x01').await())
t.eq('héllo!', spawn echo('héllo').await())

--cytest: pass
