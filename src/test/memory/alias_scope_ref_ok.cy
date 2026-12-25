-- Borrows that `scope` calls return through references, used where nothing changes their places (N-16).
type H:
    xs []str

fn (scope &H) first() -> scope &str:
    return &self.xs[0]

fn first_of(scope hr &^H) -> scope &str:
    return &hr.xs[0]

fn opt_of(scope hr &^H) -> scope ?&str:
    return &hr.xs[0]

fn len_of(hr &^H) -> int:
    r := first_of(hr)
    return r.len()

h := ^H{xs: {'abc'}}
h2 := h
hs := [](^H){h}

-- A borrow of a reference, an element, and a call argument that runs no code of the program.
p := &h
r := first_of(p)
print(r.len())
print(len_of(&h))
print(first_of(&hs[0]).len())
print(hs[0].first().len())

-- A capture: the place can change after the body.
if (opt_of(&h)) |r2|:
    print(r2.len())
h2.xs = {'de'}

-- A branch of an `if` expression: the place can change after the last use of the local.
c := true
r3 := if (c) first_of(&h) else h.*.first()
print(r3.len())
h2.xs = {'f'}

n := 0
while (if (n < 2) opt_of(&h) else none) |r4|:
    print(r4.len())
    n += 1
h2.xs = {'gh'}
print(h.xs[0])

-- A capture inside the body of another: the borrows of the outer head are not the inner capture's.
x := 5
if (?&str(&h.xs[0])) |r5|:
    print(r5.len())
    if (if (c) ?&int(&x) else none) |q|:
        print(q.*)

-- A `scope` function that returns a local inside such a body.
fn pick(scope hr &^H, other ^H) -> scope &str:
    kept := &hr.xs[0]
    if (if (true) opt_of(&other) else none) |q2|:
        print(q2.len())
        return kept
    return kept
print(pick(&h, h2).len())

-- A call before the `scope` call in the statement, or one that the result is read in first.
fn grow(n ^H) -> int:
    n.xs = {'abc'}
    return 0

fn take(s &str, k int) -> int:
    return s.len() + k

fn add2(a int, b int) -> int:
    return a + b

g, f := grow(h2), first_of(&h)
print(f.len() + g)
print(add2(first_of(&h).len(), grow(h2)))
print(take(first_of(&h), 1))
m, n2 := first_of(&h), 3
print(m.len() + n2)

-- An option of a borrow in the block of the mark.
var out ?&str = none
out = first_of(&h)
print(out.?.len())
if true:
    var o2 ?&str = none
    o2 = first_of(&h)
    print(o2.?.len())

-- A call of one branch does not come after the borrow of another branch.
b1 := if (true) &h.xs[0] else first_of(&h)
b2 := if (false) first_of(&h) else h.*.first()
b3 := opt_of(&h) ?else first_of(&h)
b4 := switch 1:
    case 0 => first_of(&h)
    else => h.*.first()
print(b1.len() + b2.len() + b3.len() + b4.len())

--cytest: pass
