use t 'test'
use http
use net
use time
use os
use path
use meta
use encoding
use hash

-- A server on a thread that answers each of its connections with the next of `replies` (split by `|`), and
-- returns the requests it got, joined by `|`.
fn serve(l net.Listener, replies str) -> !str:
    var got []str = {}
    for replies.split('|') |reply|:
        conn := l.accept()!
        conn.set_timeout(time.seconds(5))!
        req := read_request(&conn)!
        got += req
        conn.write(reply)!
    return got.join('|')

-- The head and the body of a request: the body is as long as `Content-Length` says.
fn read_request(conn &net.Conn) -> !str:
    var data []byte = {}
    buf := []byte(4096, 0)
    while:
        text := str(data)
        if text.index('\r\n\r\n') |end|:
            len := 0
            for text[0..end].split('\r\n') |line|:
                if line.lower().starts_with('content-length:'):
                    len = int.parse(line[15..].trim(' '))!
            if data.len() >= end + 4 + len:
                return text
        n := conn.read(buf.span())!
        if n == 0:
            return str(data)
        data += buf[0..n]

-- A server that takes a request and does not answer for 2 seconds.
fn hold(l net.Listener) -> !void:
    conn := l.accept()!
    conn.set_timeout(time.seconds(5))!
    _ = read_request(&conn)!
    time.sleep(time.seconds(2))

-- A server that sends the head and a part of the body, and then nothing for 2 seconds.
fn trickle(l net.Listener) -> !void:
    conn := l.accept()!
    conn.set_timeout(time.seconds(5))!
    _ = read_request(&conn)!
    conn.write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\npart')!
    time.sleep(time.seconds(2))

-- A server that answers one request with a head and then `body`, which may hold any byte.
fn serve_bytes(l net.Listener, head str, body []byte) -> !void:
    conn := l.accept()!
    conn.set_timeout(time.seconds(5))!
    _ = read_request(&conn)!
    conn.write(head)!
    conn.write(str(body))!

type Server:
    port int
    task Future[!str]

fn start(replies str) -> !Server:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    return Server{port: port, task: spawn serve(move l, replies)}

-- A response with any status, its headers by name in lower case, and the body.
srv := start('HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nX-Twice: a\r\nX-Twice: b\r\nContent-Length: 5\r\n\r\nhello')!
res := http.get('http://127.0.0.1:%{srv.port}/path?q=1')!
t.eq(200, res.status)
t.eq('OK', res.reason)
t.eq(true, res.ok())
t.eq('text/plain', res.header('Content-Type').?)
t.eq('a, b', res.header('x-twice').?)
t.eq(true, res.header('missing') == none)
t.eq('hello', res.text()!)
req := srv.task.await()!
t.eq(true, req.starts_with('GET /path?q=1 HTTP/1.1\r\n'))

srv = start('HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n')!
res = http.get('http://127.0.0.1:%{srv.port}/')!
t.eq(404, res.status)
t.eq(false, res.ok())
t.eq(0, res.body.len())
_ = srv.task.await()!

-- A redirect is followed; with `redirects=0` it is returned.
moved := 'HTTP/1.1 302 Found\r\nLocation: /next\r\nContent-Length: 0\r\n\r\n'
srv = start(moved + '|HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nnext')!
res = http.get('http://127.0.0.1:%{srv.port}/old?q=1')!
t.eq('next', res.text()!)
t.eq(true, srv.task.await()!.contains('GET /next '))
-- `url` is where the redirects led, and `redirects` the URLs that answered with a 3xx.
t.eq('http://127.0.0.1:%{srv.port}/next', res.url)
t.eq(1, res.redirects.len())
t.eq(302, res.redirects[0].status)
t.eq('http://127.0.0.1:%{srv.port}/old?q=1', res.redirects[0].url)
t.eq(res.url, res.redirects[0].location)

