use test

-- The tests of a rune by Unicode, Go's names.
fn r(s str) -> r32:
    return s.rune_at(0)

test.eq(r('a').is_letter(), true)
test.eq(r('É').is_letter(), true)
test.eq(r('세').is_letter(), true)
test.eq(r('Ж').is_letter(), true)
test.eq(r('7').is_letter(), false)
test.eq(r('_').is_letter(), false)

test.eq(r('7').is_digit(), true)
test.eq(r('٧').is_digit(), true)
test.eq(r('½').is_digit(), false)
test.eq(r('½').is_number(), true)
test.eq(r('Ⅻ').is_number(), true)
test.eq(r('x').is_number(), false)

test.eq(r(' ').is_space(), true)
test.eq(r('\t').is_space(), true)
test.eq(r('\n').is_space(), true)
test.eq(r('　').is_space(), true)
test.eq(r('x').is_space(), false)

test.eq(r('É').is_upper(), true)
test.eq(r('é').is_upper(), false)
test.eq(r('é').is_lower(), true)
test.eq(r('세').is_upper(), false)
test.eq(r('세').is_lower(), false)

test.eq(r('!').is_punct(), true)
test.eq(r('«').is_punct(), true)
test.eq(r('。').is_punct(), true)
test.eq(r('+').is_punct(), false)
test.eq(r('$').is_punct(), false)

-- The simple case mapping, one rune to one.
test.eq(r('é').upper(), r('É'))
test.eq(r('É').lower(), r('é'))
test.eq(r('ß').upper(), r('ß'))
test.eq(r('세').upper(), r('세'))
test.eq(r('Σ').lower(), r('σ'))

-- `str(runes)` makes the string once.
var rs []r32 = {}
for 'Héllo, 세계!'.runes() |c|:
    rs += c
rs.reverse()
test.eq(str(rs), '!계세 ,olléH')
test.eq(str(rs[..2]), '!계')
test.eq(str([]r32{}), '')

up := []r32{}
for 'straße é'.runes() |c|:
    up += c.upper()
test.eq(str(up), 'STRAßE É')

-- `split()` splits at runs of white space and leaves out empty strings.
test.eq('  a b\t\nc '.split(), {'a', 'b', 'c'})
test.eq(''.split(), []str{})
test.eq('   '.split(), []str{})
test.eq('세계　만세 x'.split(), {'세계', '만세', 'x'})
test.eq('one'.split(), {'one'})
-- U+00A0 is white space too.
test.eq('a b'.split().len(), 2)

--cytest: pass
