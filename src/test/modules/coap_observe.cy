use coap
use net
use t 'test'
use time

-- Observing a resource (RFC 7641) and payloads in blocks (RFC 7959), between the client and the server of the module
-- and against sockets that send messages late, in another order or not at all.

type State:
    n    int = 0
    gone bool = false
    runs int = 0
    last str = ''
    -- The handlers of `/slow` that run, and the most that ran at a time.
    running int = 0
    most    int = 0

fn handler(s ^State) -> coap.Handler:
    return fn(req &coap.Request) -> !coap.Response:
        s.runs += 1
        switch req.path:
            case '/n':
                if s.gone:
                    return coap.Response{status: 404}
                return coap.text('%{s.n}')
            case '/big': return coap.text('%{s.n % 10}'.repeat(3000))
            case '/short': return coap.Response{options: {{number: coap.MaxAge}}, payload: '%{s.n}'.to_bytes()}
            case '/slow':
                s.running += 1
                s.most = if (s.running > s.most) s.running else s.most
                time.sleep(time.millis(10))
                s.running -= 1
                return coap.text('%{s.n}')
            case '/put':
                s.last = '%{req.method} %{req.payload.len()} %{req.option(coap.Block1) != none} %{req.query}'
                return coap.Response{status: 204, payload: req.payload[req.payload.len() - 1..].clone()}
            case '/echo': return coap.Response{payload: req.payload}
            else: return coap.text('fixed')

fn serve_all(sock net.UdpSocket, s ^State, opts coap.ServeOptions) -> !void:
    coap.serve(move sock, handler(s), opts)!

type Test = fn(str, ^State, coap.Notifier) -> !void

fn run_test(test Test, url str, s ^State, news coap.Notifier, stop FutureResolver[void], failed ^Array[str]):
    test(url, s, news) !else |err|:
        failed.*.append('%{err}')
    stop.complete()

-- Runs `test` beside a server, and stops the server.
fn with_server(test Test, opts coap.ServeOptions) -> !void:
    sock := net.udp_bind('127.0.0.1', 0)!
    url := 'coap://127.0.0.1:%{sock.port()}'
    s := ^State{}
    news := coap.Notifier.new({'/n', '/big', '/short', '/slow', '/rooms/*'})
    stop := FutureResolver.new(void)
    failed := ^Array[str]{}
    opts.notifier = news
    opts.stop = stop.future()
    opts.links = {{path: '/n', ct: 0}, {path: '/put'}, {path: '/rooms/1'}}
    scope |g|:
        g.start(serve_all, {move sock, s, opts})
        g.start(run_test, {test, url, s, news, stop, failed})
    t.eq('', failed.*.join(''))

fn test_observe(url str, s ^State, news coap.Notifier) -> !void:
    obs := coap.observe(url + '/n')!
    t.eq('0', obs.next()!.?.text()!)
    for 1..4 |i|:
        s.n = i
        news.changed('/n')
        t.eq('%{i}', obs.next()!.?.text()!)
    -- Changes at once are one notification with the last state.
    runs := s.runs
    for 0..100:
        s.n += 1
        news.changed('/n')
    t.eq('103', obs.next()!.?.text()!)
    t.eq(runs + 1, s.runs)
    -- Two observers, and a change of another resource.
    other := coap.observe(url + '/n')!
    t.eq('103', other.next()!.?.text()!)
    news.changed('/rooms/7')
    s.n = 200
    news.changed('/n')
    t.eq('200', obs.next()!.?.text()!)
    t.eq('200', other.next()!.?.text()!)
    -- The server forgets one that is closed.
    other.close()
    other.close()
    time.sleep(time.millis(100))
    runs = s.runs
    s.n = 201
    news.changed('/n')
    t.eq('201', obs.next()!.?.text()!)
    t.eq(runs + 1, s.runs)
    -- An error is the last state.
    s.gone = true
    news.changed('/n')
    t.eq(404, obs.next()!.?.status)
    t.eq(true, obs.next()! == none)
    t.eq(true, obs.next()! == none)
    runs = s.runs
    news.changed('/n')
    time.sleep(time.millis(50))
    t.eq(runs, s.runs)

