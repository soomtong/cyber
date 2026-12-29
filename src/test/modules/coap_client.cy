use cbor
use coap
use net
use t 'test'
use time

-- The client against a server that loses, repeats, delays and garbles messages.

fn opt(number int, text str) -> coap.Option:
    return {number: number, value: text.to_bytes()}

type Peer:
    with NoCopy
    sock net.UdpSocket
    host str = ''
    port int = 0
    buf  []byte
    log  []str = {}

fn (&&Peer) recv() -> !coap.Message:
    d := self.sock.recv_from(self.buf[..])!
    self.host = d.host
    self.port = d.port
    return coap.decode(self.buf[..d.size])

fn (&&Peer) send(m coap.Message) -> !void:
    self.sock.send_to(m.encode()!, self.host, self.port)!

-- An answer to `q`, in the acknowledgement when it asks for one.
fn (&&Peer) answer(q &coap.Message, code int, text str, options []coap.Option) -> !void:
    kind := if (q.kind == .confirmable) coap.Kind.acknowledgement else coap.Kind.non_confirmable
    self.send({kind: kind, code: code, id: q.id, token: q.token, payload: text.to_bytes(), options: options})!

fn block(q &coap.Message) -> int:
    value := q.option(coap.Block2) ?else return 0
    return coap.uint_value(value).?

fn run(p &&Peer) -> !void:
    while:
        q := p.recv()!
        path := str(q.option(coap.UriPath) ?else {})
        n := block(&q) >> 4
        switch path:
            case 'lost':
                -- The third copy gets an answer. All copies are one message.
                a := p.recv()!
                b := p.recv()!
                same := a.id == q.id and b.id == q.id and a.token == q.token and b.token == q.token
                p.answer(&b, 205, '%{same}', {})!
            case 'separate':
                p.send({kind: .acknowledgement, id: q.id})!
                p.send({kind: .confirmable, code: 205, id: 77, token: q.token, payload: 'later'.to_bytes()})!
                ack := p.recv()!
                p.log += '%{ack.kind} %{ack.id} %{ack.code}'
            case 'copy':
                -- A copy of the answer before, whose acknowledgement was lost, and a message that nobody waits for.
                p.send({kind: .confirmable, code: 205, id: 77, token: {1}, payload: 'later'.to_bytes()})!
                ack := p.recv()!
                p.log += '%{ack.kind} %{ack.id}'
                p.send({kind: .confirmable, code: 205, id: 78, token: {1}})!
                rst := p.recv()!
                p.log += '%{rst.kind} %{rst.id}'
                -- A ping.
                p.send({kind: .confirmable, id: 79})!
                pong := p.recv()!
                p.log += '%{pong.kind} %{pong.id}'
                p.answer(&q, 204, '', {})!
            case 'early':
                -- The answer overtakes the acknowledgement.
                p.send({kind: .non_confirmable, code: 205, id: 5, token: q.token, payload: 'early'.to_bytes()})!
            case 'noise':
                p.sock.send_to('', p.host, p.port)!
                p.sock.send_to('garbage', p.host, p.port)!
                -- A confirmable message with 15 as a delta.
                p.sock.send_to([]byte{0x40, 1, 0x12, 0x34, 0xf0}, p.host, p.port)!
                rst := p.recv()!
                p.log += '%{rst.kind} %{rst.id}'
                forged := net.udp_bind('127.0.0.1', 0)!
                right := coap.Message{kind: .acknowledgement, code: 205, id: q.id, token: q.token, payload: {'!'}}
                forged.send_to(right.encode()!, p.host, p.port)!
                p.send({kind: .acknowledgement, code: 205, id: q.id, token: {9}, payload: {'!'}})!
                p.send({kind: .acknowledgement, code: 205, id: q.id ~ 1, token: q.token, payload: {'!'}})!
                p.send({kind: .non_confirmable, code: 1, id: q.id, token: q.token, payload: {'!'}})!
                p.send({kind: .reset, id: q.id ~ 1})!
                p.answer(&q, 205, 'right', {})!
            case 'reset':
                p.send({kind: .reset, id: q.id})!
            case 'critical':
                p.answer(&q, 205, 'x', {opt(9999, 'x')})!
            case 'elective':
                p.answer(&q, 205, 'x', {opt(9998, 'x'), opt(coap.ContentFormat, 'abc')})!
            case 'critical_con':
                p.send({kind: .confirmable, code: 205, id: 80, token: q.token, options: {opt(9999, 'x')}})!
                rst := p.recv()!
                p.log += '%{rst.kind} %{rst.id}'
            case 'mute':
                pass
            case 'acked':
                p.send({kind: .acknowledgement, id: q.id})!
            case 'echo':
                var words []str = {}
                for q.options |o|:
                    words += '%{o.number}=%{str(o.value)}'
                p.answer(&q, 204, '%{q.kind} %{q.code} %{words.join(' ')} %{q.payload.len()}', {})!
            case 'blocks':
                -- Blocks of 32 bytes, and of 16 after the first.
                tag := opt(coap.ETag, 'v')
                if n == 0:
                    p.answer(&q, 205, 'a'.repeat(32), {coap.uint_option(coap.Block2, 8 || 1), tag})!
                    q2 := p.recv()!
                    t.eq((1 << 4) || 1, block(&q2))
                    p.answer(&q2, 205, 'b'.repeat(16), {coap.uint_option(coap.Block2, (2 << 4) || 8), tag})!
                else:
                    p.answer(&q, 205, 'c', {coap.uint_option(coap.Block2, n << 4), tag})!
            case 'etag':
                p.answer(&q, 205, 'a'.repeat(16), {coap.uint_option(coap.Block2, (n << 4) || 8),
                    opt(coap.ETag, 'v%{n}')})!
            case 'gap':
                p.answer(&q, 205, 'a'.repeat(16), {coap.uint_option(coap.Block2, (n * 2 << 4) || 8)})!
            case 'short':
                p.answer(&q, 205, 'a', {coap.uint_option(coap.Block2, (n << 4) || 8)})!
            case 'gone':
                if n == 1:
                    p.answer(&q, 404, 'gone', {})!
                else:
                    p.answer(&q, 205, 'a'.repeat(16), {coap.uint_option(coap.Block2, 8)})!
            case 'refused':
                p.answer(&q, 400, if (n == 0) 'first block ...!' else 'end', {coap.uint_option(coap.Block2,
                    (n << 4) || (if (n == 0) 8 else 0))})!
            case 'fat':
                p.answer(&q, 205, 'a'.repeat(17), {coap.uint_option(coap.Block2, 0)})!
            case 'endless':
                p.answer(&q, 205, 'a'.repeat(1024), {coap.uint_option(coap.Block2, (n << 4) || 8 || 6)})!
            case 'cbor':
                p.send({kind: .acknowledgement, code: 205, id: q.id, token: q.token, payload: cbor.encode({1, 2, 3})!,
                    options: {coap.uint_option(coap.ContentFormat, coap.Cbor)}})!
            case 'quit':
                p.answer(&q, 202, '', {})!
                return
            else:
                -- Such as a second copy of a request that was answered.
                p.answer(&q, 404, 'none', {})!

