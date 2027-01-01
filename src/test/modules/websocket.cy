use encoding
use hash
use net
use t 'test'
use time
use websocket

-- The client against a server in a thread that behaves by the path of the request.

type Peer:
    with NoCopy
    conn  net.Conn
    buf   []byte = {}

fn (&&Peer) need(n int) -> !void:
    chunk := [4096]byte(0)
    while self.buf.len() < n:
        k := self.conn.read(chunk[..])!
        if k == 0:
            return error.EndOfStream
        self.buf += chunk[..k]

fn (&&Peer) take(n int) -> ![]byte:
    self.need(n)!
    var out []byte = {}
    out += self.buf[..n]
    self.buf = self.buf[n..]
    return out

-- The request head, up to the empty line.
fn (&&Peer) head() -> !str:
    while:
        text := str(self.buf)
        if text.index('\r\n\r\n') |i|:
            self.buf = self.buf[i + 4..]
            return text[..i]
        self.need(self.buf.len() + 1)!
    return ''

type Got:
    op   int
    data []byte

-- A frame of the client, unmasked. It must be masked.
fn (&&Peer) frame() -> !Got:
    h := self.take(2)!
    op := int(h[0]) && 0x0f
    if int(h[1]) && 0x80 == 0:
        return error.InvalidArgument
    len := int(h[1]) && 0x7f
    if len == 126:
        l := self.take(2)!
        len = int(l[0]) * 256 + int(l[1])
    else len == 127:
        l := self.take(8)!
        len = 0
        for 0..8 |i|:
            len = len * 256 + int(l[i])
    mask := self.take(4)!
    data := self.take(len)!
    for 0..len |i|:
        data[i] = data[i] ~ mask[i && 3]
    return {op: op, data: data}

fn frame(op int, data []byte, fin bool) -> []byte:
    var out []byte = {byte(if (fin) 0x80 else 0) || byte(op)}
    if data.len() < 126:
        out << byte(data.len())
    else data.len() < 65536:
        out << 126
        out << byte(data.len() >> 8)
        out << byte(data.len() && 0xff)
    else:
        out << 127
        for 0..8 |i|:
            out << byte((data.len() >> (56 - 8 * i)) && 0xff)
    out += data
    return out

fn close_frame(code int, reason str) -> []byte:
    var data []byte = {byte(code >> 8), byte(code && 0xff)}
    data += reason.to_bytes()
    return frame(8, data, true)

