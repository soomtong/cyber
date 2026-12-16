type R cunion:
    case w i64
    case p Ptr[int]

type R2 cunion:
    case w i64
    case p Ptr[int]
    case v [2]Ptr[int]

type T cstruct:
    w i64
    p Ptr[int]

fn deep(n int) -> int:
    if n == 0:
        return 0
    a := n
    b := n
    c := n
    return deep(n - 1) + a - b + c - n + 1

fn viaU(n int) -> int:
    x := 41
    r := R.p(&x)
    d := deep(n)
    x += 1
    return r.p.* + d - n

fn viaU2(n int) -> int:
    x := 41
    r := R2.p(&x)
    d := deep(n)
    x += 1
    return r.p.* + d - n

fn viaS(n int) -> int:
    x := 41
    r := T{w=0, p=&x}
    d := deep(n)
    x += 1
    return r.p.* + d - n

fn viaP(n int) -> int:
    x := 41
    r := &x
    d := deep(n)
    x += 1
    return r.* + d - n

print(viaU(200000))
