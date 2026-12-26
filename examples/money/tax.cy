-- Adds the sales tax or the VAT of a country or a US state to a cost, or a rate that you give. The domain version of
-- `examples/tax.cy`: money and rates are types of their own, and the bill is worked out without printing.
--   cyber examples/money/tax.cy 19.99 US-CA
--   cyber examples/money/tax.cy 100 kr
--   cyber examples/money/tax.cy 250 8.875%
--   cyber examples/money/tax.cy
use os

-- Domain

type Cents(int):
    with Ops[`+`, `>`]

-- A rate in thousandths of a percent: 7.25% is 7250. So the sums are exact, and only the tax is rounded.
type Rate(int):
    with Ops[`>`]

-- 1,000,000,000.00
const MaxCost = Cents{100_000_000_000}
-- 100%
const MaxRate = Rate{100_000}

-- A place that taxes a sale, or a rate that the user gives.
type Region:
    name str
    rate Rate

type Bill:
    cost Cents
    tax Cents
    region Region

-- The tax is rounded to the nearest cent, half a cent up, as a receipt does.
fn (&Region) bill(cost Cents) -> Bill:
    return Bill{cost: cost, tax: Cents{(cost.0 * self.rate.0 + 50_000) / 100_000}, region: self.*}

fn (&Bill) total() -> Cents:
    return self.cost + self.tax

-- A standard rate of a country (VAT or GST) by its ISO 3166 code, or the state rate of a US state by its ISO 3166-2
-- code. Rates change: these are of 2025. A US city or county adds its own rate to that of the state.
type Listed:
    code str
    name str
    rate Rate

const Regions = [34]Listed{
    {code: 'KR', name: 'South Korea', rate: Rate{10000}},
    {code: 'JP', name: 'Japan', rate: Rate{10000}},
    {code: 'CN', name: 'China', rate: Rate{13000}},
    {code: 'IN', name: 'India', rate: Rate{18000}},
    {code: 'SG', name: 'Singapore', rate: Rate{9000}},
    {code: 'AU', name: 'Australia', rate: Rate{10000}},
    {code: 'NZ', name: 'New Zealand', rate: Rate{15000}},
    {code: 'GB', name: 'United Kingdom', rate: Rate{20000}},
    {code: 'DE', name: 'Germany', rate: Rate{19000}},
    {code: 'FR', name: 'France', rate: Rate{20000}},
    {code: 'IT', name: 'Italy', rate: Rate{22000}},
    {code: 'ES', name: 'Spain', rate: Rate{21000}},
    {code: 'NL', name: 'Netherlands', rate: Rate{21000}},
    {code: 'SE', name: 'Sweden', rate: Rate{25000}},
    {code: 'DK', name: 'Denmark', rate: Rate{25000}},
    {code: 'NO', name: 'Norway', rate: Rate{25000}},
    {code: 'HU', name: 'Hungary', rate: Rate{27000}},
    {code: 'CH', name: 'Switzerland', rate: Rate{8100}},
    {code: 'CA', name: 'Canada', rate: Rate{5000}},
    {code: 'MX', name: 'Mexico', rate: Rate{16000}},
    {code: 'US-CA', name: 'California', rate: Rate{7250}},
    {code: 'US-NY', name: 'New York', rate: Rate{4000}},
    {code: 'US-TX', name: 'Texas', rate: Rate{6250}},
    {code: 'US-FL', name: 'Florida', rate: Rate{6000}},
    {code: 'US-WA', name: 'Washington', rate: Rate{6500}},
    {code: 'US-IL', name: 'Illinois', rate: Rate{6250}},
    {code: 'US-PA', name: 'Pennsylvania', rate: Rate{6000}},
    {code: 'US-MA', name: 'Massachusetts', rate: Rate{6250}},
    {code: 'US-NJ', name: 'New Jersey', rate: Rate{6625}},
    {code: 'US-OR', name: 'Oregon', rate: Rate{0}},
    {code: 'US-DE', name: 'Delaware', rate: Rate{0}},
    {code: 'US-MT', name: 'Montana', rate: Rate{0}},
    {code: 'US-NH', name: 'New Hampshire', rate: Rate{0}},
    {code: 'US-AK', name: 'Alaska', rate: Rate{0}},
}

