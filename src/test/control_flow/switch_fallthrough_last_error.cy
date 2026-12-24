type C enum:
    case one
    case two
    case three

fn f(c C) -> int:
    s := 0
    switch c:
        case .one:
            s = 1
        case .two
        case .three
    return s
print(f(.one))

--cytest: error
--CompileError: A `case` without a body falls through to the next one, but no `case` follows it.
--
--@MainPath():12:9:
--        case .three
--        ^~~~
--
