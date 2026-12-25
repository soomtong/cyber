use test

type Base:
    a int
    s str

fn (&Base) twice() -> int:
    return self.a * 2

fn (&Base) set(n int):
    self.a = n

type H:
    b use Base

global G H = H{b: Base{a: 3, s: 'g'}}

fn read(h ^H) -> int:
    return h.a + h.twice()

fn write(h &&H):
    h.a = 8
    h.set(h.a + 1)
    h.s = h.s + '!'

-- A field of an embedded member is assigned like its own field.
h := H{b: Base{a: 1, s: 'a'}}
h.a = 2
test.eq(2, h.b.a)
h.s = 'b'
test.eq('b', h.b.s)

-- Fields and methods of an embedded member are found through references.
test.eq(6, read(^H{b: Base{a: 2, s: ''}}))
write(&&h)
test.eq(9, h.a)
test.eq('b!', h.s)
hr := &h
hr.a += 4
test.eq(13, h.a)
test.eq(26, hr.twice())
hr.set(5)
test.eq(5, h.b.a)

rh := ^H{b: Base{a: 1, s: ''}}
rh.a = 7
test.eq(14, rh.twice())

G.a = 4
test.eq(8, G.twice())

--cytest: pass
