use test

-- A string literal fits a `?str` in a compile-time value.
type Shape enum:
    case none
    case opt ?str

type P:
    s ?str
    n ?int

fn pick(b bool) -> ?str:
    if b:
        return 'yes'
    return none

const X = Shape.opt('o')
const Y = P{s: '한글', n: 3}
const Z ?str = 'z'
const F = pick(true)
const G = pick(false)
const V = [2]P{P{s: 'a', n: none}, P{s: none, n: 1}}

switch X:
    case .opt |s| => test.eq('o', s.?)
    else => test.fail()
test.eq('한글', Y.s.?)
test.eq(3, Y.n.?)
test.eq('z', Z.?)
test.eq('yes', F.?)
test.assert(G == none)
test.eq('a', V[0].s.?)
test.assert(V[1].s == none)

--cytest: pass
