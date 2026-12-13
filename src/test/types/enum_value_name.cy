use test

-- `e.name()` is the case as declared, without the type. An enum's own `name` comes first.
type Fruit enum:
    case apple
    case kiwi

test.eq('kiwi', Fruit.kiwi.name())
f := Fruit.apple
test.eq('apple', f.name())
test.eq('apple kiwi', '%{Fruit.apple.name()} %{Fruit.kiwi.name()}')
test.eq('Fruit.kiwi', str(Fruit.kiwi))
names := []str{}
for Fruit.cases() |c|:
    names += c.name()
test.eq_slice([]str{'apple', 'kiwi'}, names)

type Base enum:
    case bin
    case hex

fn (Base) name() -> str:
    return switch self:
        case .bin => 'binary'
        case .hex => 'hexadecimal'

test.eq('hexadecimal', Base.hex.name())

-- A case named `name` is the case.
type K enum:
    case a
    case name

test.eq(false, K.a == K.name)

-- A keyword case, called on directly.
type Act enum:
    case go
    case `return`

test.eq('return', Act.`return`.name())

--cytest: pass
