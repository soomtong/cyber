use test
use time

-- A fiber that is cancelled inside `join` of a shared scope leaves the scope ready for another `join`, which runs
-- the fibers that are left.
fn sleeper(log ^ArrayStore[str]):
    time.sleep(time.millis(100))
    log << 'sleeper done'

fn inner(sc ^Scope, log ^ArrayStore[str]) -> !void:
    sc.*.start(sleeper, {log})
    sc.*.join()!

fn run(sc ^Scope, log ^ArrayStore[str]) -> !void:
    scope |s|:
        s.timeout(time.millis(20))
        s.start(inner, {sc, log})

log := ^ArrayStore[str]{}
sc := ^Scope.new()
run(sc, log) !else |e|:
    log << 'run: %{e}'
test.eq(1, sc.active())
sc.*.join()!
test.eq(0, sc.active())
test.eq(2, log.len())
test.eq('run: error.TimedOut', log[0])
test.eq('sleeper done', log[1])

--cytest: pass
