use t 'test'
use http_server
use net
use time

-- `http_server.serve` over loopback. The client of each test runs on a thread, and the server stops when it is done.

type Info:
    path  str
    query str
    n     int

type Client = fn(int) -> !void

fn handler(hits ^int) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        hits.* += 1
        switch req.path:
            case '/err': return error.Boom
            case '/echo': return http_server.text(req.text()!)
            case '/go': return http_server.redirect('/x', 303)
            case '/head': return http_server.text(req.header('X-Many') ?else 'none')
            case '/two':
                res := http_server.text('x')
                res.headers['content-type'] = 'a/b'
                return res
            case '/205': return http_server.Response{status: 205, body: 'abc'.to_bytes()}
            case '/host': return http_server.text(req.header('host') ?else '')
            case '/remote': return http_server.text('%{req.remote.host} %{req.remote.port > 0}')
            case '/slow':
                time.sleep(time.millis(80))
                return http_server.text('slow')
            case '/empty': return http_server.Response{status: 204}
            case '/inject':
                res := http_server.text('x')
                res.headers['X-A'] = 'a\r\nSet-Cookie: b'
                return res
            else: return http_server.json(Info{path: req.path, query: req.query, n: hits.*})

fn run_client(client Client, port int):
    client(port) !else |err|:
        panic('client: %{err}')

-- Runs `client` against a server. A panic of the client, such as a failed `t.eq`, comes out of `serve`.
fn with_server(client Client, opts http_server.Options) -> !void:
    l := net.listen('127.0.0.1', 0)!
    opts.stop = spawn run_client(client, l.port())
    http_server.serve(move l, handler(^int(0)), move opts)!

fn connect(port int) -> !net.Conn:
    conn := net.connect('127.0.0.1', port)!
    conn.set_timeout(time.seconds(10))!
    return conn

-- Sends `data` and reads until the server closes. A reset at the end counts as the end.
fn send(port int, data str) -> !str:
    conn := connect(port)!
    conn.write(data)!
    return rest(&conn)

fn rest(conn &net.Conn) -> str:
    var res []byte = {}
    buf := []byte(4096, 0)
    while:
        n := conn.read(buf.span()) !else 0
        if n == 0:
            return str(res)
        res += buf[0..n]

-- The status codes in what came back.
fn codes(text str) -> str:
    var res []str = {}
    for text.split('HTTP/1.1 ')[1..] |part|:
        res << part[0..3]
    return res.join(' ')

fn body(text str) -> str:
    at := text.last_index('\r\n\r\n') ?else return ''
    return text[at + 4..]

fn get(path str, more str) -> str:
    return 'GET ' + path + ' HTTP/1.1\r\nHost: x\r\n' + more + '\r\n'

fn close(path str) -> str:
    return get(path, 'Connection: close\r\n')

fn answers(port int) -> !void:
    res := send(port, close('/a%20b?q=1&r'))!
    t.eq(true, res.starts_with('HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nDate: '))
    t.eq(true, res.contains(' GMT\r\nContent-Length: 39\r\nConnection: close\r\n\r\n'))
    t.eq('{"path":"/a%20b","query":"q=1&r","n":1}', body(res))
    -- The handlers share memory.
    t.eq('{"path":"/","query":"","n":2}', body(send(port, close('/'))!))
    t.eq('none', body(send(port, close('/head'))!))
    t.eq('a, b', body(send(port, get('/head', 'x-many: a\r\nX-MANY:b \r\nConnection: close\r\n'))!))
    res = send(port, close('/go'))!
    t.eq('303', codes(res))
    t.eq(true, res.contains('\r\nLocation: /x\r\n'))
    res = send(port, close('/empty'))!
    t.eq('204', codes(res))
    t.eq(false, res.contains('Content-Length'))
    -- A `HEAD` has the length of the body without the body.
    res = send(port, 'HEAD /head HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n')!
    t.eq(true, res.contains('\r\nContent-Length: 4\r\n'))
    t.eq('', body(res))
    -- An error of the handler, and a header that would start a new line.
    res = send(port, close('/err'))!
    t.eq('500 Internal Server Error', codes(res) + ' ' + body(res))
    res = send(port, close('/inject'))!
    t.eq('500', codes(res))
    t.eq(false, res.contains('Set-Cookie'))
    t.eq('500', codes(send(port, close('/two'))!))
    res = send(port, close('/205'))!
    t.eq(true, res.contains('\r\nContent-Length: 0\r\n'))
    t.eq('', body(res))

