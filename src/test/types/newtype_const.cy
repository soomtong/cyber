use test

-- A newtype and a tuple can be made at compile time: alone, in a table, and with the short `{...}` form.
type Cents(int):
    with Ops[`+`, `<`]

type Name(str)

type Pair(name str, n int)

type Piece:
    name Name
    cents Cents

const One = Cents{5}
const Pieces = [3]Piece{
    {name: Name{'dollar'}, cents: Cents{100}},
    {name: {'dime'}, cents: {10}},
    {name: {'penny'}, cents: Cents{1}},
}
const Coins = [2]Cents{{5}, Cents{25}}
const P = Pair{'a', 2}

-- The short form also makes the payload of an option, a value of a declared type, and a tuple inside a tuple.
type Span(lo Cents, hi Cents)

type Price:
    cents ?Cents

const MaybeOne ?Cents = {1}
const Priced = Price{cents: {7}}
const Typed Pair = {'b', 3}
const Range = Span{{1}, Cents{9}}

test.eq(int(One), 5)
test.eq(int(Coins[0] + Coins[1]), 30)
test.eq(str(Pieces[1].name), 'dime')
test.eq(int(Pieces[0].cents), 100)
total := Cents{0}
for Pieces |p|:
    total = total + p.cents
test.eq(int(total), 111)
test.eq(P.name, 'a')
test.eq(P.n, 2)
test.eq(int(MaybeOne.?), 1)
test.eq(int(Priced.cents.?), 7)
test.eq(Typed.name, 'b')
test.eq(int(Range.hi) - int(Range.lo), 8)

--cytest: pass
