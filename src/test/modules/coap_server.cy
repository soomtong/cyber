use coap
use meta
use net
use t 'test'
use time

-- `coap.serve` against the client of the module, and against a socket that repeats, drops and garbles messages.

type State:
    -- How often each path ran.
    runs Map[str, int] = {}
    seen str = ''

fn count(s ^State, path str) -> int:
    n := (s.runs.get(path) ?else 0) + 1
    s.runs[path] = n
    return n

fn handle(s ^State, req &coap.Request) -> !coap.Response:
    n := count(s, req.path)
    switch req.path:
        case '/count': return coap.text('%{n}')
        case '/slow':
            time.sleep(time.millis(150))
            return coap.text('slow %{n}')
        case '/hold':
            time.sleep(time.millis(500))
            return coap.text('hold %{n}')
        case '/see':
            s.seen = '%{req.method} %{req.query} %{req.param('a') ?else '-'} %{req.text()!} %{req.content_format()}'
            return coap.Response{status: 204}
        case '/a%2Fb/%25/': return coap.text('parts')
        case '/': return coap.text('root')
        case '/big': return coap.text('0123456789'.repeat(250))
        case '/exact': return coap.text('x'.repeat(1024))
        case '/moving': return coap.text('%{n}'.repeat(2000))
        case '/cbor': return coap.cbor({n, 2})!
        case '/fail': return error.Oops
        case '/status': return coap.Response{status: 99}
        case '/option': return coap.Response{options: {{number: 70000}}}
        case '/match': return coap.text(str(req.option(coap.IfMatch) ?else {}))
        else: return coap.Response{status: 404}

-- A client that sees each message.
type Raw:
    with NoCopy
    sock net.UdpSocket
    port int
    buf  []byte

fn Raw::@init(port int) -> !Raw:
    sock := net.udp_bind('127.0.0.1', 0)!
    sock.set_timeout(time.seconds(20))!
    return Raw{sock: move sock, port: port, buf: [2048]byte(0)[..].to_slice()}

fn (&&Raw) send(m coap.Message) -> !void:
    self.sock.send_to(m.encode()!, '127.0.0.1', self.port)!

fn (&&Raw) recv() -> !coap.Message:
    d := self.sock.recv_from(self.buf[..])!
    return coap.decode(self.buf[..d.size])

fn (&&Raw) told() -> !str:
    m := self.recv()!
    return '%{m.kind} %{m.code} %{m.id} %{m.token} %{str(m.payload)}'

-- Whether nothing comes for a while.
fn (&&Raw) quiet(d time.Duration) -> !bool:
    self.sock.set_timeout(d)!
    text := self.told() !else 'nothing'
    self.sock.set_timeout(time.seconds(20))!
    return text == 'nothing'

-- The next message of the kind. A slow computer can get others before it.
fn (&&Raw) next(kind coap.Kind) -> !coap.Message:
    while:
        m := self.recv()!
        if m.kind == kind:
            return m

-- Skips what the server sent before it read all messages up to now.
fn (&&Raw) skip() -> !void:
    self.send({id: 999})!
    while self.next(.reset)!.id != 999:
        pass

fn ask(id int, path str) -> coap.Message:
    return {code: 1, id: id, token: {'t'}, options: {{number: coap.UriPath, value: path.to_bytes()}}}

-- Runs `test` beside a server, and stops the server.
fn with_server(opts coap.ServeOptions, state ^State, test fn(int, ^State) -> !void) -> !void:
    with_socket(net.udp_bind('127.0.0.1', 0)!, opts, state, test)!

fn with_socket(sock net.UdpSocket, opts coap.ServeOptions, state ^State, test fn(int, ^State) -> !void) -> !void:
    port := sock.port()
    stop := FutureResolver.new(void)
    opts.stop = stop.future()
    failed := ^Array[str]{}
    scope |s|:
        s.start(run_server, {move sock, state, opts})
        s.start(run_test, {test, port, state, stop, failed})
    t.eq('', failed.*.join(''))

fn run_server(sock net.UdpSocket, state ^State, opts coap.ServeOptions) -> !void:
    coap.serve(move sock, |req| handle(state, req), opts)!

fn run_test(test fn(int, ^State) -> !void, port int, state ^State, stop FutureResolver[void], failed ^Array[str]):
    test(port, state) !else |err|:
        failed.*.append('%{err}')
    stop.complete()

