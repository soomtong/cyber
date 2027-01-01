use t 'test'
use http_server
use net
use time

-- Cookies: reading those of a request, setting them in a response, and CSRF tokens.

fn request(cookie str) -> http_server.Request:
    var headers Map[str, str] = {}
    headers['cookie'] = cookie
    return {method: 'GET', path: '/', query: '', headers: move headers}

-- The `Cookie` header, as the server joins two of them with `; `.
req := request('sid=abc123; theme="dark"; sid=other;bad; =x; lang = ko')
t.eq(true, req.cookie('') == none)
t.eq('abc123', req.cookie('sid').?)
t.eq('dark', req.cookie('theme').?)
t.eq('ko', req.cookie('lang').?)
t.eq(true, req.cookie('none') == none)
t.eq(true, req.cookie('bad') == none)
cookies := req.cookies()
t.eq(3, cookies.size())
t.eq('abc123', cookies['sid'])
no_cookie := http_server.Request{method: 'GET', path: '/', query: '', headers: {}}
t.eq(true, no_cookie.cookie('sid') == none)
t.eq(0, no_cookie.cookies().size())

-- `Set-Cookie` values.
t.eq('sid=abc; Path=/; HttpOnly; SameSite=Lax', http_server.Cookie{name: 'sid', value: 'abc'}.text())
full := http_server.Cookie{name: 'a', value: 'b', path: '/app', domain: 'example.com', max_age: 3600, secure: true,
    http_only: false, same_site: .none}
t.eq('a=b; Path=/app; Domain=example.com; Max-Age=3600; Secure; SameSite=None', full.text())
t.eq('gone=; Path=/; Max-Age=0; HttpOnly; SameSite=Strict',
    http_server.Cookie{name: 'gone', value: '', max_age: 0, same_site: .strict}.text())

fn handle(req &http_server.Request) -> !http_server.Response:
    res := http_server.text('ok')
    switch req.path:
        case '/two':
            res.set_cookie({name: 'a', value: '1'})
            res.set_cookie({name: 'b', value: '2', max_age: 60})
        case '/bad_value': res.set_cookie({name: 'a', value: 'x;y'})
        case '/bad_name': res.set_cookie({name: 'a b', value: 'x'})
        case '/bad_site': res.set_cookie({name: 'a', value: 'x', same_site: .none})
        case '/bad_age': res.set_cookie({name: 'a', value: 'x', max_age: -1})
        case '/bad_path': res.set_cookie({name: 'a', value: 'x', path: '/; Domain=evil.com'})
        case '/header': res.headers['Set-Cookie'] = 'a=1'
        case '/bad_tab': res.set_cookie({name: 'a', value: 'x', path: '/a\tb'})
        case '/bad_rel': res.set_cookie({name: 'a', value: 'x', path: 'app'})
        case '/bad_domain': res.set_cookie({name: 'a', value: 'x', domain: 'exämple.com'})
        case '/bad_domain2': res.set_cookie({name: 'a', value: 'x', domain: '.example.com, x'})
        case '/bad_secure': res.set_cookie({name: '__Secure-a', value: 'x'})
        case '/bad_host': res.set_cookie({name: '__Host-a', value: 'x', secure: true, domain: 'example.com'})
        case '/prefixes':
            res.set_cookie({name: '__Host-sid', value: 'x', secure: true})
            res.set_cookie({name: '__secure-b', value: 'y', secure: true, path: '/app', domain: '.example.com'})
            res.delete_cookie('old')
        else: pass
    return res

fn send(port int, path str) -> !str:
    conn := net.connect('127.0.0.1', port)!
    conn.set_timeout(time.seconds(10))!
    conn.write('GET ' + path + ' HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n')!
    var res []byte = {}
    buf := []byte(4096, 0)
    while:
        n := conn.read(buf.span()) !else 0
        if n == 0:
            return str(res)
        res += buf[0..n]

fn client(port int) -> !void:
    res := send(port, '/two')!
    t.eq(true, res.contains('\r\nSet-Cookie: a=1; Path=/; HttpOnly; SameSite=Lax\r\nSet-Cookie: b=2; Path=/; Max-Age=60; HttpOnly; SameSite=Lax\r\n'))
    res = send(port, '/prefixes')!
    t.eq(true, res.starts_with('HTTP/1.1 200 '))
    t.eq(true, res.contains('\r\nSet-Cookie: __Host-sid=x; Path=/; Secure; HttpOnly; SameSite=Lax\r\n'))
    t.eq(true, res.contains('\r\nSet-Cookie: __secure-b=y; Path=/app; Domain=.example.com; Secure; HttpOnly; SameSite=Lax\r\n'))
    t.eq(true, res.contains('\r\nSet-Cookie: old=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax\r\n'))
    for {'/bad_value', '/bad_name', '/bad_site', '/bad_age', '/bad_path', '/header', '/bad_tab', '/bad_rel',
            '/bad_domain', '/bad_domain2', '/bad_secure', '/bad_host'} |path|:
        res = send(port, path)!
        t.eq(true, res.starts_with('HTTP/1.1 500 '))
        t.eq(false, res.contains('Set-Cookie'))

fn run_client(port int):
    client(port) !else |err|:
        panic('client: %{err}')

l := net.listen('127.0.0.1', 0)!
stop := spawn run_client(l.port())
http_server.serve(move l, handle, {stop: stop})!

-- CSRF tokens: bound to a secret and a session, and good for a time.
secret := 'a secret of 32 bytes, not in git'
token := http_server.csrf_token(secret, 'session-1')
t.eq(true, http_server.csrf_verify(token, secret, 'session-1'))
t.eq(false, http_server.csrf_verify(token, secret, 'session-2'))
t.eq(false, http_server.csrf_verify(token, 'another secret of 32 bytes.....', 'session-1'))
t.eq(false, http_server.csrf_verify(token + 'x', secret, 'session-1'))
t.eq(false, http_server.csrf_verify('', secret, 'session-1'))
t.eq(false, http_server.csrf_verify('a.b.c', secret, 'session-1'))
t.eq(true, token != http_server.csrf_token(secret, 'session-1'))
-- The session length goes in the message, so `1:` + `2` is not `12` + ``.
t.eq(false, http_server.csrf_verify(http_server.csrf_token(secret, 'ab'), secret, 'a'))
-- A token whose time is past `max_age`, and one that claims a time in the future.
parts := token.split('.')
t.eq(3, parts.len())
t.eq(true, http_server.csrf_verify(token, secret, 'session-1', time.seconds(5)))
t.eq(false, http_server.csrf_verify(token, secret, 'session-1', time.seconds(-1)))
t.eq(false, http_server.csrf_verify('%{parts[0]}.%{int.parse(parts[1])! + 3600}.%{parts[2]}', secret, 'session-1'))

--cytest: pass
