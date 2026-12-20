-- What the types check before the program runs: closed error sets and their union, a recursive choice type, a
-- higher-order function that infers the error set, a door whose state is in its type, and lengths and times that
-- take only the operators that keep their units:
--   cyber examples/typed_errors.cy

type LexError error:
    case BadChar
    case Empty

type EvalError error:
    case DivByZero
    case Overflow

type CalcError = LexError || EvalError

type Expr enum:
    case num int
    case add ^Pair
    case div ^Pair

type Pair(l Expr, r Expr)

fn eval(e &Expr) -> EvalError!int:
    switch e.*:
        case .num |n|:
            return n
        case .add |p|:
            a := eval(&p.l)!
            b := eval(&p.r)!
            return a.checked_add(b) ?else return .Overflow
        case .div |p|:
            a := eval(&p.l)!
            b := eval(&p.r)!
            if b == 0: return .DivByZero
            return a.checked_div(b) ?else return .Overflow

fn lex_int(s str) -> LexError!int:
    if s.len() == 0: return .Empty
    return int.parse(s) !else return .BadChar

-- `LexError!int` and `EvalError!int` both convert to `CalcError!int`, so `!` passes either on.
fn run(a, b str) -> CalcError!int:
    x := lex_int(a)!
    y := lex_int(b)!
    e := Expr.div(^Pair{Expr.add(^Pair{.num(x), .num(10)}), .num(y)})
    return eval(&e)!

-- Leaving out a case is a compile error that names it.
fn explain(err CalcError) -> str:
    switch err:
        case .BadChar: return 'not a number'
        case .Empty: return 'empty input'
        case .DivByZero: return 'division by zero'
        case .Overflow: return 'overflow'

for [][]str{{'20', '3'}, {'20', '0'}, {'x', '1'}, {'', '1'}} |args|:
    n := run(args[0], args[1]) !else |err|:
        print('%{args}: %{explain(err)}')
        continue
    print('%{args}: %{n}')

-- `E` is inferred as `LexError`, so `err == .Overflow` in the handler would be a compile error.
fn attempt(f fn() -> %E!%T, on_err fn(E) -> T) -> T:
    return f() !else |err|:
        return on_err(err)

fn read_x() -> LexError!int:
    return lex_int('x')

print(attempt(read_x, |err| if (err == .BadChar) -1 else 0))   --> -1

-- The state of a door is a `const` template parameter: `open(open(d))` is
-- 'Expected argument `Door[DoorState.closed]`, found `Door[DoorState.open]` ...'.
type DoorState enum:
    case closed
    case open
    case locked

type Door[const S DoorState]:
    name str

fn open(d Door[.closed]) -> Door[.open]:
    return {name = d.name}

fn close(d Door[.open]) -> Door[.closed]:
    return {name = d.name}

fn lock(d Door[.closed], key str) -> Door[.locked]:
    return {name = '%{d.name}#%{key}'}

door := lock(close(open(Door[.closed]{name = 'front'})), 'k1')
print(type.name(type.of(door)))   --> Door[DoorState.locked]

-- `Meters{1} + Seconds{2}` and `Meters{1} * Meters{2}` are compile errors.
type Meters(float):
    with Ops[`+`, `-`, `<`]

type Seconds(float):
    with Ops[`+`, `<`]

type Speed(float)

fn `/`(d Meters, t Seconds) -> Speed:
    return Speed{d.0 / t.0}

dist := Meters{100} + Meters{20}
print(dist / Seconds{8})          --> Speed{15.0}
