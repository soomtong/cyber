use t 'test'
use cron
use time

-- The zone is a POSIX rule, so that the test does not need the time zone database of the system.
ny := time.zone_from_posix('EST5EDT,M3.2.0,M11.1.0')!
kst := time.zone_from_posix('KST-9')!

fn at(z time.Zone, y int, mo int, d int, h int, m int) -> time.DateTime:
    return z.datetime(y, mo, d, h, m, 0) !else:
        panic('bad date')

fn next(expr str, after time.DateTime) -> str:
    s := cron.parse(expr) !else:
        panic(expr)
    n := s.next(after) ?else return 'none'
    return n.format()

fn times(expr str, after time.DateTime, count int) -> []str:
    s := cron.parse(expr) !else:
        panic(expr)
    var out []str = {}
    cur := after
    for 0..count:
        n := s.next(cur) ?else break
        out << n.format()
        cur = n
    return out

fn bad(expr str) -> str:
    var d cron.Diag = {}
    _ = cron.parse(expr, &&d) !else |e|:
        return '%{e} @%{d.pos}: %{d.msg}'
    return 'ok'

-- Fields, names, steps and lists.
t.eq('2027-01-04T09:30:00+09:00', next('30 9 * * mon-fri', at(kst, 2027, 1, 1, 12, 0)))
t.eq('2027-01-01T12:15:00+09:00', next('*/15 * * * *', at(kst, 2027, 1, 1, 12, 0)))
t.eq('2027-01-01T13:00:00+09:00', next('0 9-17/2 * * *', at(kst, 2027, 1, 1, 11, 0)))
t.eq('2027-03-01T00:00:00+09:00', next('0 0 1 MAR-may *', at(kst, 2027, 1, 1, 0, 0)))
t.eq('2027-01-01T00:45:00+09:00', next('45/5 * * * *', at(kst, 2027, 1, 1, 0, 0)))
-- 0 and 7 are Sunday.
t.eq('2027-01-03T00:00:00+09:00', next('0 0 * * 7', at(kst, 2027, 1, 1, 0, 0)))
t.eq('2027-01-03T00:00:00+09:00', next('0 0 * * 0', at(kst, 2027, 1, 1, 0, 0)))
-- The next time is after `after`, not at it.
t.eq('2027-01-02T00:00:00+09:00', next('@daily', at(kst, 2027, 1, 1, 0, 0)))
t.eq('2028-01-01T00:00:00+09:00', next('@yearly', at(kst, 2027, 1, 1, 0, 0)))
t.eq('2027-01-01T01:00:00+09:00', next('@hourly', at(kst, 2027, 1, 1, 0, 30)))
t.eq('2027-01-03T00:00:00+09:00', next('@weekly', at(kst, 2027, 1, 1, 0, 0)))
t.eq('2027-02-01T00:00:00+09:00', next('@monthly', at(kst, 2027, 1, 1, 0, 0)))

-- Both day fields restricted: either matches. One starting with `*`: both must.
t.eq([]str{'2027-01-08T00:00:00+09:00', '2027-01-15T00:00:00+09:00', '2027-01-22T00:00:00+09:00'}, times('0 0 1,15 * fri', at(kst, 2027, 1, 1, 0, 0), 3))
t.eq('2027-01-15T00:00:00+09:00', next('0 0 */2 * fri', at(kst, 2027, 1, 1, 0, 0)))

-- February 29 comes in a leap year, February 30 never.
t.eq('2028-02-29T00:00:00+09:00', next('0 0 29 2 *', at(kst, 2027, 1, 1, 0, 0)))
t.eq('none', next('0 0 30 2 *', at(kst, 2027, 1, 1, 0, 0)))

-- A fixed offset stays the offset of the result.
t.eq('2027-01-01T09:30:00-03:00', next('30 9 * * *', time.datetime(2027, 1, 1, 0, 0, 0, 0, -180)!))

-- Clocks go forward at 02:00 on 2027-03-14: a fixed time in the skipped hour runs at the change, a wildcard one does
-- not run there.
t.eq('2027-03-14T03:00:00-04:00', next('30 2 * * *', at(ny, 2027, 3, 14, 0, 0)))
t.eq([]str{'2027-03-14T01:30:00-05:00', '2027-03-14T03:00:00-04:00', '2027-03-14T03:30:00-04:00'}, times('*/30 * * * *', at(ny, 2027, 3, 14, 1, 0), 3))

