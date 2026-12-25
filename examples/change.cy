-- Works out the change for a purchase and the bills and coins that make it up, the largest first.
-- The cost and the money given come from the command line, from prompts at a terminal or from two lines of a pipe:
--   cyber examples/change.cy 12.34 20
--   cyber examples/change.cy
--   printf '12.34\n20\n' | cyber examples/change.cy
use math
use os

const MaxMoney = 1_000_000.0

-- A US bill or coin and what it is worth in cents.
type Piece:
    name   str
    plural str
    cents  int

-- Largest first. Taking as many of each as fit gives the fewest pieces. Each one is worth a whole number of the next
-- one, except the $50 bill (2.5 $20 bills) and the quarter (2.5 dimes). Those do not matter either: a $50 and a $10
-- bill replace three $20 bills, and a quarter and a nickel replace three dimes.
const Pieces = [10]Piece{
    {name: '$100 bill', plural: '$100 bills', cents: 10000},
    {name: '$50 bill', plural: '$50 bills', cents: 5000},
    {name: '$20 bill', plural: '$20 bills', cents: 2000},
    {name: '$10 bill', plural: '$10 bills', cents: 1000},
    {name: '$5 bill', plural: '$5 bills', cents: 500},
    {name: '$1 bill', plural: '$1 bills', cents: 100},
    {name: 'quarter', plural: 'quarters', cents: 25},
    {name: 'dime', plural: 'dimes', cents: 10},
    {name: 'nickel', plural: 'nickels', cents: 5},
    {name: 'penny', plural: 'pennies', cents: 1},
}

-- `c` cents as money with the digits in groups of three: 1,234.50.
fn money(c int) -> str:
    return (c / 100.0).fmt({places: 2, sep: ','})

-- The amount in `text` in cents, or `none` after saying what is wrong with it. 0 is allowed only when `zero_ok`.
fn parse_money(name str, text str, zero_ok bool) -> ?int:
    x := float.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not an amount of money.')
        return none
    low_ok := if (zero_ok) x >= 0 else x > 0
    -- Written so that NaN, which passes no comparison, is turned away too.
    if !(low_ok and x <= MaxMoney):
        bound := if (zero_ok) 'at least 0' else 'above 0'
        eprint('%{name} must be %{bound} and at most %{MaxMoney.fmt({places: 0, sep: ','})}.')
        return none
    cents := math.round(x * 100)
    if math.abs(x * 100 - cents) > 0.001:
        eprint('%{name} has more than two decimal places: `%{text.trim()}`.')
        return none
    return int(cents)

-- Asks until the answer is good at a terminal. From a pipe, the next line decides.
fn ask(name str, zero_ok bool) -> !?int:
    while os.input('%{name}: ')! |line|:
        if parse_money(name, line, zero_ok) |c|:
            return c
        if !os.stdin().is_terminal():
            return none
    return none

-- The cost and the money given in cents, from `texts` or from the input when `texts` is empty.
fn read_amounts(texts []str) -> !?[2]int:
    if texts.len() > 0 and texts.len() != 2:
        eprint('Give the cost and the money given, or nothing to be asked for them.')
        return none
    var amounts [2]int = {0, 0}
    for {'Cost', 'Money given'} |i, name|:
        zero_ok := i == 0
        amounts[i] = (if (texts.len() > 0) parse_money(name, texts[i], zero_ok) else ask(name, zero_ok)!) ?else return none
    return amounts

-- Prints how many of each piece make up `change` cents, skipping the ones that are not needed.
fn print_pieces(change int):
    left := change
    for Pieces |piece|:
        n := left / piece.cents
        if n == 0:
            continue
        left -= n * piece.cents
        print('  %{n} %{if (n == 1) piece.name else piece.plural}')

fn main() -> !void:
    amounts := read_amounts(os.args()[1..])! ?else os.exit(1)
    cost, given := amounts[0], amounts[1]
    if given < cost:
        eprint('%{money(given)} is %{money(cost - given)} short of %{money(cost)}.')
        os.exit(1)
    change := given - cost
    print('Change: %{money(change)}')
    print_pieces(change)
