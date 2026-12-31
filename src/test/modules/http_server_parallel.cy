use t 'test'
use http_server
use net
use os
use time

-- `serve_parallel` runs each handler on a thread. The connections and the limits are those of `serve`
-- (modules/http_server.cy).
fn handle(req &http_server.Request) -> !http_server.Response:
    switch req.path:
        case '/panic': panic('no such thing')
        case '/index': return http_server.text(str([]int{1}[req.query.len() + 5]))
        case '/error': return error.Nope
        case '/bad': return http_server.Response{status: 7}
        case '/echo':
            res := http_server.text(req.text()!, 201)
            res.headers['X-Name'] = '%{req.method} %{req.query} %{req.header('X-Name') ?else '-'}'
            return res
        case '/nap':
            time.sleep(time.millis(300))
            return http_server.text('napped')
        case '/loop':
            n := 0
            while true:
                n = (n + 1) % 7
            return http_server.text('never')
        else: return http_server.text('ok')

fn send(port int, req str) -> !str:
    conn := net.connect('127.0.0.1', port)!
    conn.set_timeout(time.seconds(20))!
    conn.write(req)!
    return str(conn.read_all()!)

fn get(path str) -> str:
    return 'GET %{path} HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n'

fn keep(path str) -> str:
    return 'GET %{path} HTTP/1.1\r\nHost: x\r\n\r\n'

fn codes(res str) -> str:
    var found []str = {}
    for res.split('HTTP/1.1 ') |part|:
        if part.len() > 3:
            found << part[0..3]
    return found.join(' ')

fn body(res str) -> str:
    return res[(res.index('\r\n\r\n') ?else panic('no body')) + 4..]

-- Sends the requests and stops the server when they are answered.
fn ask(port int, stop ^FutureResolver[void]) -> !void:
    -- The request and the response cross the threads whole.
    text := 'x'.repeat(200000)
    res := send(port, 'POST /echo?a=1 HTTP/1.1\r\nHost: x\r\nX-Name: ada\r\nConnection: close\r\n' +
        'Content-Length: %{text.len()}\r\n\r\n%{text}')!
    t.eq('201', codes(res))
    t.eq(true, res.contains('\r\nX-Name: POST a=1 ada\r\n'))
    t.eq(text, body(res))

    -- A panic, an error and a bad response end only their request. The connection goes on.
    res = send(port, keep('/panic') + keep('/index') + keep('/error') + keep('/bad') + get('/'))!
    t.eq('500 500 500 500 200', codes(res))
    t.eq(false, res.contains('no such thing'))

    -- Handlers past `max_requests` are 503, and the ones after them run again.
    var naps []Future[!str] = {}
    for 0..5:
        naps += spawn send(port, get('/nap'))
    var found []str = {}
    for naps |nap|:
        found << codes(nap.await()!)
    found.sort()
    t.eq('200 200 503 503 503', found.join(' '))
    t.eq('200', codes(send(port, get('/'))!))

    -- A handler that never ends keeps neither the other connections nor the server.
    lost := spawn send(port, get('/loop'))
    time.sleep(time.millis(100))
    t.eq('200', codes(send(port, get('/'))!))
    stop.complete()
    t.eq('', lost.await() !else '')

fn serve(l net.Listener, stop Future[void]) -> !void:
    opts := http_server.Options{stop: stop, max_requests: 2, shutdown_timeout: time.millis(200)}
    http_server.serve_parallel(move l, handle, opts)!

fn run() -> !void:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    stop := ^FutureResolver.new(void)
    scope |s|:
        s.start(ask, {port, stop})
        s.start(serve, {move l, stop.future()})
    t.eq(error.ConnectionRefused, net.connect('127.0.0.1', port).unwrap_error())
run()!

fn bad_options() -> !void:
    http_server.serve_parallel(net.listen('127.0.0.1', 0)!, handle, {max_requests: 0})!
t.eq(error.InvalidArgument, bad_options().unwrap_error())


-- A closure answers too. The thread of each request gets a copy of what it captured: the table of routes, and a box
-- whose change stays on that thread.
type Hits:
    n int

fn ask_routes(port int, stop ^FutureResolver[void]) -> !void:
    for 0..2:
        t.eq('alpha 1', body(send(port, get('/a'))!))
    t.eq('beta 1', body(send(port, get('/b'))!))
    t.eq('404', codes(send(port, get('/c'))!))
    stop.complete()

fn serve_routes(l net.Listener, stop Future[void], routes ^Map[str, str], hits ^Hits) -> !void:
    handler := fn(req &http_server.Request) -> !http_server.Response:
        hits.n += 1
        text := routes.get(req.path) ?else return http_server.text('no', 404)
        return http_server.text('%{text} %{hits.n}')
    http_server.serve_parallel(move l, handler, {stop: stop})!

fn closure() -> !void:
    routes := ^Map[str, str]{}
    routes.*['/a'] = 'alpha'
    routes.*['/b'] = 'beta'
    hits := ^Hits{n: 0}
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    stop := ^FutureResolver.new(void)
    scope |s|:
        s.start(ask_routes, {port, stop})
        s.start(serve_routes, {move l, stop.future(), routes, hits})
    t.eq(0, hits.n)
closure()!

--cytest: pass