-- Two redirects: each `location` is the `url` of the next. A user and a password that a `Location` gives are
-- left out too, and bytes that are not ASCII are percent-encoded.
chain := net.listen('127.0.0.1', 0)!
cp := chain.port()
chained := spawn serve(move chain, 'HTTP/1.1 301 Moved\r\nLocation: http://bob:pw@127.0.0.1:%{cp}/mid\r\nContent-Length: 0\r\n\r\n|' +
    'HTTP/1.1 307 Again\r\nLocation: /end?\xc2\x9b31m\r\nContent-Length: 0\r\n\r\n|' +
    'HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n')
res = http.get('http://127.0.0.1:%{cp}/start#top')!
t.eq(2, res.redirects.len())
t.eq(301, res.redirects[0].status)
t.eq('http://127.0.0.1:%{cp}/start#top', res.redirects[0].url)
t.eq('http://127.0.0.1:%{cp}/mid', res.redirects[0].location)
t.eq(307, res.redirects[1].status)
t.eq(res.redirects[0].location, res.redirects[1].url)
t.eq('http://127.0.0.1:%{cp}/end?%C2%9B31m', res.redirects[1].location)
t.eq(res.redirects[1].location, res.url)
_ = chained.await()!

-- A control character in the reason is not HTTP.
srv = start('HTTP/1.1 500 \x1b[2KFake\r\nContent-Length: 0\r\n\r\n')!
t.eq(error.BadResponse, http.get('http://127.0.0.1:%{srv.port}/').unwrap_error())
_ = srv.task.await()!
srv = start(moved)!
res = http.get('http://127.0.0.1:%{srv.port}/old', {redirects: 0})!
t.eq(302, res.status)
t.eq('/next', res.header('location').?)
t.eq('http://127.0.0.1:%{srv.port}/old', res.url)
t.eq(0, res.redirects.len())
_ = srv.task.await()!

-- The user and the password of the URL are not in `url`; a URL without a path has `/`.
srv = start('HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n')!
res = http.get('http://ada:secret@127.0.0.1:%{srv.port}')!
t.eq('http://127.0.0.1:%{srv.port}/', res.url)
_ = srv.task.await()!

-- A redirect beyond `redirects`.
loop := 'HTTP/1.1 302 Found\r\nLocation: /loop\r\nContent-Length: 0\r\n\r\n'
srv = start(loop + '|' + loop + '|' + loop)!
t.eq(error.TooManyRedirects, http.get('http://127.0.0.1:%{srv.port}/', {redirects: 2}).unwrap_error())
_ = srv.task.await()!

-- A request with a method, headers and a body.
srv = start('HTTP/1.1 201 Created\r\nContent-Length: 0\r\n\r\n')!
res = http.request('POST', 'http://127.0.0.1:%{srv.port}/items', {headers: {'Content-Type': 'application/json'}, body: '{"a":1}'})!
t.eq(201, res.status)
req = srv.task.await()!
t.eq(true, req.starts_with('POST /items '))
t.eq(true, req.lower().contains('content-type: application/json\r\n'))
t.eq(1, req.lower().split('content-type:').len() - 1)
t.eq(true, req.lower().contains('content-length: 7\r\n'))
t.eq(true, req.ends_with('\r\n\r\n{"a":1}'))

