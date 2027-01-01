use encoding
use hash
use net
use os
use random
use time
use tls
use url

--| WebSocket clients (RFC 6455): `connect` to a `ws://` or `wss://` URL, `send` text or bytes, and `recv` messages
--| until the server closes.
--| ```cy
--| use websocket
--|
--| ws := websocket.connect('wss://echo.example.com/socket')!
--| ws.send('hello')!
--| while ws.recv()! |msg|:
--|     print(msg.text())
--| ws.close()!
--| ```
--| `recv` answers the pings of the server and gives `none` when the server closes, with its code in `close_code()`.
--| A message comes whole: the frames of one are joined, up to `Options.max_message` bytes. It is like Python's
--| `websockets.sync.client`, Go's `nhooyr.io/websocket` and the `WebSocket` of Node and Bun, without events: a fiber
--| that calls `recv` waits without blocking others.

--| The errors besides those of `os.Error` (`ConnectionRefused`, `TimedOut`, ...) and `tls.TlsError`.
type WsError error:
    --| The URL is not `ws://host/...` or `wss://host/...`, or it has a fragment (`#...`).
    case InvalidUrl
    --| The server did not take the WebSocket: an HTTP status other than 101, or a response that RFC 6455 rejects.
    --| `Diag.msg` of `connect` tells which.
    case Handshake
    --| The server broke the protocol: a masked or reserved frame, a control frame in pieces, a text message that is not
    --| UTF-8, or a close code that is not allowed. The connection is closed with code 1002 or 1007.
    case Protocol
    --| A message longer than `Options.max_message`. The connection is closed with code 1009.
    case TooLarge
    --| The connection is closed: by `close`, by the server, or without a close frame. `send` after that gives it too.
    case Closed

type Error = os.Error || WsError || tls.TlsError

--| How to connect.
type Options:
    --| Headers to send with the request, such as `Authorization` or `Origin`. Those that the handshake sets (`Host`,
    --| `Upgrade`, `Connection` and `Sec-WebSocket-*`) panic.
    headers     Map[str, str] = {}
    --| The subprotocols to offer (`Sec-WebSocket-Protocol`), in order of preference. `protocol()` tells the one that the
    --| server chose.
    protocols   []str = {}
    --| The longest time for the connection and the handshake together. `none` waits as long as the OS does.
    timeout     ?time.Duration = time.seconds(30)
    --| The most bytes of one message that `recv` takes, 16 MiB by default.
    max_message int = 16 << 20
    --| How a `wss://` connection trusts the server.
    tls         tls.Options = {}

--| Why `connect` failed, for `error.Handshake` and `error.InvalidUrl`.
type Diag:
    msg str = ''

--| The kind of a message.
type Kind enum:
    case text
    case binary

--| A message from the server.
type Message:
    kind Kind
    data []byte

--| The data as text. The data of a `.text` message was checked to be UTF-8; that of a `.binary` one is taken as it is.
fn (&Message) text() -> str:
    return str(self.data)

--| A WebSocket connection.
type WebSocket:
    with NoCopy
    -sock     net.Conn
    -session  ?^tls.Session = none
    -- Plaintext that came and was not read yet, from `start` to `end`.
    -buf      []byte
    -start    int = 0
    -end      int = 0
    -raw      []byte = {}
    -max      int
    -timeout  ?time.Duration = none
    -deadline ?time.Duration = none
    -- The deadline of a write: none, or the end of the handshake or of `close`.
    -write_deadline ?time.Duration = none
    -- A message in pieces: its kind (-1 for none) and the data so far, kept across a timeout of `recv`.
    -msg_kind int = -1
    -msg_data []byte = {}
    -- Whether the TLS session of the server ended, after the plaintext that came with its end.
    -tls_eof  bool = false
    -- Whether a close frame was sent, whether one came, and whether the connection is over.
    -sent_close bool = false
    -got_close bool = false
    -done     bool = false
    -code     int = 0
    -reason   str = ''
    -chosen   str = ''

--| The GUID of RFC 6455 that the server appends to the key.
-const Guid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'