fn test_client(port int, s ^State) -> !void:
    cl := coap.connect('coap://127.0.0.1:%{port}')!
    t.eq('1', cl.get('/count')!.text()!)
    t.eq('2', cl.get('/count', {confirmable: false})!.text()!)
    t.eq('root', cl.get('')!.text()!)
    t.eq('parts', cl.get('/a%2Fb/%25/')!.text()!)
    t.eq(204, cl.request('PUT', '/see?a=1&b', {payload: 'on'.to_bytes(), content_format: 50})!.status)
    t.eq("PUT {'a=1', 'b'} 1 on 50", s.seen)
    t.eq(404, cl.get('/none')!.status)
    t.eq(500, cl.get('/fail')!.status)
    t.eq(500, cl.get('/status')!.status)
    t.eq(500, cl.get('/option')!.status)
    t.eq_slice([]int{1, 2}, cl.get('/cbor')!.cbor([]int)!)
    -- What the client accepts.
    t.eq(205, cl.get('/cbor', {accept: coap.Cbor})!.status)
    t.eq(406, cl.get('/cbor', {accept: coap.Json})!.status)
    t.eq(205, cl.request('PUT', '/cbor', {accept: coap.Json})!.status)
    t.eq(402, cl.get('/cbor', {options: {{number: coap.Accept, value: {0, 0, 60}}}})!.status)
    t.eq(404, cl.get('/none', {accept: coap.Json})!.status)
    -- Options that must be understood.
    t.eq(402, cl.get('/count', {options: {{number: 9999}}})!.status)
    t.eq(205, cl.get('/count', {options: {{number: 9998}}})!.status)
    t.eq(402, cl.get('/count', {options: {{number: coap.IfNoneMatch}}})!.status)
    t.eq(402, cl.get('/count', {options: {{number: coap.Accept}, {number: coap.Accept}}})!.status)
    t.eq(505, cl.get('/count', {options: {{number: coap.ProxyUri, value: 'coap://x'.to_bytes()}}})!.status)
    t.eq('tag', cl.get('/match', {options: {{number: coap.IfMatch, value: 'tag'.to_bytes()}}})!.text()!)
    -- Blocks.
    t.eq('0123456789'.repeat(250), cl.get('/big')!.text()!)
    t.eq(3, s.runs['/big'])
    t.eq(1024, cl.get('/exact')!.payload.len())
    t.eq(1, s.runs['/exact'])
    t.eq(error.BadResponse, cl.get('/moving').unwrap_error())
    third := cl.get('/big', {options: {coap.uint_option(coap.Block2, (2 << 4) || 2)}})!
    t.eq('8901234567890123456789012345678901234567890123456789012345678901', third.text()!)
    t.eq((2 << 4) || 8 || 2, coap.uint_value(third.option(coap.Block2).?).?)
    t.eq(400, cl.get('/big', {options: {coap.uint_option(coap.Block2, (99 << 4) || 6)}})!.status)
    t.eq(400, cl.get('/big', {options: {coap.uint_option(coap.Block2, 7)}})!.status)
    t.eq(500, cl.request('POST', '/big', {})!.status)
    -- A payload that fits is sent whole after a method that cannot run again.
    t.eq(1024, cl.request('POST', '/exact', {options: {coap.uint_option(coap.Block2, 0)}})!.payload.len())
    -- The list of the resources.
    core := cl.get('/.well-known/core')!
    t.eq('</temp>;rt="temperature c";if="sensor";title="a \\"b\\"";ct=60,</led>', core.text()!)
    t.eq(coap.LinkFormat, core.content_format().?)
    t.eq('</temp>;rt="temperature c";if="sensor";title="a \\"b\\"";ct=60',
        cl.get('/.well-known/core?rt=c&if=sens*')!.text()!)
    t.eq('</led>', cl.get('/.well-known/core?href=/l*')!.text()!)
    t.eq('', cl.get('/.well-known/core?rt=temp')!.text()!)
    t.eq(400, cl.get('/.well-known/core?' + 'a=1&'.repeat(9))!.status)
    t.eq(405, cl.request('POST', '/.well-known/core', {})!.status)
    -- Many at a time.
    texts := ^Array[str]{}
    scope |g|:
        for 0..50:
            g.start(get_slow, {port, texts})
    t.eq(50, texts.*.len())
    t.eq(50, s.runs['/slow'])

fn get_slow(port int, texts ^Array[str]) -> !void:
    texts.*.append(coap.get('coap://127.0.0.1:%{port}/slow')!.text()!)

