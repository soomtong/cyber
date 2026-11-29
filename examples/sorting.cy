-- Sorts a list with merge sort and with bubble sort, counts the steps each takes and checks both against the
-- built-in sort. Merge sort sorts the two halves of the list on their own and merges them by taking the smaller
-- front element each time: about n log2 n comparisons, whatever the order. Bubble sort walks the list and swaps
-- each pair of neighbours that is out of order, until a walk swaps nothing: up to n(n - 1)/2 comparisons, and one
-- swap for each pair of elements that is out of order. Both are generic over the element type with a `less`
-- function, and both are stable: equal elements keep their order. Without arguments, numbers from a seeded
-- generator and a few words are sorted, and a table shows how the counts grow with n; with numbers, those are
-- sorted:
--   cyber examples/sorting.cy
--   cyber examples/sorting.cy 5 -2 9 1 5
use os
use random

const MaxCount = 10_000
-- The same seed gives the same numbers in every run.
const Seed = 2026
const SampleCount = 16
const SampleMax = 99
const Words = [_]str{'pear', 'fig', 'banana', 'kiwi', 'apple', 'plum', 'cherry', 'date', 'lime', 'mango'}
const TableSizes = [_]int{10, 100, 1_000}

type Steps:
    comparisons int
    swaps       int

fn Steps :: none() -> Steps:
    return {comparisons=0, swaps=0}

-- The elements of `xs` in order, in a new slice. On a tie the left element goes first.
fn merge_sort(xs []%T, less Func[fn(T, T) -> bool], steps &&Steps) -> []T:
    if xs.len() < 2:
        return xs
    mid := xs.len() / 2
    left := merge_sort(xs[..mid], less, steps)
    right := merge_sort(xs[mid..], less, steps)
    var merged []T = {}
    i, j := 0, 0
    while i < left.len() and j < right.len():
        steps.comparisons += 1
        if less(right[j], left[i]):
            merged += right[j]
            j += 1
        else:
            merged += left[i]
            i += 1
    merged += left[i..]
    merged += right[j..]
    return merged

-- Sorts `xs` in place. A walk carries the largest element it meets to the end. Past the last swap of a walk the
-- elements are in place, so the next walk stops there, and a walk without a swap ends the sort.
fn bubble_sort(xs &&[]%T, less Func[fn(T, T) -> bool], steps &&Steps):
    end := xs.len()
    while end > 1:
        last_swap := 0
        for 1..end |i|:
            steps.comparisons += 1
            if less(xs[i], xs[i - 1]):
                xs[i - 1], xs[i] = xs[i], xs[i - 1]
                steps.swaps += 1
                last_swap = i
        end = last_swap

-- What both sorts make of a list, and the steps they take.
type Run[T Any]:
    merged       []T
    merge_steps  Steps
    bubbled      []T
    bubble_steps Steps

fn sort_both(xs []%T, less Func[fn(T, T) -> bool]) -> Run[T]:
    merge_steps := Steps.none()
    merged := merge_sort(xs, less, &&merge_steps)
    -- `bubbled := xs` would share the elements, and the swaps would show in `xs`.
    bubbled := xs.clone()
    bubble_steps := Steps.none()
    bubble_sort(&&bubbled, less, &&bubble_steps)
    return {merged=merged, merge_steps=merge_steps, bubbled=bubbled, bubble_steps=bubble_steps}

-- Whether `a` and `b` hold the same elements in the same order. `==` on two slices asks whether they are the
-- same slice.
fn same(a [&]%T, b [&]T) -> bool:
    if a.len() != b.len():
        return false
    for a |i, x|:
        if x != b[i]:
            return false
    return true

-- Stops the program when a sort does not give the order of `expected`, which a built-in sort gave.
fn check(run &Run[%T], expected []T, builtin str):
    if !same(run.merged.span(), expected.span()) or !same(run.bubbled.span(), expected.span()):
        eprint('The sorts do not agree with %{builtin}: %{expected.join(' ')}')
        os.exit(1)

fn grouped(n int) -> str:
    return n.fmt(.dec, {sep=','})

-- `1 comparison`, `45 comparisons`.
fn count_text(n int, word str) -> str:
    return if (n == 1) '1 %{word}' else '%{grouped(n)} %{word}s'

fn show(run &Run[%T], expected []T, builtin str):
    print('Merge sort:  %{run.merged.join(' ')} (%{count_text(run.merge_steps.comparisons, 'comparison')})')
    print('Bubble sort: %{run.bubbled.join(' ')} (%{count_text(run.bubble_steps.comparisons, 'comparison')}, %{count_text(run.bubble_steps.swaps, 'swap')})')
    check(run, expected, builtin)
    print('Both agree with %{builtin}.')

fn less_int(a int, b int) -> bool:
    return a < b

fn sorted_ints(xs []int) -> []int:
    sorted := xs.clone()
    sorted.sort()
    return sorted

fn random_numbers(rng &&random.Rng, count int, max int) -> []int:
    var xs []int = {}
    for 0..count:
        xs += rng.int(1..=max)
    return xs

-- The width of each column of the table, its text at the right.
const ColumnWidths = [_]int{6, 10, 12, 12, 10, 8}

fn row(cells []str) -> str:
    var padded []str = {}
    for cells |i, cell|:
        padded += cell.pad_left(ColumnWidths[i])
    return padded.join('')

-- How the counts grow with n, for numbers in a random order and for numbers already in order.
fn show_table(rng &&random.Rng):
    print('Steps for n numbers, in a random order and in order:')
    print(row({'n', 'merge', 'bubble', 'swaps', 'merge', 'bubble'}))
    for TableSizes |n|:
        xs := random_numbers(rng, n, n)
        expected := sorted_ints(xs)
        shuffled := sort_both(xs, less_int)
        check(&shuffled, expected, 'the built-in sort')
        in_order := sort_both(expected, less_int)
        check(&in_order, expected, 'the built-in sort')
        print(row({grouped(n), grouped(shuffled.merge_steps.comparisons), grouped(shuffled.bubble_steps.comparisons),
            grouped(shuffled.bubble_steps.swaps), grouped(in_order.merge_steps.comparisons),
            grouped(in_order.bubble_steps.comparisons)}))

-- The number in `text`, or `none` after saying what is wrong with it.
fn parse_number(text str) -> ?int:
    t := text.trim()
    return int.parse(t) !else |err|:
        if err == error.Overflow:
            eprint('`%{t}` is past the range of an `int`.')
        else:
            eprint('`%{t}` is not a whole number.')
        return none

fn main():
    args := os.args()[1..]
    if args.len() > MaxCount:
        eprint('Give up to %{grouped(MaxCount)} numbers.')
        os.exit(1)
    if args.len() > 0:
        var xs []int = {}
        for args |arg|:
            xs += parse_number(arg) ?else os.exit(1)
        print('Numbers:     %{xs.join(' ')}')
        show(&sort_both(xs, less_int), sorted_ints(xs), 'the built-in sort')
        return

    rng := random.Rng(Seed)
    xs := random_numbers(&&rng, SampleCount, SampleMax)
    print('%{SampleCount} numbers from seed %{Seed}: %{xs.join(' ')}')
    show(&sort_both(xs, less_int), sorted_ints(xs), 'the built-in sort')
    print('')

    words := []str{} + Words[..]
    by_length := words.clone()
    by_length.sort_by_key(|w| w.len())
    print('Words to sort by length: %{words.join(' ')}')
    show(&sort_both(words, |a, b| a.len() < b.len()), by_length, '`sort_by_key`, which keeps the words of a length in order too')
    print('')

    show_table(&&rng)