fn serve(sock net.UdpSocket) -> str:
    p := Peer{sock: move sock, buf: [2048]byte(0)[..].to_slice()}
    run(&&p) !else |err|:
        return 'failed: %{err} %{p.log}'
    return p.log.join('\n')

fn told(res coap.Response) -> str:
    return '%{res.status} %{str(res.payload)}'

sock := net.udp_bind('127.0.0.1', 0)!
base := 'coap://127.0.0.1:%{sock.port()}'
server := spawn serve(move sock)
cl := coap.connect(base)!
soon := time.millis(20)

t.eq('true', cl.get('/lost', {ack_timeout: time.millis(50), max_retransmit: 2})!.text()!)
t.eq('later', cl.get('/separate')!.text()!)
t.eq(204, cl.get('/copy')!.status)
t.eq('early', cl.get('/early')!.text()!)
t.eq('right', cl.get('/noise')!.text()!)
t.eq(error.Reset, cl.get('/reset').unwrap_error())
t.eq(error.BadResponse, cl.get('/critical').unwrap_error())
t.eq(error.BadResponse, cl.get('/critical_con').unwrap_error())
-- The program knows an option that it sent.
t.eq(205, cl.get('/critical', {options: {opt(9999, '')}})!.status)
odd := cl.get('/elective')!
t.eq(true, odd.ok())
t.eq(true, odd.content_format() == none)
t.eq('x', str(odd.option(9998).?))

-- No answer: the retransmissions end, the time ends, or only an acknowledgement comes.
start := time.monotonic()
t.eq(error.TimedOut, cl.get('/mute', {ack_timeout: soon, max_retransmit: 2}).unwrap_error())
took := time.monotonic() - start
t.eq(true, took >= time.millis(140) and took < time.seconds(10))
t.eq(error.TimedOut, cl.get('/mute', {timeout: time.millis(30)}).unwrap_error())
t.eq(error.TimedOut, cl.get('/mute', {timeout: time.millis(30), confirmable: false}).unwrap_error())
t.eq(error.TimedOut, cl.get('/acked', {timeout: time.millis(60), ack_timeout: soon, max_retransmit: 0}).unwrap_error())
t.eq(error.TimedOut, cl.get('/mute', {timeout: time.seconds(-1)}).unwrap_error())

