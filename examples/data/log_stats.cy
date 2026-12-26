-- Sums up web server access logs in the common or combined format of nginx and Apache. The domain version of
-- `examples/log_stats.cy`: a line becomes a `Request`, `Traffic` adds requests up, and the report is text made from it.
-- Where the lines come from, files, stdin or a made up log, is left to the program. Lines are read one at a time, not
-- the whole log at once:
--   cyber examples/data/log_stats.cy access.log access.log.1
--   gzip -dc access.log.2.gz | cyber examples/data/log_stats.cy -by=ip -top=5 -
--   cyber examples/data/log_stats.cy -status=5 access.log
--   cyber examples/data/log_stats.cy
-- `-by=` groups by `path` (the default), `ip`, `status`, `method`, `agent` or `day`, `-top=` tells how many groups to
-- show, and `-status=5` or `-status=404` keeps only such requests. When the lines end with the time that the request
-- took (`$request_time` of nginx), each group shows the median and the 95th percentile of it.
use io
use math
use os
use random
use regex
use time

-- Domain

type Request:
    ip str
    at time.DateTime
    method str
    -- Without the query: `/search?q=a` and `/search?q=b` are one path.
    path str
    status int
    bytes int
    agent str
    -- In seconds, for a log that keeps it.
    took ?float

-- What the requests are grouped by.
type Aspect enum:
    case path
    case ip
    case status
    case method
    case agent
    case day

fn (&Request) aspect(by Aspect) -> str:
    return switch by:
        case .path => self.path
        case .ip => self.ip
        case .status => str(self.status)
        case .method => self.method
        case .agent => if (self.agent == '') '(none)' else self.agent
        case .day => self.at.date().text()

fn (&Request) is_server_error() -> bool:
    return self.status >= 500

-- Whether the status starts with `digits`: `5` for every server error, `404` for one status, '' for all.
fn (&Request) has_status(digits str) -> bool:
    return str(self.status).starts_with(digits)

type Group:
    name str
    n int = 0
    errors int = 0
    bytes int = 0
    took []float = {}

fn (&&Group) add(r &Request):
    self.n += 1
    self.bytes += r.bytes
    if r.is_server_error():
        self.errors += 1
    if r.took |t|:
        self.took += t

type Traffic:
    by Aspect
    groups Map[str, Group] = {}
    -- The requests of each hour of the day.
    hours [24]int = [24]int(0)
    -- The requests by the first digit of their status.
    class [10]int = [10]int(0)
    n int = 0
    bytes int = 0

fn (&&Traffic) add(r &Request):
    self.n += 1
    self.bytes += r.bytes
    self.hours[r.at.hour()] += 1
    self.class[r.status / 100] += 1
    name := r.aspect(self.by)
    self.groups.get_or_put(name, Group{name: name}).add(r)

-- The groups with the most requests first, and then by name.
fn (&Traffic) busiest() -> []Group:
    groups := self.groups.values()
    groups.sort(|a, b| a.n > b.n or (a.n == b.n and a.name < b.name))
    return groups

-- The value that the share `p` of the sorted `xs` does not pass (nearest rank).
fn percentile(xs []float, p float) -> float:
    rank := int(math.ceil(p * xs.len()))
    return xs[max(rank, 1) - 1]

-- Reading

const LinePattern = `^(\S+) \S+ \S+ \[([^\]]+)\] "(\S+) (\S+)[^"]*" ([1-5]\d\d) (\d+|-)(?: "(?:[^"\\]|\\.)*" "((?:[^"\\]|\\.)*)")?(?: (\d+(?:\.\d+)?))?$`

-- The request in a line of the log, or none for a line that is not in the format.
fn Request::parse(pattern &regex.Regex, line str) -> ?Request:
    m := pattern.captures(line) ?else return none
    at := time.parse_format(m[2], '%d/%b/%Y:%H:%M:%S %z') !else return none
    var took ?float = none
    if m.get(8) |t|:
        took = float.parse(t.text) !else none
    return Request{
        ip: m[1],
        at: at,
        method: m[3],
        path: m[4].split('?')[0],
        status: int.parse(m[5]) !else 0,
        -- `-` is an answer without a body.
        bytes: int.parse(m[6]) !else 0,
        agent: m[7],
        took: took,
    }

-- Words

fn size_text(n int) -> str:
    x := float(n)
    for {'B', 'KB', 'MB', 'GB'} |unit|:
        if x < 1000.0:
            return if (unit == 'B') '%{n} B' else '%{x.fmt({places: 1})} %{unit}'
        x /= 1000.0
    return '%{x.fmt({places: 1})} TB'

