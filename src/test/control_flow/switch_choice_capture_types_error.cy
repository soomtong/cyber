type V enum:
    case a int
    case b float

fn f(v V) -> int:
    switch v:
        case .a, .b |x|: return 1

print(f(.a(1)))

--cytest: error
--CompileError: One capture takes payloads of one type: `.a` has `int` and `.b` has `float`. Give each its own `case`, or leave out the capture.
--
--@MainPath():7:18:
--        case .a, .b |x|: return 1
--                 ^~
--
