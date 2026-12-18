use test

-- Functions with more than 8 parameters are not inlined, so their own code runs. In the MIR generator that is the code
-- generated through the MIR (`src/mir_bc.zig`).

fn fill(a r64, p1, p2, p3, p4, p5, p6, p7, p8 int) -> r64:
    var x r64 = 0xffffffffffffffff
    var y r64 = 0xffffffffffffffff
    return x ~ a ~ y ~ x

fn addr(a r64, p1, p2, p3, p4, p5, p6, p7, p8 int) -> r64:
    return a + 100000

fn addk(a i8, p1, p2, p3, p4, p5, p6, p7, p8 int) -> i8:
    return a + -1

fn sum_step(n int, p1, p2, p3, p4, p5, p6, p7, p8 int) -> int:
    s := 0
    for (0..n).step_by(3) |i|:
        s += i
    for n..>0 |j|:
        s += j
    for (n..>=0).step_by(4) |k|:
        s += k * 100
    for 0..=n |m|:
        s += m * 1000
    return s

fn loops(n int, p1, p2, p3, p4, p5, p6, p7, p8 int) -> int:
    acc := 0
    for 0..n |i|:
        if i % 2 == 0:
            continue
        j := 0
        while j < i:
            j += 1
            if j == 3:
                break
        acc += j
    return acc

test.eq(fill(0, 1, 2, 3, 4, 5, 6, 7, 8), 0xffffffffffffffff)
test.eq(addr(1, 1, 2, 3, 4, 5, 6, 7, 8), 0x186a1)
test.eq(addk(5, 1, 2, 3, 4, 5, 6, 7, 8), 4)
test.eq(sum_step(10, 1, 2, 3, 4, 5, 6, 7, 8), 18 + 55 + 1800 + 55000)
test.eq(loops(8, 1, 2, 3, 4, 5, 6, 7, 8), 10)

--cytest: pass
