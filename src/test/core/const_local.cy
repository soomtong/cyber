use test

fn ordinal(n int) -> str:
    const Words = [_]str{'first', 'second', 'third'}
    return if (n <= Words.len()) Words[n - 1] else '%{n}th'

test.eq(ordinal(2), 'second')
test.eq(ordinal(7), '7th')

-- Another function has its own `Words`.
fn other() -> int:
    const Words = 3
    const Twice = Words * 2
    return Twice

test.eq(other(), 6)

-- A block, a lambda and a loop.
fn f(flag bool) -> int:
    if flag:
        const K = 10
        g := fn(x int) -> int: return x * K
        return g(2)
    const K = 1
    total := 0
    for 0..3 |i|:
        const Step = 5
        total += Step * K
    return total

test.eq(f(true), 20)
test.eq(f(false), 15)

-- In a template function.
fn scaled(x %T) -> T:
    const Factor = 3
    return x * T(Factor)

test.eq(scaled(2), 6)
test.eq(scaled(1.5), 4.5)

-- In a block of the main script.
if true:
    const Greeting = 'hi'
    test.eq(Greeting + '!', 'hi!')

-- A type expression reads it, and a constant reads the constants before it.
fn counts(text str) -> [5]int:
    const Vowels = [_]byte{'a', 'e', 'i', 'o', 'u'}
    const N = Vowels.len()
    res := [N]int(0)
    for text |c|:
        if Vowels.index(c) |i|:
            res[i] += 1
    return res

test.eq(counts('banana bread'), {4, 1, 0, 0, 0})

-- It hides a top-level constant only in its block.
const Name = 'top'

fn shadow() -> str:
    const Name = 'inner'
    return Name

fn plain() -> str:
    return Name

test.eq(shadow(), 'inner')
test.eq(plain(), 'top')

-- A function evaluated at compile time.
fn answer() -> int:
    const Half = 21
    return Half * 2

const Answer = answer()
test.eq(Answer, 42)

--cytest: pass
