use test
use os
use time

-- A cancel of a scope reaches the threads that the threads of its threads started (N-122): they look at the scopes
-- above them where they wait, also while a thread between computes and can not pass the cancel on. In the first case
-- the middle thread computes for 1.5 s after it started a leaf, and the leaf, which sleeps 300 ms, is cancelled at
-- the deadline.

fn leaf(path str) -> !void:
    os.write_file(path + '.start', 'x')!
    time.sleep(time.millis(300))
    os.write_file(path + '.after', 'x')!

-- Computes for `ms` without a place to wait.
fn busy(ms int):
    start := time.monotonic()
    while (time.monotonic() - start).millis() < ms:
        pass

fn mid(path str) -> !void:
    scope |s|:
        _ = s.spawn(leaf, {path})
        busy(1500)

-- Many leaves under one middle thread, each with its own `await` after an earlier one: a fiber that a result woke
-- goes on to a future that the same cancel ended, and waits there for its own cancel instead of panicking.
fn fan(depth int) -> !int:
    if depth == 0:
        time.sleep(time.millis(5000))
        return 1
    total := 0
    scope |s|:
        parts := []Future[!int]{}
        for 0..3:
            parts += s.spawn(fan, {depth - 1})
        for parts |part|:
            total += part.await()!
    return total

-- `join` of a scope with a deadline of 50 ms fails with `error.TimedOut`.
fn times_out(s &&Scope):
    s.timeout(time.millis(50))
    s.join() !else |err|:
        test.eq(err, error.TimedOut)
        return
    test.fail()

dir := os.make_temp_dir('cy-scope-deep')!
s1 := Scope.new()
_ = s1.spawn(mid, {dir + '/a'})
times_out(&&s1)
-- The leaf stopped at its sleep: it did not wait for the middle thread to pass the cancel on.
test.eq(os.read_file(dir + '/a.after') !else 'none', 'none')
os.remove_dir_all(dir)!

for 0..5:
    s2 := Scope.new()
    _ = s2.spawn(fan, {4})
    times_out(&&s2)

type Mark:
    path str

fn (&Mark) @deinit():
    os.write_file(self.path, 'x') !else |err|:
        panic('Can not write %{self.path}: %{err}')

fn sleeper() -> int:
    time.sleep(time.millis(5000))
    return 1

fn quick() -> int:
    time.sleep(time.millis(30))
    return 2

-- A fiber of a nested scope that an earlier result woke computes, and then awaits a thread that the cancel ended:
-- its scope cancels it there.
fn member(a Future[int], b Future[int], path str) -> !void:
    m := Mark{path = path + '.deinit'}
    _ = a.await()
    busy(200)
    _ = b.await()
    os.write_file(path + '.after', 'x')!

fn nested(path str) -> !int:
    scope |s|:
        a := s.spawn(quick, {})
        b := s.spawn(sleeper, {})
        scope |inner|:
            inner.start(member, {a, b, path})
    return 1

dir2 := os.make_temp_dir('cy-scope-deep')!
s3 := Scope.new()
_ = s3.spawn(nested, {dir2 + '/n'})
times_out(&&s3)
test.eq(os.read_file(dir2 + '/n.deinit') !else 'none', 'x')
test.eq(os.read_file(dir2 + '/n.after') !else 'none', 'none')

-- The thread stops at the end of a block whose thread the cancel ended, though it did not wait there: it would go
-- on with a result that lacks the work of that thread.
fn drops(path str) -> !int:
    scope |s|:
        _ = s.spawn(sleeper, {})
        busy(300)
    os.write_file(path + '.after', 'x')!
    return 1

s4 := Scope.new()
_ = s4.spawn(drops, {dir2 + '/d'})
times_out(&&s4)
test.eq(os.read_file(dir2 + '/d.after') !else 'none', 'none')

-- A thread that a cancelled thread starts to clean up (`@deinit`) is not cancelled with it.
fn flush(path str) -> !void:
    time.sleep(time.millis(20))
    os.write_file(path + '.flushed', 'x')!

type Guard:
    path str

fn (&Guard) @deinit():
    s := Scope.new()
    _ = s.spawn(flush, {self.path})
    s.join() !else |err|:
        panic('flush: %{err}')

fn guarded(path str) -> !void:
    g := Guard{path = path}
    time.sleep(time.millis(5000))

s5 := Scope.new()
_ = s5.spawn(guarded, {dir2 + '/g'})
times_out(&&s5)
test.eq(os.read_file(dir2 + '/g.flushed') !else 'none', 'x')

-- A nested scope whose own deadline was due still sees a cancel of a scope above: at its next `join`, and while it
-- waits for a thread.
fn awaits(a Future[int], path str) -> !void:
    _ = a.await()
    os.write_file(path + '.member', 'x')!

fn nap(ms int) -> !void:
    time.sleep(time.millis(ms))

fn rejoins(path str) -> !int:
    s0 := Scope.new()
    a := s0.spawn(sleeper, {})
    s := Scope.new()
    s.start(nap, {30})
    s.cancel_after(time.millis(10))
    s.join()!
    busy(200)
    s.start(awaits, {a, path})
    s.join()!
    os.write_file(path + '.after', 'x')!
    return 1

s6 := Scope.new()
_ = s6.spawn(rejoins, {dir2 + '/r'})
times_out(&&s6)
test.eq(os.read_file(dir2 + '/r.after') !else 'none', 'none')

fn busy_thread() -> int:
    busy(1500)
    return 1

fn own_deadline(path str) -> !int:
    scope |s|:
        _ = s.spawn(busy_thread, {})
        s.cancel_after(time.millis(20))
    os.write_file(path + '.after', 'x')!
    return 1

s7 := Scope.new()
_ = s7.spawn(own_deadline, {dir2 + '/o'})
times_out(&&s7)
test.eq(os.read_file(dir2 + '/o.after') !else 'none', 'none')
os.remove_dir_all(dir2)!

--cytest: pass
