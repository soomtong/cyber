use dns
use net
use t 'test'
use time

-- The queries against a server in a thread that answers each name in its own way.

fn wire(name str) -> []byte:
    var out []byte = {}
    for name.split('.') |l|:
        out << byte(l.len())
        out += l.to_bytes()
    out << 0
    return out

fn u16(n int) -> []byte:
    return []byte{byte(n >> 8), byte(n && 0xff)}

-- A record whose name points to the question.
fn rr(code int, data []byte) -> []byte:
    var out []byte = {0xc0, 12}
    out += u16(code)
    out += u16(1)
    out += []byte{0, 0, 0x0e, 0x10}
    out += u16(data.len())
    out += data
    return out

-- The first label of the name of a query, and the end of its question.
type Asked:
    first str
    end   int
    edns  bool

fn asked(q [&const]byte) -> Asked:
    pos := 12
    first := ''
    while q[pos] != 0:
        l := int(q[pos])
        if first == '':
            first = str(q[pos + 1..pos + 1 + l])
        pos += 1 + l
    return {first: first, end: pos + 5, edns: q[11] == 1}

fn response(q [&const]byte, id [2]byte, rcode int, tc bool, answers [][]byte) -> []byte:
    a := asked(q)
    var out []byte = {id[0], id[1], if (tc) 0x83 else 0x81, byte(0x80 + rcode)}
    out += u16(1)
    out += u16(answers.len())
    out += u16(0)
    out += u16(0)
    out += q[12..a.end]
    for answers |x|:
        out += x
    return out

