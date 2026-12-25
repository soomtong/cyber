use test

-- A member of a type that an embedded type embeds in turn is found too.
type Base:
    a int

fn (&Base) twice() -> int:
    return self.a * 2

type Mid:
    k int
    b use Base

fn (&Mid) key() -> int:
    return self.k

type Other:
    a int

type H:
    m use Mid

h := H{m: Mid{k: 1, b: Base{a: 3}}}
test.eq(3, h.a)
test.eq(6, h.twice())
test.eq(1, h.key())
h.a = 5
h.a += 1
test.eq(6, h.m.b.a)

hr := &h
hr.a = 7
test.eq(14, hr.twice())

fn read(x ^H) -> int:
    return x.a + x.twice()

test.eq(21, read(^h))

-- A member of a nearer embedded type comes first, whatever the order of the fields.
type H2:
    m use Mid
    o use Other

h2 := H2{m: Mid{k: 1, b: Base{a: 3}}, o: Other{a: 100}}
test.eq(100, h2.a)
test.eq(6, h2.twice())

-- Three levels.
type Top:
    h use H

top := Top{h: h}
test.eq(7, top.a)
top.a = 8
test.eq(16, top.twice())

--cytest: pass
