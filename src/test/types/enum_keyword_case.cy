use test

-- A case whose name is a keyword is declared and used in backticks.
type Action enum:
    case borrow
    case `return`

var a Action = .`return`
test.eq(a, Action.`return`)
test.eq(Action.from_name('return').?, a)

fn code(a Action) -> int:
    switch a:
        case .borrow: return 1
        case .`return`: return 2

test.eq(code(a), 2)
n := switch a:
    case Action.borrow => 1
    case Action.`return` => 2
test.eq(n, 2)

--cytest: pass
