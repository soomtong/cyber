-- Happy numbers: replace a number by the sum of the squares of its digits, again and again. A happy number reaches
-- 1 (19 → 82 → 68 → 100 → 1). Any other number comes back to a number it passed and goes round that cycle forever
-- (4 → 16 → 37 → 58 → 89 → 145 → 42 → 20 → 4). Without arguments, the first 8 happy numbers are shown; with
-- numbers, the path of each:
--   cyber examples/happy.cy
--   cyber examples/happy.cy 19 4 7
use os

const FirstCount = 8

-- 9^2 times the number of digits: 1,053 for 13 digits. A number with 4 or more digits is replaced by a smaller one,
-- so every path soon falls below 1,000 and the cycle is short.
const MaxN = 1_000_000_000_000

fn digit_square_sum(n int) -> int:
    sum := 0
    rest := n
    while rest > 0:
        d := rest % 10
        sum += d * d
        rest /= 10
    return sum

-- The numbers from `n` until 1, or until the first number that was already passed, which ends the path.
fn path(n int) -> []int:
    var steps []int = {n}
    while steps.last() != 1:
        next := digit_square_sum(steps.last())
        passed := steps.contains(next)
        steps += next
        if passed:
            break
    return steps

fn is_happy(n int) -> bool:
    return path(n).last() == 1

-- The happy numbers in order: 1, 7, 10, 13, ...
generator fn happy_numbers() -> int:
    n := 1
    while:
        if is_happy(n):
            yield n
        n += 1

-- The number in `text`, or `none` after saying what is wrong with it.
fn parse_n(text str) -> ?int:
    n := int.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not a whole number.')
        return none
    if n < 1 or n > MaxN:
        eprint('Choose n from 1 to %{MaxN.fmt(.dec, {sep=','})}.')
        return none
    return n

fn show(n int):
    steps := path(n)
    if steps.last() == 1:
        print('%{n} is happy: %{steps.join(' → ')}')
    else:
        print('%{n} is not happy: %{steps.join(' → ')}, round again')

fn main():
    args := os.args()[1..]
    if args.len() == 0:
        var first []int = {}
        for happy_numbers().take(FirstCount) |n|:
            first += n
        print('The first %{FirstCount} happy numbers: %{first.join(', ')}')
        return
    var numbers []int = {}
    for args |arg|:
        numbers += parse_n(arg) ?else os.exit(1)
    for numbers |n|:
        show(n)
