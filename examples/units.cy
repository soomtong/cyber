-- Converts a value from one unit to another of length, mass, volume, temperature or time.
-- The value and the two units come from the command line, from prompts at a terminal or from three lines of a pipe:
--   cyber examples/units.cy 5 km mi
--   cyber examples/units.cy 98.6 F C
--   cyber examples/units.cy
--   printf '2\ncup\nml\n' | cyber examples/units.cy
use os

-- Values beyond this are not measurements, and their digits would only be noise.
const MaxValue = 1e15

type Kind enum:
    case length
    case mass
    case volume
    case temperature
    case time

fn (Kind) name() -> str:
    return switch self:
        case .length      => 'length'
        case .mass        => 'mass'
        case .volume      => 'volume'
        case .temperature => 'temperature'
        case .time        => 'time'

-- A unit and how to get the base unit of its kind (m, kg, L, K, s) from a value in it: `(x + offset) * factor`.
-- Only the temperatures have an offset, since their zero is not the zero of the base unit.
type Unit:
    symbol str
    kind   Kind
    factor float
    offset float = 0.0

const Units = [33]Unit{
    {symbol: 'mm', kind: .length, factor: 0.001},
    {symbol: 'cm', kind: .length, factor: 0.01},
    {symbol: 'm', kind: .length, factor: 1.0},
    {symbol: 'km', kind: .length, factor: 1000.0},
    {symbol: 'in', kind: .length, factor: 0.0254},
    {symbol: 'ft', kind: .length, factor: 0.3048},
    {symbol: 'yd', kind: .length, factor: 0.9144},
    {symbol: 'mi', kind: .length, factor: 1609.344},
    {symbol: 'mg', kind: .mass, factor: 0.000001},
    {symbol: 'g', kind: .mass, factor: 0.001},
    {symbol: 'kg', kind: .mass, factor: 1.0},
    {symbol: 't', kind: .mass, factor: 1000.0},
    {symbol: 'oz', kind: .mass, factor: 0.028349523125},
    {symbol: 'lb', kind: .mass, factor: 0.45359237},
    {symbol: 'ml', kind: .volume, factor: 0.001},
    {symbol: 'l', kind: .volume, factor: 1.0},
    {symbol: 'm3', kind: .volume, factor: 1000.0},
    {symbol: 'tsp', kind: .volume, factor: 0.00492892159375},
    {symbol: 'tbsp', kind: .volume, factor: 0.01478676478125},
    {symbol: 'cup', kind: .volume, factor: 0.2365882365},
    {symbol: 'pt', kind: .volume, factor: 0.473176473},
    {symbol: 'qt', kind: .volume, factor: 0.946352946},
    {symbol: 'gal', kind: .volume, factor: 3.785411784},
    {symbol: 'K', kind: .temperature, factor: 1.0},
    {symbol: 'C', kind: .temperature, factor: 1.0, offset: 273.15},
    {symbol: 'F', kind: .temperature, factor: 5.0 / 9.0, offset: 459.67},
    {symbol: 'ms', kind: .time, factor: 0.001},
    {symbol: 's', kind: .time, factor: 1.0},
    {symbol: 'min', kind: .time, factor: 60.0},
    {symbol: 'h', kind: .time, factor: 3600.0},
    {symbol: 'd', kind: .time, factor: 86400.0},
    {symbol: 'wk', kind: .time, factor: 604800.0},
    {symbol: 'yr', kind: .time, factor: 31557600.0},
}

-- The symbols of `kind`: `K, C, F`.
fn symbols(kind Kind) -> str:
    var names []str = {}
    for Units |unit|:
        if unit.kind == kind:
            names += unit.symbol
    return names.join(', ')

-- The unit written `text`, in any case, or `none` after listing the units there are.
fn parse_unit(text str) -> ?Unit:
    wanted := text.trim().lower()
    for Units |unit|:
        if unit.symbol.lower() == wanted:
            return unit
    eprint('`%{text.trim()}` is not a unit I know. The units are:')
    for {Kind.length, .mass, .volume, .temperature, .time} |kind|:
        eprint('  %{kind.name()}: %{symbols(kind)}')
    return none

fn parse_value(text str) -> ?float:
    x := float.parse(text.trim()) !else:
        eprint('`%{text.trim()}` is not a number.')
        return none
    -- Written so that NaN, which passes no comparison, is turned away too.
    if !(x >= -MaxValue and x <= MaxValue):
        eprint('The value must be between -1e15 and 1e15.')
        return none
    return x

-- Asks with `prompt` until `parse` takes the answer at a terminal. From a pipe, the next line decides.
fn ask(prompt str, parse Func[fn(str) -> ?%T]) -> !?T:
    while os.input(prompt)! |line|:
        if parse(line) |x|:
            return x
        if !os.stdin().is_terminal():
            return none
    return none

-- The value `x` in the unit `from`, converted to the unit `to`, or `none` after saying why that cannot be done.
fn convert(x float, from Unit, to Unit) -> ?float:
    if from.kind != to.kind:
        eprint('Can not convert %{from.kind.name()} (%{from.symbol}) to %{to.kind.name()} (%{to.symbol}).')
        return none
    base := (x + from.offset) * from.factor
    if from.kind == .temperature and base < 0:
        eprint('%{x.fmt({digits: 6})} %{from.symbol} is below absolute zero.')
        return none
    return base / to.factor - to.offset

fn main() -> !void:
    args := os.args()[1..]
    if args.len() != 0 and args.len() != 3:
        eprint('Give the value and the two units, like `5 km mi`, or nothing to be asked for them.')
        os.exit(1)
    asked := args.len() == 0
    x := (if (asked) ask('Value: ', parse_value)! else parse_value(args[0])) ?else os.exit(1)
    from := (if (asked) ask('From unit: ', parse_unit)! else parse_unit(args[1])) ?else os.exit(1)
    to := (if (asked) ask('To unit: ', parse_unit)! else parse_unit(args[2])) ?else os.exit(1)
    y := convert(x, from, to) ?else os.exit(1)
    -- Six significant digits keep a result like 3.10686 readable and are more than a measurement holds.
    print('%{x.fmt({digits: 6})} %{from.symbol} = %{y.fmt({digits: 6})} %{to.symbol}')
