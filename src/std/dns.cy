use meta
use net
use os
use random
use time

#[cond=meta.system() == .windows]
use iph 'windows/iphlpapi.cy'

--| DNS queries for the records that `net.resolve` does not give: the mail servers of a domain (`mx`), its text records
--| (`txt`), services (`srv`), aliases (`cname`), name servers (`ns`) and the names of an address (`reverse`).
--| ```cy
--| use dns
--|
--| for dns.mx('gmail.com')! |m|:
--|     print('%{m.pref} %{m.host}')      --> 5 gmail-smtp-in.l.google.com
--| print(dns.txt('example.com')!)
--| print(dns.reverse('8.8.8.8')!)         --> {'dns.google'}
--| ```
--| It asks the servers of the system (`servers()`, from `/etc/resolv.conf` or the settings of Windows) or those of
--| `Options.servers`, over UDP, and again over TCP when the answer does not fit. A name is always absolute: the search
--| domains of the system are not added. Names in answers have no final dot. `net.resolve` is the way to the address of
--| a host, since it reads `/etc/hosts` and the cache of the system too. It is like Node's `dns.resolveMx` and
--| `dns.reverse`, Go's `net.LookupMX` and Python's `dnspython`.
--|
--| The errors are those of `os.Error` and `DnsError`. A name that does not exist is `error.HostNotFound`; a name that
--| exists without records of the type gives an empty list.

--| The errors besides those of `os.Error` (`HostNotFound` for a name that does not exist, `TimedOut` when no server
--| answers).
type DnsError error:
    --| The name is empty where a name is needed, has an empty label (`a..b`), a label longer than 63 bytes, more than
    --| 253 bytes in all, or a byte that is not printable ASCII. A name of another script needs its `xn--` form.
    case InvalidName
    --| The servers could not answer (SERVFAIL).
    case ServerFailure
    --| The servers refused to answer (REFUSED), or answered with a code that this module does not know.
    case Refused
    --| An answer that cannot be read.
    case BadResponse

type Error = os.Error || DnsError

--| The port of DNS.
const Port = 53

--| The types of records that `query` asks for.
type RecordType enum:
    case a
    case ns
    case cname
    case soa
    case ptr
    case mx
    case txt
    case aaaa
    case srv
    case caa
    --| A type that this module does not know. `Record.code` has its number.
    case other

--| The number of `t` in DNS messages: 1 for `.a`, 15 for `.mx`. 0 for `.other`.
fn code_of(t RecordType) -> int:
    return switch t:
        case .a => 1
        case .ns => 2
        case .cname => 5
        case .soa => 6
        case .ptr => 12
        case .mx => 15
        case .txt => 16
        case .aaaa => 28
        case .srv => 33
        case .caa => 257
        case .other => 0

-fn type_of(code int) -> RecordType:
    return switch code:
        case 1 => .a
        case 2 => .ns
        case 5 => .cname
        case 6 => .soa
        case 12 => .ptr
        case 15 => .mx
        case 16 => .txt
        case 28 => .aaaa
        case 33 => .srv
        case 257 => .caa
        else => .other

--| How to ask.
type Options:
    --| The servers to ask, in order: addresses (`'1.1.1.1'`, `'2606:4700:4700::1111'`), with a port if it is not 53
    --| (`'127.0.0.1:5353'`, `'[::1]:5353'`). Empty for those of the system.
    servers  []str = {}
    --| How long to wait for one server to answer, each time it is asked.
    timeout  time.Duration = time.seconds(3)
    --| How many times to go through the servers before `error.TimedOut`.
    attempts int = 2
    --| Whether to ask over TCP from the start, as for a server that drops UDP.
    tcp      bool = false

--| A mail server of a domain. A lower `pref` comes first.
type Mx:
    host str
    pref int

--| A service (RFC 2782): `target` serves on `port`. A lower `priority` comes first, and among those of one priority a
--| higher `weight` should get more of the load.
type Srv:
    target   str
    port     int
    priority int
    weight   int

