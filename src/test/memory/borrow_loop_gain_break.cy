-- A borrow that a local declared before a loop gets right before a `break` does not reach the next iteration of
-- that loop.
use t 'test'

fn first_long(xs []str) -> str:
    var hit ?&str = none
    var i int = 0
    while i < xs.len():
        if hit == none and xs[i].len() > 1:
            hit = &xs[i]
            -- Done.
            break
        i += 1
    if hit |h|:
        return h.*
    return ''

t.eq(first_long({'a', 'bb', 'ccc'}), 'bb')

--cytest: pass
