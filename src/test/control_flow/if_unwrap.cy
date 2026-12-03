use test

opt := ?str('abc')
unwrapped := ''
if opt |v|:
    unwrapped = v

test.eq(unwrapped, 'abc')

-- Else.
opt = none
if opt |v|:
    unwrapped = v
else:
    unwrapped = ''
test.eq(unwrapped, '')

-- `else opt |v|:` unwraps an option like `if opt |v|:`, after an `if` with or without a capture.
fn find(xs []int, x int) -> ?int:
    for xs |i, y|:
        if y == x:
            return i
    return none

fn where(x int) -> str:
    if find({1, 2}, x) |i|:
        return 'a%{i}'
    else find({3, 4}, x) |i|:
        return 'b%{i}'
    else x < 0:
        return 'negative'
    else:
        return 'none'
test.eq('a1', where(2))
test.eq('b1', where(4))
test.eq('negative', where(-1))
test.eq('none', where(9))

fn name(k int) -> ?str:
    return if (k == 1) 'one'.concat('!') else none
var names []str = {}
for 0..3 |k|:
    if k == 0:
        names += 'zero'
    else name(k) |n|:
        names += n
    else:
        names += 'other'
test.eq_slice({'zero', 'one!', 'other'}, names)

-- A `NoCopy` payload moves into the capture of the branch that takes it.
fn list(k int) -> ?Array[int]:
    return if (k > 0) Array[int]{k} else none
total := 0
for 0..3 |k|:
    if k == 0:
        total += 100
    else list(k) |xs|:
        total += xs[0]
test.eq(103, total)

-- `#else opt |v|:` at compile time.
fn size_or[T Any]() -> int:
    #if false:
        return 0
    #else (?int)(type.size(T)) |n|:
        return n
    #else:
        return -1
test.eq(8, size_or[int]())

--cytest: pass