fn test_blocks(url str, s ^State, news coap.Notifier) -> !void:
    -- A state that is larger than one message.
    obs := coap.observe(url + '/big')!
    t.eq('0'.repeat(3000), obs.next()!.?.text()!)
    s.n = 1
    news.changed('/big')
    t.eq('1'.repeat(3000), obs.next()!.?.text()!)
    -- Changes while the blocks are read do not mix two states.
    for 2..30 |i|:
        s.n = i
        news.changed('/big')
        text := obs.next()!.?.text()!
        t.eq(text[0..1].repeat(3000), text)
    -- A resource that cannot be observed has one state.
    fixed := coap.observe(url + '/fixed')!
    t.eq('fixed', fixed.next()!.?.text()!)
    t.eq(true, fixed.next()! == none)
    none_there := coap.observe(url + '/n?x')!
    t.eq('29', none_there.next()!.?.text()!)
    t.eq('</n>;ct=0;obs,</put>,</rooms/1>;obs', coap.get(url + '/.well-known/core')!.text()!)
    for {coap.Options{payload: {1}}, coap.Options{options: {{number: coap.Observe}}}} |opts|:
        t.eq(error.InvalidArgument, coap.observe(url + '/n', opts).unwrap_error())

    -- Payloads in blocks.
    for {0, 1, 1023, 1024, 1025, 2048, 5000, 100000} |n|:
        body := 'x'.repeat(n) + 'y'
        res := coap.request('PUT', url + '/put?a=1', {payload: body.to_bytes()})!
        t.eq('204 y', '%{res.status} %{res.text()!}')
        t.eq("PUT %{n + 1} false {'a=1'}", s.last)
    body := '0123456789'.repeat(400)
    t.eq(500, coap.request('POST', url + '/echo', {payload: body.to_bytes()})!.status)
    t.eq(body[0..900], coap.request('POST', url + '/echo', {payload: body[0..900].to_bytes()})!.text()!)
    t.eq('y', coap.request('PUT', url + '/put', {payload: ('x'.repeat(3000) + 'y').to_bytes(),
        confirmable: false})!.text()!)
    -- The program can send the blocks itself.
    cl := coap.connect(url)!
    first := coap.uint_option(coap.Block1, 8)
    t.eq(231, cl.request('PUT', '/put', {payload: []byte(16, 1), options: {first}})!.status)
    res := cl.request('PUT', '/put', {payload: {7}, options: {coap.uint_option(coap.Block1, 16)}})!
    t.eq(204, res.status)
    t.eq('PUT 17 false {}', s.last)
    t.eq(16, coap.uint_value(res.option(coap.Block1).?).?)
    -- One that does not follow the last, one that is not full, and a size that does not exist.
    t.eq(408, cl.request('PUT', '/put', {payload: {7}, options: {coap.uint_option(coap.Block1, 16)}})!.status)
    t.eq(231, cl.request('PUT', '/put', {payload: []byte(16, 1), options: {first}})!.status)
    t.eq(408, cl.request('PUT', '/put', {payload: {7}, options: {coap.uint_option(coap.Block1, 32)}})!.status)
    t.eq(400, cl.request('PUT', '/put', {payload: {7}, options: {first}})!.status)
    t.eq(400, cl.request('PUT', '/put', {payload: {7}, options: {coap.uint_option(coap.Block1, 7)}})!.status)

fn test_limit(url str, s ^State, news coap.Notifier) -> !void:
    t.eq(204, coap.request('PUT', url + '/put', {payload: []byte(3000, 1)})!.status)
    s.last = ''
    res := coap.request('PUT', url + '/put', {payload: []byte(3001, 1)})!
    t.eq(413, res.status)
    t.eq(3000, coap.uint_value(res.option(coap.Size1).?).?)
    t.eq('', s.last)

-- The client asks again when the state is too old.
fn test_age(url str, s ^State, news coap.Notifier) -> !void:
    obs := coap.observe(url + '/short', {ack_timeout: time.millis(20)})!
    t.eq('0', obs.next()!.?.text()!)
    s.n = 5
    t.eq('5', obs.next()!.?.text()!)
    news.changed('/short')
    t.eq('5', obs.next()!.?.text()!)

-- The handlers of notifications count as those of requests, and wait for their turn.
fn test_places(url str, s ^State, news coap.Notifier) -> !void:
    var all []^coap.Observation = {}
    for 0..12:
        all.append(^(coap.observe(url + '/slow')!))
    for all |obs|:
        t.eq('0', obs.*.next()!.?.text()!)
    s.most = 0
    s.n = 1
    news.changed('/slow')
    for all |obs|:
        t.eq('1', obs.*.next()!.?.text()!)
    t.eq(3, s.most)

-- One address has 256 observations and 16 payloads in blocks.
fn test_share(url str, s ^State, news coap.Notifier) -> !void:
    raw := Raw()!
    raw.port = int.parse(url.split(':')[2])!
    for 0..257 |i|:
        raw.send({code: 1, id: i, token: {byte(i >> 8), byte(i && 255)}, options: {{number: coap.Observe},
            {number: coap.UriPath, value: 'n'.to_bytes()}}})!
        m := raw.recv()!
        t.eq(i < 256, number(&m) >= 0)
    for 0..17 |i|:
        raw.send({code: 3, id: 1000 + i, options: {{number: coap.UriPath, value: 'put'.to_bytes()},
            {number: coap.UriQuery, value: '%{i}'.to_bytes()}, coap.uint_option(coap.Block1, 8)},
            payload: []byte(16, 1)})!
        t.eq(if (i < 16) 231 else 503, raw.recv()!.code)

