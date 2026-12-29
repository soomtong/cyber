-- A list literal moves the values that it makes into the list: `@copy` and `@deinit` of the program run for them once
-- (N-251). A type with `@deinit` alone is `NoCopy` (N-260): it goes into an `Array` or a `Buffer`, which move it. A list
-- made from a span that the program keeps copies it.
use test

global made int = 0
global copied int = 0
global gone int = 0

type D:
    n int
fn (&D) @deinit():
    gone += 1
fn mkD(n int) -> D:
    made += 1
    return D{n: n}

type C:
    n int
fn (&C) @copy() -> C:
    copied += 1
    return C{n: self.n}
fn (&C) @deinit():
    gone += 1
fn mkC(n int) -> C:
    made += 1
    return C{n: n}

fn lists():
    xs := Array[D]{mkD(1), mkD(2)}
    test.eq(0, gone)
    ys := Array[D]{mkD(3)}
    cs := []C{mkC(4), mkC(5)}
    test.eq(0, copied)
    test.eq(0, gone)
    test.eq(5, cs[1].n + xs[1].n + ys[0].n - 5)
    bs := Buffer[D]{mkD(6)}
    ns := [][]C{{mkC(7)}, {}}
    is := {mkC(8)}
    test.eq(0, gone)
    test.eq(8, is[0].n + ns[0][0].n + bs[0].n - 13)

global GD Array[D] = {mkD(9)}

made = 0
lists()
test.eq(8, made)
test.eq(8, gone)
test.eq(9, GD[0].n)

-- `@init_sequence` called by the program copies the elements.
fn copies():
    cs := []C{mkC(1), mkC(2)}
    ds := Slice[C].@init_sequence(cs.span())
    test.eq(2, copied)
    test.eq(2, ds[1].n)

made = 0
copied = 0
gone = 0
copies()
test.eq(4, gone)

--cytest: pass