fn answer(q [&const]byte, udp bool) -> [][]byte:
    a := asked(q)
    id := [2]byte{q[0], q[1]}
    var mx1 []byte = u16(20)
    mx1 += wire('b.mail')
    var mx2 []byte = u16(10)
    mx2 += wire('a.mail')
    -- Two strings in one record, one with a quote and a control byte.
    var txt1 []byte = {5}
    txt1 += 'v=abc'.to_bytes()
    txt1 << 4
    txt1 += 'd"e\x01'.to_bytes()
    var srv []byte = u16(1)
    srv += u16(5)
    srv += u16(5060)
    srv += wire('sip.example')
    var label []byte = {3, byte('a'), byte('.'), 1, 0}
    var many [][]byte = {}
    for 0..100 |i|:
        many << rr(1, []byte{10, 0, byte(i / 256), byte(i % 256)})
    switch a.first:
        case 'mx':
            return {response(q, id, 0, false, {rr(15, mx1), rr(15, mx2)})}
        case 'txt':
            return {response(q, id, 0, false, {rr(16, txt1), rr(16, []byte{2, byte('h'), byte('i')})})}
        case 'nx':
            return {response(q, id, 3, false, {})}
        case 'fail':
            return {response(q, id, 2, false, {})}
        case 'refused':
            return {response(q, id, 5, false, {})}
        case 'empty':
            return {response(q, id, 0, false, {})}
        case 'big':
            if udp:
                return {response(q, id, 0, true, {})}
            return {response(q, id, 0, false, many)}
        case 'loop':
            return {response(q, id, 0, false, {[]byte{0xc0, byte(a.end), 0, 1, 0, 1, 0, 0, 0, 1, 0, 4, 1, 2, 3, 4}})}
        case 'forward':
            var fwd []byte = {0xc0, byte(a.end + 2), 0, 1, 0, 1, 0, 0, 0, 1, 0, 4, 1, 2, 3, 4}
            return {response(q, id, 0, false, {fwd})}
        case 'long':
            return {response(q, id, 0, false, {rr(1, []byte{1, 2, 3})})}
        case 'spoof':
            return {response(q, [2]byte{q[0] ~ 0xff, q[1]}, 0, false, {rr(1, []byte{6, 6, 6, 6})}),
                response(q, id, 0, false, {rr(1, []byte{1, 2, 3, 4})})}
        case 'old':
            if a.edns:
                return {response(q, id, 1, false, {})}
            return {response(q, id, 0, false, {rr(1, []byte{7, 7, 7, 7})})}
        case 'alias':
            var target []byte = wire('real.test')
            return {response(q, id, 0, false, {rr(5, target), rr(1, []byte{9, 9, 9, 9}), rr(99, []byte{0xab, 0xcd})})}
        case 'srv':
            return {response(q, id, 0, false, {rr(33, srv)})}
        case 'label':
            return {response(q, id, 0, false, {rr(12, label)})}
        case '1':
            return {response(q, id, 0, false, {rr(12, wire('host.example'))})}
        case 'v6':
            return {response(q, id, 0, false, {rr(28, []byte{0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1})})}
        case 'silent':
            return {}
        case 'flaky':
            return {response(q, id, 0, false, {rr(1, []byte{1, 2, 3, 4})})}
        case 'otherq':
            wrong := response(q, id, 0, false, {rr(1, []byte{6, 6, 6, 6})})
            -- The first letter of the name of the question.
            wrong[13] = byte('x')
            return {wrong, response(q, id, 0, false, {rr(1, []byte{1, 2, 3, 4})})}
        case 'noq':
            return {[]byte{id[0], id[1], 0x81, 0x82, 0, 0, 0, 0, 0, 0, 0, 0}}
        case 'oldbig':
            if a.edns:
                return {response(q, id, 1, false, {})}
            if udp:
                return {response(q, id, 0, true, {})}
            return {response(q, id, 0, false, many)}
        case 'soa':
            var soa []byte = wire('ns.example')
            soa += wire('admin.example')
            for []int{1, 2, 3, 4, 5} |n|:
                soa += []byte{0, 0, 0, byte(n)}
            return {response(q, id, 0, false, {rr(6, soa)})}
        case 'caa':
            var caa []byte = {0x80, 5}
            caa += 'issue'.to_bytes()
            caa += 'ca.example'.to_bytes()
            return {response(q, id, 0, false, {rr(257, caa)})}
        case 'badcaa':
            var caa []byte = {0, 3}
            caa += 'a b'.to_bytes()
            return {response(q, id, 0, false, {rr(257, caa)})}
        case 'badtxt':
            return {response(q, id, 0, false, {rr(16, []byte{9, byte('a')})})}
        case 'ttl':
            var rec []byte = rr(1, []byte{1, 1, 1, 1})
            rec[6] = 0xff
            return {response(q, id, 0, false, {rec})}
        case 'header':
            var hdr []byte = {0xc0, 2, 0, 1, 0, 1, 0, 0, 0, 1, 0, 4, 1, 2, 3, 4}
            return {response(q, id, 0, false, {hdr})}
        else:
            return {response(q, id, 5, false, {})}

fn serve_udp(sock net.UdpSocket) -> str:
    buf := [512]byte(0)
    count := 0
    while:
        d := sock.recv_from(buf[..]) !else |err|:
            return 'failed: %{err}'
        q := buf[..d.size]
        first := asked(q).first
        if first == 'stop':
            return 'stopped'
        if first == 'flaky':
            -- Fails every other time.
            count += 1
            if count % 2 == 1:
                sock.send_to(response(q, [2]byte{q[0], q[1]}, 2, false, {}), d.host, d.port) !else |err|:
                    return 'failed: %{err}'
                continue
        if first == 'otherport':
            -- The right answer from another port first, then from the server.
            other := net.udp_bind('127.0.0.1', 0) !else |err|:
                return 'failed: %{err}'
            good := response(q, [2]byte{q[0], q[1]}, 0, false, {rr(1, []byte{1, 2, 3, 4})})
            bad := response(q, [2]byte{q[0], q[1]}, 0, false, {rr(1, []byte{6, 6, 6, 6})})
            other.send_to(bad, d.host, d.port) !else |err|:
                return 'failed: %{err}'
            sock.send_to(good, d.host, d.port) !else |err|:
                return 'failed: %{err}'
            continue
        for answer(q, true) |m|:
            sock.send_to(m, d.host, d.port) !else |err|:
                return 'failed: %{err}'