fn connections(port int) -> !void:
    -- Two requests at once, and a request in single bytes.
    t.eq('200 200', codes(send(port, get('/', '') + close('/'))!))
    conn := connect(port)!
    req := 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello'
    for 0..req.len() |i|:
        conn.write(req[i..i + 1])!
    t.eq('hello', body(rest(&conn)))
    -- HTTP/1.0 closes unless it is asked to stay.
    t.eq('200', codes(send(port, 'GET / HTTP/1.0\r\n\r\nGET / HTTP/1.0\r\n\r\n')!))
    t.eq('200 200', codes(send(port, 'GET / HTTP/1.0\r\nConnection: Keep-Alive\r\n\r\nGET / HTTP/1.0\r\n\r\n')!))
    -- An empty line before a request, and a whole URL as the target.
    t.eq('200', codes(send(port, '\r\n' + close('/'))!))
    t.eq(true, body(send(port, close('http://h:1/z?a'))!).starts_with('{"path":"/z","query":"a"'))
    t.eq('h:1', body(send(port, close('http://h:1/host'))!))
    -- The address of the client.
    t.eq('127.0.0.1 true', body(send(port, close('/remote'))!))
    -- `Expect: 100-continue`.
    conn = connect(port)!
    conn.write('POST /echo HTTP/1.1\r\nHost: x\r\nExpect: 100-continue\r\nContent-Length: 2\r\nConnection: close\r\n\r\n')!
    buf := [64]byte(0)
    n := conn.read(buf[..])!
    t.eq('HTTP/1.1 100 Continue\r\n\r\n', str(buf[0..n]))
    conn.write('ok')!
    t.eq('ok', body(rest(&conn)))

-- What a proxy could read in another way is refused, and the connection ends.
fn refusals(port int) -> !void:
    var cases [][]str = {
        {'400', 'Content-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\n0'},
        {'400', 'Content-Length: 1\r\nContent-Length: 2\r\n\r\nx'},
        {'400', 'Content-Length: 1, 1\r\n\r\nx'},
        {'400', 'Content-Length: +1\r\n\r\nx'},
        {'400', 'Content-Length : 1\r\n\r\nx'},
        {'400', 'Content-Length:\r\n\r\n'},
        {'400', 'A: b\r\n c\r\n\r\n'},
        {'400', 'A: b\nC: d\r\n\r\n'},
        {'400', 'A: b\rC: d\r\n\r\n'},
        {'400', 'Host: y\r\n\r\n'},
        {'400', 'abc\r\n\r\n'},
        {'413', 'Content-Length: 101\r\n\r\n' + 'x' ** 101},
        {'413', 'Content-Length: 99999999999999999999999\r\n\r\n'},
        {'431', 'A: ' + 'x' ** 3000 + '\r\n\r\n'},
        {'431', 'A: ' + 'x' ** 9000},
        {'501', 'Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n'},
    }
    -- They run at once: each waits a moment for what the client still sends.
    var futs []Future[str] = {}
    for cases |c|:
        futs << spawn refused(port, 'POST / HTTP/1.1\r\nHost: x\r\n' + c[1])
    for futs |i, fut|:
        t.eq('%{i} %{cases[i][0]}', '%{i} %{fut.await()}')
    for {'GET / HTTP/1.1\r\n\r\n', 'GET  / HTTP/1.1\r\nHost: x\r\n\r\n', 'GET x HTTP/1.1\r\nHost: x\r\n\r\n',
            'GET /a\tb HTTP/1.1\r\nHost: x\r\n\r\n', 'GET / HTTP/1.1\r\nHost: a b/@,c\r\n\r\n',
            'GET / HTTP/1.1\r\nHost: h:99999\r\n\r\n', 'GET / HTTP/1.1\r\nHost: h:-0\r\n\r\n',
            'GET / HTTP/1.1\r\nHost: [::1]]\r\n\r\n', 'GET http://u@h/ HTTP/1.1\r\nHost: h\r\n\r\n'} |req|:
        t.eq('400', refused(port, req))
    t.eq('505', refused(port, 'GET / HTTP/2.0\r\nHost: x\r\n\r\n'))

-- Reads one answer without waiting for the end of the connection.
fn refused(port int, req str) -> str:
    conn := connect(port) !else |err| return '%{err}'
    conn.write(req) !else |err|: pass
    buf := []byte(4096, 0)
    n := conn.read(buf.span()) !else |err| return '%{err}'
    return codes(str(buf[0..n]))

