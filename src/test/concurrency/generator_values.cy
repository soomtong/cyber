use test

-- Generators whose frames hold values of several kinds across `yield` (with `-Dno-inline` the code
-- generated through the MIR, `src/mir_bc.zig`): multi-register yields, managed locals that live across a `yield`,
-- the deinit code of a generator dropped while it is suspended, the end of a generator with a value, and a
-- generator function called through a function value.

global Log ^ArrayStore[str] = ^{}

type Note:
    name str

fn (&Note) @deinit():
    Log << 'drop ' + self.name

type Point:
    x int
    y int
    tag str

-- A `?Point` is wider than the generator pointer: the return slot holds both.
generator fn points(n int, tag str) -> Point:
    prefix := tag + '-'
    for 0..n |i|:
        label := prefix + '%{i}'
        if i % 2 == 0:
            yield Point{x: i, y: i * i, tag: label}
        else:
            yield Point{x: -i, y: 0, tag: label}
    return Point{x: 100, y: 100, tag: prefix + 'end'}

fn collect(n int) -> str:
    out := ''
    g := points(n, 'p')
    -- `n` yields and the value of the `return`.
    for 0..n + 1:
        p := g.next().?
        out += '%{p.x},%{p.y},%{p.tag} '
    -- One more `next` returns `none` and ends the generator.
    test.eq(g.status(), .suspended)
    test.eq(g.next() == none, true)
    test.eq(g.status(), .done)
    return out

test.eq(collect(3), '0,0,p-0 -1,0,p-1 2,4,p-2 100,100,p-end ')
test.eq(collect(0), '100,100,p-end ')

-- A `for` loop and `collect()` take the value of the `return` and stop at the `none` after it.
fn loop_tags(n int) -> str:
    out := ''
    for points(n, 'q') |p|:
        out += p.tag + ' '
    return out

test.eq(loop_tags(2), 'q-0 q-1 q-end ')
test.eq(loop_tags(0), 'q-end ')
test.eq(points(2, 'r').collect().len(), 3)

-- Dropped while suspended: the deinit code at the `yield` destructs the locals alive there, the ones declared
-- before it and in the loop. Dropped before the first `next`: the deinit code at the start destructs the
-- parameters.
generator fn notes(first Note, n int) -> int:
    second := Note{name: 'second'}
    for 0..n |i|:
        inner := Note{name: 'inner%{i}'}
        yield i

fn drop_after(k int) -> int:
    g := notes(Note{name: 'first'}, 5)
    sum := 0
    for 0..k:
        sum += g.next().?
    return sum

test.eq(drop_after(2), 1)
-- `inner0` ended with its loop round, then the deinit code at the `yield`.
test.eq(Log.len(), 4)
test.eq(Log[0], 'drop inner0')
test.eq(Log[1], 'drop inner1')
test.eq(Log[2], 'drop second')
test.eq(Log[3], 'drop first')

Log = ^{}
test.eq(drop_after(0), 0)
test.eq(Log.len(), 1)
test.eq(Log[0], 'drop first')

-- Run to the end: every local is destructed by the body.
Log = ^{}
g := notes(Note{name: 'first'}, 2)
test.eq(g.next().?, 0)
test.eq(g.next().?, 1)
test.eq(g.next(), ?int(none))
test.eq(Log.len(), 4)
test.eq(Log[0], 'drop inner0')
test.eq(Log[1], 'drop inner1')
test.eq(Log[2], 'drop second')
test.eq(Log[3], 'drop first')

-- Through a function value: the call reserves the generator's wide return slot (`emit.callRetSlotType`), so its
-- frame does not overwrite the caller's locals.
type PointFn = fn(int, str) -> Point
type MakePoints = fn(int, str) -> ^Generator[PointFn]

fn via_value(make MakePoints) -> str:
    a := 11
    b := 22
    c := 33
    d := 44
    g := make(2, 'q')
    out := ''
    for 0..3:
        p := g.next().?
        out += '%{p.x}:%{p.tag} '
    return out + '%{a} %{b} %{c} %{d}'

test.eq(via_value(points), '0:q-0 -1:q-1 100:q-end 11 22 33 44')
--cytest: pass
