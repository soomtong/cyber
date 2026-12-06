use t 'test'

-- A line indented deeper than the statement that starts with `.name` continues the postfix chain of the line before.
s := 'a,b,c'
    .split(',')
t.eq(s.len(), 3)

-- Blank and comment lines between are skipped, and each line can end with a comment.
n := 'a b'   -- the source
    .split(' ')   -- two words

    -- the count
    .len()
t.eq(n, 2)

-- In a function, deeper than its statements. Inside a call too.
fn words(text str) -> int:
    return text
        .split(' ')
        .len()
t.eq(words('x y z'), 3)
t.eq(max(1, 'abc'
    .len()), 3)

-- `.?`, `.*`, `?.` and `.!` continue too.
o := ?str('abc')
t.eq(o
    .?
    .len(), 3)
m := o
    ?.len()
t.eq(m.?, 3)
r := ^10
t.eq(r
    .*, 10)
type Shape enum:
    case circle float
    case square float
sh := Shape.circle(2.0)
t.eq(sh
    .!circle, 2.0)

-- The chain binds to the term before it, as on one line: `1 + 'abc'.len()`.
x := 1 + 'abc'
    .len()
t.eq(x, 4)

-- The header of a block.
if 'abc'
        .len() == 3:
    x = 0
t.eq(x, 0)

--cytest: pass
