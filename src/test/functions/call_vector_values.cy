use test

-- Vectors (`[N]T`) in functions that run their own code (with `-Dmir -Dno-inline` the code generated through the
-- MIR, `src/mir_bc.zig`): `init`, elements, and vectors passed and returned by value.

fn three(a int) -> [3]int:
    return {a, a + 1, a + 2}

fn sum3(v [3]int) -> int:
    t := 0
    for 0..3 |i|:
        t += v[i]
    return t

test.eq(sum3(three(4)), 15)

fn bump(v [3]int) -> [3]int:
    w := v
    w[1] = 10
    w[2] += 5
    return w

w := bump(three(1))
test.eq(w[0], 1)
test.eq(w[1], 10)
test.eq(w[2], 8)

-- Narrow elements share a register: they are stored through the vector's address.
fn bytes() -> [5]byte:
    b := [5]byte{1, 2, 3, 4, 5}
    b[4] = b[0] + b[3]
    return b

b := bytes()
test.eq(b[4], 5)
test.eq(b[2], 3)

fn words(a str, c str) -> [2]str:
    return {a + '!', c}

ws := words('hi', 'yo')
test.eq(ws[0], 'hi!')
test.eq(ws[1], 'yo')

type P:
    x int
    y int

fn pts(n int) -> [2]P:
    v := [2]P{{x=n, y=n * 2}, {x=-n, y=0}}
    v[1].y = v[0].y + 1
    return v

ps := pts(3)
test.eq(ps[0].y, 6)
test.eq(ps[1].x, -3)
test.eq(ps[1].y, 7)

--cytest: pass
