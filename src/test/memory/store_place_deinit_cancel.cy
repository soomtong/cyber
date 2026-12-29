use test

-- A fiber that is cancelled while the old value of a place suspends in its `@deinit`: finding the place took the key
-- `key(1)`, so the cancel does not release it again.
type D:
    n int
fn (&D) @deinit():
    if self.n == 1:
        suspend
fn (&D) @copy() -> D:
    return D{n: self.n}
type E:
    d D
    v int
fn key(i int) -> str:
    return 'a%{i}'
fn mkd(n int) -> D:
    return D{n: n}

global M Map[str, E] = {}
global L Map[str, []D] = {}
global Q Map[str, ^D] = {}
fn field():
    M[key(1)].d = mkd(2)
fn elem():
    L[key(1)][0] = mkd(3)
fn target():
    Q[key(1)].* = mkd(4)

M['a1'] = E{d: mkd(5), v: 0}
L['a1'] = {mkd(6)}
Q['a1'] = ^D{n: 7}
M['a1'].d.n = 1
L['a1'][0].n = 1
Q['a1'].n = 1

fb := fiber field()
_ = fb.resume()
_ = fb.cancel()
fb2 := fiber elem()
_ = fb2.resume()
_ = fb2.cancel()
fb3 := fiber target()
_ = fb3.resume()
_ = fb3.cancel()
-- The places hold the new values.
test.eq(M['a1'].d.n, 2)
test.eq(L['a1'][0].n, 3)
test.eq(Q['a1'].n, 4)

--cytest: pass