fn test_raw(port int, s ^State) -> !void:
    raw := Raw(port)!
    -- A copy gets the first answer, and the handler runs once.
    raw.send(ask(1, 'count'))!
    t.eq('Kind.acknowledgement 205 1 {t} 1', raw.told()!)
    raw.send(ask(1, 'count'))!
    t.eq('Kind.acknowledgement 205 1 {t} 1', raw.told()!)
    raw.send(ask(2, 'count'))!
    t.eq('Kind.acknowledgement 205 2 {t} 2', raw.told()!)
    -- Another client can use the same ID.
    other := Raw(port)!
    other.send(ask(1, 'count'))!
    t.eq('Kind.acknowledgement 205 1 {t} 3', other.told()!)
    -- A message that asks for no acknowledgement gets a message of that kind, and its copy gets nothing.
    m := ask(3, 'count')
    m.kind = .non_confirmable
    raw.send(m)!
    raw.send(m)!
    non := raw.recv()!
    t.eq(coap.Kind.non_confirmable, non.kind)
    t.eq('4', str(non.payload))
    -- The handler takes longer than `ack_delay`: the answer comes on its own, until it is acknowledged.
    raw.send(ask(4, 'slow'))!
    raw.send(ask(4, 'slow'))!
    t.eq('Kind.acknowledgement 0 4 {} ', raw.told()!)
    raw.send(ask(4, 'slow'))!
    late := raw.next(.confirmable)!
    t.eq('Kind.confirmable 205 slow 1', '%{late.kind} %{late.code} %{str(late.payload)}')
    again := raw.next(.confirmable)!
    t.eq(late.id, again.id)
    raw.send({kind: .acknowledgement, id: late.id})!
    raw.skip()!
    t.eq(true, raw.quiet(time.millis(300))!)
    raw.send(ask(4, 'slow'))!
    t.eq('Kind.acknowledgement 0 4 {} ', raw.told()!)
    t.eq(1, s.runs['/slow'])
    -- A reset ends it too.
    raw.send(ask(5, 'slow'))!
    t.eq('Kind.acknowledgement 0 5 {} ', raw.told()!)
    late = raw.next(.confirmable)!
    raw.send({kind: .reset, id: late.id})!
    raw.skip()!
    t.eq(true, raw.quiet(time.millis(300))!)
    -- A ping, a response that nobody asked for, and a message that cannot be read.
    raw.send({id: 6})!
    t.eq('Kind.reset 0 6 {} ', raw.told()!)
    raw.send({code: 205, id: 7})!
    t.eq('Kind.reset 0 7 {} ', raw.told()!)
    raw.sock.send_to([]byte{0x40, 1, 0, 8, 0xff}, '127.0.0.1', port)!
    t.eq('Kind.reset 0 8 {} ', raw.told()!)
    raw.sock.send_to([]byte{0x50, 1, 0, 8, 0xff}, '127.0.0.1', port)!
    raw.sock.send_to('', '127.0.0.1', port)!
    raw.send({kind: .acknowledgement, id: 9})!
    -- An option that must be understood, in a request that asks for no acknowledgement.
    raw.send({kind: .non_confirmable, code: 1, id: 12, options: {{number: 9999}}})!
    t.eq('Kind.reset 0 12 {} ', raw.told()!)
    -- At most 256 options, so that one datagram does not keep the server busy.
    many := coap.Message{code: 1, id: 13, options: []coap.Option(256, {number: coap.UriPath})}
    raw.send(many)!
    t.eq('Kind.acknowledgement 404 13 {} ', raw.told()!)
    many.options.append({number: coap.UriPath})
    many.id = 14
    raw.send(many)!
    t.eq('Kind.reset 0 14 {} ', raw.told()!)
    many.kind = .non_confirmable
    many.id = 15
    raw.send(many)!
    -- An unknown method, and a path that is not text.
    raw.send({code: 9, id: 10})!
    t.eq('Kind.acknowledgement 405 10 {} ', raw.told()!)
    raw.send({code: 1, id: 11, options: {{number: coap.UriPath, value: {0xff}}}})!
    t.eq('Kind.acknowledgement 400 11 {} ', raw.told()!)

fn test_full(port int, s ^State) -> !void:
    -- One handler at a time, and two requests to remember.
    raw := Raw(port)!
    raw.send(ask(1, 'hold'))!
    raw.send(ask(2, 'count'))!
    t.eq('Kind.acknowledgement 503 2 {t} ', raw.told()!)
    t.eq('Kind.acknowledgement 205 1 {t} hold 1', raw.told()!)
    -- The refused request was not remembered.
    for 2..4 |id|:
        raw.send(ask(id, 'count'))!
        t.eq('Kind.acknowledgement 205 %{id} {t} %{id - 1}', raw.told()!)
    -- The first one was forgotten.
    raw.send(ask(1, 'count'))!
    t.eq('Kind.acknowledgement 205 1 {t} 3', raw.told()!)

