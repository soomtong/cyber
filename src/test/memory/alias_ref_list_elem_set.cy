-- Setting an element of a list behind a reference, also a captured one, is not checked through the receiver
-- (N-52 review).
use t 'test'

type E:
    name str
    tags []str

fn f():
    xs := ^[]E{E{name: 'a', tags: {'t'}}}
    g := fn():
        xs[0] = E{name: 'cap', tags: {}}
    g()
    t.eq(xs[0].name, 'cap')
    xs[0] = E{name: 'ref', tags: {}}
    t.eq(xs[0].name, 'ref')

f()

--cytest: pass