-- Clocks go back at 02:00 on 2027-11-07: a fixed time in the hour that comes twice runs once, a wildcard one twice.
t.eq([]str{'2027-11-07T01:30:00-04:00', '2027-11-08T01:30:00-05:00'}, times('30 1 * * *', at(ny, 2027, 11, 7, 0, 0), 2))
t.eq([]str{'2027-11-07T01:00:00-04:00', '2027-11-07T01:30:00-04:00', '2027-11-07T01:00:00-05:00', '2027-11-07T01:30:00-05:00', '2027-11-07T02:00:00-05:00'}, times('*/30 * * * *', at(ny, 2027, 11, 7, 0, 45), 5))

-- matches() looks at the date and the time of day, not the seconds.
s := cron.parse('0 9 * * mon')!
t.eq(true, s.matches(at(kst, 2027, 1, 4, 9, 0)))
t.eq(false, s.matches(at(kst, 2027, 1, 5, 9, 0)))
t.eq('0 9 * * mon', s.text())
t.eq('@daily', cron.parse('  @daily ')!.text())

-- Errors say where.
t.eq('error.Range @0: Expected a value from 0 to 59, found 61.', bad('61 * * * *'))
t.eq('error.Syntax @5: Expected 5 fields (minute, hour, day of month, month, day of week), found 3.', bad('* * *'))
t.eq('error.Syntax @10: Expected 5 fields (minute, hour, day of month, month, day of week), found 6.', bad('0 0 * * * *'))
t.eq('error.Range @0: Expected a range from low to high, found `5-1`.', bad('5-1 * * * *'))
t.eq('error.Range @2: Expected a step from 1 to 59, found `0`.', bad('*/0 * * * *'))
t.eq('error.Range @2: Expected a step from 1 to 59, found `60`.', bad('*/60 * * * *'))
t.eq('error.Syntax @2: Expected a number or a name, found `x`.', bad('0 x * * *'))
t.eq('error.Syntax @2: Expected a value, found an empty item.', bad('1,,2 * * * *'))
t.eq('error.Range @4: Expected a value from 1 to 31, found 0.', bad('0 0 0 * *'))
t.eq('error.Syntax @0: `@reboot` is not a time. Run the job at start instead.', bad('@reboot'))
t.eq('error.Syntax @0: Unknown alias `@often`.', bad('@often'))
t.eq('error.Range @8: Expected a range from low to high, found `sat-sun`. Sunday is also 7: write `fri-7`.', bad('0 0 * * sat-sun'))
-- Spaces and line breaks around the fields are not read, and the positions are those of the given text.
t.eq('0 0 * * *', cron.parse('0 0 * * *\r\n')!.text())
t.eq('error.Range @3: Expected a value from 0 to 59, found 61.', bad('\n  61 * * * *'))
t.eq('error.Range @6: Expected a smaller number, found `999999999999999999999999...`.', bad('0 0 */99999999999999999999999999 * *'))

-- 40 years: both day fields must match a Saturday or Sunday February 29.
t.eq('2048-02-29T00:00:00+09:00', next('0 0 29 2 */6', at(kst, 2032, 3, 1, 0, 0)))

-- Clocks that go back over midnight (St. John's until 2010: 00:01 becomes 23:01 of the day before). The second times
-- of the day before still come, after the first times of the new day.
nst := time.zone_from_posix('NST3:30NDT,M3.2.0/0:01,M11.1.0/0:01')!
t.eq([]str{'2027-11-06T23:45:00-02:30', '2027-11-07T00:00:00-02:30', '2027-11-06T23:15:00-03:30', '2027-11-06T23:30:00-03:30'}, times('*/15 * * * *', at(nst, 2027, 11, 6, 23, 40), 4))
-- A change of three hours.
far := time.zone_from_posix('AAA-8BBB-11,M10.1.0/2,M3.1.0/2')!
t.eq([]str{'2027-03-06T23:30:00+11:00', '2027-03-07T00:30:00+11:00', '2027-03-07T01:30:00+11:00', '2027-03-06T23:30:00+08:00'}, times('30 * * * *', at(far, 2027, 3, 6, 23, 0), 4))
t.eq('error.Syntax @5: Expected 5 fields (minute, hour, day of month, month, day of week), found 0.', bad('     '))

--cytest: pass
