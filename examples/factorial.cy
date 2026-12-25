-- Prints n! = n * (n - 1) * ... * 1, and 0! = 1. Up to 20!, which is the last that fits in an `int`, it is worked
-- out with a loop and with recursion, which agree. Above that, the digits are worked out exactly with a long
-- multiplication in base 10^9. The number comes from the command line, from a prompt at a terminal or from a pipe:
--   cyber examples/factorial.cy 20
--   cyber examples/factorial.cy 100
--   cyber examples/factorial.cy
use os

-- 20! = 2,432,902,008,176,640,000. 21! passes `int.max`, and `*` panics with 'Integer overflow.'.
const MaxIntN = 20
-- 10000! has 35,660 digits.
const MaxN = 10_000

fn factorial_loop(n int) -> int:
    product := 1
    for 2..n + 1 |k|:
        product *= k
    return product

fn factorial_rec(n int) -> int:
    if n <= 1:
        return 1
    return n * factorial_rec(n - 1)

-- One limb holds 9 decimal digits. A limb times a factor up to `MaxN`, plus a carry, stays far inside an `int`.
const LimbBase = 1_000_000_000

-- The digits of n!, by multiplying a number kept as limbs of base 10^9, the lowest first, by 2, 3, ... n.
fn factorial_digits(n int) -> str:
    var limbs []int = {1}
    for 2..n + 1 |k|:
        carry := 0
        for 0..limbs.len() |i|:
            x := limbs[i] * k + carry
            limbs[i] = x % LimbBase
            carry = x / LimbBase
        while carry > 0:
            limbs += carry % LimbBase
            carry /= LimbBase
    -- The highest limb as it is, each lower one with its leading zeros.
    var parts []str = {str(limbs[limbs.len() - 1])}
    for 1..limbs.len() |i|:
        parts += limbs[limbs.len() - 1 - i].fmt(.dec, {pad: '0', width: 9})
    return parts.join('')

-- The number in `text`, or `none` after saying what is wrong with it.
fn parse_n(text str) -> ?int:
    n := int.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not a whole number.')
        return none
    if n < 0 or n > MaxN:
        eprint('Choose n from 0 to %{MaxN.fmt(.dec, {sep: ','})}.')
        return none
    return n

-- Asks until the answer is good at a terminal. From a pipe, the next line decides.
fn ask() -> !?int:
    while os.input('n: ')! |line|:
        if parse_n(line) |n|:
            return n
        if !os.stdin().is_terminal():
            return none
    return none

fn main() -> !void:
    args := os.args()[1..]
    if args.len() > 1:
        eprint('Give one number, or nothing to be asked for it.')
        os.exit(1)
    n := (if (args.len() == 1) parse_n(args[0]) else ask()!) ?else os.exit(1)
    if n <= MaxIntN:
        by_loop, by_recursion := factorial_loop(n), factorial_rec(n)
        print('%{n}! = %{by_loop}')
        print('The loop and the recursion %{if (by_loop == by_recursion) 'agree' else 'differ'}.')
        return
    digits := factorial_digits(n)
    print('%{n}! = %{digits}')
    print('%{digits.len().fmt(.dec, {sep: ','})} digits, by long multiplication: an `int` holds up to 20!.')
