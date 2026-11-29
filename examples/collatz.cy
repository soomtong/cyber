-- The Collatz conjecture: start with a number n > 1. If n is even, divide it by 2; if it is odd, multiply it by 3 and
-- add 1. The conjecture says that every start reaches 1, and it has been checked far past the range of an `int`, but
-- not proved. 6 → 3 → 10 → 5 → 16 → 8 → 4 → 2 → 1 takes 8 steps. With numbers, the steps of each are counted; without
-- them, the start below 1,000,000 with the most steps is found. A path that would rise past `int.max` is reported
-- where it leaves the range:
--   cyber examples/collatz.cy 6 27 3074457345618942
--   cyber examples/collatz.cy
use os

-- A path of up to this many steps is printed in full.
const MaxShownSteps = 24

-- The longest path that starts below 1,000,000 has 524 steps.
const SearchLimit = 1_000_000

-- An odd number above this has no 3n + 1 in an `int`.
const MaxOdd = (int.max - 1) / 3

-- The number after `n`, or `none` when 3n + 1 does not fit in an `int`.
fn next(n int) -> ?int:
    if n % 2 == 0:
        return n / 2
    if n > MaxOdd:
        return none
    return 3 * n + 1

-- The numbers from `n` down to 1. The generator ends early, before 1, when the path rises past `int.max`.
generator fn path(n int) -> int:
    x := n
    yield x
    while x != 1:
        x = next(x) ?else return
        yield x

-- The steps from `n` to 1, for each start below `limit`. A path soon drops below its start, and the steps from there
-- are already known.
fn steps_below(limit int) -> []int:
    var steps []int = {0, 0}
    for 2..limit |n|:
        count := 0
        x := n
        while x >= n:
            x = next(x).?
            count += 1
        steps += count + steps[x]
    return steps

fn grouped(n int) -> str:
    return n.fmt(.dec, {sep=','})

-- `1 step`, `8 steps`.
fn steps_text(n int) -> str:
    return if (n == 1) '1 step' else '%{n} steps'

-- The number in `text`, or `none` after saying what is wrong with it.
fn parse_n(text str) -> ?int:
    n := int.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not a whole number in the range of an `int`.')
        return none
    if n < 2:
        eprint('Choose n of 2 or more, not %{n}.')
        return none
    return n

fn show(n int):
    var numbers []int = {}
    peak, peak_at := n, 0
    for path(n) |x|:
        if x > peak:
            peak, peak_at = x, numbers.len()
        numbers += x
    steps := numbers.len() - 1
    if numbers.last() != 1:
        print('%{grouped(n)} leaves the range of an `int`: 3 × %{grouped(numbers.last())} + 1 at step %{steps + 1} is past `int.max`.')
        return
    if peak_at == 0:
        print('%{grouped(n)} reaches 1 in %{steps_text(steps)}, never rising above its start.')
    else:
        print('%{grouped(n)} reaches 1 in %{steps_text(steps)}, rising to %{grouped(peak)} at step %{peak_at}.')
    if steps <= MaxShownSteps:
        print('  %{numbers.join(' → ')}')

fn main():
    args := os.args()[1..]
    if args.len() == 0:
        steps := steps_below(SearchLimit)
        best := 1
        for steps |n, count|:
            if count > steps[best]:
                best = n
        print('Below %{grouped(SearchLimit)}, %{grouped(best)} takes the most steps to reach 1: %{steps[best]}.')
        return
    var numbers []int = {}
    for args |arg|:
        numbers += parse_n(arg) ?else os.exit(1)
    for numbers |n|:
        show(n)
