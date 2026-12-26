-- Checks that web sites answer, like a small uptime monitor. The domain version of `examples/site_checker.cy`: a check
-- ends in an `Answer`, `health` judges it, and the report is text made from the checks, so the rules for up, slow and
-- down can be read and tested without the network.
-- It gets each URL, all at once in fibers of a `scope`. A site is up when it answers with 2xx in time,
-- after its redirects; the exit code is 1 when one is down, so a cron job can tell. A name without a scheme is checked
-- over `https`.
--   cyber examples/network/site_checker.cy example.com http://github.com https://httpbin.org/status/503
--   cyber examples/network/site_checker.cy -timeout=5s -file=sites.txt
--   cyber examples/network/site_checker.cy
-- A file of sites has one URL on a line; empty lines and lines that start with `#` are skipped. Without arguments
-- it checks a pretend server on this computer, so it runs without the network.
use http
use io
use net
use os
use time

-- Domain

-- An answer that takes longer is slow.
const Slow = time.seconds(1)

type Answer enum:
    case reply Reply
    -- No answer, and why.
    case silence http.Error

type Reply:
    status int
    reason str
    -- The redirects on the way: each URL that answered with a 3xx, and where it led.
    redirects []http.Redirect

type Check:
    url str
    took time.Duration
    answer Answer

type Health enum:
    case up
    case slow
    case down

fn (&Check) health() -> Health:
    switch self.answer:
        case .silence:
            return .down
        case .reply |r|:
            if r.status < 200 or r.status >= 300:
                return .down
            return if (self.took > Slow) .slow else .up

fn (&Check) is_down() -> bool:
    switch self.health():
        case .down: return true
        else: return false

fn count_down(checks &[]Check) -> int:
    n := 0
    for checks |&c|:
        if c.is_down():
            n += 1
    return n

-- The URL of a site: a name without `http://` or `https://` gets `https://`.
fn site_url(text str) -> str:
    scheme := text.lower()
    if scheme.starts_with('http://') or scheme.starts_with('https://'):
        return text
    return 'https://' + text

-- The URLs in the text of a file of sites.
fn parse_sites(text str) -> []str:
    urls := []str{}
    for text.split('\n') |line|:
        site := line.trim()
        if site.len() > 0 and !site.starts_with('#'):
            urls += site_url(site)
    return urls

-- Words

-- Why the site is down. The reason of a reply comes from the server, so its characters that are not plain text are shown
-- as escapes (`\u{9b}`).
fn (&Answer) reason() -> str:
    return switch self.*:
        case .silence |err| => explain(err)
        case .reply |r| => r.reason.escape()

fn explain(err http.Error) -> str:
    return switch err:
        case error.TimedOut => 'timed out'
        case error.ConnectionRefused => 'refused'
        case error.ConnectionReset => 'reset'
        case error.HostNotFound => 'no such host'
        case error.Unreachable => 'unreachable'
        case error.TlsFailed => 'TLS failed'
        case error.TooManyRedirects => 'redirect loop'
        case error.InvalidUrl => 'bad URL'
        case error.BadResponse => 'bad response'
        else => str(err)

-- One line for the site, and one more for each redirect, as in
--      200    41 ms  http://example.com
--                    301 -> https://example.com/
--      503   102 ms  https://example.com/api  DOWN: Service Unavailable
-- `http` gives the URLs of redirects in ASCII, percent-encoded.
fn (&Check) text() -> str:
    mark := switch self.health():
        case .up => ''
        case .slow => '  slow'
        case .down => '  DOWN: ' + self.answer.reason()
    took := '%{self.took.millis()} ms'.pad_left(9)
    switch self.answer:
        case .silence:
            return ' ---%{took}  %{self.url}%{mark}'
        case .reply |r|:
            res := '%{str(r.status).pad_left(4)}%{took}  %{self.url}%{mark}'
            for r.redirects |hop|:
                res += '\n%{''.pad_left(15)}%{hop.status} -> %{hop.location}'
            return res

fn report(checks &[]Check) -> str:
    lines := []str{}
    for checks |&c|:
        lines += c.text()
    noun := if (checks.len() == 1) 'site' else 'sites'
    lines += '%{checks.len() - count_down(checks)} of %{checks.len()} %{noun} up.'
    return lines.join('\n')

