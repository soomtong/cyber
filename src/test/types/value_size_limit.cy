use test
type S struct:
    a [4000]int
    b [4190]int
    c int
var s S = undef
s.c = 42
s.b[4189] = 7
test.eq(42, s.c)
p := ^s
test.eq(42, p.c)
test.eq(7, p.b[4189])
p.c = 43
test.eq(43, p.c)
var bs [65535]byte = undef
bs[65534] = 9
test.eq(9, bs[65534])
fn ret() -> [8191]int:
    var a [8191]int = undef
    a[8190] = 3
    return a
x := ret()
test.eq(3, x[8190])
q := ^x
test.eq(3, q.*[8190])
o := ?[8190]int(none)
test.eq(true, o == none)

-- Field addresses past 32767 bytes: `add_i16` sign-extends its offset.
pc := &p.c
test.eq(43, pc.*)
pc.* = 5
test.eq(5, p.c)
pb := &p.b[4189]
pb.* = 11
test.eq(11, p.b[4189])
fn field_c(r &S) -> int:
    q := &r.c
    return q.*
fn last_b(r ^S) -> int:
    q := &r.b[4189]
    return q.*
test.eq(5, field_c(&p.*))
test.eq(11, last_b(p))
j := 4188
p.b[j] = 12
test.eq(12, p.b[j])

-- An unaligned field past 32767 bytes of a value local.
type U struct:
    a [40000]byte
    b byte
    c i32
    d [20000]byte
var u U = undef
u.b = 7
u.c = 9
ub := &u.b
test.eq(7, ub.*)
uc := &u.c
test.eq(9, uc.*)
print('ok')

--cytest: pass