--| A record of an answer. `value` is its data as `dig` writes it, without final dots: `10 mail.example.com` for an MX,
--| `"v=spf1 -all"` for a TXT, the address for an A.
type Record:
    name  str
    kind  RecordType
    --| The number of the type, for `.other` too.
    code  int
    --| How many seconds the answer may be kept.
    ttl   int
    value str

--| The IPv4 addresses of `name`, asked of the DNS servers.
fn a(name str) -> Error![]str:
    return a(name, {})

fn a(name str, opts Options) -> Error![]str:
    return values(name, .a, opts)

--| The IPv6 addresses of `name`, asked of the DNS servers.
fn aaaa(name str) -> Error![]str:
    return aaaa(name, {})

fn aaaa(name str, opts Options) -> Error![]str:
    return values(name, .aaaa, opts)

--| The mail servers of `name`, by `pref` and then by host. A domain that takes no mail may have one with host `''`
--| (RFC 7505).
fn mx(name str) -> Error![]Mx:
    return mx(name, {})

fn mx(name str, opts Options) -> Error![]Mx:
    var res []Mx = {}
    for ask(name, 15, opts)! |&r|:
        if r.kind == .mx:
            p := r.value.split_once(' ').?
            res << Mx{host: p.after, pref: int.parse(p.before) !else 0}
    res.sort(fn(x Mx, y Mx) -> bool:
        return x.pref < y.pref or (x.pref == y.pref and x.host < y.host))
    return res

--| The text records of `name`. The strings of one record are joined, as Go's `net.LookupTXT` does, so a long SPF or
--| DKIM record comes whole. `query(name, .txt)` keeps them apart.
fn txt(name str) -> Error![]str:
    return txt(name, {})

fn txt(name str, opts Options) -> Error![]str:
    q := question(name, .txt)!
    var res []str = {}
    for exchange(q, opts)! |&r|:
        if r.code == 16:
            res << txt_join(r.data)
    return res

--| The services of `name`, such as `_imaps._tcp.example.com`, by `priority` and then by `weight` from high to low.
fn srv(name str) -> Error![]Srv:
    return srv(name, {})

fn srv(name str, opts Options) -> Error![]Srv:
    var res []Srv = {}
    for ask(name, 33, opts)! |&r|:
        if r.kind == .srv:
            f := r.value.split(' ')
            res << Srv{priority: int.parse(f[0]) !else 0, weight: int.parse(f[1]) !else 0, port: int.parse(f[2]) !else 0,
                target: if (f.len() > 3) f[3] else ''}
    res.sort(fn(x Srv, y Srv) -> bool:
        return x.priority < y.priority or (x.priority == y.priority and x.weight > y.weight))
    return res

--| The name that `name` is an alias of, or `none` when it is not an alias.
fn cname(name str) -> Error!?str:
    return cname(name, {})

fn cname(name str, opts Options) -> Error!?str:
    for ask(name, 5, opts)! |&r|:
        if r.kind == .cname:
            return r.value
    return none

--| The name servers of the zone `name`.
fn ns(name str) -> Error![]str:
    return ns(name, {})

fn ns(name str, opts Options) -> Error![]str:
    return values(name, .ns, opts)

--| The names of the address `ip` (PTR records under `in-addr.arpa` or `ip6.arpa`). `error.InvalidArgument` when `ip`
--| is not an address.
fn reverse(ip str) -> Error![]str:
    return reverse(ip, {})

fn reverse(ip str, opts Options) -> Error![]str:
    return values(reverse_name(ip)!, .ptr, opts)

--| The name under `in-addr.arpa` or `ip6.arpa` that holds the PTR records of `ip`: `4.3.2.1.in-addr.arpa` for
--| `1.2.3.4`.
fn reverse_name(ip str) -> os.Error!str:
    addr := net.parse_ip(ip)!
    -- An IPv4 address in IPv6 (`::ffff:1.2.3.4`) has its names under `in-addr.arpa`, as Go looks them up.
    text := addr.text()
    if addr.is_ipv4() or text.contains('.'):
        parts := text.split(':')[text.split(':').len() - 1].split('.')
        return '%{parts[3]}.%{parts[2]}.%{parts[1]}.%{parts[0]}.in-addr.arpa'
    var out str = ''
    hex := expand6(text)
    i := hex.len() - 1
    while i >= 0:
        out += hex[i..i + 1] + '.'
        i -= 1
    return out + 'ip6.arpa'

