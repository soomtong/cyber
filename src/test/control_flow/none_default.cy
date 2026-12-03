use test

-- `x !else none` and `if (c) x else none` give `?T` without a target type.
fn parse(t str) -> ?int:
    return int.parse(t) !else none

test.eq(parse('x'), none)
test.eq(parse('12').?, 12)

var a ?int = int.parse('x') !else none
test.eq(a, none)
b := int.parse('5') !else none
test.eq(b.?, 5)
test.eq(type.name(type.of(b)), '?int')

c := if (true) 'a' else none
test.eq(c.?, 'a')
d := if (false) 'a' else (none)
test.eq(d, none)
test.eq(type.name(type.of(d)), '?str')

-- A lambda gives the type to a template parameter.

fn find(items []str, f Func[fn(str) -> ?%T]) -> ?T:
    for items |s|:
        if f(s) |v|:
            return v
    return none

test.eq(find({'a', 'bb', 'ccc'}, |s| if (s.len() > 1) s else none).?, 'bb')
test.eq(find({'a', '7'}, |s| int.parse(s) !else none).?, 7)

-- A heap value in the payload.
fn word(t str) -> !str:
    if t.len() == 0:
        return error.Empty
    return t.upper()

w := word('') !else none
test.eq(w, none)
test.eq((word('ok') !else none).?, 'OK')

--cytest: pass
