use time

--| Cron expressions: parse the five fields of a crontab line, find the next time that matches, and wait for it.
--| ```cy
--| use cron
--| use time
--|
--| s := cron.parse('30 9 * * mon-fri')!
--| kst := time.zone_from_posix('KST-9')!    -- time.zone('Asia/Seoul') where the system has a zone database
--| after := kst.datetime(2027, 1, 1, 12, 0, 0)!
--| print(s.next(after).?)    -- 2027-01-04T09:30:00+09:00
--| ```
--| The fields are those of Vixie cron, in order: minute (0-59), hour (0-23), day of the month (1-31), month (1-12 or
--| `jan`-`dec`) and day of the week (0-7 or `sun`-`sat`, where 0 and 7 are Sunday). A field is a list of `*`, `n` or
--| `a-b`, each with an optional `/step`: `*/15`, `1-5`, `0,30`, `9-17/2`. `n/step` runs from `n` to the end of the
--| range. `@yearly` (`@annually`), `@monthly`, `@weekly`, `@daily` (`@midnight`) and `@hourly` stand for a whole line.
--|
--| When both the day of the month and the day of the week are restricted (neither starts with `*`), a day matches when
--| either field does, as in Vixie cron: `0 0 1,15 * fri` runs on the 1st, the 15th and every Friday.

--| Why an expression could not be parsed: `Syntax` for a malformed field or a wrong number of fields, `Range` for a
--| value outside its field.
type CronError error:
    case Syntax
    case Range

--| Where and why parsing failed. `pos` is a byte offset into the expression.
type Diag:
    msg str = ''
    pos int = 0

--| A parsed cron expression. `parse` makes one.
type Schedule:
    with Display
    -src      str
    -- A bit per value of each field. The day of the week has bit 0 for Sunday; 7 is stored as 0.
    -minutes  int
    -hours    int
    -days     int
    -months   int
    -weekdays int
    -- The field starts with `*`: the day fields then combine with AND instead of OR, and a minute or hour field that
    -- starts with `*` makes the schedule a wildcard one for daylight saving time.
    -day_star     bool
    -weekday_star bool
    -wildcard     bool

--| Parses a cron expression of five fields or an alias such as `@daily`. Fields are separated by spaces or tabs.
fn parse(expr str) -> CronError!Schedule:
    var diag Diag = {}
    return parse(expr, &&diag)

--| `parse` that writes what went wrong to `diag`.
fn parse(expr str, diag &&Diag) -> CronError!Schedule:
    text := expr.trim()
    if text.starts_with('@'):
        line := alias_line(text) ?else:
            diag.msg = if (text == '@reboot') '`@reboot` is not a time. Run the job at start instead.' else 'Unknown alias `%{text}`.'
            diag.pos = (expr.index('@') ?else 0)
            return error.Syntax
        s := parse_fields(line, diag) !else |err|:
            return err
        return {
            src: text, minutes: s.minutes, hours: s.hours, days: s.days, months: s.months, weekdays: s.weekdays,
            day_star: s.day_star, weekday_star: s.weekday_star, wildcard: s.wildcard,
        }
    -- The fields are read from the text without the spaces and line breaks around it, and the positions are those of
    -- `expr`.
    base := expr.len() - expr.trim_left().len()
    s := parse_fields(text, diag) !else |err|:
        diag.pos += base
        return err
    return {
        src: text, minutes: s.minutes, hours: s.hours, days: s.days, months: s.months, weekdays: s.weekdays,
        day_star: s.day_star, weekday_star: s.weekday_star, wildcard: s.wildcard,
    }

-fn alias_line(text str) -> ?str:
    switch text:
        case '@yearly', '@annually': return '0 0 1 1 *'
        case '@monthly': return '0 0 1 * *'
        case '@weekly': return '0 0 * * 0'
        case '@daily', '@midnight': return '0 0 * * *'
        case '@hourly': return '0 * * * *'
        else: return none

-type Fields:
    minutes      int = 0
    hours        int = 0
    days         int = 0
    months       int = 0
    weekdays     int = 0
    day_star     bool = false
    weekday_star bool = false
    wildcard     bool = false

