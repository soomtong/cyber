use t 'test'

-- A `NoCopy` value with `@send` moves into the spawned call: the sent copy is the thread's own and is destroyed
-- when the call ends, and the original is destroyed here once it is sent. Each is destroyed once.
type Res:
    with NoCopy
    id int

global dropped int = 0

fn (&Res) @deinit():
    dropped += self.id

fn (&Res) @send(dst Thread) -> Res:
    return Res{id: self.id * 10}

fn take(r Res) -> int:
    return r.id

r := Res{id: 4}
t.eq(40, spawn take(move r).await())
t.eq(44, dropped)

--cytest: pass
