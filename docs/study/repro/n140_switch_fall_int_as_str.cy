type V enum:
    case s str
    case c int
    case d
fn g(v V) -> str:
    switch v:
        case .c
        case .s |x|: return x + '!'
        case .d: return 'd'
print(g(.s('abc')))
print(g(.c(123456)))