fn test_unacknowledged(port int, s ^State) -> !void:
    -- A client that acknowledges nothing does not keep the only place of a handler.
    raw := Raw(port)!
    raw.send(ask(1, 'slow'))!
    late := raw.next(.confirmable)!
    other := Raw(port)!
    other.send(ask(1, 'count'))!
    t.eq(205, other.recv()!.code)
    raw.send({kind: .acknowledgement, id: late.id})!

fn test_running_copy(port int, s ^State) -> !void:
    -- A request whose handler runs is not forgotten.
    raw := Raw(port)!
    raw.send(ask(1, 'hold'))!
    raw.send(ask(2, 'count'))!
    raw.send(ask(3, 'count'))!
    raw.send(ask(1, 'hold'))!
    for {'2 {t} 1', '3 {t} 2', '1 {t} hold 1'} |want|:
        t.eq('Kind.acknowledgement 205 %{want}', raw.told()!)
    t.eq(1, s.runs['/hold'])

state := ^State{}
with_server({ack_delay: time.millis(50), ack_timeout: time.millis(100), critical: {coap.IfMatch}, links: {
    {path: '/temp', rt: 'temperature c', iface: 'sensor', title: 'a "b"', ct: coap.Cbor},
    {path: '/led'},
}}, state, test_client)!
state = ^State{}
with_server({ack_delay: time.millis(50), ack_timeout: time.millis(50)}, state, test_raw)!
state = ^State{}
with_server({max_requests: 1, max_remembered: 2, ack_delay: time.seconds(20)}, state, test_full)!
state = ^State{}
with_server({max_requests: 1, ack_delay: time.millis(20)}, state, test_unacknowledged)!
state = ^State{}
with_server({max_requests: 2, max_remembered: 1, ack_delay: time.seconds(20)}, state, test_running_copy)!

-- The server answers what it began before it returns.
fn test_stop(port int, s ^State) -> !void:
    raw := Raw(port)!
    raw.send(ask(1, 'slow'))!
    while s.runs.get('/slow') == none:
        time.sleep(time.millis(5))
state = ^State{}
start := time.monotonic()
with_server({}, state, test_stop)!
t.eq(true, time.monotonic() - start >= time.millis(140))
start = time.monotonic()
with_server({shutdown_timeout: time.millis(0)}, state, test_stop)!
t.eq(true, time.monotonic() - start < time.seconds(5))

-- A request to a multicast group, over the loopback interface: only a good answer with a payload comes back.
const Lo = switch meta.system():
    case .macos => 'lo0'
    case .linux => 'lo'
    else => '1'
fn test_multicast(port int, s ^State) -> !void:
    raw := Raw(port)!
    raw.sock.set_multicast({iface: Lo, hops: 0})!
    for {'fail', 'none', 'see', 'count'} |i, path|:
        m := ask(i, path)
        raw.sock.send_to(m.encode()!, '224.0.1.187', port)!
        m.kind = .non_confirmable
        m.id = i + 10
        raw.sock.send_to(m.encode()!, '224.0.1.187', port)!
    answer := raw.recv()!
    t.eq('Kind.non_confirmable 205 1', '%{answer.kind} %{answer.code} %{str(answer.payload)}')
    t.eq(true, raw.quiet(time.millis(300))!)
    t.eq(1, s.runs['/none'])
group_sock := net.udp_bind('0.0.0.0', 0)!
group_sock.join_group('224.0.1.187', Lo)!
state = ^State{}
with_socket(move group_sock, {leisure: time.millis(50)}, state, test_multicast)!

-- A server whose fiber is cancelled closes its socket.
cancelled := net.udp_bind('127.0.0.1', 0)!
port := cancelled.port()
scope |s|:
    s.start(run_server, {move cancelled, state, {}})
    time.sleep(time.millis(30))
    s.abort()
net.udp_bind('127.0.0.1', port)!.close()

for {
    coap.ServeOptions{max_requests: 0},
    coap.ServeOptions{max_remembered: 0},
    coap.ServeOptions{ack_delay: time.millis(0)},
    coap.ServeOptions{ack_timeout: time.millis(0)},
    coap.ServeOptions{leisure: time.millis(-1)},
} |opts|:
    sock := net.udp_bind('127.0.0.1', 0)!
    t.eq(error.InvalidArgument, coap.serve(move sock, |req| coap.text(''), opts).unwrap_error())

--cytest: pass
