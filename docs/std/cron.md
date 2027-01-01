# cron

Cron expressions: parse the five fields of a crontab line, find the next time that matches, and wait for it in a
script that stays running.

```cy
use cron
use time
use test

s := cron.parse('30 9 * * mon-fri')!
kst := time.zone_from_posix('KST-9')!
test.eq('2027-01-04T09:30:00+09:00', s.next(kst.datetime(2027, 1, 1, 12, 0, 0)!).?.format())
test.assert(s.matches(kst.datetime(2027, 1, 4, 9, 30, 0)!))
```

## API

| Name | What it does |
| --- | --- |
| `parse(expr)`, `parse(expr, &&diag)` | Reads five fields or an alias (`@daily`). `error.Syntax` or `error.Range`, with the position in `diag`. |
| `Schedule.next(after)` | The first time after `after`, in its zone or at its offset, or `none`. |
| `Schedule.matches(dt)` | Whether the date and minute of `dt` are on the schedule, without the rules of daylight saving time. |
| `Schedule.wait(zone)` | Sleeps until the next time in `zone` and returns it. |
| `Schedule.text()` | The expression as it was given. |

`cyber doc --api cron` prints every signature.

## Fields

| Field | Values |
| --- | --- |
| minute | `0`-`59` |
| hour | `0`-`23` |
| day of the month | `1`-`31` |
| month | `1`-`12`, `jan`-`dec` |
| day of the week | `0`-`7`, `sun`-`sat` (0 and 7 are Sunday) |

Each field is a list of `*`, `n` or `a-b`, and each item can have a `/step`: `*/15`, `9-17/2`, `0,30`. `n/step` runs
from `n` to the end of the field. Names are read in any case. `@yearly` (`@annually`), `@monthly`, `@weekly`,
`@daily` (`@midnight`) and `@hourly` stand for a whole line.

## Gotchas

When both day fields are restricted, a day matches when either does, as in Vixie cron: `0 0 1,15 * fri` runs on the
1st, the 15th and every Friday. A field that starts with `*`, also `*/2`, counts as unrestricted, so `0 0 */2 * fri`
runs on Fridays with an odd day.

`next` returns `none` when no day matches within 40 years, as for February 30. (A Saturday or Sunday February 29,
`0 0 29 2 */6`, can be 16 years apart.) Only the five fields of Vixie cron
are read: seconds, years, and `L`, `W` or `#` of Quartz are `error.Syntax`. `@reboot` is an error too, since it is not
a time.

Daylight saving time follows Vixie cron. When the clocks go forward, a fixed time that is skipped (`30 2 * * *`) runs
at the change, and a schedule whose minute or hour field starts with `*` does not run in the skipped time. Two fixed
times in one skipped stretch are both at the change, so `next` gives that instant once. When the clocks go back, a
fixed time runs at the first of its two instants, and a wildcard schedule runs at both. `matches` does not apply
these rules: it looks at the date and time of day only, so a loop that calls it every minute runs differently from
`next` and `wait` on those days.

`wait` checks the clock of the system every minute. A clock that is set forward ends the wait sooner, and one that is
set back makes it look for the next time again. A job that takes
longer than the time to the next run misses that run: `wait` looks for the next time after the moment it is called.

`cron` does not register a job with the system (crontab, launchd, Task Scheduler).
