-- Looks up who holds a domain name or an IP address, like `whois`. It asks the IANA server, which tells which
-- registry knows the name (`refer:`), asks that one, and goes on while an answer names another server (a registry
-- names the registrar with `Registrar WHOIS Server:`, ARIN another server with `ReferralServer: rwhois://host:port`).
-- A server is asked on TCP port 43 unless the referral names a port: the query and a line break go out, and the
-- answer is the text that comes back until the server closes the connection.
--   cyber examples/whois.cy example.com
--   cyber examples/whois.cy 8.8.8.8
--   cyber examples/whois.cy
-- Without arguments it asks two pretend servers on this computer, so it runs without the network.
use net
use os
use time

const Port = 43
const MaxHops = 4

-- A whois server.
type Server(host str, port int)

fn (&Server) text() -> str:
    return if (self.port == Port) self.host else '%{self.host}:%{self.port}'

type Hop:
    server Server
    answer str

-- The answers from the first server on, following each referral to a server not asked yet.
fn lookup(query str, first Server) -> ![]Hop:
    var hops []Hop = {}
    asked := Set[str]{}
    var next ?Server = first
    while next |server|:
        key := server.text().lower()
        if asked.contains(key) or hops.len() == MaxHops:
            break
        asked.add(key)
        answer := ask(&server, query)!
        hops += Hop{server=server, answer=answer}
        next = referral(answer)
    return hops

-- Sends the query to `server` and reads the answer. Some servers answer in Latin-1, whose bytes are kept as they are.
fn ask(server &Server, query str) -> !str:
    conn := net.connect(server.host, server.port, {timeout=time.seconds(10)})!
    conn.set_timeout(time.seconds(10))!
    conn.write(query + '\r\n')!
    return str(conn.read_all()!)

-- The server that an answer sends the question on to, if it names one.
fn referral(answer str) -> ?Server:
    for answer.lines() |line|:
        text := line.trim(' ')
        colon := text.index(':') ?else continue
        key := text[0..colon].lower()
        if key != 'refer' and key != 'whois' and key != 'registrar whois server' and key != 'referralserver':
            continue
        value := text[colon + 1..].trim(' ')
        -- Some registries write a URL.
        for {'rwhois://', 'whois://'} |scheme|:
            if value.starts_with(scheme):
                value = value[scheme.len()..]
        value = value.trim_right('/')
        if value.len() == 0 or value.contains('/'):
            continue
        -- `host:port`, but not an IPv6 address, which has colons of its own.
        if value.index(':') |i|:
            if value.last_index(':') == i:
                port := int.parse(value[i + 1..]) !else continue
                return Server{value[0..i], port}
        return Server{value, Port}
    return none

fn show(hops &[]Hop):
    for hops |&h|:
        print('== %{h.server.text()}')
        print(h.answer.trim_right('\r\n'))
        print('')

-- A pretend server that answers one query with `answer`.
fn pretend(l net.Listener, answer str) -> !void:
    conn := l.accept()!
    conn.set_timeout(time.seconds(10))!
    buf := []byte(512, 0)
    _ = conn.read(buf.span())!
    conn.write(answer)!

-- A pretend IANA that refers to a pretend registry, both on this computer.
fn demo() -> !void:
    registry, iana := net.listen('127.0.0.1', 0)!, net.listen('127.0.0.1', 0)!
    registry_port, iana_port := registry.port(), iana.port()
    a := spawn pretend(move registry, 'Domain Name: CYBER.EXAMPLE\r\nRegistrar: Pretend Names Ltd.\r\nCreation Date: 2026-12-05T00:00:00Z\r\n')
    b := spawn pretend(move iana, 'domain:       EXAMPLE\r\n\r\nrefer:        whois://127.0.0.1:%{registry_port}\r\n\r\nsource:       IANA\r\n')
    show(&lookup('cyber.example', Server{'127.0.0.1', iana_port})!)
    a.await()!
    b.await()!

fn main() -> !void:
    args := os.parse_args({})
    queries := args.rest[1..]
    if queries.len() == 0:
        demo()!
        return
    if queries.len() != 1:
        eprint('Usage: cyber whois.cy <domain or address>')
        os.exit(2)
    hops := lookup(queries[0], Server{'whois.iana.org', Port}) !else |err|:
        eprint('Could not ask about `%{queries[0]}`: %{err}')
        os.exit(1)
    show(&hops)
