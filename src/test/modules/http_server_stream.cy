use t 'test'
use http_server
use net
use time

-- Responses that go on after the head: `stream`, server-sent events and `takeover`.

fn ticks(w &&http_server.Stream) -> !void:
    w.event(http_server.Event{data: 'one\r\ntwo\rthree', event: 'tick', id: '7', retry: time.seconds(3)})!
    w.event('plain')!
    w.comment('')!
    w.comment('a\nb')!

fn fails(w &&http_server.Stream) -> !void:
    w.write('partial')!
    return error.InvalidArgument

fn forever(w &&http_server.Stream) -> !void:
    -- Until the client leaves: a write fails then.
    while:
        w.write('x'.repeat(1000))!
        time.sleep(time.millis(5))

-- Echoes what comes after the head, the bytes that came with the request first.
fn echo(sink conn net.Conn, pending []byte, stop http_server.Takeover) -> !void:
    conn.write('got:')!
    conn.write(pending.span())!
    buf := []byte(100, 0)
    n := conn.read(buf.span())!
    conn.write(buf[0..n].span())!
    conn.close()

fn handle(req &http_server.Request) -> !http_server.Response:
    switch req.path:
        case '/events': return http_server.events(ticks)
        case '/raw':
            return {stream: fn(w &&http_server.Stream) -> !void => w.write('abc')!}
        case '/empty': return {stream: fn(w &&http_server.Stream) -> !void => w.write('')!}
        case '/fail': return {stream: fails}
        case '/forever': return {stream: forever}
        case '/both': return {body: 'x'.to_bytes(), stream: fails}
        case '/nocontent': return {status: 204, stream: fails}
        case '/upgrade':
            var headers Map[str, str] = {'Upgrade': 'echo'}
            return {status: 101, headers: move headers, takeover: echo}
        case '/upgrade200': return {takeover: echo}
        case '/noupgrade': return {status: 101, takeover: echo}
        case '/badid':
            return http_server.events(fn(w &&http_server.Stream) -> !void => w.event(http_server.Event{data: 'x', id: 'a\nb'})!)
        case '/badretry':
            return http_server.events(fn(w &&http_server.Stream) -> !void => w.event(http_server.Event{data: 'x', retry: time.millis(-1)})!)
        case '/status101': return {status: 101}
        else: return http_server.text('plain')

-- Sends `text` and reads until the server closes.
fn exchange(port int, text str) -> !str:
    conn := net.connect('127.0.0.1', port)!
    conn.set_timeout(time.seconds(10))!
    conn.write(text)!
    return read_rest(&conn)

fn read_rest(conn &net.Conn) -> str:
    var res []byte = {}
    buf := []byte(4096, 0)
    while:
        n := conn.read(buf.span()) !else 0
        if n == 0:
            return str(res)
        res += buf[0..n]
    return ''

fn get(port int, path str) -> !str:
    return exchange(port, 'GET ' + path + ' HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n')

fn body_of(res str) -> str:
    return res.split_once('\r\n\r\n').?.after

