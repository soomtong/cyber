fn f(n int) -> int:
    return switch n:
        case 1 => 10
        case 2
        else => 30
print(f(2))

--cytest: error
--CompileError: A `case` without a body falls through to the next one, but no `case` follows it.
--
--@MainPath():4:9:
--        case 2
--        ^~~~
--
