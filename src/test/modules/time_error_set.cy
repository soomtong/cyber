-- The error sets of `time`.
use time
use t 'test'

-- An exhaustive `switch` over `time.ParseError` needs no `else`.
fn why(s str) -> str:
    _ = time.parse(s) !else |err|:
        switch err:
            case error.Syntax:
                return 'syntax'
            case time.ParseError.Range:
                return 'range'
    return 'ok'

t.eq('ok', why('2026-11-15T10:22:03Z'))
t.eq('syntax', why('2026-11-15'))
t.eq('range', why('2026-02-30T10:22:03Z'))

-- `time.date` and `add_months` return `time.RangeError`, a subset of `time.ParseError`: `!` propagates them from a
-- function declared with the larger set.
fn first_of_next_month(s str) -> time.ParseError!time.Date:
    d := time.parse_date(s)!
    return time.date(d.year(), d.month(), 1)!.add_months(1)!

t.eq('2026-12-01', first_of_next_month('2026-11-15')!.format())
t.eq(error.Syntax, first_of_next_month('2026/11/15').unwrap_error())
t.eq(error.Range, first_of_next_month('9999-12-15').unwrap_error())

-- A user set that unions the time sets: `parse_format` returns `ParseError || FormatError`.
type AppError error:
    case Config

type LoadError = time.ParseError || time.FormatError || AppError

fn load(s str, fmt str) -> LoadError!time.DateTime:
    if fmt.len() == 0:
        return error.Config
    return time.parse_format(s, fmt)!

t.eq(error.Config, load('15/11/2026', '').unwrap_error())
t.eq(error.Format, load('15/11/2026', '%d/%m/%Q').unwrap_error())
t.eq('2026-11-15T00:00:00Z', load('15/11/2026', '%d/%m/%Y')!.format())

-- `time.zone` returns `time.ZoneError`.
fn zone_why(name str) -> str:
    _ = time.zone(name) !else |err|:
        switch err:
            case error.NotFound:
                return 'not found'
            case error.Syntax:
                return 'syntax'
    return 'ok'

t.eq('ok', zone_why('UTC'))
t.eq('not found', zone_why('No/Such_Zone'))
t.eq(error.Syntax, time.zone_from_posix('KST').unwrap_error())
t.eq(error.Syntax, time.zone_from_tzif('X', 'not a TZif file'.to_bytes()).unwrap_error())

-- `reject` returns a name of `time.DisambiguationError`.
fn resolve(z time.Zone, hour int) -> str:
    _ = z.datetime(2026, 3, 8, hour, 30, 0, 0, .reject) !else |err|:
        switch err:
            case error.Range:
                return 'range'
            case error.Ambiguous:
                return 'ambiguous'
            case error.Skipped:
                return 'skipped'
    return 'ok'

ny := time.zone_from_posix('EST5EDT,M3.2.0,M11.1.0')!
t.eq('skipped', resolve(ny, 2))
t.eq('ok', resolve(ny, 3))
t.eq('range', resolve(ny, 24))

-- `parse_zoned` returns `time.ZonedParseError`.
var res time.ZonedParseError!time.DateTime = time.parse_zoned('2026-11-15T10:22:03+09:00[+08:00]')
t.eq(error.Conflict, res.unwrap_error())

--cytest: pass