-- Errors: a time limit, a server that does not speak HTTP, nothing listening, and URLs.
l := net.listen('127.0.0.1', 0)!
hold_port := l.port()
held := spawn hold(move l)
start_t := time.monotonic()
t.eq(error.TimedOut, http.get('http://127.0.0.1:%{hold_port}/', {timeout: time.millis(300)}).unwrap_error())
t.eq(true, (time.monotonic() - start_t).millis() < 1500)
held.await()!
-- A body cut short of its `Content-Length`.
srv = start('HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nsl')!
t.eq(error.BadResponse, http.get('http://127.0.0.1:%{srv.port}/').unwrap_error())
_ = srv.task.await()!
srv = start('this is not http\r\n\r\n')!
t.eq(error.BadResponse, http.get('http://127.0.0.1:%{srv.port}/').unwrap_error())
_ = srv.task.await()!
closed := net.listen('127.0.0.1', 0)!
closed_port := closed.port()
closed.close()
t.eq(error.ConnectionRefused, http.get('http://127.0.0.1:%{closed_port}/').unwrap_error())
t.eq(error.InvalidUrl, http.get('ftp://example.com/').unwrap_error())
t.eq(error.InvalidUrl, http.get('not a url').unwrap_error())
t.eq(error.HostNotFound, http.get('http://no-such-host.invalid/').unwrap_error())
t.eq(error.InvalidArgument, http.request('FETCH', 'http://127.0.0.1/', {}).unwrap_error())
t.eq(error.InvalidArgument, http.get('http://127.0.0.1/', {headers: {'X': 'a\r\nb'}}).unwrap_error())
t.eq(error.InvalidArgument, http.get('http://127.0.0.1/', {headers: {'': 'v'}}).unwrap_error())
t.eq(error.InvalidArgument, http.get('http://127.0.0.1/', {headers: {'A B': 'v'}}).unwrap_error())
t.eq(error.InvalidArgument, http.get('http://127.0.0.1/', {headers: {'Content-Length': '3'}}).unwrap_error())
-- A space or a line break in the URL would start a header of its own.
t.eq(error.InvalidUrl, http.get('http://127.0.0.1/x a\r\nX-Inj: 1').unwrap_error())

-- A body that stops coming before the time limit is up.
l2 := net.listen('127.0.0.1', 0)!
slow_port := l2.port()
slow := spawn trickle(move l2)
t.eq(error.TimedOut, http.get('http://127.0.0.1:%{slow_port}/', {timeout: time.millis(300)}).unwrap_error())
slow.await()!

-- A body in zstd is unpacked.
srv = start('HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nContent-Length: 18\r\n\r\n\x28\xb5\x2f\xfd\x04\x58\x29\x00\x00\x68\x65\x6c\x6c\x6f\xa3\x6d\x9f\x88')!
t.eq('hello', http.get('http://127.0.0.1:%{srv.port}/')!.text()!)
t.eq(true, srv.task.await()!.lower().contains('accept-encoding: zstd'))

-- zstd with compressed blocks reads its tables from a buffer of 2048 bytes, not from the 64 of `std.http`.
zst := encoding.base64_decode('KLUv/WAjAa0GAHIGFhhwbw4gdUOGo3iPJjXi//+LQerSX+mvLyPaGtAU0cPo5ajFuZm+SnzlAF9jqaABli3Uxtk2s1egfOI6BT63' +
    'HWe/5PLm6vWjJdv9STA48aOkzwiinEeueAY/qPHShVrZZzMgRGCYg3xBCBiKEVntBgme5ZxWEj7xOWy1yA0g8MM4NGSnIV3K634z' +
    'irqRlEajYlFyElnHl3OkhfYyDeIontM+d4kxYgNZbh8UMN52idAqS0AR1dUI4LI7rZjjGVsenyLQhfBHInfxTmOam+J0uzq4ag==')!
l3 := net.listen('127.0.0.1', 0)!
port3 := l3.port()
zsrv := spawn serve_bytes(move l3, 'HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nContent-Length: %{zst.len()}\r\n\r\n', zst)
text := http.get('http://127.0.0.1:%{port3}/')!.text()!
t.eq(547, text.len())
t.eq('bc2a7bc859f52990601111614733493f8b9f2d0d0c510afeb3cfe7e6914111ee', hash.sha256(text).hex())
zsrv.await()!

-- A `Location` with a line break would start a header of its own in the next request.
srv = start('HTTP/1.1 302 Found\r\nLocation: /x HTTP/1.1\nX-Inj: 1\r\nContent-Length: 0\r\n\r\n')!
t.eq(error.BadResponse, http.get('http://127.0.0.1:%{srv.port}/').unwrap_error())
_ = srv.task.await()!

-- `POST` without a body goes on with `GET` after 302.
srv = start('HTTP/1.1 302 Found\r\nLocation: /next\r\nContent-Length: 0\r\n\r\n|HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n')!
t.eq(200, http.request('POST', 'http://127.0.0.1:%{srv.port}/', {})!.status)
t.eq(true, srv.task.await()!.split('|')[1].starts_with('GET /next '))

