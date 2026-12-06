-- Finds the country that an IP address is registered in. The five regional internet registries (AFRINIC, APNIC,
-- ARIN, LACNIC, RIPE NCC) publish every day which ranges of addresses they gave to whom, with the country of each:
-- `registry|cc|ipv4|start|count|date|status` for IPv4 and `...|ipv6|prefix|bits|...` for IPv6. The first run
-- downloads the five files at once (`spawn`), keeps the ranges that were given out, joins neighbors of the same
-- country, and caches them; a cache older than a week is downloaded again, or now with `-update`. A lookup is a
-- binary search in the sorted ranges. A host name is looked up by each of its addresses.
--   cyber examples/ip_country.cy 8.8.8.8 2001:67c:2e8::1 example.com
--   cyber examples/ip_country.cy -update
--   cyber examples/ip_country.cy
-- Without arguments it downloads from two pretend registries on this computer into a temporary directory, so it
-- runs without the network.
use http
use io
use net
use os
use time

-- The statistics files of the registries, in the format of `delegated-*-extended-latest`.
const Registries = [5]Source{
    {name='afrinic', url='https://ftp.afrinic.net/pub/stats/afrinic/delegated-afrinic-extended-latest'},
    {name='apnic', url='https://ftp.apnic.net/stats/apnic/delegated-apnic-extended-latest'},
    {name='arin', url='https://ftp.arin.net/pub/stats/arin/delegated-arin-extended-latest'},
    {name='lacnic', url='https://ftp.lacnic.net/pub/stats/lacnic/delegated-lacnic-extended-latest'},
    {name='ripencc', url='https://ftp.ripe.net/pub/stats/ripencc/delegated-ripencc-extended-latest'},
}
const MaxAge = time.hours(24 * 7)
const Timeout = time.seconds(120)

-- Networks that no registry gives out, by what they are for.
const Special = [8]Use{
    {prefix='10.0.0.0/8', name='private network'}, {prefix='172.16.0.0/12', name='private network'},
    {prefix='192.168.0.0/16', name='private network'}, {prefix='127.0.0.0/8', name='this computer'},
    {prefix='169.254.0.0/16', name='link-local'}, {prefix='::1/128', name='this computer'},
    {prefix='fc00::/7', name='private network'}, {prefix='fe80::/10', name='link-local'},
}

type Source:
    name str
    url  str

type Use:
    prefix str
    name   str

-- A network of `Special`, read.
type Named:
    prefix net.Prefix
    name   str

-- What a lookup searches: the ranges of the registries, then the special networks.
type Table:
    ranges  []Range
    special []Named

