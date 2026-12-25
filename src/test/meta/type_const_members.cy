use test
use meta

type Foo:
    a int

fn Foo::make() -> Foo:
    return {a: 1}

fn Foo::seven() -> int:
    return 7

fn Foo::@init(a int) -> Foo:
    return {a: a}

-- A type const names the type that its body returns, at runtime and at compile time, like a type alias.
type Al const:
    return Foo

type Box[T Any] const:
    return T

test.eq(1, Al.make().a)
const C = Al.seven()
test.eq(7, C)
const D = Box[Foo].seven()
test.eq(7, D)
const E = Al.make().a
test.eq(1, E)
test.eq(3, Al(3).a)
#if !meta.has_decl(Al, 'seven'):
    #meta.error('has_decl')

-- A type that the body creates takes methods declared with the const's name.
const FlagNames = [_]str{'verbose', 'color', 'dry_run'}

type Flags const:
    fields := [FlagNames.len()]meta.StructField({name: '', type: void, offset: 0, state_offset: 0})
    for 0..FlagNames.len() |i|:
        fields[i] = {name: FlagNames[i], type: bool, offset: 0, state_offset: 0}
    return meta.new_struct(fields, {})

fn (&Flags) enabled() -> []str:
    names := []str{}
    #for 0..FlagNames.len() |i|:
        if meta.access(self, #{FlagNames[i]}):
            names.append(#{FlagNames[i]})
    return names

fn Flags::all_off() -> Flags:
    return {verbose: false, color: false, dry_run: false}

f := Flags{verbose: true, color: false, dry_run: true}
test.eq({'verbose', 'dry_run'}, f.enabled())
test.eq(0, Flags.all_off().enabled().len())
#if !meta.has_decl(Flags, 'enabled'):
    #meta.error('has_decl Flags')

-- A const that returns another const's type before that one is resolved does not take its struct.
type Al2 const:
    return Gen2

type Gen2 const:
    return meta.new_struct([1]meta.StructField({name: 'n', type: int, offset: 0, state_offset: 0}), {})

fn (&Gen2) twice() -> int:
    return self.n * 2

test.eq('Gen2', type.name(Al2))
test.eq(8, Al2{n: 4}.twice())

-- `as[r64]` of an integer at compile time keeps its bits.
const R = as[r64] 7
test.eq(as[r64] 7, R)

--cytest: pass
