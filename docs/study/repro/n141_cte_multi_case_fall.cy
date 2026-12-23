type V enum:
    case a int
    case b int
    case c int
    case d
fn f(v V) -> int:
    switch v:
        case .a, .b
        case .c |x|: return x
        case .d: return 3
const A = f(V.b(5))
print(A)
print(f(V.b(5)))