--| Opens a WebSocket to `url`: `ws://host[:port]/path` or `wss://...` for one over TLS.
fn connect(url_text str) -> Error!WebSocket:
    var diag Diag = {}
    return connect(url_text, {}, &&diag)

fn connect(url_text str, opts Options) -> Error!WebSocket:
    var diag Diag = {}
    return connect(url_text, opts, &&diag)

--| `connect` that tells in `diag` why the handshake failed, such as `The server answered 401 Unauthorized.`.
fn connect(url_text str, opts Options, diag &&Diag) -> Error!WebSocket:
    diag.msg = ''
    if opts.max_message < 1:
        panic('Expected a `max_message` above 0, found %{opts.max_message}.')
    check_headers(&opts.headers)
    check_protocols(&opts.protocols)
    u := url.parse(url_text) !else:
        diag.msg = 'The URL does not parse.'
        return error.InvalidUrl
    secure := u.scheme == 'wss'
    if u.scheme != 'ws' and !secure:
        diag.msg = 'Expected a `ws://` or `wss://` URL, found the scheme `%{u.scheme}`.'
        return error.InvalidUrl
    host := u.host ?else ''
    if host.len() == 0:
        diag.msg = 'The URL has no host.'
        return error.InvalidUrl
    if u.fragment != none:
        diag.msg = 'A WebSocket URL has no fragment (`#...`).'
        return error.InvalidUrl
    default_port := if (secure) 443 else 80
    port := u.port ?else default_port
    deadline := deadline_of(opts.timeout)
    conn := net.connect(host, port, {timeout: left(deadline)!})!
    ws := WebSocket{sock: move conn, buf: []byte(4096, 0), max: opts.max_message, deadline: deadline,
        write_deadline: deadline}
    if secure:
        ws.start_tls(host, opts.tls)!
    key := encoding.base64_encode(random.secure_bytes(16))
    ws.write_raw(request(&u, host, port, default_port, key, &opts).to_bytes())!
    ws.read_handshake(key, &opts, diag)!
    ws.deadline = none
    ws.write_deadline = none
    return ws

-fn deadline_of(timeout ?time.Duration) -> ?time.Duration:
    t := timeout ?else return none
    return time.monotonic() + t

-fn left(deadline ?time.Duration) -> Error!?time.Duration:
    d := deadline ?else return none
    rest := d - time.monotonic()
    if rest <= time.nanos(0):
        return error.TimedOut
    return rest

-fn check_headers(headers &Map[str, str]):
    for headers |e|:
        name := e.key.lower()
        if name == 'host' or name == 'upgrade' or name == 'connection' or name.starts_with('sec-websocket-'):
            panic('The header `%{e.key}` is set by the handshake. Use `Options.protocols` for subprotocols.')
        if !is_token(e.key):
            panic('The header name `%{e.key}` is not an HTTP token.')
        for 0..e.value.len() |i|:
            b := e.value[i]
            if (b < 0x20 and b != byte('\t')) or b == 0x7f:
                panic('The value of the header `%{e.key}` has a control character, such as a line break.')

-fn check_protocols(protocols &[]str):
    for protocols |i, p|:
        if !is_token(p):
            panic('The subprotocol `%{p}` is not an HTTP token.')
        for protocols[..i] |q|:
            if q == p:
                panic('The subprotocol `%{p}` is offered twice.')

-fn is_token(s str) -> bool:
    if s.len() == 0:
        return false
    for 0..s.len() |i|:
        b := s[i]
        ok := (b >= byte('a') and b <= byte('z')) or (b >= byte('A') and b <= byte('Z')) or (b >= byte('0') and b <= byte('9'))
        if !ok and !"!#$%&'*+-.^_`|~".contains(str([]byte{b})):
            return false
    return true

