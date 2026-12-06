use t 'test'

-- A case of a `switch` expression can leave instead of giving a value: `=> continue`, `=> break`, `=> return x`, or
-- a block that ends in one of them. The result of the switch is not set on that path, and nothing is destructed
-- for it.
fn kinds(xs []int) -> []str:
    var res []str = {}
    for xs |x|:
        name := switch x:
            case 0 => continue
            case 1 => 'one'
            case 9 => break
            case 7:
                res += 'seven!'
                continue
            else => 'many'
        res += name
    return res

t.eq({'one', 'seven!', 'many'}, kinds({0, 1, 7, 2, 9, 1}))

fn first(x int) -> str:
    s := switch x:
        case 0 => return 'zero'
        else => 'n%{x}'
    return s + '!'

t.eq('zero', first(0))
t.eq('n3!', first(3))

-- In `else`, and with a value of a type that owns memory.
fn parse_all(lines []str) -> []int:
    var res []int = {}
    for lines |line|:
        n := switch line.len():
            case 0 => continue
            case 1, 2 => int.parse(line) !else continue
            else => continue
        res += n
    return res

t.eq({4, 12}, parse_all({'4', '', '12', 'xyz', 'ab'}))

-- A jump inside the value of a case leaves before the result is set: a `str` result set in an earlier pass of the
-- loop has moved on, and is not destructed again.
fn get(x int) -> ?str:
    if x == 3:
        return none
    return 'v%{x}' + '!'

fn names(xs []int) -> []str:
    var res []str = {}
    for xs |x|:
        name := switch x:
            case 3 => get(x) ?else continue
            case 4 => get(x) ?else break
            else => 'v' + str(x)
        res += name
    return res

t.eq({'v1', 'v5', 'v4!'}, names({1, 3, 5, 3, 4}))

-- A `switch` statement whose first case leaves and whose later ones are `=> expr`.
var seen []str = {}
for {0, 1, 2} |x|:
    switch x:
        case 0 => continue
        case 1 => seen.append('one')
        else => seen.append('many')
t.eq({'one', 'many'}, seen)

-- A block case can end in a call that does not return.
fn pick(x int) -> str:
    return switch x:
        case 0:
            panic('zero')
        else => 'n%{x}'

t.eq('n5', pick(5))

--cytest: pass
