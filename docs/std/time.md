# time

Instants, calendar dates, durations and time zones. Use it to read and write timestamps, do date arithmetic, measure
elapsed time, sleep and put a time limit on a wait. To run something again after a wait, use [retry](retry.md).

```cy
use test
use time

dt := time.parse('2026-11-15T10:22:03+09:00')!
test.eq('2026-11-15T01:22:03Z', dt.utc().format())
test.eq('15 Nov 10:22', str(dt.format('%d %b %H:%M')!))
test.eq('2027-02-15', dt.add_months(3)!.date().format())
test.eq(47, time.date(2027, 1, 1)! - dt.date())
```

## API

| Name | What it does |
| --- | --- |
| `now()`, `monotonic()` | The system clock as a `Time`; a clock that never goes back, as a `Duration`. |
| `parse(s)`, `parse(s, offset)` | Reads RFC 3339 as a `DateTime`. |
| `parse_format(s, fmt)`, `parse_date(s)` | Reads by a `strptime` format; reads `2026-11-15` as a `Date`. |
| `date(y, m, d)`, `datetime(y, mo, d, h, mi, s)`, `unix(sec)` | Makes a value from fields or from Unix time. |
| `dt.format()`, `dt.format(fmt)` | RFC 3339, or a `strftime` format. |
| `add_days`, `add_months`, `add_years`, `add(d)` | Moves a date or a time. |
| `nanos(n)` to `days(n)`, `parse_duration(s)` | Makes a `Duration`; `d.secs()`, `d.millis()`, `d.round(m)` read it. |
| `sleep(d)`, `after(d)`, `await_timeout(fut, d)` | Pauses, or waits for a future with a limit. |
| `every(d)` | A generator that ticks at once and then every `d`; missed ticks are dropped. |
| `zone(name)`, `local()`, `t.to_zone(z)`, `parse_zoned(s)` | IANA time zones. Offsets are minutes east of UTC. |

`cyber doc --api time` prints every signature. The manual has the format specifiers and the zone rules:
[Dates and times](../docs.md#dates-and-times).

## Gotchas

There is no time without an offset, unlike Python's naive `datetime`. `parse` returns `error.Syntax` for a text
without one, so pass the offset to read it at. Nothing uses the local zone unless you call `time.local()`:
`time.now().format()` is in UTC.

```cy
use test
use time

res := time.parse('2026-11-15 10:22:01')
test.eq(error.Syntax, res.unwrap_error())
test.eq('2026-11-15T10:22:01+09:00', time.parse('2026-11-15 10:22:01', 540)!.format())
```

`==` on two `DateTime` values compares the offset and the zone too. `<`, `>` and `-` look at the instant only. To ask
whether two values are the same instant, compare `a.time() == b.time()`.

```cy
use test
use time

a := time.parse('2026-11-15T10:22:03+09:00')!
b := time.parse('2026-11-15T01:22:03Z')!
test.assert(a != b)
test.assert(!(a < b) and !(a > b))
test.eq(a.time(), b.time())
```

The `Duration` makers take an `int`: `time.seconds(1.5)` is a compile error, so write `time.millis(1500)`.
`parse_duration` has no unit for days or weeks. `d.secs()` and `d.millis()` round toward zero.

```cy
use test
use time

test.eq(error.Syntax, time.parse_duration('1d').unwrap_error())
test.eq(time.hours(24), time.parse_duration('24h')!)
test.eq(1, time.millis(1999).secs())
```

`add_months` takes the last day of a shorter month, and the next step starts from that day. Count from the first
date when you make a series.

```cy
use test
use time

start := time.date(2026, 1, 31)!
test.eq('2026-03-28', start.add_months(1)!.add_months(1)!.format())
test.eq('2026-03-31', start.add_months(2)!.format())
```

`+` and `-` with a `Duration` panic with 'The time is out of range.' past the years 1 to 9999. `add` and the calendar
methods return `error.Range`. Use them for numbers from input. A duration of more than about 10000 years panics when
it is made.

`time.days(1)` is 24 hours. In a time zone a calendar day can be 23 or 25 hours, so use `add_days(1)` to keep the time
of day.

The system clock can be set, so `time.now() - start` can be wrong or negative. Measure elapsed time with
`time.monotonic()`.

`dt.format(fmt)` can fail with `error.Format`, so it needs `!` or a handler even with a constant format.
`dt.format()` without an argument cannot fail.

`await_timeout` limits the wait, not the work. After `error.TimedOut` a spawned thread goes on, and it is stopped
when the program ends.

```cy
use test
use time

fn slow() -> int:
    time.sleep(time.millis(200))
    return 1

fut := spawn slow()
res := time.await_timeout(fut, time.millis(10))
test.eq(error.TimedOut, res.unwrap_error())
```

Zones come from the system's zoneinfo directory. On Windows and wasm, `time.zone` finds only `UTC` and
`time.local()` returns `error.NotFound`.

## Real programs

- [examples/alarm.cy](../../examples/alarm.cy): waits for a duration or a time of the day on the local clock.
- [examples/log_stats.cy](../../examples/log_stats.cy): reads access log times with `parse_format`.
- [examples/library.cy](../../examples/library.cy): due dates and late fees with `Date`.
- [examples/parallel_jobs.cy](../../examples/parallel_jobs.cy): measures elapsed time with `monotonic`.
- [examples/site_checker.cy](../../examples/site_checker.cy): time limits and request timings.

How long until a clock next shows a given time of day:

From [examples/alarm.cy](../../examples/alarm.cy):
```cy
fn until(clock Clock, zone time.Zone) -> !time.Duration:
    now := time.now().to_zone(zone)
    at := now.date().at(clock.hour, clock.minute, clock.second, zone)!
    if at <= now:
        at = now.date().add_days(1)!.at(clock.hour, clock.minute, clock.second, zone)!
    return at - now
```

## See also

[retry](retry.md) for waits between tries, [random](random.md) for jitter and made-up data, and
[os](os.md) for file times (`os.file_info` with `time.unix`).
