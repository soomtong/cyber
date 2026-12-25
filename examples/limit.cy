-- Finds the limit of f(x) as x goes to a number or to infinity, by evaluating f closer and closer to it from each
-- side: sin(x)/x at 0 is 1, (1 + 1/x)^x at inf is e, 1/x at 0 has none (-inf from the left, inf from the right).
-- f is read with a grammar of the `peg` module: + - * / ^, brackets, x, pi, e and functions such as sin and sqrt.
-- The function and the point come from the command line, or from prompts at a terminal or a pipe:
--   cyber examples/limit.cy 'sin(x)/x' 0
--   cyber examples/limit.cy '(1 + 1/x)^x' inf
--   cyber examples/limit.cy
use os
use math
use peg

-- `-x^2` is -(x^2), and `2^-x` takes the minus into the exponent. `^` groups to the right: 2^3^2 is 2^9.
const Grammar = """
    expr    <- %s* sum %s* !.
    sum     <- {:sum: product (%s* {:op: [+-] :} %s* product)* :}
    product <- {:product: unary (%s* {:op: [*/] :} %s* unary)* :}
    unary   <- {:neg: '-' %s* unary :} / power
    power   <- {:power: atom (%s* '^' %s* unary)? :}
    atom    <- {:num: %d+ ('.' %d+)? ([eE] [+-]? %d+)? :}
             / {:call: {:name: %a+ %w* :} %s* '(' %s* sum %s* ')' :}
             / {:name: %a+ %w* :}
             / '(' %s* sum %s* ')'
"""

const Functions = [_]str{'sin', 'cos', 'tan', 'asin', 'acos', 'atan', 'sinh', 'cosh', 'tanh', 'exp', 'ln', 'log10',
    'sqrt', 'abs'}

-- `f` read into a tree of captures, after the names in it were checked.
type Function:
    text str
    tree peg.Capture

fn apply(name str, v float) -> float:
    switch name:
        case 'sin': return math.sin(v)
        case 'cos': return math.cos(v)
        case 'tan': return math.tan(v)
        case 'asin': return math.asin(v)
        case 'acos': return math.acos(v)
        case 'atan': return math.atan(v)
        case 'sinh': return math.sinh(v)
        case 'cosh': return math.cosh(v)
        case 'tanh': return math.tanh(v)
        case 'exp': return math.exp(v)
        case 'ln': return math.ln(v)
        case 'log10': return math.log10(v)
        case 'sqrt': return math.sqrt(v)
        else: return math.abs(v)

-- The value of the capture `c` at `x`. Outside the domain of a function the value is nan (`sqrt(-1)`), and a
-- division by zero is inf.
fn value(c &peg.Capture, x float) -> float:
    switch c.name:
        case 'sum', 'product':
            acc := value(&c.kids[0], x)
            i := 1
            while i < c.kids.len():
                right := value(&c.kids[i + 1], x)
                acc = switch c.kids[i].text:
                    case '+' => acc + right
                    case '-' => acc - right
                    case '*' => acc * right
                    else => acc / right
                i += 2
            return acc
        case 'neg':
            return -value(&c.kids[0], x)
        case 'power':
            base := value(&c.kids[0], x)
            if c.kids.len() == 1:
                return base
            return math.pow(base, value(&c.kids[1], x))
        case 'num':
            return float.parse(c.text) !else math.nan
        case 'call':
            return apply(c.kids[0].text, value(&c.kids[1], x))
        case 'name':
            return switch c.text:
                case 'pi' => math.pi
                case 'e' => math.e
                else => x
        else:
            -- The capture of the whole input.
            return value(&c.kids[0], x)

-- The first name in `c` that is not `x`, `pi`, `e` or a function, as an error message.
fn unknown_name(c &peg.Capture) -> ?str:
    if c.name == 'name' and c.text != 'x' and c.text != 'pi' and c.text != 'e':
        return '`%{c.text}` is not `x`, `pi` or `e`.'
    if c.name == 'call':
        if !Functions.contains(c.kids[0].text):
            return '`%{c.kids[0].text}` is not a function. The functions are %{Functions.join(', ')}.'
        -- The argument only: the first capture is the name of the function.
        return unknown_name(&c.kids[1])
    for c.kids |&k|:
        if unknown_name(k) |msg|:
            return msg
    return none

fn parse_function(grammar &peg.Peg, text str) -> ?Function:
    var diag peg.Diag = {}
    tree := grammar.parse(text, &&diag) !else:
        eprint('`%{text}`: %{diag.msg}')
        return none
    if unknown_name(&tree) |msg|:
        eprint(msg)
        return none
    return Function{text: text, tree: tree}

-- Where x goes.
type Point enum:
    with Display
    case at float
    case pos_inf
    case neg_inf

fn parse_point(text str) -> ?Point:
    t := text.trim()
    switch t:
        case 'inf', '+inf', '∞', '+∞': return Point.pos_inf
        case '-inf', '-∞': return Point.neg_inf
        else:
            a := float.parse(t) !else:
                eprint('`%{t}` is not a number, `inf` or `-inf`.')
                return none
            return Point.at(a)

