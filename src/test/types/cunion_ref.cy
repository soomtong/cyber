use test

type P cstruct:
    x int
    y int

type U cunion:
    case w i64
    case b byte
    case f float
    case p P

global G U = U.w(0)

fn read(u ^U) -> int:
    return u.w

fn write(u &U, n int):
    u.w = n

-- A case is assigned in place, at the start of the union like C.
u := U.w(0x1234)
u.b = 1
test.eq(0x1201, u.w)

-- A case is read and assigned through a reference.
ur := &u
test.eq(0x1201, ur.w)
ur.w += 5
test.eq(0x1206, u.w)
write(&u, 7)
test.eq(7, u.w)
u.f = 2.5
test.eq(2.5, ur.f)

ru := ^U.w(9)
test.eq(9, read(ru))
ru.w = 10
test.eq(10, ru.w)

G.w = 8
G.w += 1
test.eq(9, G.w)
gr := &G
gr.b = 2
test.eq(2, G.w)

-- A field of a struct case is assigned in place.
v := U.p(P{x: 1, y: 2})
v.p.y = 9
vr := &v
vr.p.x += 10
test.eq(11, v.p.x)
test.eq(9, vr.p.y)

--cytest: pass
