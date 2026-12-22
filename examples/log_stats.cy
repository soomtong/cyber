-- Sums up web server access logs in the common or combined format of nginx and Apache: how many requests, how they
-- ended, how busy each hour was, and the paths asked for most. Lines are read one at a time, not the whole
-- log at once:
--   cyber examples/log_stats.cy access.log access.log.1
--   gzip -dc access.log.2.gz | cyber examples/log_stats.cy -by=ip -top=5 -
--   cyber examples/log_stats.cy -status=5 access.log
--   cyber examples/log_stats.cy
-- Without a file it reads a log that it makes up from a seeded `random`. `-by=` groups by `path` (the default), `ip`,
-- `status`, `method`, `agent` or `day`, `-top=` tells how many groups to show, and `-status=5` or `-status=404` keeps
-- only such requests. When the lines end with the time that the request took (`$request_time` of nginx), each group
-- shows the median and the 95th percentile of it.
use io
use math
use os
use random
use regex
use time

type Request:
    ip     str
    at     time.DateTime
    method str
    path   str
    status int
    bytes  int
    agent  str
    took   ?float

type Group:
    name   str
    n      int = 0
    errors int = 0
    bytes  int = 0
    took   []float = {}

type Stats:
    by     str
    status str
    line   regex.Regex
    groups Map[str, Group] = {}
    -- The requests of each hour of the day.
    hours  [24]int = [24]int(0)
    -- The requests by the first digit of their status.
    class  [10]int = [10]int(0)
    n      int = 0
    bytes  int = 0
    bad    int = 0

const LinePattern = `^(\S+) \S+ \S+ \[([^\]]+)\] "(\S+) (\S+)[^"]*" ([1-5]\d\d) (\d+|-)(?: "(?:[^"\\]|\\.)*" "((?:[^"\\]|\\.)*)")?(?: (\d+(?:\.\d+)?))?$`

fn (&Stats) parse(line str) -> ?Request:
    m := self.line.captures(line) ?else return none
    at := time.parse_format(m[2], '%d/%b/%Y:%H:%M:%S %z') !else return none
    var took ?float = none
    if m.get(8) |t|:
        took = float.parse(t.text) !else none
    return Request{
        ip     = m[1],
        at     = at,
        method = m[3],
        -- The query is left out: `/search?q=a` and `/search?q=b` are one path.
        path   = m[4].split('?')[0],
        status = int.parse(m[5]) !else 0,
        bytes  = int.parse(m[6]) !else 0,
        agent  = m[7],
        took   = took,
    }

fn (&Stats) key(r &Request) -> str:
    switch self.by:
        case 'ip': return r.ip
        case 'status': return str(r.status)
        case 'method': return r.method
        case 'agent': return if (r.agent == '') '(none)' else r.agent
        case 'day': return r.at.date().text()
        else: return r.path

fn (&&Stats) add(line str):
    if line.trim() == '':
        return
    r := self.parse(line) ?else:
        self.bad += 1
        return
    if !str(r.status).starts_with(self.status):
        return
    self.n += 1
    self.bytes += r.bytes
    self.hours[r.at.hour()] += 1
    self.class[r.status / 100] += 1
    key := self.key(&r)
    g := self.groups.get_or_put(key, Group{name=key})
    g.n += 1
    g.bytes += r.bytes
    if r.status >= 500:
        g.errors += 1
    if r.took |t|:
        g.took += t

-- The value that the share `p` of the sorted `xs` does not pass (nearest rank).
fn percentile(xs []float, p float) -> float:
    rank := int(math.ceil(p * float(xs.len())))
    return xs[max(rank, 1) - 1]

fn size_text(n int) -> str:
    x := float(n)
    for {'B', 'KB', 'MB', 'GB'} |unit|:
        if x < 1000.0:
            return if (unit == 'B') '%{n} B' else '%{x.fmt({places=1})} %{unit}'
        x /= 1000.0
    return '%{x.fmt({places=1})} TB'