fn accept_of(head str) -> str:
    for head.split('\r\n') |line|:
        if line.lower().starts_with('sec-websocket-key:'):
            key := line.split_once(':').?.after.trim()
            return encoding.base64_encode(hash.sha1(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').bytes)
    return ''

fn ok_head(accept str, extra str) -> str:
    return 'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %{accept}\r\n%{extra}\r\n'

fn serve_one(p &&Peer, log &&[]str) -> !void:
    head := p.head()!
    path := head.split(' ')[1]
    accept := accept_of(head)
    switch path:
        case '/404':
            p.conn.write('HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n')!
        case '/badaccept':
            p.conn.write(ok_head('AAAA', ''))!
        case '/proto':
            p.conn.write(ok_head(accept, 'Sec-WebSocket-Protocol: chat\r\n'))!
            log << if (head.contains('Sec-WebSocket-Protocol: chat, superchat')) 'offered' else 'not offered'
            log << if (head.contains('X-Token: abc')) 'header' else 'no header'
        case '/badproto':
            p.conn.write(ok_head(accept, 'Sec-WebSocket-Protocol: evil\r\n'))!
        case '/echo':
            -- The first frame comes with the head.
            var first []byte = ok_head(accept, '').to_bytes()
            first += frame(1, 'welcome'.to_bytes(), true)
            p.conn.write(first)!
            -- A ping, an unasked pong, and a text in two pieces with a ping between them.
            p.conn.write(frame(9, 'p1'.to_bytes(), true))!
            p.conn.write(frame(10, ''.to_bytes(), true))!
            p.conn.write(frame(1, 'hel'.to_bytes(), false))!
            p.conn.write(frame(9, 'p2'.to_bytes(), true))!
            p.conn.write(frame(0, 'lo'.to_bytes(), true))!
            while:
                f := p.frame()!
                switch f.op:
                    case 8:
                        log << 'close %{int(f.data[0]) * 256 + int(f.data[1])}'
                        p.conn.write(frame(8, f.data, true))!
                        return
                    case 9:
                        log << 'ping %{str(f.data)}'
                        p.conn.write(frame(10, f.data, true))!
                    case 10:
                        log << 'pong %{str(f.data)}'
                    else:
                        p.conn.write(frame(f.op, f.data, true))!
        case '/masked':
            p.conn.write(ok_head(accept, ''))!
            p.conn.write([]byte{0x81, 0x81, 1, 2, 3, 4, 0x61})!
            f := p.frame()!
            log << 'masked %{f.op} %{int(f.data[0]) * 256 + int(f.data[1])}'
        case '/big':
            p.conn.write(ok_head(accept, ''))!
            p.conn.write(frame(2, []byte(2000, 7), true))!
            f := p.frame()!
            log << 'big %{int(f.data[0]) * 256 + int(f.data[1])}'
        case '/utf8':
            p.conn.write(ok_head(accept, ''))!
            p.conn.write(frame(1, []byte{0xff, 0xfe}, true))!
            f := p.frame()!
            log << 'utf8 %{int(f.data[0]) * 256 + int(f.data[1])}'
        case '/close':
            p.conn.write(ok_head(accept, ''))!
            p.conn.write(close_frame(4001, 'bye'))!
            f := p.frame()!
            log << 'echo %{int(f.data[0]) * 256 + int(f.data[1])}'
        case '/badclose':
            p.conn.write(ok_head(accept, ''))!
            p.conn.write(close_frame(1005, ''))!
            _ = p.frame()!
        case '/drop':
            p.conn.write(ok_head(accept, ''))!
        case '/slow':
            p.conn.write(ok_head(accept, ''))!
            time.sleep(time.millis(300))
            p.conn.write(frame(1, 'late'.to_bytes(), true))!
            _ = p.frame()!
        case '/fragslow':
            p.conn.write(ok_head(accept, ''))!
            p.conn.write(frame(1, 'par'.to_bytes(), false))!
            time.sleep(time.millis(300))
            p.conn.write(frame(0, 'ts'.to_bytes(), true))!
            _ = p.frame()!
        case '/ctl':
            -- A close reason longer than `max_message`, which a control frame is not held to.
            p.conn.write(ok_head(accept, ''))!
            p.conn.write(close_frame(1000, 'a reason of 24 bytes....'))!
            _ = p.frame()!
        case '/control':
            p.conn.write(ok_head(accept, ''))!
            -- A ping in pieces.
            p.conn.write(frame(9, 'x'.to_bytes(), false))!
            _ = p.frame()!
        else:
            p.conn.write('HTTP/1.1 400 Bad Request\r\n\r\n')!

fn serve(l net.Listener, n int) -> str:
    var log []str = {}
    for 0..n:
        conn := l.accept() !else |err|:
            return 'failed: %{err}'
        p := Peer{conn: move conn}
        serve_one(&&p, &&log) !else |err|:
            log << 'error %{err}'
    return log.join('\n')

l := net.listen('127.0.0.1', 0)!
base := 'ws://127.0.0.1:%{l.port()}'
server := spawn serve(move l, 16)

fn connect_error(url str) -> str:
    var diag websocket.Diag = {}
    _ = websocket.connect(url, {}, &&diag) !else |e|:
        return '%{e}: %{diag.msg}'
    return 'ok'

t.eq('error.Handshake: The server answered 404 Not Found.', connect_error(base + '/404'))
t.eq('error.Handshake: The `Sec-WebSocket-Accept` of the response does not match the key.', connect_error(base + '/badaccept'))
t.eq('error.Handshake: The server chose the subprotocol `evil`, which the request did not offer.', connect_error(base + '/badproto'))

pws := websocket.connect(base + '/proto', {protocols: {'chat', 'superchat'}, headers: {'X-Token': 'abc'}})!
t.eq('chat', pws.protocol())
pws.close()!

ws := websocket.connect(base + '/echo')!
t.eq('welcome', ws.recv()!.?.text())
-- The pieces come as one message; the pings are answered on the way.
m := ws.recv()!.?
t.eq(websocket.Kind.text, m.kind)
t.eq('hello', m.text())
ws.send('ünïcode')!
t.eq('ünïcode', ws.recv()!.?.text())
ws.send([]byte{0, 1, 2})!
b := ws.recv()!.?
t.eq(websocket.Kind.binary, b.kind)
t.eq([]byte{0, 1, 2}, b.data)
ws.send('y'.repeat(70000))!
t.eq(70000, ws.recv()!.?.data.len())
ws.ping('hi'.to_bytes())!
ws.send('after ping')!
t.eq('after ping', ws.recv()!.?.text())
ws.close()!
t.eq(1000, ws.close_code())
t.eq(error.Closed, ws.send('x').unwrap_error())
t.assert(ws.recv()! == none)

fn recv_error(url str, opts websocket.Options) -> str:
    ws := websocket.connect(url, opts) !else |e|:
        return 'connect %{e}'
    _ = ws.recv() !else |e|:
        return '%{e} %{ws.close_code()}'
    return 'ok %{ws.close_code()}'

t.eq('error.Protocol 1006', recv_error(base + '/masked', {}))
t.eq('error.TooLarge 1006', recv_error(base + '/big', {max_message: 1000}))
t.eq('error.Protocol 1006', recv_error(base + '/utf8', {}))
t.eq('error.Protocol 1006', recv_error(base + '/badclose', {}))
t.eq('error.Closed 1006', recv_error(base + '/drop', {}))
t.eq('error.Protocol 1006', recv_error(base + '/control', {}))

-- After an error, `recv` keeps giving `error.Closed`; `none` is for a close frame.
ews := websocket.connect(base + '/drop')!
t.eq(error.Closed, ews.recv().unwrap_error())
t.eq(error.Closed, ews.recv().unwrap_error())

-- A message in pieces goes on after a timeout.
fws := websocket.connect(base + '/fragslow')!
fws.set_timeout(time.millis(100))
t.eq(error.TimedOut, fws.recv().unwrap_error())
fws.set_timeout(none)
t.eq('parts', fws.recv()!.?.text())
fws.close()!

lws := websocket.connect(base + '/ctl', {max_message: 10})!
t.assert(lws.recv()! == none)
t.eq('a reason of 24 bytes....', lws.close_reason())

cws := websocket.connect(base + '/close')!
t.assert(cws.recv()! == none)
t.eq(4001, cws.close_code())
t.eq('bye', cws.close_reason())

sws := websocket.connect(base + '/slow')!
sws.set_timeout(time.millis(50))
t.eq(error.TimedOut, sws.recv().unwrap_error())
sws.set_timeout(none)
t.eq('late', sws.recv()!.?.text())
sws.close()!

t.eq('offered\nheader\npong p1\npong p2\nping hi\nclose 1000\nmasked 8 1002\nbig 1009\nutf8 1007\necho 4001', server.await())

-- URLs that cannot be used.
t.eq('error.InvalidUrl: Expected a `ws://` or `wss://` URL, found the scheme `http`.', connect_error('http://example.com/'))
t.eq('error.InvalidUrl: A WebSocket URL has no fragment (`#...`).', connect_error('ws://example.com/#x'))

--cytest: pass