-- 304 has no body, whatever `Content-Length` says.
srv = start('HTTP/1.1 304 Not Modified\r\nContent-Length: 50\r\n\r\n')!
t.eq(304, http.get('http://127.0.0.1:%{srv.port}/')!.status)
_ = srv.task.await()!

-- Credentials do not go on to another host after a redirect, the other headers do.
target := net.listen('127.0.0.1', 0)!
target_port := target.port()
to_target := spawn serve(move target, 'HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n')
srv = start('HTTP/1.1 302 Found\r\nLocation: http://localhost:%{target_port}/\r\nContent-Length: 0\r\n\r\n')!
res = http.get('http://127.0.0.1:%{srv.port}/', {headers: {'Authorization': 'Bearer x', 'Cookie': 'a=1', 'X-Kept': '1',
    'Host': 'virtual.example'}, timeout: time.seconds(10)})!
t.eq(200, res.status)
t.eq('http://localhost:%{target_port}/', res.url)
first := srv.task.await()!.lower()

t.eq(true, first.contains('authorization: bearer x') and first.contains('cookie: a=1'))
second := to_target.await()!.lower()
t.eq(false, second.contains('authorization') or second.contains('cookie'))
t.eq(true, second.contains('x-kept: 1'))
-- A `Host` of the caller names the first server alone.
t.eq(true, first.contains('host: virtual.example'))
t.eq(false, second.contains('virtual.example'))


-- download: a 2xx body goes to the file, through `.part`; another status leaves the file alone.
dir := os.temp_dir()
file := path.join(dir, 'cy-dl-%{os.pid()}.txt')
srv = start('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello')!
res = http.download('http://127.0.0.1:%{srv.port}/', file)!
t.eq(200, res.status)
t.eq(5, res.size)
t.eq(0, res.body.len())
t.eq('hello', os.read_file(file)!)
_ = srv.task.await()!
srv = start('HTTP/1.1 404 Not Found\r\nContent-Length: 4\r\n\r\ngone')!
os.remove_file(file)!
res = http.download('http://127.0.0.1:%{srv.port}/', file)!
t.eq(404, res.status)
t.eq('gone', res.text()!)
t.eq(error.NotFound, os.file_info(file).unwrap_error())
_ = srv.task.await()!

-- A body cut short leaves no file and no part.
l2 := net.listen('127.0.0.1', 0)!
port2 := l2.port()
cut := spawn trickle(move l2)
t.eq(error.TimedOut, http.download('http://127.0.0.1:%{port2}/', file, {timeout: time.millis(300)}).unwrap_error())
t.eq(error.NotFound, os.file_info(file).unwrap_error())
t.eq(error.NotFound, os.file_info(file + '.part').unwrap_error())
cut.await()!

-- 204 has no body and leaves the file alone.
srv = start('HTTP/1.1 204 No Content\r\n\r\n')!
res = http.download('http://127.0.0.1:%{srv.port}/', file)!
t.eq(204, res.status)
t.eq(error.NotFound, os.file_info(file).unwrap_error())
_ = srv.task.await()!

-- A path that is not a regular file is not replaced, and fails before the request.
if meta.system() != .windows:
    t.eq(error.InvalidArgument, http.download('http://127.0.0.1:1/', '/dev/null').unwrap_error())
t.eq(error.IsADirectory, http.download('http://127.0.0.1:1/', dir).unwrap_error())

-- A directory that is not there.
t.eq(error.InvalidArgument, http.download('http://127.0.0.1:1/', '').unwrap_error())
srv = start('HTTP/1.1 200 OK\r\nContent-Length: 1\r\n\r\nx')!
t.eq(error.NotFound, http.download('http://127.0.0.1:%{srv.port}/', path.join(path.join(dir, 'no-such-dir-%{os.pid()}'), 'x')).unwrap_error())
_ = srv.task.await()!

--cytest: pass