-fn request(u &url.Url, host str, port int, default_port int, key str, opts &Options) -> str:
    target := if (u.path == '') '/' else u.path
    if u.query |q|:
        target += '?' + q
    target = escape_high(target)
    host_text := if (host.contains(':')) '[%{host}]' else host
    if port != default_port:
        host_text += ':%{port}'
    var lines []str = {
        'GET %{target} HTTP/1.1',
        'Host: %{host_text}',
        'Upgrade: websocket',
        'Connection: Upgrade',
        'Sec-WebSocket-Key: %{key}',
        'Sec-WebSocket-Version: 13',
    }
    if opts.protocols.len() > 0:
        lines << 'Sec-WebSocket-Protocol: %{opts.protocols.join(', ')}'
    if u.user |user|:
        has_auth := false
        for opts.headers |e|:
            if e.key.lower() == 'authorization':
                has_auth = true
        if !has_auth:
            pass_text := u.password ?else ''
            name := url.decode_component(user) !else user
            secret := url.decode_component(pass_text) !else pass_text
            cred := encoding.base64_encode(name + ':' + secret)
            lines << 'Authorization: Basic %{cred}'
    for opts.headers |e|:
        lines << '%{e.key}: %{e.value}'
    return lines.join('\r\n') + '\r\n\r\n'

-- The text with each byte from 0x80 as `%XX`, for a request line.
-fn escape_high(s str) -> str:
    var out []byte = {}
    hex := '0123456789ABCDEF'
    for 0..s.len() |i|:
        b := s[i]
        if b >= 0x80:
            out << byte('%')
            out << hex[int(b) >> 4]
            out << hex[int(b) && 15]
        else:
            out << b
    return str(out)

-- The most bytes of the response to the handshake.
-const MaxHead = 16 * 1024

-fn (&&WebSocket) read_handshake(key str, opts &Options, diag &&Diag) -> Error!void:
    -- The head ends at the first empty line. Bytes after it are frames already. A search goes on where the last one
    -- stopped.
    from := 0
    while:
        if find_end(self.buf[self.start..self.end], from) |n|:
            head := str(self.buf[self.start..self.start + n])
            self.start += n + 4
            return self.check_response(head, key, opts, diag)
        if self.end - self.start > MaxHead:
            diag.msg = 'The response to the handshake is longer than 16 KiB.'
            return error.Handshake
        from = if (self.end - self.start > 3) self.end - self.start - 3 else 0
        self.fill(self.end - self.start + 1)!

-fn find_end(b [&const]byte, from int) -> ?int:
    if b.len() < 4:
        return none
    for from..b.len() - 3 |i|:
        if b[i] == byte('\r') and b[i + 1] == byte('\n') and b[i + 2] == byte('\r') and b[i + 3] == byte('\n'):
            return i
    return none

-fn (&&WebSocket) check_response(head str, key str, opts &Options, diag &&Diag) -> Error!void:
    lines := head.split('\r\n')
    status := lines[0].split(' ')
    if status.len() < 2 or status[0] != 'HTTP/1.1':
        diag.msg = 'The response is not HTTP: `%{clip(lines[0])}`.'
        return error.Handshake
    if status[1] != '101':
        diag.msg = 'The server answered %{clip(lines[0][status[0].len() + 1..])}.'
        return error.Handshake
    headers := Map[str, str]{}
    for lines[1..] |line|:
        -- A line folded onto the one before, or a name with white space before its colon, is not a header (RFC 9112).
        if line.starts_with(' ') or line.starts_with('\t'):
            continue
        p := line.split_once(':') ?else continue
        if p.before.contains(' ') or p.before.contains('\t'):
            continue
        name := p.before.lower()
        value := p.after.trim()
        if headers.get(name) |old|:
            headers[name] = old + ', ' + value
        else:
            headers[name] = value
    upgrade := headers.get('upgrade') ?else ''
    if upgrade.lower() != 'websocket':
        diag.msg = 'The response has no `Upgrade: websocket`.'
        return error.Handshake
    connection := headers.get('connection') ?else ''
    has_upgrade := false
    for connection.split(',') |t|:
        if t.trim().lower() == 'upgrade':
            has_upgrade = true
    if !has_upgrade:
        diag.msg = 'The response has no `Connection: Upgrade`.'
        return error.Handshake
    want := encoding.base64_encode(hash.sha1(key + Guid).bytes)
    if (headers.get('sec-websocket-accept') ?else '') != want:
        diag.msg = 'The `Sec-WebSocket-Accept` of the response does not match the key.'
        return error.Handshake
    if headers.get('sec-websocket-extensions') != none:
        diag.msg = 'The server chose an extension, which the request did not offer.'
        return error.Handshake
    if headers.get('sec-websocket-protocol') |p|:
        offered := false
        for opts.protocols |o|:
            if o == p:
                offered = true
        if !offered:
            diag.msg = 'The server chose the subprotocol `%{clip(p)}`, which the request did not offer.'
            return error.Handshake
        self.chosen = p