fn percent(n int, total int) -> str:
    return (100.0 * float(n) / float(total)).fmt({places=1}) + '%'

fn (&Stats) report(top int):
    if self.bad > 0:
        eprint('%{self.bad} lines are not in the common or combined format.')
    if self.n == 0:
        print('No requests.')
        return
    print('%{self.n} requests, %{size_text(self.bytes)}')
    for self.class |i, n|:
        if n > 0:
            print('  %{i}xx %{n.fmt(.dec, {width=8})} %{percent(n, self.n).pad_left(7)}')

    print('\nBy hour')
    peak := 1
    for self.hours |n|:
        peak = max(peak, n)
    for self.hours |h, n|:
        if n > 0:
            print('  %{h.fmt(.dec, {width=2, pad='0'})} %{n.fmt(.dec, {width=8})} %{'#'.repeat(max(1, n * 40 / peak))}')

    groups := []Group{}
    for self.groups |e|:
        groups += e.value
    groups.sort(|a, b| a.n > b.n or (a.n == b.n and a.name < b.name))
    shown := groups[..min(top, groups.len())]
    print('\nBy %{self.by}, %{shown.len()} of %{groups.len()}')
    print('  requests    5xx       size      p50      p95')
    for shown |g|:
        var times str = '        -        -'
        if g.took.len() > 0:
            took := g.took
            took.sort()
            times = ''
            for {0.5, 0.95} |p|:
                times += (percentile(took, p).fmt({places=3}) + 's').pad_left(9)
        print('  %{g.n.fmt(.dec, {width=8})}%{g.errors.fmt(.dec, {width=7})}%{size_text(g.bytes).pad_left(11)}%{times}  %{g.name}')

-- A made up day of a small shop: busy around noon, with a slow search and a checkout that fails now and then.
fn sample_log() -> !str:
    rng := random.Rng(7)
    start := time.datetime(2026, 12, 21, 0, 0, 0)!
    paths := []str{'/', '/', '/', '/items/17', '/items/42', '/search?q=tea', '/search?q=mug', '/checkout', '/old'}
    out := ''
    for 0..2000:
        hour := (rng.int(0..12) + rng.int(0..13)) % 24
        at := start + time.hours(hour) + time.seconds(rng.int(0..3600))
        path := rng.choice(paths).?
        slow := path.starts_with('/search')
        status := if (path == '/old') 404 else if (path == '/checkout' and rng.chance(0.1)) 502 else 200
        took := rng.uniform(0.002, if (slow) 0.9 else 0.08)
        stamp := at.format('%d/%b/%Y:%H:%M:%S %z')!
        out += '10.0.0.%{rng.int(1..30)} - - [%{stamp}] "GET %{path} HTTP/1.1" %{status} %{rng.int(200..20000)} "-" "Mozilla/5.0" %{took.fmt({places=3})}\n'
    return out

fn main() -> !void:
    args := os.parse_args({'by', 'top', 'status'})
    by := args.get('by') ?else 'path'
    if !{'path', 'ip', 'status', 'method', 'agent', 'day'}.contains(by):
        eprint('`-by=` takes path, ip, status, method, agent or day.')
        os.exit(2)
    top := int.parse(args.get('top') ?else '10') !else 0
    if top < 1:
        eprint('`-top=` takes a whole number from 1.')
        os.exit(2)
    stats := Stats{by=by, status=args.get('status') ?else '', line=regex.compile(LinePattern)!}
    files := args.rest[1..]
    if files.len() == 0:
        for sample_log()!.lines() |line|:
            stats.add(line)
    failed := false
    for files |name|:
        if name == '-':
            for os.stdin_lines() |line|:
                stats.add(line)
            else |err|:
                eprint('stdin: %{err}')
            continue
        file := os.open_file(name, .read) !else |err|:
            eprint('%{name}: %{err}')
            failed = true
            continue
        scanner := io.Scanner(&file)
        while scanner.next_line()! |line|:
            stats.add(str(line))
    stats.report(top)
    if failed:
        os.exit(1)
