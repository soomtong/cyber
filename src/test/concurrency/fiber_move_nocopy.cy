use t 'test'

-- A `NoCopy` value moves into a fiber: `fiber f(move x)` and `s.start(f, {move x})`. It lives until the entry function
-- returns or the fiber is cancelled, and is destructed once. Before, both were the compile error 'Cannot copy ...'.
global log []str = {}

type Res:
    with NoCopy
    name str

fn (&Res) @deinit():
    log << 'free ' + self.name

fn take() -> []str:
    res := log
    log = {}
    return res

fn use_it(r Res, n int):
    log << 'start %{r.name}'
    for 0..n:
        suspend
    log << 'end %{r.name}'

fn fails(r Res) -> !void:
    log << 'start %{r.name}'
    return error.Boom

-- A fiber of its own.
fn run():
    f := fiber use_it(Res{name: 'a'}, 1)
    while f.resume() != .done:
        log << 'wait'
run()
t.eq({'start a', 'wait', 'end a', 'free a'}, take())

-- One that is cancelled where it waits, and one that never started.
fn cancel(started bool):
    r := Res{name: 'b'}
    f := fiber use_it(move r, 9)
    if started:
        _ = f.resume()
    t.eq(true, f.cancel())
cancel(true)
t.eq({'start b', 'free b'}, take())
cancel(false)
t.eq({'free b'}, take())

-- Fibers of a scope.
fn in_scope() -> !void:
    c := Res{name: 'c'}
    scope |s|:
        s.start(use_it, {move c, 1})
        s.start(use_it, {Res{name: 'd'}, 0})
in_scope()!
t.eq({'start c', 'start d', 'end d', 'free d', 'end c', 'free c'}, take())

-- After an error the others are cancelled.
fn in_failing_scope() -> !void:
    scope |s|:
        s.start(use_it, {Res{name: 'e'}, 9})
        s.start(fails, {Res{name: 'f'}})
t.eq(error.Boom, in_failing_scope().unwrap_error())
t.eq({'start e', 'start f', 'free f', 'free e'}, take())

-- An argument that can be copied stays with the caller.
fn both(xs []int, r Res):
    log << '%{xs.len()} %{r.name}'
fn keeps() -> !void:
    xs := {1, 2, 3}
    scope |s|:
        s.start(both, {xs, Res{name: 'g'}})
    t.eq(3, xs.len())
keeps()!
t.eq({'3 g', 'free g'}, take())

--cytest: pass