-- The 32 hex digits of an IPv6 address in the text of `IpAddr.text()`.
-fn expand6(text str) -> str:
    var groups []str = {}
    halves := text.split('::')
    left := if (halves[0] == '') []str{} else halves[0].split(':')
    right := if (halves.len() < 2 or halves[1] == '') []str{} else halves[1].split(':')
    for left |g|:
        groups << g
    for 0..8 - left.len() - right.len():
        groups << '0'
    for right |g|:
        groups << g
    var out str = ''
    for groups |g|:
        out += '0000'[..4 - g.len()] + g
    return out

--| The records of the answer to `name` with `t`. An alias gives its CNAME records too, before those of its target.
fn query(name str, t RecordType) -> Error![]Record:
    return query(name, t, {})

fn query(name str, t RecordType, opts Options) -> Error![]Record:
    if t == .other:
        panic('Ask for a known type, not `.other`. Give the number of another type: `query(name, 65)`.')
    return ask(name, code_of(t), opts)

--| The records of the answer to `name` with the type of number `code`, such as 65 for HTTPS or 52 for TLSA. The data of
--| a type that this module does not know is `\# <length> <hex>` (RFC 3597).
fn query(name str, code int) -> Error![]Record:
    return query(name, code, {})

fn query(name str, code int, opts Options) -> Error![]Record:
    if code < 1 or code > 65535 or code == 41:
        panic('Expected the number of a record type, 1 to 65535 and not 41 (OPT), found %{code}.')
    return ask(name, code, opts)

--| The DNS servers of the system: the addresses of the `nameserver` lines of `/etc/resolv.conf`, or on Windows the
--| IPv4 and IPv6 servers of the adapters that are up, by their metric. When there are none, `127.0.0.1` and `::1`,
--| as Go does. On macOS the file holds the default servers, and a VPN may send some domains to others (`scutil --dns`).
fn servers() -> []str:
    var res []str = {}
    #if meta.system() == .windows:
        res = windows_servers()
    #else:
        text := os.read_file('/etc/resolv.conf') !else ''
        res = resolv_servers(text)
    if res.len() == 0:
        return {'127.0.0.1', '::1'}
    return res

--| The servers of the `nameserver` lines of the text of a `resolv.conf`.
fn resolv_servers(text str) -> []str:
    var res []str = {}
    for text.split('\n') |line|:
        l := line.trim()
        if !l.starts_with('nameserver'):
            continue
        rest := l['nameserver'.len()..]
        if rest.len() == 0 or (rest[0] != byte(' ') and rest[0] != byte('\t')):
            continue
        host := rest.trim().split(' ')[0].split('\t')[0].split('#')[0].split(';')[0]
        if host.len() > 0:
            res << host
    return res

-- The servers of one adapter, and its place among the others.
#[cond=meta.system() == .windows]
-type AdapterServers:
    metric  int
    gateway bool
    hosts   []str

