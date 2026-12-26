-- An alarm clock: rings after a while, or at a time of the day on the local clock. The domain version of
-- `examples/alarm.cy`: what the user asks for is an `Alarm`, how long to wait for it is worked out from the current
-- time given as an argument, and only the program reads the clock, sleeps and writes to the terminal.
--   cyber examples/measure/alarm.cy 10s
--   cyber examples/measure/alarm.cy 25m Tea is ready.
--   cyber examples/measure/alarm.cy 7:30
--   cyber examples/measure/alarm.cy
use os
use time

-- Domain

-- The longest wait: a week.
const MaxWait = time.seconds(7 * 24 * 3600)

-- A time of the day: 7:30 or 07:30:15.
type Clock:
    hour int
    minute int
    second int

type Alarm enum:
    case after time.Duration
    case at Clock

-- How long from `now` until the clock shows this time: later today, or else tomorrow. It fails for a time that the
-- zone skips on that day.
fn (&Clock) next(now time.DateTime, zone time.Zone) -> !time.Duration:
    today := now.date().at(self.hour, self.minute, self.second, zone)!
    if today > now:
        return today - now
    return now.date().add_days(1)!.at(self.hour, self.minute, self.second, zone)! - now

-- `left` rounded up to whole seconds, so that the countdown reads 1s until it rings.
fn whole_seconds(left time.Duration) -> time.Duration:
    return if (left.subsec_nanos() > 0) time.seconds(left.secs() + 1) else time.seconds(left.secs())

-- How long until the count of whole seconds goes down.
fn until_next_count(left time.Duration) -> time.Duration:
    part := left.subsec_nanos()
    return if (part > 0) time.nanos(part) else time.seconds(1)

-- Reading

-- Why a text is not an alarm.
type Mistake enum:
    case not_a_clock
    case not_a_duration str
    case out_of_range
    case no_zone
    case skipped_today

type Reading enum:
    case alarm Alarm
    case mistake Mistake

-- A time in the shape `H:MM` or `H:MM:SS`.
fn Clock::parse(text str) -> ?Clock:
    parts := text.split(':')
    if parts.len() < 2 or parts.len() > 3:
        return none
    nums := []int{}
    for parts |part|:
        if part.len() == 0 or part.len() > 2:
            return none
        nums += int.parse(part) !else return none
    clock := Clock{hour: nums[0], minute: nums[1], second: nums.get(2) ?else 0}
    if clock.hour > 23 or clock.minute > 59 or clock.second > 59:
        return none
    return clock

-- A duration such as `1h30m`, or a time of the day such as `7:30`.
fn Alarm::parse(text str) -> Reading:
    t := text.trim()
    if t.contains(':'):
        clock := Clock.parse(t) ?else return Reading.mistake(.not_a_clock)
        return Reading.alarm(.at(clock))
    var diag time.Diag = {}
    wait := time.parse_duration(t, &&diag) !else return Reading.mistake(.not_a_duration(diag.msg))
    if wait.is_negative() or wait > MaxWait:
        return Reading.mistake(.out_of_range)
    return Reading.alarm(.after(wait))

-- Words

fn explain(m Mistake, text str) -> str:
    t := text.trim()
    return switch m:
        case .not_a_clock => '`%{t}` is not a time of the day such as `7:30` or `07:30:15`.'
        case .not_a_duration |why| => '`%{t}` is not a time to wait: %{why}'
        case .out_of_range => 'The wait must be from 0s to a week, found `%{t}`.'
        case .no_zone => 'The local time zone is not known, so give how long to wait, such as `25m`.'
        case .skipped_today => '`%{t}` does not happen on the local clock today or tomorrow.'

-- Program

type Wait enum:
    case wait time.Duration
    case mistake Mistake

-- How long to wait from now for the alarm in `text`. Reads the clock and the local time zone.
fn wait_in(text str) -> Wait:
    alarm := switch Alarm.parse(text):
        case .mistake |m| => return Wait.mistake(m)
        case .alarm |a| => a
    switch alarm:
        case .after |wait|:
            return Wait.wait(wait)
        case .at |clock|:
            zone := time.local() !else return Wait.mistake(.no_zone)
            wait := clock.next(time.now().to_zone(zone), zone) !else return Wait.mistake(.skipped_today)
            return Wait.wait(wait)

-- The wait of `arg`, or asked for when there is none: at a terminal until it is good, from a pipe once.
fn read_wait(arg ?str) -> !?time.Duration:
    while:
        text := arg ?else (os.input('Ring in (such as `25m`) or at (such as `7:30`): ')! ?else return none)
        switch wait_in(text):
            case .wait |wait|:
                return wait
            case .mistake |m|:
                eprint(explain(m, text))
                if arg != none or !os.stdin().is_terminal():
                    return none

-- Waits `wait`. At a terminal the time left is shown on one line, written over each second.
fn wait_for(wait time.Duration, out &os.File) -> !void:
    if !out.is_terminal():
        time.sleep(wait)
        return
    -- The monotonic clock does not jump when the system clock is set.
    end := time.monotonic() + wait
    while:
        left := end - time.monotonic()
        if left <= time.seconds(0):
            break
        -- `\r` goes back to the start of the line and `\e[K` clears what is left of the last count.
        out.write_all('\rRings in %{whole_seconds(left)}\e[K')!
        time.sleep(until_next_count(left))
    out.write_all('\r\e[K')!

fn main() -> !void:
    args := os.args()[1..]
    wait := read_wait(args.get(0))! ?else os.exit(1)
    message := if (args.len() > 1) args[1..].join(' ') else 'Time is up!'
    try:
        at := (time.now() + wait).to_zone(time.local()!)
        print('The alarm rings at %{at.format('%H:%M:%S')!}, in %{whole_seconds(wait)}.')
    else:
        print('The alarm rings in %{whole_seconds(wait)}.')
    out := os.stdout()
    wait_for(wait, &out)!
    -- `\a` rings the terminal's bell.
    print(if (out.is_terminal()) '\a%{message}' else message)