fn times(port int) -> !void:
    -- A head that does not come to its end.
    t.eq('408', codes(send(port, 'GET / HT')!))
    -- A connection that sends nothing, and one that has no more requests, end without an answer.
    t.eq('', send(port, '')!)
    t.eq('200', codes(send(port, get('/', ''))!))
    -- An empty line after a request does not begin one, so there is no 408.
    t.eq('200', codes(send(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: 1\r\n\r\na\r\n')!))
    -- A body that does not come.
    t.eq('408', codes(send(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n\r\nab')!))

fn limit(port int) -> !void:
    a := connect(port)!
    a.write(get('/', ''))!
    buf := []byte(4096, 0)
    _ = a.read(buf.span())!
    -- The second one waits until the first one ends.
    b := connect(port)!
    b.write(close('/'))!
    b.set_timeout(time.millis(80))!
    t.eq(error.TimedOut, b.read(buf.span()).unwrap_error())
    a.close()
    b.set_timeout(time.seconds(10))!
    t.eq('200', codes(rest(&b)))

fn beside(port int) -> !void:
    slow := spawn refused(port, close('/slow'))
    time.sleep(time.millis(20))
    start := time.monotonic()
    t.eq('200', codes(send(port, close('/'))!))
    t.eq(true, time.monotonic() - start < time.millis(60))
    t.eq('200', slow.await())

fn small() -> http_server.Options:
    return http_server.Options{max_head_bytes: 2000, max_body_bytes: 100}

with_server(answers, {})!
with_server(connections, {})!
with_server(refusals, small())!
with_server(limit, {max_connections: 1})!
with_server(beside, {})!
with_server(times, {
    head_timeout: time.millis(60),
    body_timeout: time.millis(60),
    idle_timeout: time.millis(60),
})!

-- Stopping. The request in progress gets its answer, and a connection without one is closed.
-- Opens a connection and sends `req` before the server runs. It waits in the queue of the listener until `serve` takes
-- it, so a stop that comes soon after the start finds it there. A thread that connected by itself could come after the
-- stop on a busy computer, and find the port closed.
fn queued(port int, req str) -> !net.Conn:
    conn := connect(port)!
    conn.write(req)!
    return conn

-- The codes of the first answer on `conn`, or the error of the read.
fn first_codes(conn net.Conn) -> str:
    buf := []byte(4096, 0)
    n := conn.read(buf.span()) !else |err| return '%{err}'
    return codes(str(buf[0..n]))

-- The codes of the answers on `conn` until the server closes it.
fn all_codes(conn net.Conn) -> str:
    return codes(rest(&conn))

fn stops() -> !void:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    slow_conn := queued(port, get('/slow', ''))!
    idle_conn := queued(port, get('/', ''))!
    slow := spawn first_codes(move slow_conn)
    idle := spawn all_codes(move idle_conn)
    start := time.monotonic()
    http_server.serve(move l, handler(^int(0)), {stop: time.after(time.millis(40))})!
    t.eq(true, time.monotonic() - start < time.seconds(5))
    t.eq('200', slow.await())
    t.eq('200', idle.await())
    t.eq(error.ConnectionRefused, net.connect('127.0.0.1', port).unwrap_error())
stops()!

-- A handler that is not done in time is cancelled.
fn late(req &http_server.Request) -> !http_server.Response:
    time.sleep(time.seconds(20))
    return http_server.text('late')

fn stops_hard() -> !void:
    l := net.listen('127.0.0.1', 0)!
    slow_conn := queued(l.port(), get('/slow', ''))!
    slow := spawn first_codes(move slow_conn)
    start := time.monotonic()
    http_server.serve(move l, late, {stop: time.after(time.millis(40)), shutdown_timeout: time.millis(30)})!
    t.eq(true, time.monotonic() - start < time.seconds(5))
    t.eq('', slow.await())
stops_hard()!

-- A server whose fiber is cancelled closes its listener and its connections.
fn serve_all(l net.Listener) -> !void:
    http_server.serve(move l, handler(^int(0)), {})!

fn cancelled() -> !void:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    held_conn := queued(port, get('/', ''))!
    held := spawn all_codes(move held_conn)
    scope |s|:
        s.start(serve_all, {move l})
        s.cancel_after(time.millis(60))
    t.eq('200', held.await())
    t.eq(error.ConnectionRefused, net.connect('127.0.0.1', port).unwrap_error())
cancelled()!

-- A handler stops the server, and the response says that the connection ends.
fn quits(stop ^FutureResolver[void]) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        if !stop.is_done():
            stop.complete()
        return http_server.text('bye')

fn ask_twice(port int) -> !str:
    return send(port, get('/', '') + get('/', ''))!

fn stops_itself() -> !void:
    l := net.listen('127.0.0.1', 0)!
    answer := spawn ask_twice(l.port())
    stop := ^FutureResolver.new(void)
    http_server.serve(move l, quits(stop), {stop: stop.future()})!
    res := answer.await()!
    t.eq('200', codes(res))
    t.eq(true, res.contains('\r\nConnection: close\r\n'))
stops_itself()!

fn bad_options() -> !void:
    http_server.serve(net.listen('127.0.0.1', 0)!, handler(^int(0)), {max_connections: 0})!
t.eq(error.InvalidArgument, bad_options().unwrap_error())

--cytest: pass
