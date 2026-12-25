use test

-- The result of an `if` expression is not set until a branch sets it: a branch that returns early (`bad()!`) or a
-- fiber cancelled inside a branch does not release it.

global log str = ''

type Res:
    id int

fn (&Res) @deinit():
    log += 'd%{self.id} '

fn mk(id int) -> ^Res:
    return ^Res{id: id}

fn bad() -> !^Res:
    return error.Bad

fn work(c bool) -> !int:
    x := if (c) mk(6) else bad()!
    return x.id

test.eq(6, work(true) !else -1)
test.eq(-1, work(false) !else -1)
test.eq('d6 ', log)

fn hang() -> ^Res:
    suspend
    return mk(7)

fn wait(c bool):
    x := if (c) mk(8) else hang()
    log += 'got%{x.id} '

log = ''
f := fiber wait(false)
_ = f.resume()
test.eq(true, f.cancel())
test.eq('', log)

--cytest: pass
