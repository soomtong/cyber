-- N-171: 7이 나와야 한다. `case .s |&x|`가 빌린 payload를 case 본문이 다른 참조로 바꿔도 막지 않는다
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
b := ^B{c=Ch.s({7, 8})}
f(b, b)
