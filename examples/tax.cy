-- Adds the sales tax or the VAT of a country or a US state to a cost, or a rate that you give.
-- The cost and the place come from the command line, from prompts at a terminal or from two lines of a pipe:
--   cyber examples/tax.cy 19.99 US-CA
--   cyber examples/tax.cy 100 kr
--   cyber examples/tax.cy 250 8.875%
--   cyber examples/tax.cy
use os

-- Money is kept in cents and a rate in thousandths of a percent (7.25% is 7250), so the sums are exact and only the
-- tax is rounded, to the nearest cent, as a receipt does.
const MaxCost = 1_000_000_000

-- A standard rate of a country (VAT or GST) by its ISO 3166 code, or the state rate of a US state by its ISO 3166-2
-- code. Rates change: these are of 2025. A US city or county adds its own rate to that of the state.
type Region:
    code str
    name str
    rate int

const Regions = [34]Region{
    {code: 'KR', name: 'South Korea', rate: 10000},
    {code: 'JP', name: 'Japan', rate: 10000},
    {code: 'CN', name: 'China', rate: 13000},
    {code: 'IN', name: 'India', rate: 18000},
    {code: 'SG', name: 'Singapore', rate: 9000},
    {code: 'AU', name: 'Australia', rate: 10000},
    {code: 'NZ', name: 'New Zealand', rate: 15000},
    {code: 'GB', name: 'United Kingdom', rate: 20000},
    {code: 'DE', name: 'Germany', rate: 19000},
    {code: 'FR', name: 'France', rate: 20000},
    {code: 'IT', name: 'Italy', rate: 22000},
    {code: 'ES', name: 'Spain', rate: 21000},
    {code: 'NL', name: 'Netherlands', rate: 21000},
    {code: 'SE', name: 'Sweden', rate: 25000},
    {code: 'DK', name: 'Denmark', rate: 25000},
    {code: 'NO', name: 'Norway', rate: 25000},
    {code: 'HU', name: 'Hungary', rate: 27000},
    {code: 'CH', name: 'Switzerland', rate: 8100},
    {code: 'CA', name: 'Canada', rate: 5000},
    {code: 'MX', name: 'Mexico', rate: 16000},
    {code: 'US-CA', name: 'California', rate: 7250},
    {code: 'US-NY', name: 'New York', rate: 4000},
    {code: 'US-TX', name: 'Texas', rate: 6250},
    {code: 'US-FL', name: 'Florida', rate: 6000},
    {code: 'US-WA', name: 'Washington', rate: 6500},
    {code: 'US-IL', name: 'Illinois', rate: 6250},
    {code: 'US-PA', name: 'Pennsylvania', rate: 6000},
    {code: 'US-MA', name: 'Massachusetts', rate: 6250},
    {code: 'US-NJ', name: 'New Jersey', rate: 6625},
    {code: 'US-OR', name: 'Oregon', rate: 0},
    {code: 'US-DE', name: 'Delaware', rate: 0},
    {code: 'US-MT', name: 'Montana', rate: 0},
    {code: 'US-NH', name: 'New Hampshire', rate: 0},
    {code: 'US-AK', name: 'Alaska', rate: 0},
}

-- The number in `text` with at most `places` digits after the point, as a whole number of its smallest unit:
-- `12.3` with 2 places is 1230. `none` for a sign, an exponent, too many digits or anything but digits and one point.
fn parse_fixed(text str, places int) -> ?int:
    parts := text.split('.')
    if parts.len() > 2:
        return none
    whole := parts[0]
    frac := if (parts.len() == 2) parts[1] else ''
    if whole.len() + frac.len() == 0 or whole.len() > 12 or frac.len() > places:
        return none
    for whole + frac |c|:
        if !str.is_ascii_digit(c):
            return none
    n := if (whole.len() > 0) int.parse(whole) !else return none else 0
    f := if (frac.len() > 0) int.parse(frac) !else return none else 0
    return n * 10 ** places + f * 10 ** (places - frac.len())

-- `c` cents as money with the digits in groups of three: 1,234.50.
fn money(c int) -> str:
    return (c / 100.0).fmt({places: 2, sep: ','})

-- A rate in thousandths of a percent as a percent: 7250 is `7.25%`, 10000 is `10%`.
fn percent(rate int) -> str:
    frac := rate % 1000
    if frac == 0:
        return '%{rate / 1000}%'
    return '%{rate / 1000}.%{frac.fmt(.dec, {pad: '0', width: 3}).trim_right('0')}%'

fn parse_cost(text str) -> ?int:
    t := text.trim()
    cost := parse_fixed(t, 2) ?else:
        eprint('`%{t}` is not an amount such as `19.99`, with at most two digits after the point.')
        return none
    if cost > MaxCost * 100:
        eprint('The cost must be at most %{money(MaxCost * 100)}.')
        return none
    return cost

-- The region of a code in `text`, in any case, or a rate such as `8.875%`. `none` after listing the codes.
fn parse_region(text str) -> ?Region:
    t := text.trim()
    if t.ends_with('%'):
        rate := parse_fixed(t[0..t.len() - 1], 3) ?else 100_001
        if rate > 100_000:
            eprint('`%{t}` is not a rate from 0% to 100% with at most three digits after the point.')
            return none
        return Region{code: t, name: 'Rate', rate: rate}
    for Regions |region|:
        if region.code == t.upper():
            return region
    var codes []str = {}
    for Regions |region|:
        codes += region.code
    eprint('`%{t}` is not a place I know. Give a rate such as `8.875%`, or one of: %{codes.join(', ')}.')
    return none

-- Asks with `prompt` until `parse` takes the answer at a terminal. From a pipe, the next line decides.
fn ask(prompt str, parse Func[fn(str) -> ?%T]) -> !?T:
    while os.input(prompt)! |line|:
        if parse(line) |x|:
            return x
        if !os.stdin().is_terminal():
            return none
    return none

fn main() -> !void:
    args := os.args()[1..]
    if args.len() != 0 and args.len() != 2:
        eprint('Give the cost and the place, such as `19.99 US-CA`, or nothing to be asked for them.')
        os.exit(1)
    asked := args.len() == 0
    cost := (if (asked) ask('Cost: ', parse_cost)! else parse_cost(args[0])) ?else os.exit(1)
    region := (if (asked) ask('Country, US state or rate (such as KR, US-CA or 8.875%): ', parse_region)! else parse_region(args[1])) ?else os.exit(1)
    -- Rounds half a cent up: the tax is cost * rate / 100,000 cents.
    tax := (cost * region.rate + 50_000) / 100_000
    rows := [3]str{money(cost), money(tax), money(cost + tax)}
    width := rows[2].len()
    print('Cost:  %{rows[0].pad_left(width)}')
    print('Tax:   %{rows[1].pad_left(width)}  (%{region.name}, %{percent(region.rate)})')
    print('Total: %{rows[2].pad_left(width)}')
