use test

-- An enum and a choice implement traits with `with` before their cases, as a struct does.
type Named trait:
    fn name() -> str

    fn shout() -> str:
        return self.name().upper() + '!'

type Side enum:
    with Display
    with Named
    case heads
    case tails

fn (&Side) text() -> str:
    return if (self.* == .heads) 'H' else 'T'

fn (&Side) name() -> str:
    return if (self.* == .heads) 'heads' else 'tails'

type Shape enum:
    with Display
    case circle float
    case empty

fn (&Shape) text() -> str:
    switch self.*:
        case .circle |r|: return 'circle %{r}'
        case .empty: return 'empty'

fn name_of[T Named](x T) -> str:
    return x.name()

-- Display.
test.eq('T', str(Side.tails))
test.eq('H T', []Side{.heads, .tails}.join(' '))
test.eq('circle 2.0', '%{Shape.circle(2.0)}')
test.eq('{circle 1.0, empty}', to_print_string([]Shape{Shape.circle(1.0), Shape.empty}))

-- A default method, a template constraint and `Dyn`.
test.eq('HEADS!', Side.heads.shout())
test.eq('tails', name_of[Side](Side.tails))
var named ^Dyn[Named] = ^Side.heads
test.eq('heads', named.name())
test.eq('HEADS!', named.shout())
var shape ^Dyn[Display] = ^Shape.circle(3.0)
test.eq('circle 3.0', str(shape))
empty := Shape.empty
var shown &Dyn[Display] = &empty
test.eq('empty', to_print_string(shown))

-- The tag of a choice has the cases only.
test.eq(true, type.implements(Shape, Display))
test.eq(false, type.implements(Shape.Tag, Display))

-- A template enum.
type Maybe[T Any] enum:
    with Display
    case some T
    case nothing

fn (&Maybe[]) text() -> str:
    switch self.*:
        case .some |v|: return 'some %{v}'
        case .nothing: return '-'

test.eq('some 3', str(Maybe[int].some(3)))
test.eq('-', str(Maybe[str].nothing))

--cytest: pass
