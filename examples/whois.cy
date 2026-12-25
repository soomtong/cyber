-- Looks up who holds a domain name, an IP address or an AS number, like `whois`. It first asks the IANA server, which
-- tells which registry knows the name (`refer:`, or `whois:` for some address blocks), and then that registry. It goes
-- on while an answer names another server: a registry names the registrar with `Registrar WHOIS Server:`, and ARIN
-- names another server with `ReferralServer: rwhois://host:port`. A server is asked on TCP port 43 unless the referral
-- names a port. The query and a line break go out, and the answer is the text that comes back until the server closes
-- the connection. Each answer is shown as it comes. A referral that fails is reported and ends the lookup.
--   cyber examples/whois.cy google.com
--   cyber examples/whois.cy 8.8.8.8
--   cyber examples/whois.cy
-- Without arguments it asks two pretend servers on this computer, so it runs without the network.
use net
use os
use time

const Port = 43
const MaxHops = 4
const Timeout = time.seconds(10)

-- The fields of an answer that name the next server. RWhois (`rwhois://`) is another protocol, but its servers
-- answer a query line in the same way, in a format of their own.
const ReferralKeys = [5]str{'refer', 'whois', 'whois server', 'registrar whois server', 'referralserver'}

-- Asks `first` about `query`, then each server that an answer refers to and that was not asked yet, and shows
-- each answer as it comes. Only the first server's failure is an error.
fn lookup(query str, first net.HostPort) -> !void:
    asked := Set[str]{}
    var next ?net.HostPort = first
    while next |server|:
        key := server.text().lower()
        if asked.contains(key):
            break
        if asked.size() == MaxHops:
            eprint('Stopped after %{MaxHops} servers; `%{server}` is next.')
            break
        asked.add(key)
        answer := ask(&server, query) !else |err|:
            if asked.size() == 1:
                return err
            eprint('Could not ask `%{server}`: %{err}')
            break
        print('== %{server}')
        print(answer.trim_right())
        print('')
        next = referral(answer)

-- Sends the query to `server` and reads the answer. Some servers answer in Latin-1, whose bytes are kept as they are.
fn ask(server &net.HostPort, query str) -> !str:
    conn := net.connect(server.host, server.port, {timeout: Timeout})!
    conn.set_timeout(Timeout)!
    conn.write(query + '\r\n')!
    return str(conn.read_all()!)

-- The server that an answer sends the question on to, if it names one.
fn referral(answer str) -> ?net.HostPort:
    for answer.lines() |line|:
        text := line.trim()
        colon := text.index(':') ?else continue
        if !ReferralKeys.contains(text[0..colon].lower()):
            continue
        var value str = text[colon + 1..].trim()
        -- Some registries write a URL.
        for {'rwhois://', 'whois://'} |scheme|:
            if value.lower().starts_with(scheme):
                value = value[scheme.len()..]
        -- A web address (`https://...`) or a note is no server.
        server := net.split_host_port(value.trim_right('/'), Port) !else continue
        if server.host.len() > 0 and !server.host.contains(' '):
            return server
    return none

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
