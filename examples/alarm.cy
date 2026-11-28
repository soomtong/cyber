-- An alarm clock: rings after a while, or at a time of the day on the local clock. At a terminal it counts down and
-- rings the bell, and the words after the time are what it says when it rings:
--   cyber examples/alarm.cy 10s
--   cyber examples/alarm.cy 1h30m
--   cyber examples/alarm.cy 25m Tea is ready.
--   cyber examples/alarm.cy 7:30
--   cyber examples/alarm.cy
use os
use time

-- The longest wait: a week.
const MaxWait = 7 * 24 * 3600

-- A time of the day: 7:30 or 07:30:15.
type Clock:
    hour   int
    minute int
    second int = 0

-- The time of the day in `text`, or `none` when it is not in the shape `H:MM` or `H:MM:SS`.
fn parse_clock(text str) -> ?Clock:
    parts := text.split(':')
    if parts.len() < 2 or parts.len() > 3:
        return none
    var nums []int = {}
    for parts |part|:
        if part.len() == 0 or part.len() > 2:
            return none
        nums += int.parse(part) !else return none
    clock := Clock{hour=nums[0], minute=nums[1], second=if (nums.len() == 3) nums[2] else 0}
    if clock.hour > 23 or clock.minute > 59 or clock.second > 59:
        return none
    return clock

-- How long until the next `clock` on the local clock: later today, or else tomorrow.
fn until(clock Clock, zone time.Zone) -> !time.Duration:
    now := time.now().to_zone(zone)
    at := now.date().at(clock.hour, clock.minute, clock.second, zone)!
    if at <= now:
        at = now.date().add_days(1)!.at(clock.hour, clock.minute, clock.second, zone)!
    return at - now

-- The wait in `text`, a duration such as `1h30m` or a time of the day such as `7:30`, or `none` after saying what
-- is wrong with it.
fn parse_wait(text str) -> ?time.Duration:
    t := text.trim()
    if t.contains(':'):
        clock := parse_clock(t) ?else:
            eprint('`%{t}` is not a time of the day such as `7:30` or `07:30:15`.')
            return none
        zone := time.local() !else:
            eprint('The local time zone is not known, so give how long to wait, such as `25m`.')
            return none
        return until(clock, zone) !else:
            eprint('`%{t}` does not happen on the local clock today or tomorrow.')
            return none
    var diag time.Diag = {}
    wait := time.parse_duration(t, &&diag) !else:
        eprint('`%{t}` is not a time to wait: %{diag.msg}')
        return none
    if wait.is_negative() or wait > time.seconds(MaxWait):
        eprint('The wait must be from 0s to a week, found `%{t}`.')
        return none
    return wait

-- Asks until the answer is good at a terminal. From a pipe, the next line decides.
fn ask() -> !?time.Duration:
    while os.input('Ring in (such as `25m`) or at (such as `7:30`): ')! |line|:
        if parse_wait(line) |wait|:
            return wait
        if !os.stdin().is_terminal():
            return none
    return none

-- `wait` rounded up to whole seconds, so that the countdown reads 1s until it rings.
fn whole_seconds(wait time.Duration) -> time.Duration:
    secs := wait.secs()
    if wait.subsec_nanos() > 0:
        secs += 1
    return time.seconds(secs)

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
        out.write_all('\rRings in %{whole_seconds(left).format()}\e[K')!
        -- Wakes when the count of whole seconds goes down.
        next := left.subsec_nanos()
        time.sleep(if (next > 0) time.nanos(next) else time.seconds(1))
    out.write_all('\r\e[K')!

fn main() -> !void:
    args := os.args()[1..]
    wait := (if (args.len() > 0) parse_wait(args[0]) else ask()!) ?else os.exit(1)
    message := if (args.len() > 1) args[1..].join(' ') else 'Time is up!'
    try:
        at := (time.now() + wait).to_zone(time.local()!)
        print('The alarm rings at %{at.format('%H:%M:%S')!}, in %{whole_seconds(wait).format()}.')
    else:
        print('The alarm rings in %{whole_seconds(wait).format()}.')
    out := os.stdout()
    wait_for(wait, &out)!
    -- `\a` rings the terminal's bell.
    bell := if (out.is_terminal()) '\a' else ''
    print('%{bell}%{message}')
