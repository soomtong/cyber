type V enum:
    case s str
    case c int
    case d
fn f(v V) -> int:
    switch v:
        case .s
        case .c |x|: return x
        case .d: return 3
print(f(.c(7)))
print(f(.s('abc')))
