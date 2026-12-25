use test

-- `@set_index` of a `Map` whose value type is a user type is a call that can run code of the program, so the
-- place is marked while it runs. The assignment still checks and destructs the old value.
type K:
    name str

-- A hook that a builtin template can call makes the methods of `Map[str, K]` recorded.
fn (&K) `==`(o &K) -> bool:
    return self.name == o.name

type H:
    m Map[str, K]

h := ^H{m: {}}
h.m['a'] = K{name: 'one'}
h.m['a'] = K{name: 'two'}
global G Map[str, K] = {}
G['b'] = K{name: 'three'}
G['b'] = K{name: 'four'}
test.eq('two', h.m['a'].name)
test.eq('four', G['b'].name)

--cytest: pass
