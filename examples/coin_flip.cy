-- Flips a coin as many times as asked, records each outcome and counts the heads and the tails. The count comes
-- from the command line, or from a prompt at a terminal or a pipe:
--   cyber examples/coin_flip.cy 20
--   cyber examples/coin_flip.cy 1000000
--   cyber examples/coin_flip.cy
use os
use random

const MaxFlips = 1_000_000
-- More outcomes than this are counted but not all printed.
const ShownFlips = 60

type Side enum:
    with Display
    case heads
    case tails

fn (&Side) text() -> str:
    return if (self.* == .heads) 'H' else 'T'

-- `1 head`, `5 tails`.
fn (&Side) count_text(count int) -> str:
    word := if (self.* == .heads) 'head' else 'tail'
    return if (count == 1) '1 %{word}' else '%{count} %{word}s'

fn flip() -> Side:
    return if (random.chance(0.5)) .heads else .tails

-- The count in `text`, or `none` after saying what is wrong with it.
fn parse_count(text str) -> ?int:
    n := int.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not a whole number.')
        return none
    if n < 1 or n > MaxFlips:
        eprint('Choose 1 to %{MaxFlips.fmt(.dec, {sep: ','})} flips.')
        return none
    return n

-- Asks until the answer is good at a terminal. From a pipe, the first line decides.
fn ask() -> !?int:
    while os.input('How many flips? ')! |line|:
        if parse_count(line) |n|:
            return n
        if !os.stdin().is_terminal():
            return none
    return none

-- `count` of `total`, with its share: `52 (52.0%)`.
fn share(count int, total int) -> str:
    percent := float(count) * 100.0 / float(total)
    return '%{count.fmt(.dec, {sep: ','})} (%{percent.fmt({places: 1})}%)'

fn main() -> !void:
    args := os.args()[1..]
    if args.len() > 1:
        eprint('Give one count, or nothing to be asked for it.')
        os.exit(1)
    n := (if (args.len() == 1) parse_count(args[0]) else ask()!) ?else os.exit(1)

    var flips []Side = {}
    for 0..n:
        flips += flip()

    heads := 0
    -- The longest run of one side, and the side.
    longest, longest_side := 0, Side.heads
    run := 0
    for flips |i, side|:
        if side == .heads:
            heads += 1
        run = if (i > 0 and side == flips[i - 1]) run + 1 else 1
        if run > longest:
            longest, longest_side = run, side

    if n <= ShownFlips:
        print(flips.join(' '))
    else:
        print('%{flips[..ShownFlips].join(' ')} ... (%{(n - ShownFlips).fmt(.dec, {sep: ','})} more)')
    print('Heads: %{share(heads, n)}')
    print('Tails: %{share(n - heads, n)}')
    print('Longest run: %{longest_side.count_text(longest)}')
