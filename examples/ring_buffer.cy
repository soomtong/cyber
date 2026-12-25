-- Prints the last lines of its input, as `tail` does, and their running average when they are numbers. The lines
-- go through a ring buffer: a list of a fixed size whose oldest item makes room for a new one, so a long input
-- needs no more memory than the lines it keeps:
--   cyber examples/ring_buffer.cy -n=3 < file.txt
--   seq 100 | cyber examples/ring_buffer.cy -n=5
-- Without stdin from a pipe or a file, it reads a built-in log.
use math
use os

const Sample = '''09:00 temp 18.5
09:10 temp 19.0
09:20 temp 19.75
09:30 temp 21.0
09:40 temp 22.5
09:50 temp 22.25
10:00 temp 23.0
'''

-- At most `cap` items, the oldest first. It grows to `cap`, then a push overwrites the oldest item.
type Ring[T Any]:
    items []T
    cap   int
    -- The index of the oldest item in `items`.
    start int

fn Ring[]::@init(cap int) -> Self:
    if cap < 1:
        panic('A ring holds 1 item or more, found %{cap}.')
    return {items: {}, cap: cap, start: 0}

fn (&Ring[]) len() -> int:
    return self.items.len()

-- Adds `v` at the end. A full ring drops its oldest item for it and returns that.
fn (&&Ring[]) push(v T) -> ?T:
    if self.items.len() < self.cap:
        self.items += v
        return none
    old := self.items[self.start]
    self.items[self.start] = v
    self.start = (self.start + 1) % self.cap
    return old

-- `ring[0]` is the oldest item.
fn (&Ring[]) @index(i int) -> T:
    if i < 0 or i >= self.items.len():
        panic('The index %{i} is out of bounds.')
    return self.items[(self.start + i) % self.items.len()]

fn (&Ring[]) iterator() -> int:
    return 0

fn (&Ring[]) next(i &int) -> ?T:
    if i.* == self.items.len():
        return none
    i.* += 1
    return self[i.* - 1]

-- The last lines, and the last numbers that lines ended with. `sum` is kept equal to the sum of these numbers as they
-- come and go.
type Tail:
    lines  Ring[str]
    window Ring[float]
    sum    float

fn Tail::@init(n int) -> Tail:
    return {lines: Ring[str](n), window: Ring[float](n), sum: 0}

fn (&&Tail) add(line str):
    _ = self.lines.push(line)
    words := line.split()
    if words.len() == 0:
        return
    x := float.parse(words.last()) !else return
    if !math.is_finite(x):
        return
    if self.window.push(x) |old|:
        self.sum -= old
    self.sum += x
    n := self.window.len()
    print('%{line.pad_right(20)} average of the last %{n}: %{(self.sum / float(n)).fmt({places: 2})}')

fn main() -> !void:
    n := 5
    for os.args()[1..] |arg|:
        if arg.starts_with('-n='):
            n = int.parse(arg[3..]) !else 0
            if n < 1:
                eprint('`%{arg}` needs a count of 1 or more, such as `-n=10`.')
                os.exit(1)
        else:
            eprint('Usage: cyber ring_buffer.cy [-n=count] < file')
            os.exit(1)
    tail := Tail(n)
    if os.stdin().is_terminal():
        for Sample.lines() |line|:
            tail.add(line)
    else:
        -- A line at a time: a long input needs no more memory than the lines that the ring keeps.
        for os.stdin_lines() |line|:
            tail.add(line)
        else |err|:
            return err
    print('\nThe last %{tail.lines.len()} lines:')
    for tail.lines |line|:
        print('  %{line}')
