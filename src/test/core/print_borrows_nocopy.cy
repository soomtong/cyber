use test

-- `print`, `eprint`, `str` and interpolation read a value that can not be copied through a borrow.
type Box:
    with Display
    m Map[str, int]

fn (&Box) text() -> str:
    return 'box of %{self.m.size()}'

m := Map[str, int]{a: 1}
print(m)
print(m)
eprint(m)
test.eq('%{m} %{m}', "{'a': 1} {'a': 1}")
b := Box{m: Map[str, int]{x: 1, y: 2}}
print(b)
test.eq(str(b), 'box of 2')
test.eq('%{b}, %{b.m.size()}', 'box of 2, 2')
-- A temporary is still moved in.
print(Map[str, int]{z: 3})
test.eq(str(Box{m: Map[str, int]{}}), 'box of 0')
-- The value is still there.
m2 := move m
test.eq(m2['a'], 1)

--cytest: pass
