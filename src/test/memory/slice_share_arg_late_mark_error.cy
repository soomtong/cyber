-- A call whose shared argument points into a list that an exclusive one can free (`&zs[0]` with `&&row`, which can be a
-- copy of `zs`) marks the list while it runs. The mark is a statement before the call. When a later argument runs code
-- that must stay after an earlier one (`count()` after `grow(&other)`), the statement would change the order, so the
-- call is refused (N-372). It ran without the mark, and a `row` that shared the buffer of `zs` could free it.
type It:
    s str

global n []int = {0}

fn grow(scope o &It) -> scope &It:
    n << 0
    return o

fn count() -> int:
    return n.len()

fn link(o &It, row &&[]It, c int, b &It):
    row.* << It{s: b.s}

fn main():
    other := It{s: 'z'}
    zs := []It{It{s: 'x'}}
    row := zs
    link(grow(&other), &&row, count(), &zs[0])

--cytest: error
--CompileError: `zs[0]` can point into a list that another argument of the call can free. The mark that the call needs is a statement before it, which would run an argument before an earlier one that runs code. Evaluate the arguments that run code into locals before the call.
--
--@MainPath():24:40:
--    link(grow(&other), &&row, count(), &zs[0])
--                                       ^~~~~~
--
