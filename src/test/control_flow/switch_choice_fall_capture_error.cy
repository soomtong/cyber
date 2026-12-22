type V enum:
    case n int
    case s str

fn f(v V) -> str:
    switch v:
        case .n
        case .s |x|: return x + '!'

print(f(.n(123456)))

--cytest: error
--CompileError: One capture takes payloads of one type: `.n` has `int` and `.s` has `str`. Give each its own `case`, or leave out the capture.
--
--@MainPath():8:14:
--        case .s |x|: return x + '!'
--             ^~
--