-const MonthNames = [12]str{'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'}
-const WeekdayNames = [7]str{'sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'}

-fn parse_fields(expr str, diag &&Diag) -> CronError!Fields:
    -- The start and end of each field.
    var starts []int = {}
    var ends []int = {}
    i := 0
    n := expr.len()
    while i < n:
        if expr[i] == byte(' ') or expr[i] == byte('\t'):
            i += 1
            continue
        start := i
        while i < n and expr[i] != byte(' ') and expr[i] != byte('\t'):
            i += 1
        starts << start
        ends << i
    if starts.len() != 5:
        diag.msg = 'Expected 5 fields (minute, hour, day of month, month, day of week), found %{starts.len()}.'
        diag.pos = if (starts.len() > 5) starts[5] else n
        return error.Syntax
    var f Fields = {}
    f.minutes = parse_field(expr, starts[0], ends[0], 0, 59, 0, diag)!
    f.hours = parse_field(expr, starts[1], ends[1], 0, 23, 0, diag)!
    f.days = parse_field(expr, starts[2], ends[2], 1, 31, 0, diag)!
    f.months = parse_field(expr, starts[3], ends[3], 1, 12, 1, diag)!
    weekdays := parse_field(expr, starts[4], ends[4], 0, 7, 2, diag)!
    -- 7 is Sunday, as 0 is.
    if bit(weekdays, 7):
        weekdays = (weekdays - (1 << 7)) || 1
    f.weekdays = weekdays
    f.day_star = expr[starts[2]] == byte('*')
    f.weekday_star = expr[starts[4]] == byte('*')
    f.wildcard = expr[starts[0]] == byte('*') or expr[starts[1]] == byte('*')
    return f

-- The bits of the values of a field `expr[start..end]` in `lo..=hi`. `names` says which names the field takes: 0
-- none, 1 the months (`jan` is 1), 2 the days of the week (`sun` is 0).
-fn parse_field(expr str, start int, end int, lo int, hi int, names int, diag &&Diag) -> CronError!int:
    bits := 0
    i := start
    while:
        item_end := i
        while item_end < end and expr[item_end] != byte(','):
            item_end += 1
        if item_end == i:
            diag.msg = 'Expected a value, found an empty item.'
            diag.pos = i
            return error.Syntax
        bits = bits || parse_item(expr, i, item_end, lo, hi, names, diag)!
        if item_end == end:
            return bits
        i = item_end + 1

-fn parse_item(expr str, start int, end int, lo int, hi int, names int, diag &&Diag) -> CronError!int:
    slash := start
    while slash < end and expr[slash] != byte('/'):
        slash += 1
    step := 1
    if slash < end:
        step = parse_number(expr, slash + 1, end, diag)!
        if step < 1 or step > hi:
            diag.msg = 'Expected a step from 1 to %{hi}, found `%{clip(expr[slash + 1..end])}`.'
            diag.pos = slash + 1
            return error.Range
    var a int = lo
    var b int = hi
    if expr[start..slash] == '*':
        -- `*` and `*/step` cover the whole range.
        pass
    else:
        dash := start
        while dash < slash and expr[dash] != byte('-'):
            dash += 1
        a = parse_value(expr, start, dash, lo, hi, names, diag)!
        if dash < slash:
            b = parse_value(expr, dash + 1, slash, lo, hi, names, diag)!
            if a > b:
                hint := if (names == 2) ' Sunday is also 7: write `fri-7`.' else ''
                diag.msg = 'Expected a range from low to high, found `%{clip(expr[start..slash])}`.%{hint}'
                diag.pos = start
                return error.Range
        else slash == end:
            -- A single value.
            b = a
    bits := 0
    v := a
    while v <= b:
        bits = bits || (1 << v)
        v += step
    return bits

