use test

-- `switch` and `and` · `or` in functions that run their own code. With `-Dmir -Dno-inline` it is the code generated
-- through the MIR (`src/mir_bc.zig`): the cases, `fallthrough`, ranges, a `switch` value, `break` · `continue` in a case.

fn classify(n int) -> int:
    switch n:
        case 0: return 100
        case 1, 2: return 200
        case 3..5: return 300
        else: return -1

fn grade(n int) -> int:
    r := 0
    switch n:
        case 7:
            r = 7
        case 8:
            x := n * 2
            r = x
        case 9: pass
        else:
            r = -n
    return r

fn tag(n int) -> int:
    return switch n:
        case 1 => 10
        case 2 => 20
        else => 0


fn loopy(n int) -> int:
    s := 0
    for 0..n |i|:
        switch i % 3:
            case 0: continue
            case 1: s += i
            else:
                if i > 10: break
                s += 100
    return s

fn boolsw(a bool, b bool) -> int:
    if a and b: return 1
    if a or b: return 2
    return 3

fn fall(n int) -> int:
    r := 0
    switch n:
        case 0
        case 1:
            r = 11
        else: r = 22
    return r

fn nomatch(n int) -> int:
    r := 5
    switch n:
        case 1: r = 1
        case 2: r = 2
        else: pass
    return r

test.eq(classify(0), 100)
test.eq(classify(2), 200)
test.eq(classify(4), 300)
test.eq(classify(9), -1)
test.eq(grade(7), 7)
test.eq(grade(8), 16)
test.eq(grade(9), 0)
test.eq(grade(3), -3)
test.eq(tag(1), 10)
test.eq(tag(2), 20)
test.eq(tag(3), 0)
test.eq(loopy(20), 1+4+7+10+300)
test.eq(boolsw(true, true), 1)
test.eq(boolsw(true, false), 2)
test.eq(boolsw(false, false), 3)
test.eq(nomatch(1), 1)
test.eq(nomatch(3), 5)
test.eq(fall(0), 11)
test.eq(fall(1), 11)
test.eq(fall(2), 22)

--cytest: pass
