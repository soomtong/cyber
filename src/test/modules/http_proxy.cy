use t 'test'
use http
use net
use time
use os
use encoding
use meta

-- A proxy on a thread that answers each of its connections with the next of `replies` (split by `|`), and returns
-- the heads of the requests it got, joined by `|`.
fn serve(l net.Listener, replies str) -> !str:
    var got []str = {}
    for replies.split('|') |reply|:
        conn := l.accept()!
        conn.set_timeout(time.seconds(5))!
        got += read_head(&conn)!
        conn.write(reply)!
    return got.join('|')

fn read_head(conn &net.Conn) -> !str:
    var data []byte = {}
    buf := []byte(4096, 0)
    while:
        text := str(data)
        if text.index('\r\n\r\n') |end|:
            return text[0..end]
        n := conn.read(buf.span())!
        if n == 0:
            return text
        data += buf[0..n]

-- A proxy that takes a connection and reads nothing from it, and answers the request of the next connection.
fn stall_then_serve(l net.Listener) -> !str:
    l.set_timeout(time.seconds(5))!
    first := l.accept()!
    conn := l.accept()!
    conn.set_timeout(time.seconds(5))!
    head := read_head(&conn)!
    conn.write('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi')!
    return head

type Server:
    port int
    task Future[!str]

fn start(replies str) -> !Server:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    return Server{port: port, task: spawn serve(move l, replies)}

fn line(head str, name str) -> str:
    for head.split('\r\n') |l|:
        if l.lower().starts_with(name + ':'):
            return l[name.len() + 1..].trim(' ')
    return ''

ok := 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi'

-- An `http` request goes to the proxy as it is, with the whole URL in its first line.
srv := start(ok)!
res := http.get('http://example.invalid/a?b=1', {proxy: '127.0.0.1:%{srv.port}'})!
t.eq(200, res.status)
t.eq('hi', res.text()!)
got := srv.task.await()!
t.eq('GET http://example.invalid/a?b=1 HTTP/1.1', got.split('\r\n')[0])
t.eq('example.invalid', line(got, 'host'))
t.eq('', line(got, 'proxy-authorization'))

-- The user of the proxy, without its percent-encoding, in `Proxy-Authorization`. The user of the URL goes in
-- `Authorization`, not in the first line.
srv = start(ok)!
_ = http.get('http://alice:pw@example.invalid/', {proxy: 'http://u%40x:p%3Ass@127.0.0.1:%{srv.port}'})!
got = srv.task.await()!
t.eq('GET http://example.invalid/ HTTP/1.1', got.split('\r\n')[0])
t.eq('Basic ' + encoding.base64_encode('u@x:p:ss'), line(got, 'proxy-authorization'))
t.eq('Basic ' + encoding.base64_encode('alice:pw'), line(got, 'authorization'))

-- An `https` request asks for a tunnel. A refusal is `error.ProxyFailed`.
srv = start('HTTP/1.1 407 Proxy Authentication Required\r\nContent-Length: 0\r\n\r\n')!
r := http.get('https://example.invalid:8443/x', {proxy: 'http://me:pw@127.0.0.1:%{srv.port}'})
t.eq(error.ProxyFailed, r.unwrap_error())
got = srv.task.await()!
t.eq('CONNECT example.invalid:8443 HTTP/1.1', got.split('\r\n')[0])
t.eq('example.invalid:8443', line(got, 'host'))
t.eq('Basic ' + encoding.base64_encode('me:pw'), line(got, 'proxy-authorization'))

-- In the tunnel the TLS is with the server of the URL: here nothing answers it.
srv = start('HTTP/1.1 200 Connection established\r\n\r\n')!
r = http.get('https://example.invalid/', {proxy: '127.0.0.1:%{srv.port}'})
t.eq(error.TlsFailed, r.unwrap_error())
_ = srv.task.await()!

-- A proxy that is not `http://`, and one that does not parse.
t.eq(error.Unsupported, http.get('http://example.invalid/', {proxy: 'socks5://127.0.0.1:1080'}).unwrap_error())
t.eq(error.Unsupported, http.get('http://example.invalid/', {proxy: 'https://127.0.0.1:1'}).unwrap_error())
t.eq(error.InvalidArgument, http.get('http://example.invalid/', {proxy: 'http://[bad'}).unwrap_error())

-- The proxy of the environment: `http_proxy` for `http` URLs, but never for `localhost` and the loopback addresses.
direct := start(ok)!
srv = start(ok)!
os.set_env('http_proxy', '127.0.0.1:%{srv.port}')!
os.unset_env('no_proxy')!
os.unset_env('NO_PROXY')!
res = http.get('http://127.0.0.1:%{direct.port}/here')!
t.eq('GET /here HTTP/1.1', direct.task.await()!.split('\r\n')[0])
res = http.get('http://example.invalid/there')!
t.eq('GET http://example.invalid/there HTTP/1.1', srv.task.await()!.split('\r\n')[0])

-- `''` sends a request without the proxy of the environment.
direct = start(ok)!
_ = http.get('http://localhost:%{direct.port}/plain', {proxy: ''})!
t.eq('GET /plain HTTP/1.1', direct.task.await()!.split('\r\n')[0])

