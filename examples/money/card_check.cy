-- Checks credit card numbers with the Luhn checksum and names the card network. The domain version of
-- `examples/card_check.cy`: a `CardNumber` can only be made by `CardNumber.parse`, so the checks take digits that are
-- known to be good. The exit code is 1 when a number is not valid:
--   cyber examples/money/card_check.cy 4111111111111111 '3782 822463 10005'
--   cyber examples/money/card_check.cy
--   printf '4111-1111-1111-1111\n' | cyber examples/money/card_check.cy
use os

-- Domain

-- A card number has 12 to 19 digits (ISO/IEC 7812).
const MinDigits = 12
const MaxDigits = 19

-- The digits of a card, without the spaces and dashes between them. Private: only `parse` makes one.
type CardNumber(-str)

-- Why a text is not a card number.
type Misprint enum:
    case stray_character str
    case wrong_length int

type Reading enum:
    case card CardNumber
    case misprint Misprint

fn CardNumber::parse(text str) -> Reading:
    digits := []byte{}
    for text.trim().runes() |r|:
        if r >= '0' and r <= '9':
            digits += byte(r)
        else r != ' ' and r != '-':
            return Reading.misprint(.stray_character(str.init_rune(r)))
    if digits.len() < MinDigits or digits.len() > MaxDigits:
        return Reading.misprint(.wrong_length(digits.len()))
    return Reading.card(CardNumber{str(digits)})

-- The Luhn sum: from the right, every second digit is doubled, and a double above 9 counts its two digits (16 is
-- 1 + 6, the same as 16 - 9).
fn luhn_sum(digits str) -> int:
    sum := 0
    for 0..digits.len() |i|:
        d := int(digits[digits.len() - 1 - i] - '0')
        if i % 2 == 1:
            d *= 2
            if d > 9:
                d -= 9
        sum += d
    return sum

-- A number is valid when its Luhn sum ends in 0.
fn (&CardNumber) is_valid() -> bool:
    return luhn_sum(self.0) % 10 == 0

-- The last digit that would make the number valid. With a 0 in its place the digits before it stay where they are, so
-- the same ones are doubled.
fn (&CardNumber) check_digit() -> int:
    return (10 - luhn_sum(self.0[..self.0.len() - 1] + '0') % 10) % 10

-- A card network. Its numbers have `min_len` to `max_len` digits and start with a prefix from `low` to `high`. `low`
-- and `high` have the same number of digits.
type Network:
    name str
    low int
    high int
    min_len int
    max_len int

const Networks = [13]Network{
    {name: 'American Express', low: 34, high: 34, min_len: 15, max_len: 15},
    {name: 'American Express', low: 37, high: 37, min_len: 15, max_len: 15},
    {name: 'Diners Club', low: 300, high: 305, min_len: 14, max_len: 19},
    {name: 'Diners Club', low: 36, high: 36, min_len: 14, max_len: 19},
    {name: 'Diners Club', low: 38, high: 39, min_len: 14, max_len: 19},
    {name: 'JCB', low: 3528, high: 3589, min_len: 16, max_len: 19},
    {name: 'Visa', low: 4, high: 4, min_len: 13, max_len: 19},
    {name: 'Mastercard', low: 51, high: 55, min_len: 16, max_len: 16},
    {name: 'Mastercard', low: 2221, high: 2720, min_len: 16, max_len: 16},
    {name: 'Discover', low: 6011, high: 6011, min_len: 16, max_len: 19},
    {name: 'Discover', low: 644, high: 649, min_len: 16, max_len: 19},
    {name: 'Discover', low: 65, high: 65, min_len: 16, max_len: 19},
    {name: 'UnionPay', low: 62, high: 62, min_len: 16, max_len: 19},
}

fn (&Network) issues(card &CardNumber) -> bool:
    digits := card.0
    prefix := int.parse(digits[..str(self.low).len()]) !else return false
    return prefix >= self.low and prefix <= self.high and digits.len() >= self.min_len and digits.len() <= self.max_len

fn (&CardNumber) network() -> ?str:
    for Networks |net|:
        if net.issues(self):
            return net.name
    return none

-- Words

-- The digits in groups of four, as a card shows them.
fn (&CardNumber) text() -> str:
    groups := []str{}
    for 0..self.0.len() |i|:
        if i % 4 == 0:
            groups += self.0[i..min(i + 4, self.0.len())]
    return groups.join(' ')

fn (&CardNumber) verdict() -> str:
    name := self.network() ?else 'an unknown network'
    if self.is_valid():
        return '%{self.text()}  valid, %{name}'
    return '%{self.text()}  not valid: the last digit would be %{self.check_digit()} (%{name})'

fn explain(m Misprint, text str) -> str:
    return switch m:
        case .stray_character |c| => '`%{text.trim()}` has `%{c}`, which is not a digit, a space or a dash.'
        case .wrong_length |n| => '`%{text.trim()}` has %{n} digits. A card number has %{MinDigits} to %{MaxDigits}.'

-- Program

-- Prints the verdict on the number in `text` and returns whether it is valid.
fn check(text str) -> bool:
    switch CardNumber.parse(text):
        case .misprint |m|:
            eprint(explain(m, text))
            return false
        case .card |card|:
            print(card.verdict())
            return card.is_valid()

fn main() -> !void:
    args := os.args()[1..]
    all_ok := true
    if args.len() > 0:
        for args |text|:
            all_ok = check(text) and all_ok
    else:
        while os.input('Card number: ')! |line|:
            if line.trim().len() == 0:
                break
            all_ok = check(line) and all_ok
    if !all_ok:
        os.exit(1)
