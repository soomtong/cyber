-- Finds the country that an IP address is registered in. The domain version of `examples/ip_country.cy`: the ranges of
-- `Registrations` are always sorted and joined, whether they come from the network or from the cache, so the binary
-- search can rely on it.
-- The five regional internet registries (AFRINIC, APNIC, ARIN, LACNIC, RIPE NCC) publish every day which ranges of
-- addresses they gave to whom, with the country of each: `registry|cc|ipv4|start|count|date|status` for IPv4 and
-- `...|ipv6|prefix|bits|...` for IPv6. The first run downloads the five files at the same time (`spawn`), keeps the
-- ranges that were given out, joins neighbors of the same country, and caches them. When the cache is older than a
-- week, or with `-update`, the files are downloaded again. A host name is looked up by each of its addresses.
--   cyber examples/network/ip_country.cy 8.8.8.8 2001:67c:2e8::1 example.com
--   cyber examples/network/ip_country.cy -update
--   cyber examples/network/ip_country.cy
-- Without arguments it downloads from two pretend registries on this computer into a temporary directory, so it
-- runs without the network.
use http
use io
use net
use os
use time

-- Domain

-- A code of ISO 3166, two capital letters. The files come from the network: anything else, which could move the cursor
-- of a terminal or break a line of the cache, does not become a `Country`.
type Country(-str)

fn Country::parse(code str) -> ?Country:
    is_code := code.len() == 2 and code[0] >= 'A' and code[0] <= 'Z' and code[1] >= 'A' and code[1] <= 'Z'
    return if (is_code) Country{code} else none

-- A range of addresses that a registry gave out in a country.
type Range:
    first net.IpAddr
    last net.IpAddr
    country Country
    registry str

-- Whether `next` starts right after this range, in the same country of the same registry.
fn (&Range) goes_on_in(next &Range) -> bool:
    after := self.last.add(1) ?else return false
    return after == next.first and self.country == next.country and self.registry == next.registry

-- The ranges in the order of their addresses, with neighbors joined: about half of them. Private: only `of` makes one.
type Registrations(-ranges []Range)

fn Registrations::of(ranges []Range) -> Registrations:
    ranges.sort_by_key(|r| r.first)
    res := []Range{}
    for ranges |r|:
        if res.len() > 0 and res.last().goes_on_in(&r):
            res[res.len() - 1].last = r.last
        else:
            res += r
    return Registrations{res}

fn (&Registrations) len() -> int:
    return self.ranges.len()

-- The range that holds `ip`: the last range that starts at it or before, if it ends at it or after.
fn (&Registrations) find(ip net.IpAddr) -> ?Range:
    lo, hi := 0, self.ranges.len()
    while lo < hi:
        mid := (lo + hi) / 2
        if self.ranges[mid].first <= ip:
            lo = mid + 1
        else:
            hi = mid
    if lo == 0 or self.ranges[lo - 1].last < ip:
        return none
    return self.ranges[lo - 1]

-- Networks that no registry gives out, by what they are for.
const Special = [8]Use{
    {prefix: '10.0.0.0/8', name: 'private network'}, {prefix: '172.16.0.0/12', name: 'private network'},
    {prefix: '192.168.0.0/16', name: 'private network'}, {prefix: '127.0.0.0/8', name: 'this computer'},
    {prefix: '169.254.0.0/16', name: 'link-local'}, {prefix: '::1/128', name: 'this computer'},
    {prefix: 'fc00::/7', name: 'private network'}, {prefix: 'fe80::/10', name: 'link-local'},
}

type Use:
    prefix str
    name str

fn special_use(ip net.IpAddr) -> ?str:
    for Special |u|:
        -- The prefixes of the table are known to be right.
        if net.parse_prefix(u.prefix).unwrap().contains(ip):
            return u.name
    return none

type Holder enum:
    case registered Range
    -- What the network is for.
    case special str
    case nobody

fn (&Registrations) holder(ip net.IpAddr) -> Holder:
    if self.find(ip) |r|:
        return .registered(r)
    if special_use(ip) |what|:
        return .special(what)
    return .nobody

-- What came of asking a registry for its file.
type Delivery enum:
    case ranges []Range
    case refused Refusal
    -- A page that is not a statistics file, such as an error page with status 200.
    case no_ranges
    case failed error

type Refusal(status int, reason str)

const MaxAge = time.hours(24 * 7)

fn is_fresh(age time.Duration) -> bool:
    return age < MaxAge

-- Reading

-- The ranges of one statistics file that were given out (`allocated` or `assigned`); the others are free or reserved
-- and have no country.
fn parse_stats(registry str, text str) -> []Range:
    res := []Range{}
    for text.split('\n') |line|:
        if parse_stat(registry, line) |r|:
            res += r
    return res