-fn parse_value(expr str, start int, end int, lo int, hi int, names int, diag &&Diag) -> CronError!int:
    if start == end:
        diag.msg = 'Expected a value.'
        diag.pos = start
        return error.Syntax
    c := expr[start]
    if c >= byte('0') and c <= byte('9'):
        v := parse_number(expr, start, end, diag)!
        if v < lo or v > hi:
            diag.msg = 'Expected a value from %{lo} to %{hi}, found %{v}.'
            diag.pos = start
            return error.Range
        return v
    word := expr[start..end].lower()
    if names == 1:
        for MonthNames |i, name|:
            if word == name:
                return i + 1
    else names == 2:
        for WeekdayNames |i, name|:
            if word == name:
                return i
    diag.msg = 'Expected a number or a name, found `%{clip(expr[start..end])}`.'
    diag.pos = start
    return error.Syntax

-- `s`, or its start when it is long, for an error message.
-fn clip(s str) -> str:
    return if (s.len() > 24) s[0..24] + '...' else s

-fn parse_number(expr str, start int, end int, diag &&Diag) -> CronError!int:
    if start == end:
        diag.msg = 'Expected a number.'
        diag.pos = start
        return error.Syntax
    v := 0
    i := start
    while i < end:
        c := expr[i]
        if c < byte('0') or c > byte('9'):
            diag.msg = 'Expected a number, found `%{clip(expr[start..end])}`.'
            diag.pos = i
            return error.Syntax
        v = v * 10 + int(c - byte('0'))
        if v > 1000:
            diag.msg = 'Expected a smaller number, found `%{clip(expr[start..end])}`.'
            diag.pos = start
            return error.Range
        i += 1
    return v

--| Returns the expression as it was given, without the spaces around it.
fn (&Schedule) text() -> str:
    return self.src

fn (&Schedule) format() -> str:
    return self.src

--| Whether the date and time of day of `dt` are on the schedule. The seconds are not looked at, and neither are the
--| rules of daylight saving time: a time that `next` moves to the change does not match, and a time of day that comes
--| twice matches both times.
fn (&Schedule) matches(dt time.DateTime) -> bool:
    return self.day_matches(dt.date()) and bit(self.hours, dt.hour()) and bit(self.minutes, dt.minute())

-fn (&Schedule) day_matches(d time.Date) -> bool:
    if !bit(self.months, d.month()):
        return false
    in_days := bit(self.days, d.day())
    in_weekdays := bit(self.weekdays, d.iso_weekday() % 7)
    if self.day_star or self.weekday_star:
        return in_days and in_weekdays
    return in_days or in_weekdays

-fn bit(bits int, v int) -> bool:
    return ((bits >> v) && 1) != 0

--| Returns the first time on the schedule after `after`, in its zone or at its offset, or `none` when there is none
--| in the next 40 years (`0 0 30 2 *`, February 30) or before the year 9999.
--|
--| In a zone with daylight saving time the rules of Vixie cron apply. When the clocks go forward, a time that is
--| skipped runs at the change if the minute and the hour fields do not start with `*` (`30 2 * * *` runs at 03:00 on
--| that day), and does not run otherwise. When the clocks go back, a time that comes twice runs at the first one if
--| those fields do not start with `*`, and at both otherwise (`*/15 * * * *` runs at each quarter of both hours).
fn (&Schedule) next(after time.DateTime) -> ?time.DateTime:
    t := after.time()
    zone := after.zone()
    off := after.offset()
    var day time.Date = after.date()
    start := after.hour() * 60 + after.minute()
    if zone |z|:
        if changes_near(z, t):
            -- When the clocks go back, a time of the day before, or earlier on this day, can come after `after`.
            day = day.add_days(-1) !else day
            start = 0
    -- 40 years: a day that both day fields must match, such as a Saturday February 29, can be that far apart.
    for 0..(366 * 40 + 2) |k|:
        if self.day_matches(day):
            if self.next_in_day(day, if (k == 0) start else 0, t, zone, off) |found|:
                if zone |z|:
                    if changes_near(z, found.time()):
                        -- The second times of the next day can come before `found` when the clocks go back over
                        -- midnight.
                        tomorrow := day.add_days(1) !else:
                            return found
                        if self.day_matches(tomorrow):
                            if self.next_in_day(tomorrow, 0, t, zone, off) |other|:
                                if other.time() < found.time():
                                    return other
                return found
        day = day.add_days(1) !else:
            return none
    return none