fn serve_tcp(l net.Listener, n int) -> str:
    for 0..n:
        msg := serve_conn(&l)
        if msg != 'served':
            return msg
    return 'served'

fn serve_conn(l &net.Listener) -> str:
    conn := l.accept() !else |err|:
        return 'failed: %{err}'
    head := [2]byte(0)
    _ = conn.read(head[..]) !else |err|:
        return 'failed: %{err}'
    q := []byte(int(head[0]) * 256 + int(head[1]), 0)
    got := 0
    while got < q.len():
        k := conn.read(q[got..]) !else |err|:
            return 'failed: %{err}'
        got += k
    m := if (asked(q).first == 'short') []byte{q[0], q[1], 0x81} else answer(q, false)[0]
    var framed []byte = u16(m.len())
    framed += m
    conn.write(framed) !else |err|:
        return 'failed: %{err}'
    return 'served'

sock := net.udp_bind('127.0.0.1', 0)!
port := sock.port()
l := net.listen('127.0.0.1', port)!
udp := spawn serve_udp(move sock)
tcp := spawn serve_tcp(move l, 4)
opts := dns.Options{servers: {'127.0.0.1:%{port}'}, timeout: time.millis(500), attempts: 1}

fn err_of(res dns.Error![]str) -> str:
    _ = res !else |e|:
        return '%{e}'
    return 'ok'

fn values(rs []dns.Record) -> []str:
    var out []str = {}
    for rs |r|:
        out << r.value
    return out

mx := dns.mx('mx.test', opts)!
t.eq(2, mx.len())
t.eq('a.mail', mx[0].host)
t.eq(10, mx[0].pref)
t.eq('b.mail', mx[1].host)

t.eq([]str{'v=abcd"e\x01', 'hi'}, dns.txt('txt.test', opts)!)
txt := dns.query('txt.test', .txt, opts)!
t.eq('"v=abc" "d\\"e\\001"', txt[0].value)
t.eq('txt.test', txt[0].name)
t.eq(3600, txt[0].ttl)

t.eq('error.HostNotFound', err_of(dns.a('nx.test', opts)))
t.eq('error.ServerFailure', err_of(dns.a('fail.test', opts)))
t.eq('error.Refused', err_of(dns.a('refused.test', opts)))
t.eq(0, dns.a('empty.test', opts)!.len())
t.assert(dns.cname('empty.test', opts)! == none)

-- A truncated answer is asked again over TCP.
big := dns.a('big.test', opts)!
t.eq(100, big.len())
t.eq('10.0.0.99', big[99])
-- A truncated answer after a query without EDNS.
t.eq(100, dns.a('oldbig.test', opts)!.len())
tcp_opts := dns.Options{servers: opts.servers, timeout: opts.timeout, attempts: 1, tcp: true}
t.eq(2, dns.mx('mx.test', tcp_opts)!.len())
t.eq('error.BadResponse', err_of(dns.a('short.test', tcp_opts)))
t.eq('served', tcp.await())

-- Compression pointers that point to themselves or forward.
t.eq('error.BadResponse', err_of(dns.a('loop.test', opts)))
t.eq('error.BadResponse', err_of(dns.a('forward.test', opts)))
t.eq('error.BadResponse', err_of(dns.a('long.test', opts)))

-- Answers from another port or to another question are dropped.
t.eq([]str{'1.2.3.4'}, dns.a('otherport.test', opts)!)
t.eq([]str{'1.2.3.4'}, dns.a('otherq.test', opts)!)
-- An error without the question.
t.eq('error.ServerFailure', err_of(dns.a('noq.test', opts)))
t.eq('ns.example admin.example 1 2 3 4 5', values(dns.query('soa.test', .soa, opts)!)[0])
t.eq('128 issue "ca.example"', values(dns.query('caa.test', .caa, opts)!)[0])
t.eq('error.BadResponse', err_of(dns.a('badcaa.test', opts)))
t.eq('error.BadResponse', err_of(dns.a('badtxt.test', opts)))
t.eq('error.BadResponse', err_of(dns.a('header.test', opts)))
t.eq(0, dns.query('ttl.test', .a, opts)![0].ttl)
-- A type by its number.
t.eq(dns.RecordType.aaaa, dns.query('v6.test', 65, opts)![0].kind)
-- An answer with another id is dropped.
t.eq([]str{'1.2.3.4'}, dns.a('spoof.test', opts)!)
-- A server without EDNS is asked again without it.
t.eq([]str{'7.7.7.7'}, dns.a('old.test', opts)!)