#[cond=meta.system() == .windows]
-fn windows_servers() -> []str:
    -- The IPv4 and IPv6 servers of the adapters that are up, by the metric of the adapter, as Windows orders them. An
    -- adapter with a gateway comes first at the same metric. Go takes only adapters with a gateway, which leaves out
    -- the servers of a VPN such as WireGuard. 15000 bytes is the size that Microsoft suggests, and
    -- ERROR_BUFFER_OVERFLOW (111) gives the size, which can grow between calls. Any other failure gives no servers,
    -- and `servers` then gives those of Go.
    var res []str = {}
    var size r32 = 15000
    flags := r32(iph.GAA_FLAG_SKIP_UNICAST || iph.GAA_FLAG_SKIP_ANYCAST || iph.GAA_FLAG_SKIP_MULTICAST ||
        iph.GAA_FLAG_SKIP_FRIENDLY_NAME || iph.GAA_FLAG_INCLUDE_GATEWAYS)
    var buf []byte = {}
    var code r32 = 111
    for 0..3:
        buf = []byte(int(size), 0)
        list := as[Ptr[iph.IP_ADAPTER_ADDRESSES]] *buf[0]
        code = iph.GetAdaptersAddresses(r32(iph.AF_UNSPEC), flags, none, list, &size)
        if code != 111:
            break
    if code != 0:
        return res
    var adapters []AdapterServers = {}
    var aa Ptr[iph.IP_ADAPTER_ADDRESSES] = as[Ptr[iph.IP_ADAPTER_ADDRESSES]] *buf[0]
    while aa != none:
        a := aa.*
        aa = a.next
        if a.oper_status != iph.IF_OPER_STATUS_UP or a.if_type == iph.IF_TYPE_SOFTWARE_LOOPBACK:
            continue
        var hosts []str = {}
        var cur Ptr[iph.IP_ADAPTER_DNS_SERVER_ADDRESS] = a.first_dns_server_address
        while cur != none:
            entry := cur.*
            cur = entry.next
            host := sockaddr_host(entry.address.sockaddr, int(entry.address.length), int(a.ipv6_if_index)) ?else:
                continue
            hosts << host
        if hosts.len() == 0:
            continue
        -- The lower metric of the families that are on. 0 is a metric too: WireGuard gives it to a family whose
        -- default route goes through the tunnel.
        v4 := if ((a.flags && iph.IP_ADAPTER_IPV4_ENABLED) != 0) int(a.ipv4_metric) else -1
        v6 := if ((a.flags && iph.IP_ADAPTER_IPV6_ENABLED) != 0) int(a.ipv6_metric) else -1
        if v4 < 0 and v6 < 0:
            continue
        metric := if (v4 < 0) v6 else if (v6 < 0 or v4 < v6) v4 else v6
        adapters << AdapterServers{metric: metric, gateway: a.first_gateway_address != none, hosts: hosts}
    adapters.sort_by_key(|x| x.metric * 2 + (if (x.gateway) 0 else 1))
    for adapters |&x|:
        for x.hosts |host|:
            if !res.contains(host):
                res << host
    return res

-- The address of a `sockaddr_in` or `sockaddr_in6` as text, with the zone of a link-local IPv6 address as a number,
-- which `net` reads on Windows: its scope id, or `if_index` when that is 0. `none` for another family and for
-- `fec0::/10`: site-local addresses, deprecated by RFC 3879, that Windows lists when no IPv6 server is set.
#[cond=meta.system() == .windows]
-fn sockaddr_host(sa Ptr[byte], len int, if_index int) -> ?str:
    if sa == none or len < 8:
        return none
    family := int(sa[0]) + int(sa[1]) * 256
    if family == 2:
        return '%{int(sa[4])}.%{int(sa[5])}.%{int(sa[6])}.%{int(sa[7])}'
    if family != 23 or len < 28:
        return none
    if sa[8] == 0xfe and (sa[9] && 0xc0) == 0xc0:
        return none
    var text str = ''
    for 0..8 |i|:
        if i > 0:
            text += ':'
        text += (int(sa[8 + 2 * i]) * 256 + int(sa[9 + 2 * i])).fmt(.hex)
    ip := net.parse_ip(text) !else return none
    if sa[8] == 0xfe and (sa[9] && 0xc0) == 0x80:
        var zone int = int(sa[24]) + (int(sa[25]) << 8) + (int(sa[26]) << 16) + (int(sa[27]) << 24)
        if zone == 0:
            zone = if_index
        if zone != 0:
            return ip.text() + '%' + zone.fmt()
    return ip.text()

-- Each record of the answer, with its raw data for `txt`.
-type Raw:
    name  str
    code  int
    ttl   int
    data  []byte
    value str