-- Many registrations with one token leave one notification, and a notifier has one server.
fn test_again(url str, s ^State, news coap.Notifier) -> !void:
    raw := Raw()!
    raw.port = int.parse(url.split(':')[2])!
    for 0..20 |i|:
        raw.send({code: 1, id: i, token: {1}, options: {{number: coap.Observe},
            {number: coap.UriPath, value: 'n'.to_bytes()}}})!
        while raw.recv()!.kind != .acknowledgement:
            pass
        news.changed('/n')
        t.eq(coap.Kind.confirmable, raw.recv()!.kind)
    raw.send({code: 1, id: 100, token: {1}, options: {coap.uint_option(coap.Observe, 1),
        {number: coap.UriPath, value: 'n'.to_bytes()}}})!
    while raw.recv()!.kind != .acknowledgement:
        pass
    sock := net.udp_bind('127.0.0.1', 0)!
    t.eq(error.InvalidArgument, coap.serve(move sock, handler(s), {notifier: news}).unwrap_error())

with_server(test_observe, {})!
with_server(test_places, {max_requests: 4, ack_delay: time.seconds(20)})!
with_server(test_share, {})!
start := time.monotonic()
with_server(test_again, {ack_timeout: time.seconds(20), shutdown_timeout: time.seconds(20)})!
t.eq(true, time.monotonic() - start < time.seconds(15))
with_server(test_blocks, {})!
with_server(test_limit, {max_payload: 3000})!
with_server(test_age, {})!

-- A client that is not `Observation`.
type Raw:
    with NoCopy
    sock net.UdpSocket
    buf  []byte
    port int = 0

fn Raw::@init() -> !Raw:
    sock := net.udp_bind('127.0.0.1', 0)!
    sock.set_timeout(time.seconds(20))!
    return Raw{sock: move sock, buf: [2048]byte(0)[..].to_slice()}

fn (&&Raw) send(m coap.Message) -> !void:
    self.sock.send_to(m.encode()!, '127.0.0.1', self.port)!

fn (&&Raw) recv() -> !coap.Message:
    d := self.sock.recv_from(self.buf[..])!
    self.port = d.port
    return coap.decode(self.buf[..d.size])

fn number(m &coap.Message) -> int:
    return coap.uint_value(m.option(coap.Observe) ?else return -1) ?else -1

-- A client that rejects a notification, and one that acknowledges none, get no more.
fn test_reject(url str, s ^State, news coap.Notifier) -> !void:
    raw := Raw()!
    raw.port = int.parse(url.split(':')[2])!
    ask := coap.Message{code: 1, id: 1, token: {1}, options: {{number: coap.Observe},
        {number: coap.UriPath, value: 'n'.to_bytes()}}}
    raw.send(ask)!
    first := raw.recv()!
    t.eq(true, number(&first) >= 0)
    news.changed('/n')
    next := raw.recv()!
    t.eq(coap.Kind.confirmable, next.kind)
    t.eq([]byte{1}, next.token)
    t.eq(number(&first) + 1, number(&next))
    runs := s.runs
    raw.send({kind: .reset, id: next.id})!
    time.sleep(time.millis(100))
    news.changed('/n')
    time.sleep(time.millis(50))
    t.eq(runs, s.runs)
    ask.id = 2
    raw.send(ask)!
    while raw.recv()!.kind != .acknowledgement:
        pass
    news.changed('/n')
    time.sleep(time.millis(300))
    runs = s.runs
    news.changed('/n')
    time.sleep(time.millis(50))
    t.eq(runs, s.runs)
with_server(test_reject, {ack_timeout: time.millis(20), max_retransmit: 1})!