t.eq('real.test', dns.cname('alias.test', opts)!.?)
t.eq([]str{'9.9.9.9'}, dns.a('alias.test', opts)!)
all := dns.query('alias.test', .a, opts)!
t.eq(3, all.len())
t.eq(dns.RecordType.cname, all[0].kind)
t.eq(dns.RecordType.other, all[2].kind)
t.eq(99, all[2].code)
t.eq('\\# 2 abcd', all[2].value)

s := dns.srv('srv.test', opts)!
t.eq('sip.example 5060 1 5', '%{s[0].target} %{s[0].port} %{s[0].priority} %{s[0].weight}')
t.eq([]str{'a\\.\\001'}, values(dns.query('label.test', .ptr, opts)!))
t.eq([]str{'host.example'}, dns.reverse('4.3.2.1', opts)!)
t.eq([]str{'2001:db8::1'}, dns.aaaa('v6.test', opts)!)

-- No answer: the next server, then `error.TimedOut`.
t.eq('error.TimedOut', err_of(dns.a('silent.test', opts)))
two := dns.Options{servers: {'127.0.0.1:%{port}', '127.0.0.1:%{port}'}, timeout: time.millis(200), attempts: 2}
t.eq('error.TimedOut', err_of(dns.a('silent.test', two)))
t.eq([]str{'1.2.3.4'}, dns.a('spoof.test', two)!)
-- A server that fails passes the query to the next.
t.eq([]str{'1.2.3.4'}, dns.a('flaky.test', {servers: two.servers, timeout: opts.timeout, attempts: 1})!)
-- The failure of a server tells more than the silence of the next.
dead := net.udp_bind('127.0.0.1', 0)!
fail_then_dead := dns.Options{servers: {'127.0.0.1:%{port}', '127.0.0.1:%{dead.port()}'}, timeout: time.millis(200), attempts: 1}
t.eq('error.ServerFailure', err_of(dns.a('fail.test', fail_then_dead)))

-- Names that cannot be asked.
t.eq('error.InvalidName', err_of(dns.a('', opts)))
t.eq('error.InvalidName', err_of(dns.a('a..b', opts)))
t.eq('error.InvalidName', err_of(dns.a('a b.test', opts)))
t.eq('error.InvalidName', err_of(dns.a('한국.test', opts)))
t.eq('error.InvalidName', err_of(dns.a('a'.repeat(64) + '.test', opts)))
t.eq('error.InvalidArgument', err_of(dns.reverse('1.2.3', opts)))
t.eq('error.InvalidArgument', err_of(dns.a('mx.test', {servers: {'dns.example'}})))

t.eq('4.3.2.1.in-addr.arpa', dns.reverse_name('1.2.3.4')!)
t.eq('4.3.2.1.in-addr.arpa', dns.reverse_name('::ffff:1.2.3.4')!)
t.eq('0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.ip6.arpa', dns.reverse_name('::')!)
t.eq('1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa', dns.reverse_name('2001:db8::1')!)
t.eq([]str{'10.0.0.1', '::1', 'fe80::1%en0', '9.9.9.9'}, dns.resolv_servers('# comment\nnameserver 10.0.0.1\nnameserver\t::1  # x\nsearch a.b\nnameserver fe80::1%en0\nnameservers 1.1.1.1\nnameserver 9.9.9.9#dns\n'))
t.assert(dns.servers().len() > 0)

_ = dns.a('stop.test', {servers: {'127.0.0.1:%{port}'}, timeout: time.millis(50), attempts: 1}) !else []str{}
t.eq('stopped', udp.await())

--cytest: pass