-fn values(name str, t RecordType, opts Options) -> Error![]str:
    var res []str = {}
    for ask(name, code_of(t), opts)! |&r|:
        if r.kind == t:
            res << r.value
    return res

-fn ask(name str, code int, opts Options) -> Error![]Record:
    var res []Record = {}
    for exchange(Question{wire: encode_name(name)!, code: code}, opts)! |&r|:
        res << Record{name: r.name, kind: type_of(r.code), code: r.code, ttl: r.ttl, value: r.value}
    return res

-- A question: the name in wire form and the type.
-type Question:
    wire []byte
    code int

-fn question(name str, t RecordType) -> Error!Question:
    return Question{wire: encode_name(name)!, code: code_of(t)}

--| The name in the form of DNS messages: each label after its length, and a 0. A final dot is allowed. `'.'` is the root.
-fn encode_name(name str) -> Error![]byte:
    n := name
    if n.ends_with('.'):
        n = n[..n.len() - 1]
    var out []byte = {}
    if n.len() == 0:
        if name == '.':
            out << 0
            return out
        return error.InvalidName
    if n.len() > 253:
        return error.InvalidName
    for n.split('.') |label|:
        if label.len() == 0 or label.len() > 63:
            return error.InvalidName
        out << byte(label.len())
        for 0..label.len() |i|:
            b := label[i]
            if b < 0x21 or b > 0x7e:
                return error.InvalidName
            out << b
    out << 0
    return out

-- The most bytes of an answer over UDP that a query offers to take (EDNS, the value of DNS Flag Day 2020).
-const UdpSize = 1232

-fn encode_query(id int, q &Question, edns bool) -> []byte:
    var m []byte = {}
    m << byte(id >> 8)
    m << byte(id && 0xff)
    -- RD: the server should follow the names for us.
    m << 0x01
    m << 0x00
    for []int{0, 1, 0, 0, 0, 0, 0, if (edns) 1 else 0} |b|:
        m << byte(b)
    m += q.wire
    m << byte(q.code >> 8)
    m << byte(q.code && 0xff)
    m << 0
    m << 1
    if edns:
        -- An OPT record (RFC 6891): the root name, type 41, the UDP size as its class, and no options.
        for []int{0, 0, 41, UdpSize >> 8, UdpSize && 0xff, 0, 0, 0, 0, 0, 0} |b|:
            m << byte(b)
    return m

-- A server: the address to send to, with the zone of a link-local IPv6 address (`fe80::1%en0`), the address alone to
-- compare with that of an answer, and the port.
-type Server:
    host str
    addr str
    port int

-fn parse_server(text str) -> Error!Server:
    if is_ip(without_zone(text)):
        return server(text, Port)
    hp := net.split_host_port(text, Port) !else return error.InvalidArgument
    if !is_ip(without_zone(hp.host)):
        return error.InvalidArgument
    return server(hp.host, hp.port)

-fn server(host str, port int) -> Error!Server:
    addr := net.parse_ip(without_zone(host))!.text()
    zone := host[without_zone(host).len()..]
    return Server{host: addr + zone, addr: addr, port: port}

-fn without_zone(host str) -> str:
    return host.split_once('%')?.before ?else host

-- Asks the servers in turn and returns the records of the answer section.
-fn exchange(q Question, opts Options) -> Error![]Raw:
    if opts.attempts < 1:
        panic('Expected at least 1 attempt, found %{opts.attempts}.')
    if opts.timeout <= time.nanos(0):
        panic('Expected a timeout above 0, found %{opts.timeout}.')
    var targets []Server = {}
    if opts.servers.len() > 0:
        for opts.servers |s|:
            targets << parse_server(s)!
    else:
        -- A line of the system that cannot be read does not stop the others.
        for servers() |s|:
            t := parse_server(s) !else continue
            targets << t
        if targets.len() == 0:
            return error.InvalidArgument
    var last Error = error.TimedOut
    -- Whether `last` is an answer of a server, which tells more than a timeout or an error of the network.
    answered := false
    for 0..opts.attempts:
        for targets |&s|:
            res := ask_server(s, &q, opts) !else |err|:
                -- A name that does not exist is the answer, not a failure of the server.
                if err == error.HostNotFound:
                    return err
                is_answer := err == error.ServerFailure or err == error.Refused or err == error.BadResponse
                if is_answer or !answered:
                    last = err
                    answered = answered or is_answer
                continue
            return res
    return last

