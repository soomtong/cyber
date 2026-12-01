use test

-- An `else if` chain whose first branch is a result: the other branches convert to it (a payload, a literal), and
-- results of other error sets join to the wider type.
fn open() -> !int:
    return error.Bad

c := true
d := false

r := if (d) open() else if (c) 3 else open()
test.eq(r!, 3)
r2 := if (d) open() else if (c) error.Q else 4
test.eq(r2 !else 8, 8)

type A error:
    case X
    case Y

fn fa() -> A!int:
    return error.X

fn fok() -> A!int:
    return 5

fn sa(ok bool) -> A!str:
    if ok: return 'text ' + 'a'
    return error.Y

fn so(ok bool) -> !str:
    if ok: return 'text ' + 'o'
    return error.Bad

r3 := if (d) sa(true) else if (c) 'lit' + 'x' else sa(false)
test.eq(type.name(type.of(r3)), 'A!str')
test.eq(r3!, 'litx')
r4 := if (d) fa() else if (c) error.Y else fok()
test.eq(r4 !else 7, 7)
r5 := if (d) sa(true) else if (c) so(true) else sa(false)
test.eq(type.name(type.of(r5)), '!str')
test.eq(r5!, 'text o')
r6 := if (d) sa(true) else if (d) so(true) else 'end'
test.eq(r6!, 'end')

-- A parenthesized `if` in an `else` or in a branch of an `else if` joins like a bare `else if`.
type B error:
    case Z

fn sb() -> B!str:
    return error.Z

r7 := if (d) sa(true) else (if (c) 'lit' else sa(false))
test.eq(type.name(type.of(r7)), 'A!str')
test.eq(r7!, 'lit')
r8 := if (d) sa(true) else if (c) (if (c) sb() else 'x') else sa(false)
test.eq(type.name(type.of(r8)), '!str')
test.eq(r8 !else 'e', 'e')
r9 := if (d) sa(true) else ((if (d) so(true) else 'end'))
test.eq(r9!, 'end')

--cytest: pass
