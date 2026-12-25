use test

-- `suspend` and `await` stop a frame in the middle of its code: the locals around them must come back as they were.

type Tally:
    name  str
    steps int
    last  FiberStatus

-- `suspend` inside nested loops, with `continue` and `break` around it and a `str` that lives across it.
fn walk(log ^ArrayStore[str]):
    tag := 'w-' + 'long-padding-padding-padding'
    for 0..3 |i|:
        if i == 1:
            continue
        for 0..10 |j|:
            if j == 2:
                break
            log << '%{tag.len()}:%{i}:%{j}'
            suspend
    log << 'end'

log := ^ArrayStore[str]{}
f := fiber walk(log)
t := Tally{name: 'walk', steps: 0, last: .suspended}
while t.last != .done:
    t.last = f.resume()
    t.steps += 1
test.eq(t.steps, 5)
test.eq(log.len(), 5)
test.eq(log[0], '30:0:0')
test.eq(log[3], '30:2:1')
test.eq(log[4], 'end')

-- `await` in a loop: the fiber stops at each future that is not done and reads it again when resumed.
fn sum_all(futs ^ArrayStore[Future[int]], out ^int):
    for futs |fut|:
        out.* += fut.await()

rs := ^ArrayStore[FutureResolver[int]]{}
futs := ^ArrayStore[Future[int]]{}
for 0..3:
    r := FutureResolver.new(int)
    futs << r.future()
    rs << r
out := ^0
g := fiber sum_all(futs, out)
test.eq(g.resume(), .suspended)
rs[0].complete(1)
test.eq(g.resume(), .suspended)
rs[1].complete(20)
rs[2].complete(300)
test.eq(g.resume(), .done)
test.eq(out.*, 321)

-- A fiber cancelled at a `suspend` drops the values that live there.
global dropped int = 0
type Res:
    id int
fn (&Res) @deinit():
    dropped += self.id

fn hold():
    a := Res{id: 1}
    b := 'held-' + 'long-padding-padding-padding'
    suspend
    c := Res{id: 10}
    suspend
    _ = b.len() + a.id + c.id

h := fiber hold()
_ = h.resume()
_ = h.resume()
test.eq(h.cancel(), true)
test.eq(dropped, 11)

--cytest: pass