-- Asks one server. The UDP query, a second one without EDNS and one over TCP share one deadline.
-fn ask_server(s &Server, q &Question, opts Options) -> Error![]Raw:
    end := time.monotonic() + opts.timeout
    if opts.tcp:
        return ask_tcp(s, q, end)
    id := random.secure_int(0..65536)
    msg := receive_udp(s, encode_query(id, q, true), id, q, end)!
    -- FORMERR: a server that does not know EDNS. Ask again without it.
    if int(msg[3] && 0x0f) == 1:
        id2 := random.secure_int(0..65536)
        msg2 := receive_udp(s, encode_query(id2, q, false), id2, q, end)!
        if truncated(msg2):
            return ask_tcp(s, q, end)
        return read_answer(msg2, id2, q)
    if truncated(msg):
        return ask_tcp(s, q, end)
    return read_answer(msg, id, q)

-- TC: the answer did not fit.
-fn truncated(msg []byte) -> bool:
    return msg[2] && 0x02 != 0

-fn left_until(end time.Duration) -> Error!time.Duration:
    left := end - time.monotonic()
    if left <= time.nanos(0):
        return error.TimedOut
    return left

-- Sends the query and returns the first datagram from the server that answers it. Others are dropped, so that a
-- forged answer must guess the port and the id.
-fn receive_udp(s &Server, query []byte, id int, q &Question, end time.Duration) -> Error![]byte:
    ip := net.parse_ip(s.addr)!
    sock := net.udp_bind(if (ip.is_ipv4()) '0.0.0.0' else '::', 0)!
    sock.send_to(query, s.host, s.port)!
    buf := [65535]byte(0)
    while:
        sock.set_timeout(left_until(end)!)!
        d := sock.recv_from(buf[..])!
        if d.port != s.port or !same_host(d.host, s.addr):
            continue
        var msg []byte = {}
        msg += buf[..d.size]
        if answers(msg, id, q):
            return msg
    return error.TimedOut

-fn is_ip(text str) -> bool:
    _ = net.parse_ip(text) !else return false
    return true

-fn same_host(got str, want str) -> bool:
    ip := net.parse_ip(without_zone(got)) !else return false
    return ip.text() == want

-fn ask_tcp(s &Server, q &Question, end time.Duration) -> Error![]Raw:
    conn := net.connect(s.host, s.port, {timeout: left_until(end)!})!
    id := random.secure_int(0..65536)
    query := encode_query(id, q, false)
    var framed []byte = {}
    framed << byte(query.len() >> 8)
    framed << byte(query.len() && 0xff)
    framed += query
    conn.set_timeout(left_until(end)!)!
    conn.write(framed)!
    head := read_exact(&conn, 2, end)!
    n := int(head[0]) * 256 + int(head[1])
    if n < 12:
        return error.BadResponse
    msg := read_exact(&conn, n, end)!
    -- An answer over TCP has no limit, so it cannot be cut short.
    if !answers(msg, id, q) or truncated(msg):
        return error.BadResponse
    return read_answer(msg, id, q)

-fn read_exact(conn &net.Conn, n int, end time.Duration) -> Error![]byte:
    out := []byte(n, 0)
    got := 0
    while got < n:
        conn.set_timeout(left_until(end)!)!
        k := conn.read(out[got..])!
        if k == 0:
            return error.BadResponse
        got += k
    return out

