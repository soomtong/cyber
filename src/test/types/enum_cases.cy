use test
use time

-- `E.cases()` is every case in the order of declaration.
type Base enum:
    case bin
    case dec
    case hex

fn (Base) name() -> str:
    return switch self:
        case .bin => 'binary'
        case .dec => 'decimal'
        case .hex => 'hexadecimal'

test.eq(Base.cases().len(), 3)
test.eq(Base.cases()[0], Base.bin)
test.eq(Base.cases()[2], Base.hex)
test.eq(Base.cases().index(.dec).?, 1)

names := []str{}
for Base.cases() |b|:
    names += b.name()
test.eq(names.join(' '), 'binary decimal hexadecimal')

-- Reading a case from its name.
fn parse_base(text str) -> ?Base:
    for Base.cases() |b|:
        if b.name() == text:
            return b
    return none
test.eq(parse_base('decimal').?, Base.dec)
test.eq(parse_base('octal'), none)

-- `str(e)` is the text of interpolation, so `join` works.
test.eq(str(Base.dec), 'Base.dec')
test.eq(str(Base.dec), '%{Base.dec}')
test.eq(Base.cases().join(', '), 'Base.bin, Base.dec, Base.hex')
test.eq(time.Weekday.cases()[..2].join(' '), 'Weekday.monday Weekday.tuesday')

-- An enum of a module.
test.eq(time.Weekday.cases().len(), 7)
test.eq(time.Weekday.cases()[6], time.Weekday.sunday)

-- A function that the enum declares is found first.
type One enum:
    case only

fn One :: cases() -> int:
    return 7

test.eq(One.cases(), 7)

-- `from_name` reads a case from its declared name.
type Fruit enum:
    case apple
    case kiwi

test.eq(Fruit.from_name('kiwi').?, Fruit.kiwi)
test.eq(Fruit.from_name('KIWI') == none, true)
test.eq(Fruit.from_name('') == none, true)
test.eq(time.Weekday.from_name('friday').?, time.Weekday.friday)
test.eq(One.from_name('only').?, One.only)

--cytest: pass
