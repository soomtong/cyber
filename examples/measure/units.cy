-- Converts a value from one unit to another of length, mass, volume, temperature or time. The domain version of
-- `examples/units.cy`: a `Quantity` is a value with its unit, and a conversion that makes no sense is an error with a
-- name:
--   cyber examples/measure/units.cy 5 km mi
--   cyber examples/measure/units.cy 98.6 F C
--   cyber examples/measure/units.cy
--   printf '2\ncup\nml\n' | cyber examples/measure/units.cy
use os

-- Domain

type Dimension enum:
    case length
    case mass
    case volume
    case temperature
    case time

const Dimensions = [_]Dimension{.length, .mass, .volume, .temperature, .time}

-- A unit and how to get the base unit of its dimension (m, kg, L, K, s) from a value in it: `(x + offset) * factor`.
-- Only the temperatures have an offset, since their zero is not the zero of the base unit.
type Unit:
    symbol str
    of Dimension
    factor float
    offset float = 0.0

const Units = [33]Unit{
    {symbol: 'mm', of: .length, factor: 0.001},
    {symbol: 'cm', of: .length, factor: 0.01},
    {symbol: 'm', of: .length, factor: 1.0},
    {symbol: 'km', of: .length, factor: 1000.0},
    {symbol: 'in', of: .length, factor: 0.0254},
    {symbol: 'ft', of: .length, factor: 0.3048},
    {symbol: 'yd', of: .length, factor: 0.9144},
    {symbol: 'mi', of: .length, factor: 1609.344},
    {symbol: 'mg', of: .mass, factor: 0.000001},
    {symbol: 'g', of: .mass, factor: 0.001},
    {symbol: 'kg', of: .mass, factor: 1.0},
    {symbol: 't', of: .mass, factor: 1000.0},
    {symbol: 'oz', of: .mass, factor: 0.028349523125},
    {symbol: 'lb', of: .mass, factor: 0.45359237},
    {symbol: 'ml', of: .volume, factor: 0.001},
    {symbol: 'l', of: .volume, factor: 1.0},
    {symbol: 'm3', of: .volume, factor: 1000.0},
    {symbol: 'tsp', of: .volume, factor: 0.00492892159375},
    {symbol: 'tbsp', of: .volume, factor: 0.01478676478125},
    {symbol: 'cup', of: .volume, factor: 0.2365882365},
    {symbol: 'pt', of: .volume, factor: 0.473176473},
    {symbol: 'qt', of: .volume, factor: 0.946352946},
    {symbol: 'gal', of: .volume, factor: 3.785411784},
    {symbol: 'K', of: .temperature, factor: 1.0},
    {symbol: 'C', of: .temperature, factor: 1.0, offset: 273.15},
    {symbol: 'F', of: .temperature, factor: 5.0 / 9.0, offset: 459.67},
    {symbol: 'ms', of: .time, factor: 0.001},
    {symbol: 's', of: .time, factor: 1.0},
    {symbol: 'min', of: .time, factor: 60.0},
    {symbol: 'h', of: .time, factor: 3600.0},
    {symbol: 'd', of: .time, factor: 86400.0},
    {symbol: 'wk', of: .time, factor: 604800.0},
    {symbol: 'yr', of: .time, factor: 31557600.0},
}

type Quantity:
    value float
    unit Unit

type ConversionError error:
    case OtherDimension
    case BelowAbsoluteZero

fn (&Quantity) to(unit Unit) -> ConversionError!Quantity:
    if self.unit.of != unit.of:
        return .OtherDimension
    base := (self.value + self.unit.offset) * self.unit.factor
    if unit.of == .temperature and base < 0:
        return .BelowAbsoluteZero
    return Quantity{value: base / unit.factor - unit.offset, unit: unit}

-- Reading

-- Values beyond this are not measurements, and their digits would only be noise.
const MaxValue = 1e15

type InputError error:
    case NotANumber
    case OutOfRange
    case UnknownUnit

fn parse_value(text str) -> InputError!float:
    x := float.parse(text.trim()) !else return .NotANumber
    -- Written so that NaN, which passes no comparison, is turned away too.
    if !(x >= -MaxValue and x <= MaxValue):
        return .OutOfRange
    return x

-- The unit written `text`, in any case.
fn Unit::parse(text str) -> InputError!Unit:
    wanted := text.trim().lower()
    for Units |unit|:
        if unit.symbol.lower() == wanted:
            return unit
    return .UnknownUnit

-- Words

-- Six significant digits keep a result like 3.10686 readable and are more than a measurement holds.
fn (&Quantity) text() -> str:
    return '%{self.value.fmt({digits: 6})} %{self.unit.symbol}'

-- A line for each dimension with its units: `temperature: K, C, F`.
fn unit_list() -> str:
    lines := []str{}
    for Dimensions |dimension|:
        symbols := []str{}
        for Units |unit|:
            if unit.of == dimension:
                symbols += unit.symbol
        lines += '  %{dimension.name()}: %{symbols.join(', ')}'
    return lines.join('\n')

fn explain_input(err InputError, text str) -> str:
    return switch err:
        case .NotANumber => '`%{text.trim()}` is not a number.'
        case .OutOfRange => 'The value must be between -1e15 and 1e15.'
        case .UnknownUnit => '`%{text.trim()}` is not a unit I know. The units are:\n%{unit_list()}'

fn explain_conversion(err ConversionError, from Quantity, to Unit) -> str:
    return switch err:
        case .OtherDimension => 'Can not convert %{from.unit.of.name()} (%{from.unit.symbol}) to %{to.of.name()} (%{to.symbol}).'
        case .BelowAbsoluteZero => '%{from.text()} is below absolute zero.'

-- Program

-- What `parse` makes of `arg`, or of the input when there is none: at a terminal it asks until the answer is good,
-- and from a pipe the next line decides.
fn read(arg ?str, prompt str, parse Func[fn(str) -> InputError!%T]) -> !?T:
    while:
        text := arg ?else (os.input(prompt)! ?else return none)
        x := parse(text) !else |err|:
            eprint(explain_input(err, text))
            if arg != none or !os.stdin().is_terminal():
                return none
            continue
        return x

fn main() -> !void:
    args := os.args()[1..]
    if args.len() != 0 and args.len() != 3:
        eprint('Give the value and the two units, like `5 km mi`, or nothing to be asked for them.')
        os.exit(1)
    value := read(args.get(0), 'Value: ', parse_value)! ?else os.exit(1)
    from := Quantity{value: value, unit: read(args.get(1), 'From unit: ', Unit.parse)! ?else os.exit(1)}
    to := read(args.get(2), 'To unit: ', Unit.parse)! ?else os.exit(1)
    result := from.to(to) !else |err|:
        eprint(explain_conversion(err, from, to))
        os.exit(1)
    print('%{from.text()} = %{result.text()}')