fn client(port int) -> !void:
    res := get(port, '/events')!
    t.eq(true, res.starts_with('HTTP/1.1 200 OK\r\n'))
    t.eq(true, res.contains('\r\nContent-Type: text/event-stream\r\n'))
    t.eq(true, res.contains('\r\nCache-Control: no-cache\r\n'))
    t.eq(true, res.contains('\r\nX-Accel-Buffering: no\r\n'))
    t.eq(true, res.contains('\r\nTransfer-Encoding: chunked\r\n'))
    t.eq(false, res.contains('Content-Length'))
    event := 'event: tick\nid: 7\nretry: 3000\ndata: one\ndata: two\ndata: three\n\n'
    t.eq('%{event.len().fmt(.hex)}\r\n%{event}\r\nd\r\ndata: plain\n\n\r\n2\r\n:\n\r\n8\r\n: a\n: b\n\r\n0\r\n\r\n', body_of(res))

    -- HTTP/1.0 gets the body without chunks, and the end of the connection ends it.
    res = exchange(port, 'GET /raw HTTP/1.0\r\n\r\n')!
    t.eq(true, res.contains('\r\nConnection: close\r\n'))
    t.eq(false, res.contains('chunked'))
    t.eq('abc', body_of(res))
    res = exchange(port, 'GET /raw HTTP/1.0\r\nConnection: keep-alive\r\n\r\n')!
    t.eq('abc', body_of(res))

    -- An empty write writes no chunk, which would end the body.
    t.eq('0\r\n\r\n', body_of(get(port, '/empty')!))

    -- A HEAD request gets the head alone.
    res = exchange(port, 'HEAD /events HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n')!
    t.eq(true, res.contains('\r\nTransfer-Encoding: chunked\r\n'))
    t.eq('', body_of(res))

    -- A keep-alive connection goes on after the last chunk.
    conn := net.connect('127.0.0.1', port)!
    conn.set_timeout(time.seconds(10))!
    conn.write('GET /raw HTTP/1.1\r\nHost: x\r\n\r\nGET /plain HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n')!
    res = read_rest(&conn)
    t.eq(true, res.contains('\r\n\r\n3\r\nabc\r\n0\r\n\r\nHTTP/1.1 200 OK\r\n'))
    t.eq(true, res.ends_with('\r\n\r\nplain'))

    -- A function that fails ends the connection without the last chunk.
    t.eq('7\r\npartial\r\n', body_of(get(port, '/fail')!))

    -- A client that leaves ends the function with an error of the write, and the server goes on.
    conn2 := net.connect('127.0.0.1', port)!
    conn2.write('GET /forever HTTP/1.1\r\nHost: x\r\n\r\n')!
    buf := []byte(100, 0)
    _ = conn2.read(buf.span())!
    conn2.close()

    -- An event that would break the stream is an error, which ends the function and is logged.
    t.eq('', body_of(get(port, '/badid')!))
    t.eq('', body_of(get(port, '/badretry')!))

    -- HTTP/1.0 has no upgrade.
    t.eq(true, exchange(port, 'GET /upgrade HTTP/1.0\r\n\r\n')!.starts_with('HTTP/1.1 400 '))

    for {'/both', '/nocontent', '/upgrade200', '/status101', '/noupgrade'} |path|:
        t.eq(true, get(port, path)!.starts_with('HTTP/1.1 500 '))

    -- A takeover gets the connection after the head, with the bytes that came with the request.
    up := net.connect('127.0.0.1', port)!
    up.set_timeout(time.seconds(10))!
    up.write('GET /upgrade HTTP/1.1\r\nHost: x\r\n\r\nearly')!
    head := []byte(4096, 0)
    n := up.read(head.span())!
    text := str(head[0..n])
    t.eq(true, text.starts_with('HTTP/1.1 101 Switching Protocols\r\nUpgrade: echo\r\n'))
    t.eq(true, text.contains('\r\nConnection: Upgrade\r\n\r\n'))
    t.eq(false, text.contains('Content-Length'))
    rest := text.split_once('\r\n\r\n').?.after
    while !rest.contains('early'):
        k := up.read(head.span())!
        rest += str(head[0..k])
    t.eq('got:early', rest)
    up.write('later')!
    t.eq('later', read_rest(&up))

    t.eq('plain', body_of(get(port, '/plain')!))

fn run_client(port int):
    client(port) !else |err|:
        panic('client: %{err}')

l := net.listen('127.0.0.1', 0)!
stop := spawn run_client(l.port())
http_server.serve(move l, handle, {stop: stop})!

-- `serve_parallel` runs the stream function in the fiber of the connection too.
l2 := net.listen('127.0.0.1', 0)!
port2 := l2.port()
fn run_parallel(port int):
    res := get(port, '/events') !else |err|:
        panic('client: %{err}')
    t.eq(true, res.contains('data: plain\n\n'))
stop2 := spawn run_parallel(port2)
http_server.serve_parallel(move l2, handle, {stop: stop2})!

--cytest: pass
