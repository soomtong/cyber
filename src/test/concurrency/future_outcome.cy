use t 'test'
use os
use time

-- `Future.outcome` gives the panic of a spawned thread as a value, where `await` panics too.

fn half(n int) -> int:
    if n % 2 != 0:
        panic('odd: %{n}')
    return n / 2

fn text(o Outcome[int]) -> str:
    switch o:
        case .done |n|: return 'done %{n}'
        case .panicked |msg|: return 'panicked: ' + msg
        case .cancelled: return 'cancelled'

t.eq('done 2', text((spawn half(4)).outcome()))
f := spawn half(3)
t.eq('panicked: odd: 3', text(f.outcome()))
-- Each call gives the same.
t.eq('panicked: odd: 3', text(f.outcome()))
g := spawn half(8)
t.eq('done 4', text(g.outcome()))
t.eq('done 4', text(g.outcome()))
t.eq(4, g.await())
t.eq('done 4', text(g.outcome()))

-- A panic of the runtime.
fn at(xs []int, i int) -> int:
    return xs[i]
switch (spawn at({1, 2}, 5)).outcome():
    case .panicked |msg|: t.eq('The index 5 is out of bounds.', msg)
    else: t.fail('no panic')

-- An error that the function returns is a result, not a panic.
fn parse(s str) -> !int:
    if s == '':
        panic('empty')
    return int.parse(s)!
fn parse_text(s str) -> str:
    switch (spawn parse(s)).outcome():
        case .done |res|:
            n := res !else |err|:
                return 'error %{err}'
            return 'ok %{n}'
        case .panicked |msg|: return msg
        case .cancelled: return 'cancelled'
t.eq('ok 12', parse_text('12'))
t.eq('error error.InvalidCharacter', parse_text('x'))
t.eq('empty', parse_text(''))

-- No result.
fn nothing(fail bool):
    if fail: panic('nothing')
fn nothing_text(fail bool) -> str:
    switch (spawn nothing(fail)).outcome():
        case .done: return 'done'
        case .panicked |msg|: return msg
        case .cancelled: return 'cancelled'
t.eq('done', nothing_text(false))
t.eq('nothing', nothing_text(true))

-- A `NoCopy` result moves out.
fn index(words []str) -> Map[str, int]:
    var res Map[str, int] = {}
    for words |w|:
        res[w] = w.len()
    return res
switch (spawn index({'a', 'bcd'})).outcome():
    case .done |&m|: t.eq(3, m['bcd'])
    else: t.fail('no map')

-- Futures that no thread completes.
t.eq('done 7', text(Future.complete(7).outcome()))
switch time.after(time.millis(1)).outcome():
    case .done: pass
    else: t.fail('no timer')

-- A thread that leaves a reference cycle.
type Node:
    next ?^Node
fn cycle() -> int:
    n := ^Node{next: none}
    n.next = n
    return 1
c := spawn cycle()
for 0..2:
    switch c.outcome():
        case .panicked |msg|: t.eq(true, msg.contains('Reference cycle'))
        else: t.fail('no cycle')

-- In a fiber only the fiber waits.
global log []str = {}
fn slow(fail bool) -> int:
    time.sleep(time.millis(50))
    if fail: panic('slow')
    return 1
fn wait_slow() -> !void:
    log << text((spawn slow(true)).outcome())
fn quick() -> !void:
    log << 'quick'
fn both() -> !void:
    scope |s|:
        s.start(wait_slow, {})
        s.start(quick, {})
both()!
t.eq({'quick', 'panicked: slow'}, log)

-- A thread that its scope cancelled.
fn long() -> int:
    time.sleep(time.seconds(30))
    return 1
fn cancelled() -> !Future[int]:
    s := Scope.new()
    fut := s.spawn(long, {})
    s.abort()
    return fut
t.eq('cancelled', text(cancelled()!.outcome()))

-- A scope that cancels the thread that waits too: that thread ends at `outcome`, as at `await`. The code after it does
-- not run.
global OUT str = ''
fn after_cancel(file str) -> !void:
    s := Scope.new()
    fut := s.spawn(long, {})
    x := 0
    for 0..300000 |i|: x += i
    switch fut.outcome():
        case .cancelled: os.write_file(file, 'went on')!
        else: os.write_file(file, 'other')!
    s.join()!
fn cancel_both(file str) -> !void:
    scope |s|:
        _ = s.spawn(after_cancel, {file})
        s.cancel_after(time.millis(1))
OUT = os.temp_dir() + '/cyber_future_outcome_%{os.pid()}'
cancel_both(OUT)!
t.eq(false, os.file_exists(OUT))

-- A `NoCopy` result of `!T` moves out of the case.
fn try_index(words []str) -> !Map[str, int]:
    if words.len() == 0: return error.Empty
    return index(words)
fn try_text(words []str) -> str:
    o := (spawn try_index(words)).outcome()
    switch o:
        case .done:
            m := (move o.!done) !else |err|:
                return 'error %{err}'
            return 'len %{m.size()}'
        case .panicked |msg|: return msg
        case .cancelled: return 'cancelled'
t.eq('len 2', try_text({'a', 'b'}))
t.eq('error error.Empty', try_text({}))

-- A `@send` that waits does not let another fiber take the result a second time.
type Slow:
    s str
fn (&Slow) @send(dst Thread) -> Slow:
    time.sleep(time.millis(5))
    return Slow{s: self.s.@send(dst)}
fn make_slow() -> Slow:
    return Slow{s: 'x%{1}'}
fn take_slow(fut Future[Slow]) -> !void:
    switch fut.outcome():
        case .done |r|: log << r.s
        else: log << 'failed'
fn two_fibers() -> !void:
    log = {}
    fut := spawn make_slow()
    scope |s|:
        s.start(take_slow, {fut})
        s.start(take_slow, {fut})
two_fibers()!
t.eq({'x1', 'x1'}, log)

--cytest: pass