-- The table of special networks is right, so `unwrap` (as Go's `netip.MustParsePrefix`).
fn special_networks() -> []Named:
    var res []Named = {}
    for Special |u|:
        res += Named{prefix=net.parse_prefix(u.prefix).unwrap(), name=u.name}
    return res

-- A range of addresses that a registry gave out in a country.
type Range:
    first    net.IpAddr
    last     net.IpAddr
    country  str
    registry str

-- The ranges of one statistics file that were given out (`allocated` or `assigned`); the others are free or
-- reserved and have no country.
fn parse_stats(registry str, text str) -> []Range:
    var res []Range = {}
    for text.split('\n') |line|:
        if line.starts_with('#'):
            continue
        f := line.trim_right().split('|')
        if f.len() < 7 or (f[6] != 'allocated' and f[6] != 'assigned') or !is_country(f[1]):
            continue
        first := net.parse_ip(f[3]) !else continue
        size := int.parse(f[4]) !else continue
        if size < 1 or first.is_ipv4() != (f[2] == 'ipv4'):
            continue
        last := switch f[2]:
            case 'ipv4' => first.add(size - 1) ?else continue
            -- The size of an IPv6 range is the number of bits of its prefix.
            case 'ipv6' => (first.prefix(size) !else continue).last()
            else => continue
        res += Range{first=first, last=last, country=f[1], registry=registry}
    return res

-- A code of ISO 3166, two capital letters. The files come from the network: anything else, which could move the
-- cursor of a terminal or break a line of the cache, is left out.
fn is_country(code str) -> bool:
    return code.len() == 2 and code[0] >= 'A' and code[0] <= 'Z' and code[1] >= 'A' and code[1] <= 'Z'

-- Sorts the ranges and joins those that follow each other in the same country of the same registry: about half
-- of them.
fn join_neighbors(ranges []Range) -> []Range:
    ranges.sort_by_key(|r| r.first)
    var res []Range = {}
    for ranges |r|:
        if res.len() > 0:
            prev := &res[res.len() - 1]
            next := prev.last.add(1)
            if next != none and next.? == r.first and prev.country == r.country and prev.registry == r.registry:
                prev.last = r.last
                continue
        res += r
    return res

-- Downloads the files of `sources` at once and returns their ranges, joined and sorted.
fn download(sources [&]Source) -> ![]Range:
    var tasks []Future[http.Error!http.Response] = {}
    for sources |s|:
        tasks += spawn http.get(s.url, {timeout=Timeout})
    var all []Range = {}
    for 0..sources.len() |i|:
        res := tasks[i].await()!
        if !res.ok():
            eprint('%{sources[i].url}: %{res.status} %{res.reason.escape()}')
            return error.NotFound
        found := parse_stats(sources[i].name, res.text()!)
        -- A page that is not a statistics file, such as an error page with status 200.
        if found.len() == 0:
            eprint('%{sources[i].url}: no ranges')
            return error.NotFound
        all += found
    return join_neighbors(all)

-- The cache: one range on a line, `first last country registry`. It is written next to the old one and renamed over
-- it, so that a run that is stopped halfway leaves the old cache whole.
fn save(path str, ranges &[]Range) -> !void:
    var lines []str = {}
    for ranges |&r|:
        lines += '%{r.first} %{r.last} %{r.country} %{r.registry}'
    os.write_file(path + '.new', lines.join('\n'))!
    os.rename(path + '.new', path)!

fn load(path str) -> ![]Range:
    var res []Range = {}
    for os.read_file(path)!.split('\n') |line|:
        f := line.split(' ')
        if f.len() != 4:
            continue
        res += Range{first=net.parse_ip(f[0])!, last=net.parse_ip(f[1])!, country=f[2], registry=f[3]}
    return res

-- The ranges from the cache in `dir`, downloaded first when the cache is missing, old or broken, or `update` asks.
-- When the download fails, an old cache still answers.
fn ranges(dir str, sources [&]Source, update bool) -> ![]Range:
    path := dir + '/ranges.txt'
    if !update and fresh(path):
        cached := load(path) !else []Range{}
        if cached.len() > 0:
            return cached
    os.create_dir_all(dir)!
    eprint('Downloading the files of %{sources.len()} registries...')
    res := download(sources) !else |err|:
        old := load(path) !else return err
        if old.len() == 0:
            return err
        eprint('The download failed (%{err}); using the cache from before.')
        return old
    save(path, &res)!
    return res

-- Whether the file at `path` is there and less than `MaxAge` old.
fn fresh(path str) -> bool:
    info := os.file_info(path) !else return false
    mtime := time.unix(info.mtime_sec, info.mtime_nsec) !else return false
    return time.now() - mtime < MaxAge

-- The range that holds `ip`: the last range that starts at it or before, if it ends at it or after.
fn find(scope ranges &[]Range, ip net.IpAddr) -> scope ?&Range:
    lo, hi := 0, ranges.len()
    while lo < hi:
        mid := (lo + hi) / 2
        if ranges[mid].first <= ip:
            lo = mid + 1
        else:
            hi = mid
    if lo == 0 or ranges[lo - 1].last < ip:
        return none
    return &ranges[lo - 1]

fn special(networks &[]Named, ip net.IpAddr) -> ?str:
    for networks |&n|:
        if n.prefix.contains(ip):
            return n.name
    return none

-- Shows where `query` is registered: an address as it is, a name by each of its addresses. Returns whether
-- each was found.
fn report(table &Table, query str) -> bool:
    ip := net.parse_ip(query) !else:
        addresses := net.resolve(query) !else |err|:
            print('%{query}: %{err}')
            return false
        found := true
        for addresses |a|:
            -- `resolve` gives addresses as text that `parse_ip` reads.
            found = report_ip(table, '%{query} (%{a})', net.parse_ip(a).unwrap()) and found
        return found
    return report_ip(table, query, ip)

fn report_ip(table &Table, label str, ip net.IpAddr) -> bool:
    if find(&table.ranges, ip) |r|:
        print('%{label}: %{r.country}, %{r.registry}, %{r.first} - %{r.last}')
        return true
    if special(&table.special, ip) |what|:
        print('%{label}: %{what}')
        return true
    print('%{label}: not given out')
    return false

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

-- Two registries of a few lines each, in a temporary directory, and four addresses.
fn demo() -> !void:
    var files Map[str, str] = {}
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
    sources := []Source{{name='east', url=base + '/east'}, {name='west', url=base + '/west'}}
    dir := os.make_temp_dir('ip_country')!
    found := ranges(dir, sources, true)
    server.await()!
    os.remove_dir_all(dir)!
    table := Table{ranges=found!, special=special_networks()}
    print('%{table.ranges.len()} ranges, joined where neighbors share a country.')
    for []str{'1.0.40.1', '193.0.10.9', '1.0.70.1', '2001:db8:42::1', '192.168.1.1'} |q|:
        _ = report(&table, q)

fn main() -> !void:
    args := os.parse_args({'update'})
    queries := args.rest[1..]
    if queries.len() == 0 and args.get('update') == none:
        demo()!
        return
    -- `parse_args` leaves an option it does not know among the arguments.
    for queries |q|:
        if q.starts_with('-'):
            eprint('Unknown option `%{q.escape()}`; the only one is `-update`.')
            os.exit(2)
    -- Without a cache directory, a directory of this user in the one for temporary files.
    base := os.cache_dir() ?else (os.temp_dir() + '/cache-' + (os.get_env('USER') ?else 'user'))
    found := ranges(base + '/cyber-ip-country', Registries[..], args.get('update') != none) !else |err|:
        eprint('Could not get the files of the registries: %{err}')
        os.exit(1)
    table := Table{ranges=found, special=special_networks()}
    all := true
    for queries |q|:
        all = report(&table, q) and all
    if !all:
        os.exit(1)
