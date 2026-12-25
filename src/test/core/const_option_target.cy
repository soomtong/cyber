use t 'test'
use time

-- A constant goes where an option of its type is expected: a `?T` variable, field, argument or return value.
type Rec:
    name str
    tags [2]str

const Timeout = time.seconds(10)
const R = Rec{name: 'a', tags: [2]str{'x', 'y'}}
const N = 7
const S = 'text'

type Options:
    timeout ?time.Duration = none
    rec     ?Rec = none

fn secs(o Options) -> int:
    if o.timeout |d|:
        return d.secs()
    return -1

fn first(r ?Rec) -> str:
    if r |x|:
        return x.tags[0]
    return '-'

fn get() -> ?Rec:
    return R

var d ?time.Duration = Timeout
t.eq(10, d.?.secs())
t.eq(10, secs({timeout: Timeout}))
t.eq(-1, secs({}))
t.eq('x', first(R))
t.eq('-', first(none))
t.eq('y', get().?.tags[1])
o := Options{rec: R}
t.eq('a', o.rec.?.name)
var n ?int = N
t.eq(7, n.?)
var s ?str = S
t.eq('text', s.?)


-- Constants that hold options.
type P:
    x int
    y ?int
const P1 = P{x: 1, y: 2}
const P2 = P{x: 1, y: none}
const Maybes = [2]?int{1, none}
t.eq(2, P1.y.?)
t.eq(true, P2.y == none)
t.eq(1, Maybes[0].?)
t.eq(true, Maybes[1] == none)
var p ?P = P1
t.eq(2, p.?.y.?)

--cytest: pass
