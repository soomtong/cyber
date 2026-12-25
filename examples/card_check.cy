-- Checks credit card numbers with the Luhn checksum and names the card network by the first digits and the length.
-- Spaces and dashes between the digits are fine. The numbers come from the command line, or a line at a time from a
-- terminal (an empty line stops) or a pipe. The exit code is 1 when a number is not valid:
--   cyber examples/card_check.cy 4111111111111111 '3782 822463 10005'
--   cyber examples/card_check.cy
--   printf '4111-1111-1111-1111\n' | cyber examples/card_check.cy
use math
use os

-- A card number has 12 to 19 digits (ISO/IEC 7812).
const MinDigits = 12
const MaxDigits = 19

-- A card network. Its numbers have `min_len` to `max_len` digits and start with a prefix from `low` to `high`. `low`
-- and `high` have the same number of digits.
type Network:
    name    str
    low     int
    high    int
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

-- The digits of `text` without the spaces and dashes between them, or `none` after saying what is wrong with it.
fn parse_digits(text str) -> ?str:
    t := text.trim()
    var digits []byte = {}
    for t.runes() |r|:
        if r >= '0' and r <= '9':
            digits += byte(r)
        else r != ' ' and r != '-':
            eprint('`%{t}` has `%{str.init_rune(r)}`, which is not a digit, a space or a dash.')
            return none
    if digits.len() < MinDigits or digits.len() > MaxDigits:
        eprint('`%{t}` has %{digits.len()} digits. A card number has %{MinDigits} to %{MaxDigits}.')
        return none
    return str(digits)

-- The Luhn sum of `digits`: from the right, every second digit is doubled, and a double above 9 counts its two
-- digits (16 is 1 + 6, the same as 16 - 9). The number is valid when the sum ends in 0.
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

-- The last digit that makes the Luhn sum of `digits` end in 0.
fn check_digit(digits str) -> int:
    -- With a 0 in place of the last digit, the digits before it stay where they are, so the same ones are doubled.
    return (10 - luhn_sum(digits[0..digits.len() - 1] + '0') % 10) % 10

-- The network of a number from its first digits and its length, or `none` for one that is not in the table.
fn network(digits str) -> ?str:
    for Networks |net|:
        prefix_len := str(net.low).len()
        prefix := int.parse(digits[0..prefix_len]) !else continue
        if prefix >= net.low and prefix <= net.high and digits.len() >= net.min_len and digits.len() <= net.max_len:
            return net.name
    return none

-- `digits` in groups of four, as a card shows them.
fn grouped(digits str) -> str:
    var groups []str = {}
    for 0..digits.len() |i|:
        if i % 4 == 0:
            groups += digits[i..math.min(i + 4, digits.len())]
    return groups.join(' ')

-- Prints whether the number in `text` is valid, and its network. Returns whether it is valid.
fn check(text str) -> bool:
    digits := parse_digits(text) ?else return false
    name := network(digits) ?else 'an unknown network'
    if luhn_sum(digits) % 10 != 0:
        print('%{grouped(digits)}  not valid: the last digit would be %{check_digit(digits)} (%{name})')
        return false
    print('%{grouped(digits)}  valid, %{name}')
    return true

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
