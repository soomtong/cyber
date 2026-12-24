-- A `.name` line at the indent of the cases is not part of the case before.
fn f(x int) -> int:
    switch x:
        case 1:
            return 0
        case 2: return 'ab'
        .len()
        else:
            return 0

--cytest: error
--ParseError: Expected a `case` or an `else` block.
--
--@MainPath():7:9:
--        .len()
--        ^
--