fn parse_stat(registry str, line str) -> ?Range:
    if line.starts_with('#'):
        return none
    f := line.trim_right().split('|')
    if f.len() < 7 or (f[6] != 'allocated' and f[6] != 'assigned'):
        return none
    country := Country.parse(f[1]) ?else return none
    first := net.parse_ip(f[3]) !else return none
    size := int.parse(f[4]) !else return none
    if size < 1 or first.is_ipv4() != (f[2] == 'ipv4'):
        return none
    last := switch f[2]:
        case 'ipv4' => first.add(size - 1) ?else return none
        -- The size of an IPv6 range is the number of bits of its prefix.
        case 'ipv6' => (first.prefix(size) !else return none).last()
        else => return none
    return Range{first: first, last: last, country: country, registry: registry}

-- The text of a cache, one range on a line: `first last country registry`. None for a cache that is broken or empty.
fn Registrations::parse(text str) -> ?Registrations:
    ranges := []Range{}
    for text.split('\n') |line|:
        f := line.split(' ')
        if f.len() != 4:
            continue
        country := Country.parse(f[2]) ?else return none
        first := net.parse_ip(f[0]) !else return none
        last := net.parse_ip(f[1]) !else return none
        ranges += Range{first: first, last: last, country: country, registry: f[3]}
    return if (ranges.len() == 0) none else Registrations.of(ranges)

-- Words

fn (&Registrations) text() -> str:
    lines := []str{}
    for self.ranges |&r|:
        lines += '%{r.first} %{r.last} %{r.country.0} %{r.registry}'
    return lines.join('\n')

fn (&Holder) text() -> str:
    return switch self.*:
        case .registered |r| => '%{r.country.0}, %{r.registry}, %{r.first} - %{r.last}'
        case .special |what| => what
        case .nobody => 'not given out'

-- The reason comes from the network, so its control characters are shown as escapes.
fn (&Refusal) text() -> str:
    return '%{self.status} %{self.reason.escape()}'

-- Disk

fn cache_file(dir str) -> str:
    return dir + '/ranges.txt'

-- The cache in `dir`, or none when it is missing or broken.
fn load(dir str) -> ?Registrations:
    return Registrations.parse(os.read_file(cache_file(dir)) !else return none)

-- Writes the cache next to the old one and renames it over that, so that a run that is stopped halfway leaves the old
-- cache whole.
fn save(dir str, registrations &Registrations) -> !void:
    path := cache_file(dir)
    os.write_file(path + '.new', registrations.text())!
    os.rename(path + '.new', path)!

-- How long ago the cache was written, or none without one.
fn cache_age(dir str) -> ?time.Duration:
    info := os.file_info(cache_file(dir)) !else return none
    mtime := time.unix(info.mtime_sec, info.mtime_nsec) !else return none
    return time.now() - mtime

-- Network

-- The statistics files of the registries, in the format of `delegated-*-extended-latest`.
const Registries = [5]Source{
    {name: 'afrinic', url: 'https://ftp.afrinic.net/pub/stats/afrinic/delegated-afrinic-extended-latest'},
    {name: 'apnic', url: 'https://ftp.apnic.net/stats/apnic/delegated-apnic-extended-latest'},
    {name: 'arin', url: 'https://ftp.arin.net/pub/stats/arin/delegated-arin-extended-latest'},
    {name: 'lacnic', url: 'https://ftp.lacnic.net/pub/stats/lacnic/delegated-lacnic-extended-latest'},
    {name: 'ripencc', url: 'https://ftp.ripe.net/pub/stats/ripencc/delegated-ripencc-extended-latest'},
}
const Timeout = time.seconds(120)

type Source:
    name str
    url str

-- Downloads the file of `source` and reads its ranges.
fn fetch(source Source) -> Delivery:
    res := http.get(source.url, {timeout: Timeout}) !else |err|:
        return .failed(err)
    if !res.ok():
        return .refused({res.status, res.reason})
    text := res.text() !else |err|:
        return .failed(err)
    ranges := parse_stats(source.name, text)
    return if (ranges.len() == 0) .no_ranges else .ranges(ranges)

-- Downloads the files of `sources` at once, each on a thread that also reads it: they have many thousands of lines. A
-- file that is not there, or holds no range, is told and ends in `error.NotFound`.
fn download(sources [&]Source) -> !Registrations:
    var tasks []Future[Delivery] = {}
    for sources |s|:
        tasks += spawn fetch(s)
    all := []Range{}
    for sources |i, s|:
        switch tasks[i].await():
            case .ranges |ranges|:
                all += ranges
            case .refused |refusal|:
                eprint('%{s.url}: %{refusal.text()}')
                return error.NotFound
            case .no_ranges:
                eprint('%{s.url}: no ranges')
                return error.NotFound
            case .failed |err|:
                return err
    return Registrations.of(all)