-- What a request sends.
t.eq('Kind.confirmable 1 11=echo 0', cl.get('/echo')!.text()!)
t.eq('Kind.non_confirmable 3 11=echo 11=a/b 11= 12=< 15=x=1&2 15=y+z 2', cl.request('PUT', '/echo/a%2Fb/?x=1%262&y+z',
    {payload: 'on'.to_bytes(), content_format: coap.Cbor, confirmable: false})!.text()!)
t.eq('Kind.confirmable 4 4=v 11=echo 17= 0', coap.request('DELETE', base + '/echo',
    {accept: coap.TextPlain, options: {opt(coap.ETag, 'v')}})!.text()!)
t.eq(error.InvalidArgument, cl.request('HEAD', '/echo', {}).unwrap_error())
t.eq(error.InvalidArgument, cl.get('/echo', {ack_timeout: time.millis(0)}).unwrap_error())
-- The server answers the first block as if it was all.
t.eq(error.BadResponse, cl.request('PUT', '/echo', {payload: 'x'.repeat(1025).to_bytes()}).unwrap_error())
t.eq(error.InvalidUrl, cl.get('echo').unwrap_error())
t.eq(error.InvalidUrl, coap.connect(base + '/echo').unwrap_error())

-- Blocks.
t.eq('a'.repeat(32) + 'b'.repeat(16) + 'c', cl.get('/blocks')!.text()!)
t.eq(true, cl.get('/blocks')!.option(coap.Block2) == none)
t.eq(error.BadResponse, cl.get('/etag').unwrap_error())
t.eq(error.BadResponse, cl.get('/gap').unwrap_error())
t.eq(error.BadResponse, cl.get('/short').unwrap_error())
t.eq(404, cl.get('/gone')!.status)
t.eq('400 first block ...!end', told(cl.get('/refused')!))
t.eq(error.BadResponse, cl.get('/fat').unwrap_error())
t.eq(error.TooLarge, cl.get('/endless', {max_payload: 5000}).unwrap_error())
one := cl.get('/etag', {options: {coap.uint_option(coap.Block2, 3 << 4)}})!
t.eq('v3', str(one.option(coap.ETag).?))
t.eq(16, one.payload.len())

t.eq_slice([]int{1, 2, 3}, cl.get('/cbor')!.cbor([]int)!)
t.eq(coap.Cbor, cl.get('/cbor')!.content_format().?)
-- A client goes to another thread.
fn in_thread(sink c coap.Client) -> str:
    cl := move c
    res := cl.get('/echo') !else |err|:
        return '%{err}'
    return str(res.payload)
t.eq('Kind.confirmable 1 11=echo 0', (spawn in_thread(coap.connect(base)!)).await())
t.eq(202, coap.request('POST', base + '/quit', {timeout: none})!.status)
t.eq({'Kind.acknowledgement 77 0', 'Kind.acknowledgement 77', 'Kind.reset 78', 'Kind.reset 79', 'Kind.reset 4660',
    'Kind.reset 80'}.join('\n'), server.await())

cl.close()
t.eq(error.InvalidArgument, cl.get('/echo').unwrap_error())

-- IPv6, with a zone that `recv_from` does not write, and a name, which is sent as `UriHost`.
fn ask_echo(host str, url_host str) -> !str:
    sock := net.udp_bind(host, 0) !else return 'no address'
    url := 'coap://%{url_host}:%{sock.port()}/echo'
    server := spawn serve(move sock)
    text := coap.get(url, {timeout: time.seconds(20)})!.text()!
    _ = coap.request('POST', 'coap://%{url_host}:%{url.split(':')[url.split(':').len() - 1].split('/')[0]}/quit', {})!
    t.eq('', server.await())
    return text
for {'[::1]', '[::1%251]', '[0:0::1]'} |url_host|:
    text := ask_echo('::1', url_host)!
    t.eq(true, text == 'Kind.confirmable 1 11=echo 0' or text == 'no address')
text := ask_echo(net.resolve('localhost')![0], 'LocalHost')!
t.eq('Kind.confirmable 1 3=localhost 11=echo 0', text)

-- In a fiber only the fiber waits.
quiet := net.udp_bind('127.0.0.1', 0)!
quiet_url := 'coap://127.0.0.1:%{quiet.port()}'
fn ask(url str, log ^Array[str]) -> void:
    log.*.append('%{coap.get(url, {timeout: time.seconds(1)}).unwrap_error()}')
start = time.monotonic()
log := ^Array[str]{}
scope |s|:
    for 0..3:
        s.start(ask, {quiet_url, log})
t.eq('error.TimedOut error.TimedOut error.TimedOut', log.join(' '))
t.eq(true, time.monotonic() - start < time.millis(2900))

-- Many servers would answer these, each from its own address.
for {'224.0.1.187', '[ff02::fd]', '255.255.255.255', '[::ffff:255.255.255.255]'} |host|:
    t.eq(error.Unsupported, coap.get('coap://%{host}/',
        {timeout: time.millis(300), max_retransmit: 0}).unwrap_error())

--cytest: pass