-- Whether `msg` is a response to the query: its id, the response bit and the same question.
-fn answers(msg []byte, id int, q &Question) -> bool:
    -- The response bit, and the opcode of a standard query.
    if msg.len() < 12 or int(msg[0]) * 256 + int(msg[1]) != id or msg[2] && 0x80 == 0 or msg[2] && 0x78 != 0:
        return false
    if int(msg[4]) * 256 + int(msg[5]) != 1:
        -- A server may leave the question out of an error.
        return int(msg[4]) * 256 + int(msg[5]) == 0 and msg[3] && 0x0f != 0
    end := 12 + q.wire.len()
    if msg.len() < end + 4:
        return false
    for 0..q.wire.len() |i|:
        if lower(msg[12 + i]) != lower(q.wire[i]):
            return false
    return int(msg[end]) * 256 + int(msg[end + 1]) == q.code and msg[end + 2] == 0 and msg[end + 3] == 1

-fn lower(b byte) -> byte:
    return if (b >= byte('A') and b <= byte('Z')) b + 32 else b

-- The records of the answer section of a response that `answers` accepted.
-fn read_answer(msg []byte, id int, q &Question) -> Error![]Raw:
    if !answers(msg, id, q):
        return error.BadResponse
    switch int(msg[3] && 0x0f):
        case 0:
            pass
        case 2:
            return error.ServerFailure
        case 3:
            return error.HostNotFound
        else:
            return error.Refused
    pos := 12
    qd := int(msg[4]) * 256 + int(msg[5])
    an := int(msg[6]) * 256 + int(msg[7])
    if qd == 1:
        pos += q.wire.len() + 4
    var res []Raw = {}
    for 0..an:
        r := read_name(msg, pos)!
        pos = r.next
        if pos + 10 > msg.len():
            return error.BadResponse
        code := u16_at(msg, pos)
        ttl_bits := (u16_at(msg, pos + 4) << 16) || u16_at(msg, pos + 6)
        -- A TTL with the high bit set counts as 0 (RFC 2181, 8).
        ttl := if (ttl_bits >= 0x80000000) 0 else ttl_bits
        len := u16_at(msg, pos + 8)
        pos += 10
        if pos + len > msg.len():
            return error.BadResponse
        -- Only the records of class IN.
        if u16_at(msg, pos - 8) == 1:
            res << Raw{name: r.name, code: code, ttl: ttl, data: msg[pos..pos + len],
                value: rdata_text(msg, code, pos, len)!}
        pos += len
    return res

-fn u16_at(msg []byte, pos int) -> int:
    return int(msg[pos]) * 256 + int(msg[pos + 1])

-type Name:
    name str
    next int

-- The name at `pos`, with the position after it. A compression pointer must point after the header and before itself,
-- and a name has at most 255 bytes. So reading ends: a pointer back to a label before it reads that label again, and
-- the length stops it.
-fn read_name(msg []byte, start int) -> Error!Name:
    pos := start
    next := -1
    wire := 0
    var out str = ''
    while:
        if pos >= msg.len():
            return error.BadResponse
        l := int(msg[pos])
        if l == 0:
            if next < 0:
                next = pos + 1
            break
        if l && 0xc0 == 0xc0:
            if pos + 1 >= msg.len():
                return error.BadResponse
            ptr := (l && 0x3f) * 256 + int(msg[pos + 1])
            if ptr < 12 or ptr >= pos:
                return error.BadResponse
            if next < 0:
                next = pos + 2
            pos = ptr
            continue
        if l && 0xc0 != 0:
            return error.BadResponse
        wire += l + 1
        if wire > 254 or pos + 1 + l > msg.len():
            return error.BadResponse
        if out.len() > 0:
            out += '.'
        out += label_text(msg[pos + 1..pos + 1 + l])
        pos += 1 + l
    return Name{name: out, next: next}

-- A label as text: a dot or a backslash in it after a backslash, and a byte that is not printable as `\DDD`.
-fn label_text(b [&const]byte) -> str:
    plain := true
    for 0..b.len() |i|:
        if b[i] <= 0x20 or b[i] >= 0x7f or b[i] == byte('.') or b[i] == byte('\\'):
            plain = false
    if plain:
        return str(b)
    var out str = ''
    for 0..b.len() |i|:
        x := b[i]
        if x == byte('.') or x == byte('\\'):
            out += '\\' + str([]byte{x})
        else x <= 0x20 or x >= 0x7f:
            d := int(x)
            out += '\\%{d / 100}%{d / 10 % 10}%{d % 10}'
        else:
            out += str([]byte{x})
    return out