-- Whether the offset of `z` changes within two days of `t`.
-fn changes_near(z time.Zone, t time.Time) -> bool:
    off := z.offset_at(t)
    for []int{-2, -1, 1, 2} |days|:
        at := t.add(time.hours(24 * days)) !else:
            continue
        if z.offset_at(at) != off:
            return true
    return false

-- The first time on the schedule on `day`, from the minute of the day `start`, that comes after `t`.
-fn (&Schedule) next_in_day(day time.Date, start int, t time.Time, zone ?time.Zone, off int) -> ?time.DateTime:
    var best ?time.DateTime = none
    for 0..24 |h|:
        if !bit(self.hours, h):
            continue
        for 0..60 |m|:
            if !bit(self.minutes, m) or h * 60 + m < start:
                continue
            var found Found = {}
            if zone |z|:
                found = self.resolve(z, day, h, m)
            else:
                at := day.at(h, m, 0, 0, off) !else:
                    continue
                found = {first: at}
            if found.second |late|:
                if late.time() > t:
                    if best |b|:
                        if late.time() < b.time():
                            best = late
                    else:
                        best = late
            f := found.first ?else continue
            if f.time() > t:
                if best |b|:
                    if b.time() < f.time():
                        return b
                return f
    return best

-- The instants of a time of day in a zone: none when the clocks skip it, and two when it comes twice.
-type Found:
    first  ?time.DateTime = none
    -- The second time, when the clocks go back and the schedule is a wildcard one.
    second ?time.DateTime = none

-fn (&Schedule) resolve(z time.Zone, day time.Date, h int, m int) -> Found:
    at := z.datetime(day.year(), day.month(), day.day(), h, m, 0, 0, .reject) !else |err|:
        switch err:
            case error.Ambiguous:
                early := z.datetime(day.year(), day.month(), day.day(), h, m, 0, 0, .earlier) !else:
                    return {}
                if !self.wildcard:
                    return {first: early}
                late := z.datetime(day.year(), day.month(), day.day(), h, m, 0, 0, .later) !else:
                    return {first: early}
                return {first: early, second: late}
            case error.Skipped:
                if self.wildcard:
                    return {}
                return {first: change_at(z, day, h, m)}
            else:
                return {}
    return {first: at}

-- The instant when the clocks go forward over `day` at `h:m` in `z`: the first second with the offset after the change.
-fn change_at(z time.Zone, day time.Date, h int, m int) -> ?time.DateTime:
    before := z.datetime(day.year(), day.month(), day.day(), h, m, 0, 0, .earlier) !else:
        return none
    after := z.datetime(day.year(), day.month(), day.day(), h, m, 0, 0, .later) !else:
        return none
    lo := before.time().unix()
    hi := after.time().unix()
    off := z.offset_at(after.time())
    -- The change is in `(lo, hi]`.
    while hi - lo > 1:
        mid := lo + (hi - lo) / 2
        at := time.unix(mid) !else:
            return none
        if z.offset_at(at) == off:
            hi = mid
        else:
            lo = mid
    at := time.unix(hi) !else:
        return none
    return at.to_zone(z)

--| Waits until the next time on the schedule in `zone` and returns it, or returns `none` at once when there is none.
--| The wait follows the clock of the system: the time is looked at again every minute, so a clock that is set
--| forward ends the wait sooner, and one that is set back makes it look for the next time again. Inside a fiber only the fiber waits, as with `time.sleep`.
--| ```cy
--| use cron
--| use time
--|
--| fn backup():
--|     s := cron.parse('0 3 * * *')!
--|     utc := time.zone('UTC')!
--|     while s.wait(utc) |at|:
--|         print('backup at %{at}')
--| ```
fn (&Schedule) wait(zone time.Zone) -> ?time.DateTime:
    prev := time.now()
    var at time.DateTime = self.next(prev.to_zone(zone)) ?else:
        return none
    while:
        now := time.now()
        if now < prev:
            -- The clock was set back.
            at = self.next(now.to_zone(zone)) ?else:
                return none
        prev = now
        left := at.time() - now
        if left <= time.seconds(0):
            return at
        time.sleep(if (left > time.minutes(1)) time.minutes(1) else left)
