fn name(x int) -> str:
    return switch x:
        case 0:
            print('zero')
        else => 'n'

--cytest: error
--CompileError: A case of a `switch` expression gives a value, `case {cond} => {expr}`, or leaves with `return`, `break`, `continue` or a call that does not return, such as `panic`.
--
--@MainPath():3:9:
--        case 0:
--        ^~~~~~~
--