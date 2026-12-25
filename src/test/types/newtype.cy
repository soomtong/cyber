use test

-- A tuple with one field given by its type alone is a newtype. Its field is `0`.
type UserId(int)

u := UserId{5}
test.eq(u.0, 5)
test.eq(u, UserId{5})
test.eq('%{u}', 'UserId{5}')
test.eq(int(u), 5)

-- Any type can be wrapped. The conversion gives back the field of a number or a `str`.
type Name(str)
type Ratio(float)
type Mask(byte)
type Ids([]int)
type Pick(?int)

test.eq(str(Name{'ab'}), 'ab')
test.eq(float(Ratio{1.5}), 1.5)
test.eq(byte(Mask{65}), 65)
test.eq(Ids{{1, 2}}.0.len(), 2)
test.eq(Pick{none}.0 ?else 3, 3)

-- A newtype of a newtype reads its fields in a chain (the tokenizer reads `0.0` as one number).
type Outer(UserId)
type Outer2(Outer)
o := Outer{UserId{7}}
test.eq(o.0.0, 7)
test.eq(Outer2{o}.0.0.0, 7)

-- `use` gives the newtype the methods of the type it wraps.
type Title(use str)
test.eq(Title{'abc'}.upper(), 'ABC')

-- A newtype is a `Map` key by its field.
names := Map[UserId, str]{}
names[UserId{1}] = 'one'
test.eq(names[UserId{1}], 'one')

-- `with Ops[...]` takes the listed operators of the number type it wraps.
type Meters(float):
    with Ops[`+`, `-`, `<`, `>=`]

a := Meters{1.5}
b := Meters{2}
test.eq(a + b, Meters{3.5})
test.eq(b - a, Meters{0.5})
test.eq(-a, Meters{-1.5})
test.eq(a < b, true)
test.eq(a >= b, false)

-- The operators work through a borrow, like operator methods.
ra := &a
rb := &b
test.eq(ra < rb, true)
test.eq(a < rb, true)
test.eq(ra + b, Meters{3.5})
test.eq(-ra, Meters{-1.5})
ms := []Meters{{1}, {5}}
below := 0
for ms |&m|:
    if m < b:
        below += 1
test.eq(below, 1)

type Count(int):
    with Ops[`+`, `*`, `%`, `<`]

c := Count{1}
c += Count{2}
c *= Count{5}
test.eq(c, Count{15})
test.eq(c % Count{4}, Count{3})

-- A borrowed `<` sorts and finds the largest like a method.
cs := []Count{{3}, {1}, {2}}
cs.sort()
test.eq(cs, {Count{1}, Count{2}, Count{3}})
test.eq(cs.max().?, Count{3})

-- The count of a shift is of the field type.
type Flags(r8):
    with Ops[`&&`, `||`, `~`, `<<`, `>>`]

f := Flags{1} << 3
test.eq(f.0, 8)
test.eq((f || Flags{1}).0, 9)
test.eq((Flags{3} && Flags{1}).0, 1)
test.eq((Flags{3} ~ Flags{1}).0, 2)
test.eq((f >> 2).0, 2)

type Small(i32):
    with Ops[`+`]

test.eq((Small{1} + Small{2}).0, 3)

-- A named field is a newtype too: `with Ops` reads its one field.
type Secs(n float):
    with Ops[`+`]

test.eq((Secs{n: 1} + Secs{n: 2}).n, 3.0)

--cytest: pass
