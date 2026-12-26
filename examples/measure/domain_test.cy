-- Tests of the domain rules of this directory. The time is an argument, so no test waits for a clock.
use alarm './alarm.cy'
use distance './distance.cy'
use test
use time
use units './units.cy'

-- The result `res` must be the error `exp`.
fn eq_err(exp error, res %E!%T):
    _ = res !else |err|:
        var got error = err
        test.eq(exp, got)
        return
    test.fail('expected %{exp}, found a value')

-- A quantity goes to another unit and back, and only within its dimension.
fn unit(symbol str) -> units.Unit:
    return units.Unit.parse(symbol) !else panic('no such unit')

boiling := units.Quantity{value: 212, unit: unit('F')}
test.eq('100.0 C', boiling.to(unit('C'))!.text())
eq_err(error.OtherDimension, boiling.to(unit('km')))
eq_err(error.BelowAbsoluteZero, units.Quantity{value: -1, unit: unit('K')}.to(unit('C')))

-- A point is on the Earth, and a journey that stays sets out in no direction.
test.eq(true, distance.Point.at(90.1, 0) == none)
here := distance.Place{name: 'here', at: distance.Point.at(0, 0).?}
east := distance.Place{name: 'east', at: distance.Point.at(0, 90).?}
test.eq(true, distance.plan(here, here).heading == none)
test.eq('E', distance.plan(here, east).heading.?.compass())

-- 7:30 is later today at 7:00, and tomorrow at 7:30.
clock := alarm.Clock.parse('7:30').?
zone := time.zone('UTC')!
test.eq(time.minutes(30), clock.next(time.datetime(2026, 12, 26, 7, 0, 0)!, zone)!)
test.eq(time.hours(24), clock.next(time.datetime(2026, 12, 26, 7, 30, 0)!, zone)!)
test.eq(true, alarm.Clock.parse('24:00') == none)
test.eq(true, alarm.Clock.parse('-1:30') == none)
test.eq(time.seconds(2), alarm.whole_seconds(time.millis(1001)))