-- Up to 80 bytes of text from the server, with what is not printable ASCII as `?`, so that it is safe in a log.
-fn clip(s str) -> str:
    var out []byte = {}
    for 0..s.len() |i|:
        if i == 80:
            return str(out) + '...'
        b := s[i]
        out << if (b >= 0x20 and b < 0x7f) b else byte('?')
    return str(out)

--| The subprotocol that the server chose, or `''`.
fn (&WebSocket) protocol() -> str:
    return self.chosen

--| The code of the close frame of the server, such as 1000 for a normal close. 1005 when its frame had no code, 1006
--| when the connection ended without one, also when the client closed it for an error of the server (`error.Protocol`,
--| `error.TooLarge`), and 0 while it is open.
fn (&WebSocket) close_code() -> int:
    return self.code

--| The reason of the close frame of the server.
fn (&WebSocket) close_reason() -> str:
    return self.reason

--| How long `recv` waits for a message before `error.TimedOut`. `none`, the default, waits as long as it takes. The
--| connection stays usable after a timeout.
fn (&&WebSocket) set_timeout(timeout ?time.Duration):
    self.timeout = timeout

--| Sends a text message.
fn (&&WebSocket) send(text str) -> Error!void:
    _ = str.from_utf8(text.span()) !else:
        panic('The text is not UTF-8. Send it as bytes for a binary message.')
    self.send_frame(1, text.span())!

--| Sends a binary message.
fn (&&WebSocket) send(data [&const]byte) -> Error!void:
    self.send_frame(2, data)!

--| Sends a ping. The server answers with a pong, which `recv` takes without giving it.
fn (&&WebSocket) ping() -> Error!void:
    self.send_frame(9, ''.span())!

--| Sends a ping with up to 125 bytes of data.
fn (&&WebSocket) ping(data [&const]byte) -> Error!void:
    if data.len() > 125:
        panic('A ping holds at most 125 bytes, found %{data.len()}.')
    self.send_frame(9, data)!

--| Waits for the next message. `none` when the server closed the connection with a close frame, which `recv` answers.
--| Pings are answered and pongs dropped on the way. After `error.TimedOut` a message in pieces goes on with the next
--| `recv`.
fn (&&WebSocket) recv() -> Error!?Message:
    if self.done:
        if self.got_close:
            return none
        return error.Closed
    self.deadline = deadline_of(self.timeout)
    while:
        f := self.read_frame(self.max - self.msg_data.len())!
        switch f.op:
            case 9:
                if !self.sent_close:
                    self.send_frame(10, f.data)!
                continue
            case 10:
                continue
            case 8:
                self.on_close(f.data)!
                return none
            case 0:
                if self.msg_kind < 0:
                    return self.fail(1002, error.Protocol)
            case 1, 2:
                if self.msg_kind >= 0:
                    return self.fail(1002, error.Protocol)
                self.msg_kind = f.op
            else:
                return self.fail(1002, error.Protocol)
        self.msg_data += f.data
        if f.fin:
            kind := self.msg_kind
            data := self.msg_data
            self.msg_kind = -1
            self.msg_data = {}
            if kind == 1:
                _ = str.from_utf8(data.span()) !else:
                    return self.fail(1007, error.Protocol)
            return Message{kind: if (kind == 1) Kind.text else Kind.binary, data: data}
    return none

--| Closes the connection with code 1000: sends a close frame, waits a moment for that of the server, and closes the
--| socket.
fn (&&WebSocket) close() -> Error!void:
    self.close(1000, '')!

