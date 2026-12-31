use test

-- `meta.choice_tag` at compile time reads the tag and frees the choice it evaluated (N-314).
use meta
type S:
    a int
    b int
    c int
    d int
    e int
type Tag enum:
    case a int
    case b S
    case c str
fn tb() -> Tag:
    return Tag.b({a: 1, b: 2, c: 3, d: 4, e: 5})
fn f() -> int:
    t := tb()
    x := meta.choice_tag(t)
    y := meta.choice_tag(t)
    u := Tag.c('a' + 'bcdefghijklmnopqrstuvwxyz0123456789')
    z := meta.choice_tag(u)
    w := meta.choice_tag(Tag.a(3))
    if x == y and z == Tag.Tag.c and w == Tag.Tag.a:
        return 5
    return 0
const A = f()
test.eq(5, A)

--cytest: pass
