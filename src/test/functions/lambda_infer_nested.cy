use t 'test'

-- A lambda whose result type is inferred is checked twice, and a lambda inside it is checked again in each check of
-- the lambda around it. Its result type is kept for the next check in the same context (findings O-19).
fn apply(x %T, f Func[fn(T) -> %U]) -> U:
    return f(x)

-- The same inner lambda in the instances of a generic function: the captured `a` has another type in each.
fn wrap(v %T) -> T:
    r := apply(v, |a|):
        b := apply(1, |i|):
            return a
        return b
    return r

t.eq(wrap(3), 3)
t.eq(wrap('s'), 's')
t.eq(wrap(2.5), 2.5)

-- The same inner lambda with other parameter types: one for each overload of `h` that the call tries.
fn h(f Func[fn(str) -> %U]) -> U:
    return f('z')
fn h(f Func[fn(int, int) -> %U]) -> U:
    return f(1, 2)
k := h(|a|):
    w := apply(0, |i|):
        return a
    return w
t.eq(k, 'z')
k2 := h(|a, b|):
    w := apply(0, |i|):
        return a + b
    return w
t.eq(k2, 3)

-- The field default of a template type, initialized in a lambda: the lambda in it has another result type in each
-- instance.
type Box[T Any]:
    v T = apply(0, |i| T(3))
bx := apply(0, |a|):
    b1 := Box[int]{}
    b2 := Box[float]{}
    return b1.v + int(b2.v) + a
t.eq(bx, 6)

-- A lambda in a compile-time block.
cb := apply(1, |a|):
    #if true:
        z := apply(a, |i|):
            return i + 1
        return z
    return 0
t.eq(cb, 2)

-- A lambda in a `#for`: its result type follows the value of `n` in each iteration.
type Foo[const N int]:
    a int
fn (&Foo[]) get() -> int:
    return self.a + #{N}
fr := apply(0, |a|):
    s := 0
    #for 1..4 |n|:
        s += apply(a, |i| Foo[n]{a: i}).get()
    return s
t.eq(fr, 6)

-- A `!` in the inner lambda makes its result type `!int`, in each check of the outer one.
fn ok(x int) -> !int:
    return x
s := apply(0, |x0|):
    y := apply(x0, |x1|):
        return ok(x1)! + 1
    return y! + 1
t.eq(s, 2)
e := apply(0, |x0| apply(ok(x0)! + 1, |x1| ok(x1)! + 1)!)
t.eq(e!, 2)

--cytest: pass
