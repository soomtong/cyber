use test

-- A fiber that is cancelled inside an inlined body destructs the body's locals, then the caller's. The small
-- functions are inlined (`bc_gen.gen_inline_call`, `mir_lower.lowerInline`): the cancel pad of the call inside the
-- body goes on to the pad of the inlined call.

global log ^ArrayStore[str] = ^ArrayStore[str]{}

type Res:
    name str
fn (&Res) @deinit():
    log << self.name

fn stop():
    suspend

-- Inlined at every site (`#[inline]`): a local of its own and a call that suspends.
#[inline]
fn step(tag str) -> int:
    r := Res{name=tag + '-inner'}
    stop()
    return r.name.len()

fn outer():
    a := Res{name='outer'}
    n := step('s1')
    log << '%{n}'
    _ = a.name.len()

-- The inlined body runs in a loop: each pass has its own locals.
fn looped():
    keep := Res{name='looped'}
    for 0..3 |i|:
        _ = step('l%{i}')

f := fiber outer()
_ = f.resume()
test.eq(f.cancel(), true)
test.eq(log.len(), 2)
test.eq(log[0], 's1-inner')
test.eq(log[1], 'outer')

log = ^ArrayStore[str]{}
g := fiber looped()
_ = g.resume()
_ = g.resume()
test.eq(log.len(), 1)
test.eq(log[0], 'l0-inner')
test.eq(g.cancel(), true)
test.eq(log.len(), 3)
test.eq(log[1], 'l1-inner')
test.eq(log[2], 'looped')

-- Run to the end: nothing is left over.
log = ^ArrayStore[str]{}
h := fiber outer()
while h.resume() != .done:
    pass
test.eq(log.len(), 3)
test.eq(log[0], 's1-inner')
test.eq(log[1], '8')
test.eq(log[2], 'outer')
--cytest: pass