-- What f does on one side: it settles at a value, grows without bound, is not defined there, or does neither.
type Approach enum:
    with Display
    case value float
    case pos_inf
    case neg_inf
    case undefined
    case unsettled

-- The steps toward the point: x = a ± 10^-k, or x = ±10^k for an infinite point.
const Steps = 8

-- Where f goes, from its values at three points in a row: x = a + 10^-k, 10^-(k+1), 10^-(k+2). d1 and d2 are the
-- steps between the values, and r = d2 / d1 is their ratio. With a ratio below 1 the steps shrink like a geometric
-- series, whose sum is the rest of the way: the value is y + d2 * r / (1 - r), where y is the last of the three.
-- sqrt(x) at 0 moves by a factor of 0.32 at each step and lands on 0. With a ratio of 1 or more and steps of one sign,
-- f grows without bound: ln(x) at 0 falls by 2.3 at each step, 1/x by ten times more.
fn estimate(y0 float, y1 float, y2 float) -> Approach:
    if math.is_nan(y2):
        return .undefined
    if math.is_inf(y2):
        return if (y2 > 0.0) .pos_inf else .neg_inf
    d1, d2 := y1 - y0, y2 - y1
    if math.abs(d2) <= 1e-12 * (1.0 + math.abs(y2)):
        return .value(y2)
    r := d2 / d1
    if math.abs(r) < 0.95:
        return .value(y2 + d2 * r / (1.0 - r))
    if r > 0.0:
        return if (d2 > 0.0) .pos_inf else .neg_inf
    return .unsettled

fn (&Approach) number() -> ?float:
    switch self.*:
        case .value |v|: return v
        else: return none

-- Each three steps in a row give an estimate, and the two neighbours that agree best decide. The first steps are
-- far from the point, and the last lose digits to rounding: (1 - cos x)/x^2 is all cancellation at x = 1e-8, where
-- it can even look unbounded. So agreeing values come first, and an unbounded f is one whose last two estimates
-- say so.
fn approach(f &Function, xs []float) -> Approach:
    var ys []float = {}
    for xs |x|:
        ys += value(&f.tree, x)
    if math.is_nan(ys[ys.len() - 1]):
        return .undefined
    var estimates []Approach = {}
    for 2..ys.len() |i|:
        estimates += estimate(ys[i - 2], ys[i - 1], ys[i])
    var best ?float = none
    best_gap := 1e-6
    for 1..estimates.len() |i|:
        v := estimates[i].number() ?else continue
        w := estimates[i - 1].number() ?else continue
        gap := math.abs(v - w) / (1.0 + math.abs(v))
        if gap < best_gap:
            best, best_gap = v, gap
    if best |v|:
        return .value(v)
    last := estimates[estimates.len() - 1]
    if (last == .pos_inf or last == .neg_inf) and last == estimates[estimates.len() - 2]:
        return last
    return .unsettled

fn (&Approach) text() -> str:
    switch self.*:
        case .value |v|:
            -- 5 digits, which the steps get right, and no `-0.0` from the left of 0.
            return if (math.abs(v) < 1e-7) '0.0' else v.fmt({digits: 5})
        case .pos_inf: return 'inf'
        case .neg_inf: return '-inf'
        case .undefined: return 'not defined'
        case .unsettled: return 'not settling'

fn same(a Approach, b Approach) -> bool:
    if a.number() |v|:
        w := b.number() ?else return false
        return math.abs(v - w) <= 1e-6 * (1.0 + math.abs(v))
    return a == b

fn limit_text(f &Function, point Point) -> str:
    var xs []float = {}
    switch point:
        case .at |a|:
            var from_left []float = {}
            for 1..Steps + 1 |k|:
                h := math.pow(10.0, -float(k))
                from_left += a - h
                xs += a + h
            left, right := approach(f, from_left), approach(f, xs)
            if same(left, right):
                return str(right)
            return 'none: %{left} from the left, %{right} from the right'
        case .pos_inf:
            for 1..Steps + 1 |k|:
                xs += math.pow(10.0, float(k))
            return str(approach(f, xs))
        case .neg_inf:
            for 1..Steps + 1 |k|:
                xs += -math.pow(10.0, float(k))
            return str(approach(f, xs))

fn (&Point) text() -> str:
    switch self.*:
        case .at |a|: return a.fmt({digits: 6})
        case .pos_inf: return 'inf'
        case .neg_inf: return '-inf'

fn main() -> !void:
    grammar := peg.compile(Grammar)!
    args := os.args()[1..]
    f_text, at_text := '', ''
    if args.len() == 2:
        f_text, at_text = args[0], args[1]
    else args.len() == 0:
        f_text = os.input('f(x) = ')! ?else return
        at_text = os.input('x -> ')! ?else return
    else:
        eprint('Give f(x) and the point, such as `sin(x)/x 0`, or nothing to be asked for them.')
        os.exit(1)
    f := parse_function(&grammar, f_text.trim()) ?else os.exit(1)
    point := parse_point(at_text) ?else os.exit(1)
    print('lim x -> %{point} of %{f.text} = %{limit_text(&f, point)}')