--| Closes with `code` (1000, or 3000 to 4999 for an application) and a reason of up to 123 bytes.
fn (&&WebSocket) close(code int, reason str) -> Error!void:
    if code != 1000 and (code < 3000 or code > 4999):
        panic('Expected the close code 1000 or 3000 to 4999, found %{code}.')
    if reason.len() > 123:
        panic('A close reason holds at most 123 bytes, found %{reason.len()}.')
    if self.done:
        return
    -- Sending and waiting for the close frame of the server, dropping the messages before it, take 2 seconds at most.
    end := time.monotonic() + time.seconds(2)
    self.deadline = end
    self.write_deadline = end
    if !self.sent_close:
        self.send_close(code, reason) !else:
            self.finish()
            return
    while !self.done:
        f := self.read_frame(self.max) !else:
            break
        if f.op == 8:
            self.on_close(f.data) !else:
                break
    self.finish()

-- A frame from the server.
-type Frame:
    fin  bool
    op   int
    data []byte

-- Reads a frame whose data, if it is a data frame, is at most `budget` bytes.
-fn (&&WebSocket) read_frame(budget int) -> Error!Frame:
    self.fill(2)!
    b0 := int(self.buf[self.start])
    b1 := int(self.buf[self.start + 1])
    -- Reserved bits need an extension, and a server does not mask.
    if b0 && 0x70 != 0 or b1 && 0x80 != 0:
        return self.fail(1002, error.Protocol)
    op := b0 && 0x0f
    fin := b0 && 0x80 != 0
    len := b1 && 0x7f
    head := 2
    if len == 126:
        self.fill(4)!
        len = int(self.buf[self.start + 2]) * 256 + int(self.buf[self.start + 3])
        head = 4
    else len == 127:
        self.fill(10)!
        if self.buf[self.start + 2] >= 0x80:
            return self.fail(1002, error.Protocol)
        len = 0
        for 2..10 |i|:
            -- More than 2^40 cannot be read, and fails the limit.
            if len > 1 << 40:
                return self.fail(1009, error.TooLarge)
            len = len * 256 + int(self.buf[self.start + i])
        head = 10
    if op >= 8:
        if !fin or len > 125:
            return self.fail(1002, error.Protocol)
    else len > budget:
        return self.fail(1009, error.TooLarge)
    self.fill(head + len)!
    var data []byte = {}
    data += self.buf[self.start + head..self.start + head + len]
    self.start += head + len
    return Frame{fin: fin, op: op, data: data}

-- Answers the close frame of the server and ends the connection.
-fn (&&WebSocket) on_close(data []byte) -> Error!void:
    code := 1005
    reason := ''
    if data.len() == 1:
        return self.fail(1002, error.Protocol)
    if data.len() >= 2:
        code = int(data[0]) * 256 + int(data[1])
        -- 1004, 1005, 1006 and 1015 are never sent, and codes below 1000 or from 1016 to 2999 are not defined.
        if code < 1000 or code == 1004 or code == 1005 or code == 1006 or (code > 1014 and code < 3000) or code > 4999:
            return self.fail(1002, error.Protocol)
        reason = str.from_utf8(data[2..]) !else:
            return self.fail(1007, error.Protocol)
    self.code = code
    self.reason = reason
    self.got_close = true
    if !self.sent_close:
        -- Echo the code, as RFC 6455 asks, within 2 seconds.
        self.write_deadline = time.monotonic() + time.seconds(2)
        self.send_close(if (code == 1005) 0 else code, '') !else:
            pass
    self.finish()

-- Sends a close frame with `code` and ends the connection on an error of the server.
-fn (&&WebSocket) fail(code int, err Error) -> Error:
    if !self.sent_close and !self.done:
        self.write_deadline = time.monotonic() + time.seconds(2)
        self.send_close(code, '') !else:
            pass
    self.finish()
    return err

-fn (&&WebSocket) send_close(code int, reason str) -> Error!void:
    var data []byte = {}
    if code != 0:
        data << byte(code >> 8)
        data << byte(code && 0xff)
        data += reason.to_bytes()
    self.send_frame(8, data.span())!
    self.sent_close = true

