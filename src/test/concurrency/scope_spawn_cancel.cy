use test
use time
use os

-- A scope cancels its threads where they wait, like its fibers: after an error, at a deadline and in `abort`. The
-- values of a cancelled thread are destructed with their `@deinit`. A thread leaves files behind to say what ran,
-- and the member that fails waits until the threads started: a thread that is cancelled before it starts does not
-- run its entry at all. The files, not the time, say that a thread was cancelled: one that slept to its end would
-- leave `.after`.

fn mark(path str):
    os.write_file(path, 'x') !else |err|:
        panic('Can not write %{path}: %{err}')

fn marked(path str) -> bool:
    _ = os.read_file(path) !else:
        return false
    return true

fn wait_marked(path str):
    for 0..2000:
        if marked(path):
            return
        time.sleep(time.millis(5))
    panic('Not marked: ' + path)

type Mark:
    path str

fn (&Mark) @deinit():
    mark(self.path)

-- Waits in `time.sleep`. The code after the sleep does not run when the thread is cancelled.
fn sleeper(path str) -> int:
    m := Mark{path = path + '.deinit'}
    mark(path + '.start')
    time.sleep(time.millis(5000))
    mark(path + '.after')
    return 1

-- Fails once the threads of `paths` started.
fn fails_after(paths []str) -> !void:
    for paths |path|:
        wait_marked(path + '.start')
    return error.Bad

dir := os.make_temp_dir('cy-scope-cancel')!

-- A fiber of the scope fails: the thread is cancelled.
fn sibling_fails(dir str) -> !void:
    scope |s|:
        _ = s.spawn(sleeper, {dir + '/a'})
        s.start(fails_after, {[]str{dir + '/a'}})

test.eq(sibling_fails(dir).unwrap_error(), error.Bad)
test.eq(marked(dir + '/a.deinit'), true)
test.eq(marked(dir + '/a.after'), false)

-- A thread fails: the other thread is cancelled.
fn thread_fails(path str) -> !int:
    wait_marked(path + '.start')
    return error.Bad

fn threads(dir str) -> !void:
    scope |s|:
        _ = s.spawn(sleeper, {dir + '/b'})
        _ = s.spawn(thread_fails, {dir + '/b'})

test.eq(threads(dir).unwrap_error(), error.Bad)
test.eq(marked(dir + '/b.deinit'), true)
test.eq(marked(dir + '/b.after'), false)

-- `cancel_after` cancels the thread and the scope ends without an error.
fn cancelled_after(dir str) -> !void:
    scope |s|:
        _ = s.spawn(sleeper, {dir + '/c'})
        wait_marked(dir + '/c.start')
        s.cancel_after(time.millis(1))

cancelled_after(dir)!
test.eq(marked(dir + '/c.deinit'), true)
test.eq(marked(dir + '/c.after'), false)

-- A thread that returned before the cancel keeps its result: `await` gives it after the scope. `abort` of a `Scope`
-- value cancels the thread that still runs. `quick` does not wait after its mark, so the cancel can not stop it.
fn quick(path str) -> int:
    mark(path)
    return 7

sc := Scope.new()
q := sc.spawn(quick, {dir + '/q'})
_ = sc.spawn(sleeper, {dir + '/d'})
wait_marked(dir + '/q')
wait_marked(dir + '/d.start')
sc.abort()
test.eq(q.await(), 7)
test.eq(marked(dir + '/d.deinit'), true)

-- A thread that computes without waiting is not cancelled: it runs to its end and keeps its result.
fn busy(path str, n int) -> int:
    mark(path + '.start')
    sum := 0
    for 0..n |i|:
        sum += i % 7
    return sum

sc2 := Scope.new()
b := sc2.spawn(busy, {dir + '/busy', 3_000_000})
sc2.start(fails_after, {[]str{dir + '/busy'}})
test.eq(sc2.join().unwrap_error(), error.Bad)
test.eq(b.await(), busy(dir + '/busy2', 3_000_000))

-- The thread waits in a nested scope: its fibers are cancelled with it, with their `@deinit`.
fn nested_fiber(path str) -> !void:
    m := Mark{path = path + '.deinit'}
    mark(path + '.start')
    time.sleep(time.millis(5000))

fn nested(dir str) -> !int:
    scope |s|:
        s.start(nested_fiber, {dir + '/e1'})
        s.start(nested_fiber, {dir + '/e2'})
    mark(dir + '/e.after')
    return 1

fn nested_cancelled(dir str) -> !void:
    scope |s|:
        _ = s.spawn(nested, {dir})
        s.start(fails_after, {[]str{dir + '/e1', dir + '/e2'}})

test.eq(nested_cancelled(dir).unwrap_error(), error.Bad)
test.eq(marked(dir + '/e1.deinit'), true)
test.eq(marked(dir + '/e2.deinit'), true)
test.eq(marked(dir + '/e.after'), false)

-- The thread awaits a thread of its own: the `await` is where it is cancelled. The inner thread is not part of the
-- scope and runs to its end.
fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

fn awaits(path str) -> int:
    m := Mark{path = path + '.deinit'}
    f := spawn nap(300)
    mark(path + '.start')
    v := f.await()
    mark(path + '.after')
    return v

fn await_cancelled(dir str) -> !void:
    scope |s|:
        _ = s.spawn(awaits, {dir + '/f'})
        s.start(fails_after, {[]str{dir + '/f'}})

test.eq(await_cancelled(dir).unwrap_error(), error.Bad)
test.eq(marked(dir + '/f.deinit'), true)
test.eq(marked(dir + '/f.after'), false)

-- Many threads are cancelled at once.
fn many(dir str) -> !void:
    scope |s|:
        paths := []str{}
        for 0..16 |i|:
            path := dir + '/g' + str(i)
            _ = s.spawn(sleeper, {path})
            paths = paths + []str{path}
        s.start(fails_after, {paths})

test.eq(many(dir).unwrap_error(), error.Bad)
for 0..16 |i|:
    test.eq(marked(dir + '/g' + str(i) + '.deinit'), true)

-- The thread has a scope with threads of its own: they are cancelled with it.
fn inner_threads(dir str) -> !int:
    scope |s|:
        _ = s.spawn(sleeper, {dir + '/h1'})
        _ = s.spawn(sleeper, {dir + '/h2'})
    mark(dir + '/h.after')
    return 1

fn nested_threads(dir str) -> !void:
    scope |s|:
        _ = s.spawn(inner_threads, {dir})
        s.start(fails_after, {[]str{dir + '/h1', dir + '/h2'}})

test.eq(nested_threads(dir).unwrap_error(), error.Bad)
test.eq(marked(dir + '/h1.deinit'), true)
test.eq(marked(dir + '/h2.deinit'), true)
test.eq(marked(dir + '/h.after'), false)

os.remove_dir_all(dir)!

--cytest: pass
