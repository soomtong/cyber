-- Works out the change for a purchase and the bills and coins that make it up, the largest first. The domain version
-- of `examples/change.cy`: a payment that is short is a value that says by how much, and only the program prints.
--   cyber examples/money/change.cy 12.34 20
--   cyber examples/money/change.cy
--   printf '12.34\n20\n' | cyber examples/money/change.cy
use math
use os

-- Domain

type Cents(int):
    with Ops[`-`, `<`]

const MaxMoney = 1_000_000.0

-- The two amounts of a purchase. A thing can cost nothing, but nobody pays with nothing.
type Amount enum:
    case cost
    case given

type AmountError error:
    case NotMoney
    case OutOfRange
    case TooPrecise

fn (Amount) parse(text str) -> AmountError!Cents:
    x := float.parse(text.trim()) !else return .NotMoney
    low_ok := if (self == .cost) x >= 0 else x > 0
    -- Written so that NaN, which passes no comparison, is turned away too.
    if !(low_ok and x <= MaxMoney):
        return .OutOfRange
    cents := math.round(x * 100)
    if math.abs(x * 100 - cents) > 0.001:
        return .TooPrecise
    return Cents{int(cents)}

-- What the cashier does with the money: hand back change, or ask for the rest.
type Settlement enum:
    case change Cents
    case short Cents

fn settle(cost Cents, given Cents) -> Settlement:
    if given < cost:
        return Settlement.short(cost - given)
    return Settlement.change(given - cost)

-- A US bill or coin and what it is worth in cents.
type Piece:
    name str
    plural str
    cents Cents

-- Largest first. Taking as many of each as fit gives the fewest pieces. Each one is worth a whole number of the next
-- one, except the $50 bill (2.5 $20 bills) and the quarter (2.5 dimes). Those do not matter either: a $50 and a $10
-- bill replace three $20 bills, and a quarter and a nickel replace three dimes.
const Pieces = [10]Piece{
    {name: '$100 bill', plural: '$100 bills', cents: Cents{10000}},
    {name: '$50 bill', plural: '$50 bills', cents: Cents{5000}},
    {name: '$20 bill', plural: '$20 bills', cents: Cents{2000}},
    {name: '$10 bill', plural: '$10 bills', cents: Cents{1000}},
    {name: '$5 bill', plural: '$5 bills', cents: Cents{500}},
    {name: '$1 bill', plural: '$1 bills', cents: Cents{100}},
    {name: 'quarter', plural: 'quarters', cents: Cents{25}},
    {name: 'dime', plural: 'dimes', cents: Cents{10}},
    {name: 'nickel', plural: 'nickels', cents: Cents{5}},
    {name: 'penny', plural: 'pennies', cents: Cents{1}},
}

type Stack:
    piece Piece
    count int

-- The fewest pieces that make up `change`, without the kinds that are not needed.
fn hand_out(change Cents) -> []Stack:
    stacks := []Stack{}
    left := change.0
    for Pieces |piece|:
        count := left / piece.cents.0
        if count > 0:
            stacks += Stack{piece: piece, count: count}
            left -= count * piece.cents.0
    return stacks

-- Words

-- Money with the digits in groups of three: 1,234.50.
fn (Cents) text() -> str:
    return (self.0 / 100.0).fmt({places: 2, sep: ','})

fn (Amount) label() -> str:
    return switch self:
        case .cost => 'Cost'
        case .given => 'Money given'

fn (Amount) explain(err AmountError, text str) -> str:
    bound := if (self == .cost) 'at least 0' else 'above 0'
    return switch err:
        case .NotMoney => '`%{text.trim()}` is not an amount of money.'
        case .OutOfRange => '%{self.label()} must be %{bound} and at most %{MaxMoney.fmt({places: 0, sep: ','})}.'
        case .TooPrecise => '%{self.label()} has more than two decimal places: `%{text.trim()}`.'

fn (&Stack) text() -> str:
    return '%{self.count} %{if (self.count == 1) self.piece.name else self.piece.plural}'

-- Program

-- The amount from `arg`, or asked for when there is none: at a terminal until it is good, from a pipe once.
fn read_amount(amount Amount, arg ?str) -> !?Cents:
    while:
        text := arg ?else (os.input('%{amount.label()}: ')! ?else return none)
        cents := amount.parse(text) !else |err|:
            eprint(amount.explain(err, text))
            if arg != none or !os.stdin().is_terminal():
                return none
            continue
        return cents

fn main() -> !void:
    args := os.args()[1..]
    if args.len() != 0 and args.len() != 2:
        eprint('Give the cost and the money given, or nothing to be asked for them.')
        os.exit(1)
    cost := read_amount(.cost, args.get(0))! ?else os.exit(1)
    given := read_amount(.given, args.get(1))! ?else os.exit(1)
    switch settle(cost, given):
        case .short |missing|:
            eprint('%{given.text()} is %{missing.text()} short of %{cost.text()}.')
            os.exit(1)
        case .change |change|:
            print('Change: %{change.text()}')
            for hand_out(change) |stack|:
                print('  %{stack.text()}')