-- Ends the connection and closes the socket. The close code is 1006 unless a close frame came.
-fn (&&WebSocket) finish():
    if self.done:
        return
    self.done = true
    if self.code == 0:
        self.code = 1006
    self.msg_data = {}
    self.sock.close()

-- Sends one frame, masked with a new key as a client must.
-fn (&&WebSocket) send_frame(op int, data [&const]byte) -> Error!void:
    if self.done or (self.sent_close and op != 8):
        return error.Closed
    var f []byte = {byte(0x80 || op)}
    n := data.len()
    if n < 126:
        f << byte(0x80 || n)
    else n < 65536:
        f << byte(0x80 || 126)
        f << byte(n >> 8)
        f << byte(n && 0xff)
    else:
        f << byte(0x80 || 127)
        for 0..8 |i|:
            f << byte((n >> (56 - 8 * i)) && 0xff)
    mask := random.secure_bytes(4)
    f += mask
    start := f.len()
    f += data
    for 0..n |i|:
        f[start + i] = f[start + i] ~ mask[i && 3]
    self.write_raw(f)!

-- Writes within `write_deadline`. A failed write ends the connection, since a frame may be cut.
-fn (&&WebSocket) write_raw(data []byte) -> Error!void:
    self.write_out(data) !else |err|:
        self.finish()
        return err

-fn (&&WebSocket) write_out(data []byte) -> Error!void:
    self.sock.set_timeout(left(self.write_deadline)!)!
    if self.session |s|:
        self.sock.write(s.*.encrypt(data)!)!
    else:
        self.sock.write(data)!

-- Makes `n` bytes ready from `start`.
-fn (&&WebSocket) fill(n int) -> Error!void:
    if self.end - self.start >= n:
        return
    if self.start > 0:
        rest := self.end - self.start
        for 0..rest |i|:
            self.buf[i] = self.buf[self.start + i]
        self.start = 0
        self.end = rest
    if n > self.buf.len():
        -- Grows by doubling for small steps, as the head of the handshake takes, and to `n` for a long frame.
        size := self.buf.len() * 2
        if size < n:
            size = n
        else size > n + 64 * 1024:
            size = n + 64 * 1024
        self.buf += []byte(size - self.buf.len(), 0)
    while self.end < n:
        if self.session |s|:
            if self.tls_eof:
                return self.gone()
            if self.raw.len() == 0:
                self.raw = []byte(16 * 1024 + 64, 0)
            got := self.read_sock(self.raw[..])!
            plain := s.*.decrypt(self.raw[0..got]) !else |err|:
                self.finish()
                return err
            -- The plaintext before the end of the session still counts.
            if plain.closed:
                self.tls_eof = true
            if self.end + plain.data.len() > self.buf.len():
                self.buf += []byte(self.end + plain.data.len() - self.buf.len(), 0)
            for plain.data |i, b|:
                self.buf[self.end + i] = b
            self.end += plain.data.len()
        else:
            self.end += self.read_sock(self.buf[self.end..])!

-fn (&&WebSocket) read_sock(into [&]byte) -> Error!int:
    if self.done:
        return error.Closed
    self.sock.set_timeout(left(self.deadline)!)!
    got := self.sock.read(into) !else |err|:
        if err != error.TimedOut:
            self.finish()
        return err
    if got == 0:
        return self.gone()
    return got

-- The connection ended without a close frame.
-fn (&&WebSocket) gone() -> Error:
    self.finish()
    return error.Closed

-fn (&&WebSocket) start_tls(host str, opts tls.Options) -> Error!void:
    session := ^(tls.client(host, opts)!)
    var got []byte = {}
    raw := []byte(16 * 1024, 0)
    while:
        step := session.*.handshake(got)!
        if step.out.len() > 0:
            self.sock.set_timeout(left(self.write_deadline)!)!
            self.sock.write(step.out)!
        if step.done:
            break
        n := self.read_sock(raw[..])!
        got = raw[0..n]
    self.session = session