-- Network

-- Gets `url` and keeps what the answer says, not the page.
fn check(url str, timeout time.Duration) -> Check:
    start := time.monotonic()
    res := http.get(url, {timeout: timeout}) !else |err|:
        return Check{url: url, took: time.monotonic() - start, answer: Answer.silence(err)}
    took := time.monotonic() - start
    return Check{url: url, took: took, answer: Answer.reply({status: res.status, reason: res.reason, redirects: res.redirects})}

-- Checks all of `urls` at once and returns the checks in the same order. Each check runs in a fiber of the scope, which
-- waits for the network without holding up the others, and puts its result in a slot of its own.
fn check_all(urls []str, timeout time.Duration) -> ![]Check:
    slots := ^[]?Check(urls.len(), none)
    scope |s|:
        for urls |i, url|:
            s.start(fill, {slots, i, url, timeout})
    checks := []Check{}
    for slots.* |slot|:
        checks += slot.?
    return checks

fn fill(slots ^[]?Check, i int, url str, timeout time.Duration):
    slots[i] = check(url, timeout)

-- Program

-- A pretend web server that answers `count` requests, each on a thread of its own, so that a slow page does not
-- hold up the others.
fn serve(l net.Listener, count int) -> !void:
    l.set_timeout(time.seconds(10))!
    var tasks []Future[!void] = {}
    for 0..count:
        tasks += spawn answer(l.accept()!)
    for tasks |task|:
        task.await()!

fn answer(conn net.Conn) -> !void:
    conn.set_timeout(time.seconds(5))!
    lines := io.Scanner(&conn, 1000)
    -- `GET /path HTTP/1.1`, then the headers up to an empty line.
    request := lines.next_line(1000)! ?else return
    while lines.next_line(1000)! |line|:
        if line.len() == 0:
            break
    parts := str(request).split(' ')
    path := if (parts.len() > 1) parts[1] else ''
    if path == '/slow':
        time.sleep(time.millis(500))
    reply := switch path:
        case '/', '/new', '/slow' => page(200, 'OK', '')
        case '/old' => page(301, 'Moved Permanently', 'Location: /new\r\n')
        case '/gone' => page(404, 'Not Found', '')
        else => page(500, 'Internal Server Error', '')
    -- The client of a slow page has given up and gone.
    conn.write(reply) !else return

fn page(status int, reason str, headers str) -> str:
    return 'HTTP/1.1 %{status} %{reason}\r\n%{headers}Content-Length: 2\r\nConnection: close\r\n\r\nhi'

-- Four pages of the pretend server, one of which is too slow, and a port that nothing listens on.
fn demo() -> !void:
    l := net.listen('127.0.0.1', 0)!
    gone := net.listen('127.0.0.1', 0)!
    base, closed := 'http://127.0.0.1:%{l.port()}', 'http://127.0.0.1:%{gone.port()}/'
    gone.close()
    -- Five requests: `/old` is asked again at `/new`.
    server := spawn serve(move l, 4 + 1)
    urls := []str{base + '/', base + '/old', base + '/gone', base + '/slow', closed}
    checks := check_all(urls, time.millis(300))!
    print(report(&checks))
    server.await()!

fn main() -> !void:
    args := os.parse_args({'timeout', 'file'})
    sites := args.rest[1..]
    file := args.get('file')
    if sites.len() == 0 and file == none and args.get('timeout') == none:
        demo()!
        return
    timeout := time.parse_duration(args.get('timeout') ?else '10s') !else time.seconds(0)
    if timeout <= time.seconds(0):
        eprint('Expected a `-timeout` like `5s`.')
        os.exit(2)
    urls := []str{}
    if file |path|:
        text := os.read_file(path) !else |err|:
            eprint('Could not read `%{path}`: %{err}')
            os.exit(2)
        urls = parse_sites(text)
    for sites |site|:
        urls += site_url(site)
    -- A list that came out empty is a mistake, not a clean bill of health.
    if urls.len() == 0:
        eprint('No sites to check.')
        os.exit(2)
    checks := check_all(urls, timeout)!
    print(report(&checks))
    if count_down(&checks) > 0:
        os.exit(1)
