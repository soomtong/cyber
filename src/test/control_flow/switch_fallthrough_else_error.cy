fn f(n int) -> int:
    return switch n:
        case 1 => 10
        case 2
        else => 30
print(f(2))

--cytest: error
--CompileError: A case without a body needs a `case` after it to fall through to.
--
--@MainPath():4:9:
--        case 2
--        ^~~~
--