-- Reading

type InputError error:
    case NotAnAmount
    case TooExpensive
    case NotARate
    case UnknownPlace

-- The number in `text` with at most `places` digits after the point, as a whole number of its smallest unit:
-- `12.3` with 2 places is 1230. `none` for a sign, an exponent, too many digits or anything but digits and one point.
fn parse_fixed(text str, places int) -> ?int:
    parts := text.split('.')
    if parts.len() > 2:
        return none
    whole := parts[0]
    frac := parts.get(1) ?else ''
    if whole.len() + frac.len() == 0 or whole.len() > 12 or frac.len() > places:
        return none
    for whole + frac |c|:
        if !str.is_ascii_digit(c):
            return none
    return int.parse(whole + frac.pad_right(places, '0')) !else none

fn Cents::parse(text str) -> InputError!Cents:
    cost := Cents{parse_fixed(text.trim(), 2) ?else return .NotAnAmount}
    if cost > MaxCost:
        return .TooExpensive
    return cost

fn Rate::parse(text str) -> InputError!Rate:
    rate := Rate{parse_fixed(text, 3) ?else return .NotARate}
    if rate > MaxRate:
        return .NotARate
    return rate

-- The region of a code, in any case, or a rate such as `8.875%`.
fn Region::parse(text str) -> InputError!Region:
    t := text.trim()
    if t.ends_with('%'):
        return Region{name: 'Rate', rate: Rate.parse(t[..t.len() - 1])!}
    for Regions |listed|:
        if listed.code == t.upper():
            return Region{name: listed.name, rate: listed.rate}
    return .UnknownPlace

-- Words

-- Money with the digits in groups of three: 1,234.50.
fn (Cents) text() -> str:
    return (self.0 / 100.0).fmt({places: 2, sep: ','})

-- 7250 is `7.25%`, 10000 is `10%`.
fn (Rate) text() -> str:
    whole, frac := self.0 / 1000, self.0 % 1000
    if frac == 0:
        return '%{whole}%'
    return '%{whole}.%{frac.fmt(.dec, {pad: '0', width: 3}).trim_right('0')}%'

fn (&Bill) text() -> str:
    total := self.total().text()
    width := total.len()
    return []str{
        'Cost:  %{self.cost.text().pad_left(width)}',
        'Tax:   %{self.tax.text().pad_left(width)}  (%{self.region.name}, %{self.region.rate.text()})',
        'Total: %{total}',
    }.join('\n')

fn region_codes() -> str:
    codes := []str{}
    for Regions |listed|:
        codes += listed.code
    return codes.join(', ')

fn explain(err InputError, text str) -> str:
    t := text.trim()
    return switch err:
        case .NotAnAmount => '`%{t}` is not an amount such as `19.99`, with at most two digits after the point.'
        case .TooExpensive => 'The cost must be at most %{MaxCost.text()}.'
        case .NotARate => '`%{t}` is not a rate from 0% to 100% with at most three digits after the point.'
        case .UnknownPlace => '`%{t}` is not a place I know. Give a rate such as `8.875%`, or one of: %{region_codes()}.'

-- Program

-- What `parse` makes of `arg`, or of the input when there is none: at a terminal it asks until the answer is good,
-- and from a pipe the next line decides.
fn read(arg ?str, prompt str, parse Func[fn(str) -> InputError!%T]) -> !?T:
    while:
        text := arg ?else (os.input(prompt)! ?else return none)
        x := parse(text) !else |err|:
            eprint(explain(err, text))
            if arg != none or !os.stdin().is_terminal():
                return none
            continue
        return x

fn main() -> !void:
    args := os.args()[1..]
    if args.len() != 0 and args.len() != 2:
        eprint('Give the cost and the place, such as `19.99 US-CA`, or nothing to be asked for them.')
        os.exit(1)
    cost := read(args.get(0), 'Cost: ', Cents.parse)! ?else os.exit(1)
    region := read(args.get(1), 'Country, US state or rate (such as KR, US-CA or 8.875%): ', Region.parse)! ?else os.exit(1)
    print(region.bill(cost).text())
