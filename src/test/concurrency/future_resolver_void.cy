use t 'test'

-- A `FutureResolver[void]` completes without a value, in time for a fiber that waits and for a later `await`.
global log []str = {}

fn wait(fut Future[void]) -> !void:
    fut.await()
    log << 'waited'

fn finish(r ^FutureResolver[void]) -> !void:
    log << 'complete'
    r.complete()

r := ^FutureResolver.new(void)
fn run(r ^FutureResolver[void]) -> !void:
    scope |s|:
        s.start(wait, {r.future()})
        s.start(finish, {r})
run(r)!
t.eq({'complete', 'waited'}, log)
r.future().await()
switch r.future().outcome():
    case .done: pass
    else: t.fail('not done')

--cytest: pass
