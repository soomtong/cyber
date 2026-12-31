use test

-- The values in the path of a borrow argument are computed at their turn among the arguments, also when the call adds
-- a statement before itself that evaluates the later arguments into hidden locals (N-223).
global Log str = ''
fn pr(i int) -> int:
    Log = Log + '%{i}'
    return i

type N:
    xs []str
fn twof(scope n &N, a int) -> scope &str:
    return &n.xs[0]
fn twor(scope n &^N, a int) -> scope &str:
    return &n.xs[0]

fn main():
    es := []N{N{xs: {'w%{1}'}}}
    test.eq('w1', twof(&es[pr(0)], pr(1)).*)
    test.eq('01', Log)
    rs := []^N{^N{xs: {'w%{1}'}}}
    Log = ''
    test.eq('w1', twor(&rs[pr(0)], pr(1)).*)
    test.eq('01', Log)

    -- A nested index.
    gs := [][]^N{{^N{xs: {'g%{1}'}}}}
    Log = ''
    test.eq('g1', twor(&gs[pr(0)][pr(2) - 2], pr(1)).*)
    test.eq('021', Log)

    -- A borrow call inside the path.
    Log = ''
    test.eq('w1', twor(pickR(&rs, pr(0)), pr(1)).*)
    test.eq('01', Log)

    -- The same after an overload candidate that did not match held the parts.
    Log = ''
    test.eq('w1', twor(&pickL(&rs, pr(0)).*, ov2(maybe(false) ?else 0)).*)
    test.eq('0Pm', Log)
    Log = ''
    test.eq('w1', twor(&pickL(&rs, pr(0)).*, one(maybe(false) ?else 0)).*)
    test.eq('0Pm', Log)

    fb1 := fiber f5()
    _ = fb1.resume()
    _ = fb1.cancel()
    fb2 := fiber f5()
    _ = fb2.resume()
    _ = fb2.resume()
    _ = fb2.cancel()
    fb3 := fiber f5()
    _ = fb3.resume()
    _ = fb3.resume()
    _ = fb3.resume()

fn pickR(scope rs &[]^N, i int) -> scope &^N:
    return &rs[i]
fn pickL(scope rs &[]^N, i int) -> scope &^N:
    Log = Log + 'P'
    return &rs[i]
fn maybe(ok bool) -> ?int:
    Log = Log + 'm'
    return if (ok) 5 else none
fn ov2(s str) -> int:
    return 100
fn ov2(n float) -> int:
    return 200
fn ov2(n int) -> int:
    return n
fn one(n int) -> int:
    return n

-- A fiber canceled in an index or in a later argument leaks nothing.
fn suspI(i int) -> int:
    suspend
    return i
fn f5():
    rs := []^N{^N{xs: {'x-long-padding-padding-padding-%{1}'}}}
    _ = twor(&rs[suspI(0)], suspI(1))

--cytest: pass
