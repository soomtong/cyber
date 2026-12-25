-- N-171(고침): `c.c = Ch.n(5)`에서 panic해야 한다. 고치기 전에는 해제된 메모리를 읽었다
type Ch enum:
    case s []int
    case n int
type B:
    with NoCopy
    c Ch
fn f(b ^B, c ^B):
    switch b.c:
        case .s |&x|:
            y := &x[0]
            c.c = Ch.n(5)
            print(y.*)
        else: pass
b := ^B{c: Ch.s({7, 8})}
f(b, b)
