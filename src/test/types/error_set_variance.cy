use test

-- The return type of a function type and of a trait method is covariant in its error set: a function that
-- returns a smaller set stands for one that returns a larger set or an open `!T`.
type A error:
    case X

type B error:
    case Y

type AB = A || B

fn ra(s str) -> A!str:
    if s == 'x': return error.X
    return s + '!'

fn ea(n int) -> A:
    return error.X

-- A function symbol for a function type.
var f fn(str) -> !str = ra
test.eq(f('a')!, 'a!')
test.eq(f('x') !else 'e', 'e')
var g fn(str) -> AB!str = ra
test.eq(g('b')!, 'b!')

-- An error value as the return type.
var h fn(int) -> error = ea
test.eq(h(1), error.X)

-- A function pointer in a local, and a closure of a smaller set.
fp := ra
var g2 fn(str) -> AB!str = fp
test.eq(g2('c')!, 'c!')
suffix := '?'
var ca Func[fn(str) -> A!str] = |s| ra(s)! + suffix
var cb Func[fn(str) -> !str] = ca
test.eq(cb('d')!, 'd!?')
test.eq(cb('x') !else 'e', 'e')
fn call_ref(fun &OpaqueFunc[fn(str) -> !str], s str) -> !str:
    return fun.*(s)
test.eq(call_ref(ca, 'f')!, 'f!?')
test.eq(call_ref(&ca, 'x') !else 'e', 'e')

-- An argument.
fn apply(s str, fun fn(str) -> AB!str) -> AB!str:
    return fun(s)
test.eq(apply('e', ra)!, 'e!')
res := apply('x', ra)
test.eq(type.name(type.of(res)), 'AB!str')
test.eq(res !else 'err', 'err')

-- A trait method implemented with a smaller set, through `Dyn` and through a generic function.
type Source trait:
    fn fetch(path str) -> AB!str

type Disk:
    with Source
    n int

fn (&Disk) fetch(path str) -> A!str:
    if path == 'x': return error.X
    return path + '%{self.n}'

d := ^Disk{n = 1}
var src ^Dyn[Source] = d
test.eq(src.fetch('p')!, 'p1')
test.eq(src.fetch('x') !else 'e', 'e')
fn fetch_all(s %T, path str) -> AB!str:
    return s.fetch(path)
test.eq(fetch_all(Disk{n = 2}, 'q')!, 'q2')
test.eq(type.name(type.of(Disk{n = 2}.fetch('q'))), 'A!str')

-- An expression lambda returns the type of its body, a closed set too.
l := fn(s str) => int.parse(s)
test.eq(type.name(type.of(l)), 'fn(str) -> ParseIntError!int')
l2 := fn(s str) => ra(s)
test.eq(type.name(type.of(l2)), 'fn(str) -> A!str')
-- A `!` in the body makes an open result.
l3 := fn(s str) => ra(s)! + '.'
test.eq(type.name(type.of(l3)), 'fn(str) -> !str')

fn map2(xs []str, fun fn(str) -> !%U) -> ![]U:
    var out []U = {}
    for xs |x|:
        out << fun(x)!
    return out
test.eq(map2({'1', '2'}, |s| int.parse(s))!, {1, 2})
test.eq(map2({'3'}, l)!, {3})

--cytest: pass