-- The registrations from the cache in `dir`. They are downloaded first when the cache is missing, old or broken, or
-- when `update` is true. When the download fails, an old cache still answers.
fn registrations(dir str, sources [&]Source, update bool) -> !Registrations:
    age := cache_age(dir)
    if !update and age != none and is_fresh(age.?):
        if load(dir) |cached|:
            return cached
    os.create_dir_all(dir)!
    eprint('Downloading the files of %{sources.len()} registries...')
    res := download(sources) !else |err|:
        old := load(dir) ?else return err
        eprint('The download failed (%{err}); using the cache from before.')
        return old
    save(dir, &res)!
    return res

-- Program

-- Shows where `query` is registered: an address as it is, a name by each of its addresses. Returns whether each was
-- found.
fn look_up(registrations &Registrations, query str) -> bool:
    ip := net.parse_ip(query) !else:
        addresses := net.resolve(query) !else |err|:
            print('%{query}: %{err}')
            return false
        found := true
        for addresses |a|:
            -- `resolve` gives addresses as text that `parse_ip` reads.
            found = show('%{query} (%{a})', registrations.holder(net.parse_ip(a).unwrap())) and found
        return found
    return show(query, registrations.holder(ip))

fn show(label str, holder Holder) -> bool:
    print('%{label}: %{holder.text()}')
    return holder != .nobody

-- A pretend registry: answers `count` requests for files with `files[path]`.
fn serve(l net.Listener, files Map[str, str], count int) -> !void:
    l.set_timeout(time.seconds(10))!
    for 0..count:
        conn := l.accept()!
        conn.set_timeout(time.seconds(5))!
        lines := io.Scanner(&conn, 1000)
        request := str(lines.next_line(1000)! ?else continue)
        while lines.next_line(1000)! |line|:
            if line.len() == 0:
                break
        parts := request.split(' ')
        body := files.get(if (parts.len() > 1) parts[1] else '') ?else ''
        status := if (body.len() > 0) '200 OK' else '404 Not Found'
        conn.write('HTTP/1.1 %{status}\r\nContent-Length: %{body.len()}\r\nConnection: close\r\n\r\n%{body}')!

-- Two registries of a few lines each, in a temporary directory, and a few addresses.
fn demo() -> !void:
    files := Map[str, str]{}
    files['/east'] = '2|east|20251207|4|19700101|20251206|+0000\n' +
        'east|*|ipv4|*|3|summary\n' +
        'east|JP|ipv4|1.0.16.0|4096|20110412|allocated|A1\n' +
        'east|JP|ipv4|1.0.32.0|8192|20110412|allocated|A2\n' +
        'east||ipv4|1.0.64.0|16384||available|\n' +
        'east|AU|ipv6|2001:db8::|32|20040101|allocated|A3\n'
    files['/west'] = 'west|NL|ipv4|193.0.0.0|2048|19930901|allocated|B1\n' +
        'west|NL|ipv4|193.0.8.0|1024|19930901|assigned|B2\n' +
        'west|DE|ipv4|193.0.12.0|1024|19930901|assigned|B3\n'
    l := net.listen('127.0.0.1', 0)!
    base := 'http://127.0.0.1:%{l.port()}'
    server := spawn serve(move l, move files, 2)
    sources := []Source{{name: 'east', url: base + '/east'}, {name: 'west', url: base + '/west'}}
    dir := os.make_temp_dir('ip_country')!
    downloaded := registrations(dir, sources, true)
    server.await()!
    os.remove_dir_all(dir)!
    found := downloaded!
    print('%{found.len()} ranges, joined where neighbors share a country.')
    for []str{'1.0.40.1', '193.0.10.9', '1.0.70.1', '2001:db8:42::1', '192.168.1.1'} |q|:
        _ = look_up(&found, q)

fn main() -> !void:
    args := os.parse_args({'update'})
    queries := args.rest[1..]
    if queries.len() == 0 and !args.contains('update'):
        demo()!
        return
    -- Without a cache directory, a directory of this user in the one for temporary files.
    base := os.cache_dir() ?else (os.temp_dir() + '/cache-' + (os.get_env('USER') ?else 'user'))
    found := registrations(base + '/cyber-ip-country', Registries[..], args.contains('update')) !else |err|:
        eprint('Could not get the files of the registries: %{err}')
        os.exit(1)
    all := true
    for queries |q|:
        all = look_up(&found, q) and all
    if !all:
        os.exit(1)