fn percent(n int, total int) -> str:
    return (100.0 * n / total).fmt({places: 1}) + '%'

fn (&Group) text() -> str:
    times := '        -        -'
    if self.took.len() > 0:
        sorted := []float{} + self.took
        sorted.sort()
        times = ''
        for {0.5, 0.95} |p|:
            times += (percentile(sorted, p).fmt({places: 3}) + 's').pad_left(9)
    return '  %{self.n.fmt(.dec, {width: 8})}%{self.errors.fmt(.dec, {width: 7})}%{size_text(self.bytes).pad_left(11)}%{times}  %{self.name}'

fn (&Traffic) report(top int) -> str:
    if self.n == 0:
        return 'No requests.'
    lines := []str{'%{self.n} requests, %{size_text(self.bytes)}'}
    for self.class |digit, n|:
        if n > 0:
            lines += '  %{digit}xx %{n.fmt(.dec, {width: 8})} %{percent(n, self.n).pad_left(7)}'

    lines += '\nBy hour'
    peak := 1
    for self.hours |n|:
        peak = max(peak, n)
    for self.hours |hour, n|:
        if n > 0:
            lines += '  %{hour.fmt(.dec, {width: 2, pad: '0'})} %{n.fmt(.dec, {width: 8})} %{'#'.repeat(max(1, n * 40 / peak))}'

    groups := self.busiest()
    shown := groups[..min(top, groups.len())]
    lines += '\nBy %{self.by.name()}, %{shown.len()} of %{groups.len()}'
    lines += '  requests    5xx       size      p50      p95'
    for shown |g|:
        lines += g.text()
    return lines.join('\n')

-- Program

-- Reads lines into `traffic`, and counts the ones that are not requests.
type Intake:
    pattern regex.Regex
    -- Keeps only the requests whose status starts with this.
    status str
    traffic Traffic
    bad int = 0

fn (&&Intake) take(line str):
    if line.trim() == '':
        return
    r := Request.parse(&self.pattern, line) ?else:
        self.bad += 1
        return
    if r.has_status(self.status):
        self.traffic.add(&r)

-- A made up day of a small shop: busy around noon, with a slow search and a checkout that fails now and then.
fn sample_log() -> !str:
    rng := random.Rng(7)
    start := time.datetime(2026, 12, 21, 0, 0, 0)!
    paths := []str{'/', '/', '/', '/items/17', '/items/42', '/search?q=tea', '/search?q=mug', '/checkout', '/old'}
    lines := []str{}
    for 0..2000:
        hour := (rng.int(0..12) + rng.int(0..13)) % 24
        at := start + time.hours(hour) + time.seconds(rng.int(0..3600))
        path := rng.choice(paths).?
        slow := path.starts_with('/search')
        status := if (path == '/old') 404 else if (path == '/checkout' and rng.chance(0.1)) 502 else 200
        took := rng.uniform(0.002, if (slow) 0.9 else 0.08)
        stamp := at.format('%d/%b/%Y:%H:%M:%S %z')!
        lines += '10.0.0.%{rng.int(1..30)} - - [%{stamp}] "GET %{path} HTTP/1.1" %{status} %{rng.int(200..20000)} "-" "Mozilla/5.0" %{took.fmt({places: 3})}'
    return lines.join('\n')

fn main() -> !void:
    args := os.parse_args({'by', 'top', 'status'})
    by := Aspect.from_name(args.get('by') ?else 'path') ?else:
        eprint('`-by=` takes path, ip, status, method, agent or day.')
        os.exit(2)
    top := int.parse(args.get('top') ?else '10') !else 0
    if top < 1:
        eprint('`-top=` takes a whole number from 1.')
        os.exit(2)
    intake := Intake{
        pattern: regex.compile(LinePattern)!,
        status: args.get('status') ?else '',
        traffic: Traffic{by: by},
    }
    files := args.rest[1..]
    if files.len() == 0:
        for sample_log()!.lines() |line|:
            intake.take(line)
    failed := false
    for files |name|:
        if name == '-':
            for os.stdin_lines() |line|:
                intake.take(line)
            else |err|:
                eprint('stdin: %{err}')
            continue
        file := os.open_file(name, .read) !else |err|:
            eprint('%{name}: %{err}')
            failed = true
            continue
        scanner := io.Scanner(&file)
        while scanner.next_line()! |line|:
            intake.take(str(line))
    if intake.bad > 0:
        eprint('%{intake.bad} lines are not in the common or combined format.')
    print(intake.traffic.report(top))
    if failed:
        os.exit(1)