-- A proxy given in `Options` takes `localhost` too.
srv = start(ok)!
_ = http.get('http://127.0.0.1:9/loop', {proxy: '127.0.0.1:%{srv.port}'})!
t.eq('GET http://127.0.0.1:9/loop HTTP/1.1', srv.task.await()!.split('\r\n')[0])

-- A redirect picks the proxy again for its hop: here from the proxy to a loopback server, which is reached
-- directly.
direct = start(ok)!
srv = start('HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:%{direct.port}/next\r\nContent-Length: 0\r\n\r\n')!
os.set_env('http_proxy', '127.0.0.1:%{srv.port}')!
res = http.get('http://example.invalid/first')!
t.eq(200, res.status)
t.eq('GET http://example.invalid/first HTTP/1.1', srv.task.await()!.split('\r\n')[0])
t.eq('GET /next HTTP/1.1', direct.task.await()!.split('\r\n')[0])
os.unset_env('http_proxy')!

-- `no_proxy` leaves out a domain and the names under it, and a block of addresses: the request goes to the server
-- of the URL, which here has no address, rather than to the proxy, which is not there.
os.set_env('http_proxy', '127.0.0.1:9')!
for {'example.invalid', '.example.invalid', '*.example.invalid', 'other.test, example.invalid:80', '*'} |np|:
    os.set_env('no_proxy', np)!
    t.eq(error.HostNotFound, http.get('http://www.example.invalid/').unwrap_error())
-- `:80` names no host and is skipped.
for {'example.test', 'example.invalid:8080', 'ample.invalid', ':80'} |np|:
    os.set_env('no_proxy', np)!
    t.eq(error.ConnectionRefused, http.get('http://www.example.invalid/').unwrap_error())
os.unset_env('no_proxy')!
os.unset_env('http_proxy')!

-- A refusal with a page after its head is still `error.ProxyFailed`.
srv = start('HTTP/1.1 407 Proxy Authentication Required\r\nContent-Length: 6\r\n\r\n<html>')!
t.eq(error.ProxyFailed, http.get('https://example.invalid/', {proxy: '127.0.0.1:%{srv.port}'}).unwrap_error())
_ = srv.task.await()!

-- A request that broke off midway does not leave its connection for the next request through the same proxy.
l := net.listen('127.0.0.1', 0)!
port := l.port()
stall := spawn stall_then_serve(move l)
big := ' '.repeat(16 * 1024 * 1024)
r = http.request('POST', 'http://a.invalid/up', {proxy: '127.0.0.1:%{port}', body: big, timeout: time.millis(300)})
t.eq(error.TimedOut, r.unwrap_error())
res = http.get('http://b.invalid/second', {proxy: '127.0.0.1:%{port}', timeout: time.seconds(5)})!
t.eq(200, res.status)
t.eq('GET http://b.invalid/second HTTP/1.1', stall.await()!.split('\r\n')[0])

-- `https_proxy` before `HTTPS_PROXY`, and `all_proxy` when there is no proxy of the scheme. `HTTP_PROXY` in capitals
-- is not read. Windows has one variable for both cases of a name.
if meta.system() != .windows:
    srv = start('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n')!
    os.set_env('https_proxy', '127.0.0.1:%{srv.port}')!
    os.set_env('HTTPS_PROXY', '127.0.0.1:9')!
    t.eq(error.ProxyFailed, http.get('https://example.invalid/').unwrap_error())
    t.eq('CONNECT example.invalid:443 HTTP/1.1', srv.task.await()!.split('\r\n')[0])
    os.unset_env('https_proxy')!
    os.unset_env('HTTPS_PROXY')!
srv = start(ok)!
os.set_env('all_proxy', '127.0.0.1:%{srv.port}')!
_ = http.get('http://example.invalid/all')!
t.eq('GET http://example.invalid/all HTTP/1.1', srv.task.await()!.split('\r\n')[0])
os.unset_env('all_proxy')!
if meta.system() != .windows:
    os.set_env('HTTP_PROXY', '127.0.0.1:9')!
    t.eq(error.HostNotFound, http.get('http://www.example.invalid/').unwrap_error())
    os.unset_env('HTTP_PROXY')!

-- A name with a dot at its end is the same name. An address matches only an address or a block: `0.0.1` is not a
-- domain of `10.0.0.1`. An address in a block of `no_proxy` is reached directly: 192.0.2.1 (TEST-NET-1) does not
-- answer, which is not the refusal of the proxy that is not there. Windows refuses a closed port of 127.0.0.1 after
-- about 2 s.
os.set_env('http_proxy', '127.0.0.1:9')!
os.set_env('no_proxy', 'EXAMPLE.invalid.')!
t.eq(error.HostNotFound, http.get('http://www.example.invalid./').unwrap_error())
os.set_env('no_proxy', '0.0.1')!
t.eq(error.ConnectionRefused, http.get('http://10.0.0.1/', {timeout: time.seconds(5)}).unwrap_error())
os.set_env('no_proxy', 'localhost, 192.0.2.0/24')!
t.eq(true, http.get('http://192.0.2.1/', {timeout: time.millis(200)}).unwrap_error() != error.ConnectionRefused)
os.unset_env('no_proxy')!
os.unset_env('http_proxy')!

--cytest: pass