-- The data of a record as `dig` writes it.
-fn rdata_text(msg []byte, code int, pos int, len int) -> Error!str:
    end := pos + len
    switch code:
        case 1:
            if len != 4:
                return error.BadResponse
            return '%{int(msg[pos])}.%{int(msg[pos + 1])}.%{int(msg[pos + 2])}.%{int(msg[pos + 3])}'
        case 28:
            if len != 16:
                return error.BadResponse
            var text str = ''
            for 0..8 |i|:
                if i > 0:
                    text += ':'
                text += (u16_at(msg, pos + 2 * i)).fmt(.hex)
            return (net.parse_ip(text) !else return error.BadResponse).text()
        case 2, 5, 12:
            n := read_name(msg, pos)!
            if n.next != end:
                return error.BadResponse
            return n.name
        case 15:
            if len < 3:
                return error.BadResponse
            n := read_name(msg, pos + 2)!
            if n.next != end:
                return error.BadResponse
            return '%{u16_at(msg, pos)} %{n.name}'
        case 33:
            if len < 7:
                return error.BadResponse
            n := read_name(msg, pos + 6)!
            if n.next != end:
                return error.BadResponse
            return '%{u16_at(msg, pos)} %{u16_at(msg, pos + 2)} %{u16_at(msg, pos + 4)} %{n.name}'
        case 6:
            m := read_name(msg, pos)!
            r := read_name(msg, m.next)!
            if r.next + 20 != end:
                return error.BadResponse
            var nums []str = {}
            for 0..5 |i|:
                p := r.next + 4 * i
                nums << str((u16_at(msg, p) << 16) || u16_at(msg, p + 2))
            return '%{m.name} %{r.name} %{nums.join(' ')}'
        case 16:
            var parts []str = {}
            p := pos
            while p < end:
                l := int(msg[p])
                if p + 1 + l > end:
                    return error.BadResponse
                parts << quote(msg[p + 1..p + 1 + l])
                p += 1 + l
            return parts.join(' ')
        case 257:
            if len < 2 or 2 + int(msg[pos + 1]) > len:
                return error.BadResponse
            tag_end := pos + 2 + int(msg[pos + 1])
            -- A tag is letters and digits (RFC 8659).
            for pos + 2..tag_end |i|:
                b := msg[i]
                if !((b >= byte('a') and b <= byte('z')) or (b >= byte('A') and b <= byte('Z')) or (b >= byte('0') and b <= byte('9'))):
                    return error.BadResponse
            return '%{int(msg[pos])} %{str(msg[pos + 2..tag_end])} %{quote(msg[tag_end..end])}'
        else:
            var hex str = ''
            for pos..end |i|:
                hex += (int(msg[i])).fmt(.hex, {width: 2})
            return if (len == 0) '\\# 0' else '\\# %{len} %{hex}'

-- A character string in quotes, with `"` and `\` after a backslash and a byte that is not printable as `\DDD`.
-fn quote(b [&const]byte) -> str:
    var out str = '"'
    for 0..b.len() |i|:
        x := b[i]
        if x == byte('"') or x == byte('\\'):
            out += '\\' + str([]byte{x})
        else x < 0x20 or x >= 0x7f:
            d := int(x)
            out += '\\%{d / 100}%{d / 10 % 10}%{d % 10}'
        else:
            out += str([]byte{x})
    return out + '"'

-- The strings of TXT data joined, as their bytes.
-fn txt_join(data []byte) -> str:
    var out []byte = {}
    p := 0
    while p < data.len():
        l := int(data[p])
        if p + 1 + l > data.len():
            break
        out += data[p + 1..p + 1 + l]
        p += 1 + l
    return str(out)
