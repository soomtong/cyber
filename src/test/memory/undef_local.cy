use test

-- A local of a type that needs cleanup, declared with `undef`, has no value until its first assignment: that
-- assignment destructs nothing (N-120), the later ones destruct the old value, and a local that never got one is
-- not destructed.

type R:
    name str
    n    int

fn values(c bool) -> int:
    var s str = undef
    s = if (c) 'abc' + 'd' else 'x'
    s = s + '!'
    var r R = undef
    r = {name: 'nm' + 'x', n: 2}
    r = {name: 'other', n: 3}
    var never str = undef
    var l []str = undef
    l = []str{'a' + 'b'}
    l = l + []str{'c'}
    return s.len() + r.name.len() + l.len()

-- A local declared inside a loop gets no value from the last round.
fn rounds() -> int:
    sum := 0
    for 0..3 |i|:
        var s str = undef
        s = 'x' + '%{i}'
        sum += s.len()
    return sum

test.eq(values(true), 12)
test.eq(values(false), 9)
test.eq(rounds(), 6)

-- `Vector.**` of a type that needs cleanup writes its result in place.
v := [2]str{'a' + 'b', 'c' + 'd'}
w := v ** 2
test.eq(w[3], 'cd')

--cytest: pass
