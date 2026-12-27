use test

n := symbol.Tiger
test.eq(53, as n)
-- `int(x)` and `as` give the id of a symbol, an error and a value of an error set. It does not convert by itself (N-235,
-- `symbol_to_int_error.cy`, `error_to_int_error.cy`).
type SymErr error:
    case Tiger
test.eq(as[int] n, int(n))
test.eq(as[int] error.Tiger, int(error.Tiger))
test.eq(int(error.Tiger), int(SymErr.Tiger))
test.eq(int(error.Tiger), as[int] SymErr.Tiger)
-- A `case` takes names of the same kind. An `error` matches a value of an error set.
picked := switch error.Tiger:
    case SymErr.Tiger => 'set'
    else => 'none'
test.eq('set', picked)
picked = switch n:
    case symbol.Lion => 'lion'
    case symbol.Tiger => 'tiger'
    else => 'none'
test.eq('tiger', picked)

--cytest: pass