-- A client that rejects the first answer, which asks for no acknowledgement, is forgotten too (RFC 7641, 3.6).
fn test_reject_first(url str, s ^State, news coap.Notifier) -> !void:
    raw := Raw()!
    raw.port = int.parse(url.split(':')[2])!
    ask := coap.Message{kind: .non_confirmable, code: 1, id: 1, token: {1}, options: {{number: coap.Observe},
        {number: coap.UriPath, value: 'n'.to_bytes()}}}
    raw.send(ask)!
    first := raw.recv()!
    t.eq(coap.Kind.non_confirmable, first.kind)
    t.eq(true, number(&first) >= 0)
    -- A reset of another message changes nothing.
    raw.send({kind: .reset, id: (first.id + 1) && 65535})!
    time.sleep(time.millis(50))
    news.changed('/n')
    next := raw.recv()!
    raw.send({kind: .acknowledgement, id: next.id})!
    ask.id = 2
    ask.token = {2}
    raw.send(ask)!
    second := raw.recv()!
    raw.send({kind: .reset, id: second.id})!
    time.sleep(time.millis(50))
    runs := s.runs
    news.changed('/n')
    last := raw.recv()!
    t.eq([]byte{1}, last.token)
    raw.send({kind: .acknowledgement, id: last.id})!
    time.sleep(time.millis(50))
    t.eq(runs + 1, s.runs)
with_server(test_reject_first, {})!

-- The first state is the one when `observe` was called, also when a later one is there already. That `next` asks again
-- after a pause of 30 seconds takes too long for a test: `docs/study/repro/coap_first_next_pause.cy`.
fn test_first(url str, s ^State, news coap.Notifier) -> !void:
    obs := coap.observe(url + '/n')!
    s.n = 1
    news.changed('/n')
    time.sleep(time.millis(50))
    t.eq('0', obs.next()!.?.text()!)
    t.eq('1', obs.next()!.?.text()!)
with_server(test_first, {})!

-- A server that sends notifications out of order.
fn odd_server(raw Raw) -> !void:
    ask := raw.recv()!
    t.eq(0, number(&ask))
    fn_state := fn(kind coap.Kind, id int, no int, text str) -> coap.Message:
        return {kind: kind, code: 205, id: id, token: ask.token, options: {coap.uint_option(coap.Observe, no)},
            payload: text.to_bytes()}
    raw.send(fn_state(.acknowledgement, ask.id, 0xfffffe, 'a'))!
    raw.send(fn_state(.confirmable, 1, 1, 'c'))!
    t.eq(coap.Kind.acknowledgement, raw.recv()!.kind)
    -- Older than the last one, and a copy of it. Both are acknowledged and dropped.
    raw.send(fn_state(.confirmable, 2, 0xffffff, 'b'))!
    t.eq(2, raw.recv()!.id)
    raw.send(fn_state(.confirmable, 1, 1, 'c'))!
    t.eq(1, raw.recv()!.id)
    -- Another token is rejected.
    raw.send({code: 205, id: 3, token: {9}})!
    t.eq(coap.Kind.reset, raw.recv()!.kind)
    raw.send(fn_state(.non_confirmable, 4, 2, 'd'))!
    bye := raw.recv()!
    t.eq(1, number(&bye))
    t.eq(ask.token, bye.token)

-- A server that wants blocks of 64 bytes: first it takes one of 1024, and then it takes none.
fn small_blocks(raw Raw) -> !void:
    var got []byte = {}
    refuse := true
    while:
        m := raw.recv()!
        block := coap.uint_value(m.option(coap.Block1).?).?
        size := 16 << (block && 7)
        if (block >> 4) * size != got.len():
            raw.send({kind: .acknowledgement, code: 408, id: m.id, token: m.token})!
            return
        if got.len() == 0 and refuse:
            refuse = false
            raw.send({kind: .acknowledgement, code: 413, id: m.id, token: m.token,
                options: {coap.uint_option(coap.Block1, 8 || 5)}})!
            continue
        got.append(m.payload)
        code := if (block && 8 != 0) 231 else 204
        raw.send({kind: .acknowledgement, code: code, id: m.id, token: m.token,
            options: {coap.uint_option(coap.Block1, (block && ~7) || 2)}, payload: '%{got.len()}'.to_bytes()})!
        if code == 204:
            return

fn odd_client(port int) -> !void:
    obs := coap.observe('coap://127.0.0.1:%{port}/')!
    t.eq('a', obs.next()!.?.text()!)
    -- A state in between can be left out, but an older one never comes.
    text := obs.next()!.?.text()!
    if text == 'c':
        text = obs.next()!.?.text()!
    t.eq('d', text)

fn small_client(port int) -> !void:
    t.eq('3000', coap.request('PUT', 'coap://127.0.0.1:%{port}/', {payload: []byte(3000, 1)})!.text()!)

fn pair(server fn(Raw) -> !void, client fn(int) -> !void) -> !void:
    raw := Raw()!
    port := raw.sock.port()
    scope |g|:
        g.start(server, {move raw})
        g.start(client, {port})
pair(odd_server, odd_client)!
pair(small_blocks, small_client)!

-- A server that is gone.
t.eq(error.TimedOut, coap.observe('coap://127.0.0.1:9/', {timeout: time.millis(50)}).unwrap_error())

--cytest: pass
