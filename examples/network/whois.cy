-- Looks up who holds a domain name, an IP address or an AS number, like `whois`. The domain version of
-- `examples/whois.cy`: `referral` reads which server an answer points to, and a `Trail` decides whether to go there. Only
-- `ask` and `lookup` touch the network and the terminal.
-- The lookup starts at the IANA server, which tells which registry knows the name (`refer:`, or `whois:` for some
-- address blocks). A registry names the registrar with `Registrar WHOIS Server:`, and ARIN names another server with
-- `ReferralServer: rwhois://host:port`. Each answer is shown as it comes. A referral that fails is reported and ends
-- the lookup.
--   cyber examples/network/whois.cy google.com
--   cyber examples/network/whois.cy 8.8.8.8
--   cyber examples/network/whois.cy
-- Without arguments it asks two pretend servers on this computer, so it runs without the network.
use net
use os
use time

-- Domain

-- The port of a server whose referral names none.
const Port = 43
const MaxHops = 4

-- The fields of an answer that name the next server. RWhois (`rwhois://`) is another protocol, but its servers
-- answer a query line in the same way, in a format of their own.
const ReferralKeys = [5]str{'refer', 'whois', 'whois server', 'registrar whois server', 'referralserver'}

-- The server that an answer sends the question on to, if it names one.
fn referral(answer str) -> ?net.HostPort:
    for answer.lines() |line|:
        text := line.trim()
        colon := text.index(':') ?else continue
        if !ReferralKeys.contains(text[..colon].lower()):
            continue
        if parse_server(text[colon + 1..].trim()) |server|:
            return server
    return none

-- The server in the value of a referral, a name or a URL such as `whois://host:port`. A web address (`https://...`) or
-- a note is no server.
fn parse_server(value str) -> ?net.HostPort:
    rest := value
    for {'rwhois://', 'whois://'} |scheme|:
        if rest.lower().starts_with(scheme):
            rest = rest[scheme.len()..]
    server := net.split_host_port(rest.trim_right('/'), Port) !else return none
    if server.host.len() == 0 or server.host.contains(' '):
        return none
    return server

-- The servers that were asked.
type Trail:
    asked Set[str] = {}

type Move enum:
    case ask
    -- The server was asked already: the referrals go round in a circle.
    case circle
    case too_far

-- Whether to go on to `server`. One to ask counts as asked from now on.
fn (&&Trail) go_on(server &net.HostPort) -> Move:
    key := server.text().lower()
    if self.asked.contains(key):
        return .circle
    if self.asked.size() == MaxHops:
        return .too_far
    self.asked.add(key)
    return .ask

fn (&Trail) at_first() -> bool:
    return self.asked.size() == 1

-- Network

const Timeout = time.seconds(10)

-- Sends the query to `server` and reads the answer. Some servers answer in Latin-1, whose bytes are kept as they are.
fn ask(server &net.HostPort, query str) -> !str:
    conn := net.connect(server.host, server.port, {timeout: Timeout})!
    conn.set_timeout(Timeout)!
    conn.write(query + '\r\n')!
    return str(conn.read_all()!)

-- Asks `first` about `query`, then each server that an answer refers to, and shows each answer as it comes. Only the
-- first server's failure is an error.
fn lookup(query str, first net.HostPort) -> !void:
    trail := Trail{}
    var next ?net.HostPort = first
    while next |server|:
        switch trail.go_on(&server):
            case .ask:
                pass
            case .circle:
                break
            case .too_far:
                eprint('Stopped after %{MaxHops} servers; `%{server}` is next.')
                break
        answer := ask(&server, query) !else |err|:
            if trail.at_first():
                return err
            eprint('Could not ask `%{server}`: %{err}')
            break
        print('== %{server}\n%{answer.trim_right()}\n')
        next = referral(answer)

-- Program

-- A pretend server that answers one query with `answer`, and gives up when no query comes.
fn pretend(l net.Listener, answer str) -> !void:
    l.set_timeout(Timeout)!
    conn := l.accept()!
    conn.set_timeout(Timeout)!
    buf := []byte(512, 0)
    _ = conn.read(buf.span())!
    conn.write(answer)!

-- A pretend IANA that refers to a pretend registry, both on this computer.
fn demo() -> !void:
    registry, iana := net.listen('127.0.0.1', 0)!, net.listen('127.0.0.1', 0)!
    registry_at := net.join_host_port('127.0.0.1', registry.port())
    iana_port := iana.port()
    a := spawn pretend(move registry, 'Domain Name: CYBER.EXAMPLE\r\nRegistrar: Pretend Names Ltd.\r\n' +
        'Creation Date: 2026-12-05T00:00:00Z\r\n')
    b := spawn pretend(move iana, 'domain:       EXAMPLE\n\nrefer:        whois://%{registry_at}\n\nsource:       IANA\n')
    lookup('cyber.example', {host: '127.0.0.1', port: iana_port})!
    a.await()!
    b.await()!

fn main() -> !void:
    args := os.parse_args({})
    queries := args.rest[1..]
    if queries.len() == 0:
        demo()!
        return
    if queries.len() != 1:
        eprint('Usage: cyber whois.cy <domain, address or AS number>')
        os.exit(2)
    lookup(queries[0], {host: 'whois.iana.org', port: Port}) !else |err|:
        eprint('Could not ask `whois.iana.org` about `%{queries[0]}`: %{err}')
        os.exit(1)
