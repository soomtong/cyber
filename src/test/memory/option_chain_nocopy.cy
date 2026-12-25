use test

-- `?.` on a `NoCopy` option. A variable is read in place: the option stays in the variable. A new option is held
-- for the chain, and its payload moves to a method that takes `self` by value.

global log str = ''

type R struct:
    with NoCopy
    id int
    data []int

fn (&R) @deinit():
    log += 'd%{self.id} '

fn (R) eat() -> int:
    return self.id

fn (&R) first() -> ?int:
    if self.data.len() == 0:
        return none
    return self.data[0]

fn mk(id int) -> ?R:
    if id == 0:
        return none
    return R{id: id, data: {id * 10}}

test.eq(1, mk(1)?.eat() ?else 0)
test.eq('d1 ', log)
test.eq(20, mk(2)?.first() ?else 0)
test.eq('d1 d2 ', log)
test.eq(true, mk(0)?.first() == none)
test.eq(3, mk(3)?.id ?else 0)
test.eq('d1 d2 d3 ', log)

log = ''
var o ?R = R{id: 4, data: {}}
test.eq(true, o?.first() == none)
test.eq(4, o?.id ?else 0)
test.eq(0, o?.data.len() ?else -1)
-- Still in `o`.
test.eq(4, o.?.id)
test.eq('', log)

--cytest: pass
