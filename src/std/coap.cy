use cbor_ 'cbor'
use hash
use net
use os
use random
use time
use url

--| CoAP (RFC 7252), the HTTP of small devices, over UDP: `get` a resource, or send a `request` with a method and a
--| payload. A `Client` sends many requests to one server, and `serve` is a server.
--|
--| ```cy
--| use coap
--|
--| res := coap.get('coap://192.168.1.20/sensors/temp', {timeout: time.seconds(10)})!
--| print('%{res.status} %{res.text()!}')    --> 205 21.5 C
--| ```
--|
--| A response with any status is a `Response`, even 4.04 and 5.00. Only a request that gets no response is an error.
--| A large response that comes in blocks (RFC 7959) is joined.
--|
--| There is no encryption (`coaps`): use it in a network that you trust. WebAssembly has no UDP: requests are
--| `error.Unsupported` there.

--| The port of `coap` URLs without one.
const Port = 5683

--| The largest payload of a request, and of one message that RFC 7252 advises.
const MaxPayload = 1024

--| Common values of `content_format` and `accept`. All of them are at
--| https://www.iana.org/assignments/core-parameters.
const TextPlain   = 0
const LinkFormat  = 40
const OctetStream = 42
const Json        = 50
const Cbor        = 60

--| Numbers of the options that `Option` holds.
const IfMatch       = 1
const UriHost       = 3
const ETag          = 4
const IfNoneMatch   = 5
const Observe       = 6
const UriPort       = 7
const LocationPath  = 8
const UriPath       = 11
const ContentFormat = 12
const MaxAge        = 14
const UriQuery      = 15
const Accept        = 17
const LocationQuery = 20
const Block2        = 23
const Block1        = 27
const Size2         = 28
const ProxyUri      = 35
const ProxyScheme   = 39
const Size1         = 60

--| The errors of a request besides those of `os.Error` (`HostNotFound`, `TimedOut`, ...).
type CoapError error:
    --| The URL is not `coap://host/...`, or a part of its path or query is longer than 255 bytes.
    case InvalidUrl
    --| The server rejected the message with a reset. It does not know the request, or it is not a CoAP server.
    case Reset
    --| The server answered with an option that must be understood and is not, or with blocks that do not fit together.
    case BadResponse
    --| The payload of the request is larger than `MaxPayload`, or that of the response than `Options.max_payload`.
    case TooLarge

type Error = os.Error || CoapError

--| The error of `decode`.
type DecodeError error:
    --| The data is not a CoAP message.
    case BadMessage

--| The type of a message: one that asks for an acknowledgement, one that does not, an acknowledgement, and a rejection.
type Kind enum:
    case confirmable
    case non_confirmable
    case acknowledgement
    case reset

--| An option of a message, which is what a header is in HTTP. `number` tells its meaning, such as `coap.ETag`.
type Option:
    number int
    value  []byte = {}

--| A CoAP message. `get` and `request` make them, so only a program that speaks CoAP on its own socket needs it.
type Message:
    kind    Kind = .confirmable
    --| The method or the status, as its class times 100 plus its detail: 1 for 0.01 (GET), 205 for 2.05. An empty
    --| message has 0.
    code    int = 0
    --| The message ID, 0 to 65535, that an acknowledgement or a reset repeats.
    id      int = 0
    --| Up to 8 bytes that a response repeats from its request.
    token   []byte = {}
    options []Option = {}
    payload []byte = {}

--| How a request is sent.
type Options:
    --| The longest time for the whole request with all blocks of its response. It includes the lookup of a name, but
    --| does not cut it short. The default is the time that RFC 7252
    --| gives a request with all of its retransmissions. `none` waits as long as it takes.
    timeout        ?time.Duration = time.seconds(93)
    --| The data to send, up to `MaxPayload` bytes. For text use `text.to_bytes()`, and for data `cbor.encode(x)!`.
    payload        []byte = {}
    --| The format of `payload`, such as `coap.Cbor`.
    content_format ?int = none
    --| The format that the response should have.
    accept         ?int = none
    --| More options, such as `{number: coap.IfMatch, value: tag}`. The URL gives `UriHost`, `UriPath` and `UriQuery`.
    options        []Option = {}
    --| Whether the request is sent again until the server answers. Without it, a lost message is `error.TimedOut`.
    confirmable    bool = true
    --| How long to wait for an answer before the request is sent again, from 1 ms to 24 hours. The wait doubles each
    --| time.
    ack_timeout    time.Duration = time.seconds(2)
    --| How often the request is sent again.
    max_retransmit int = 4
    --| The largest payload of a response in bytes.
    max_payload    int = 1048576

--| A response: what a server answered, or what a handler of `serve` answers.
type Response:
    --| The status as in HTTP: 205 for 2.05 (Content), 404 for 4.04, ...
    status  int = 205
    options []Option = {}
    payload []byte = {}

--| Whether the status is 2.xx.
fn (&Response) ok() -> bool:
    return self.status >= 200 and self.status < 300

--| The payload as text, or `error.Unicode` when it is not UTF-8.
fn (&Response) text() -> Utf8Error!str:
    return str.from_utf8(self.payload)

--| The payload converted from CBOR to `T`, see `cbor.decode`.
fn (&Response) cbor(%T type) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload)

--| The format of the payload, such as `coap.Cbor`.
fn (&Response) content_format() -> ?int:
    return find_uint(self.options, ContentFormat, 2)

--| The value of the first option `number`.
fn (&Response) option(number int) -> ?[]byte:
    return find(self.options, number)

--| The value of the first option `number`.
fn (&Message) option(number int) -> ?[]byte:
    return find(self.options, number)

--| Returns an option whose value is the number `n`, 0 or more.
fn uint_option(number int, n int) -> Option:
    if n < 0:
        panic('The value of an option is 0 or more, found %{n}.')
    var value []byte = {}
    shift := 56
    while shift >= 0:
        b := (n >> shift) && 255
        if b != 0 or value.len() > 0:
            value.append(byte(b))
        shift -= 8
    return Option{number: number, value: value}

--| Reads the value of an option as a number. Returns `none` for more than 4 bytes, the longest number of RFC 7252.
fn uint_value(value []byte) -> ?int:
    if value.len() > 4:
        return none
    n := 0
    for value |b|:
        n = n * 256 + int(b)
    return n

-fn find(options []Option, number int) -> ?[]byte:
    for options |o|:
        if o.number == number:
            return o.value
    return none

-- An option with a value of the wrong length counts as one that is not there (RFC 7252, 5.4.3).
-fn find_uint(options []Option, number int, max_len int) -> ?int:
    value := find(options, number) ?else return none
    if value.len() > max_len:
        return none
    return uint_value(value)

--| Returns the bytes of the message. The options are sorted by their number. A field out of its range is
--| `error.InvalidArgument`.
fn (&Message) encode() -> os.Error![]byte:
    class := self.code / 100
    detail := self.code % 100
    if self.code < 0 or class > 7 or detail > 31 or self.id < 0 or self.id > 65535 or self.token.len() > 8:
        return error.InvalidArgument
    if self.code == 0 and (self.token.len() > 0 or self.options.len() > 0 or self.payload.len() > 0):
        return error.InvalidArgument
    var buf []byte = {}
    kind := switch self.kind:
        case .confirmable => 0
        case .non_confirmable => 1
        case .acknowledgement => 2
        case .reset => 3
    buf.append(byte(0x40 || (kind << 4) || self.token.len()))
    buf.append(byte((class << 5) || detail))
    buf.append(byte(self.id >> 8))
    buf.append(byte(self.id && 255))
    buf.append(self.token)
    -- An insertion sort, which keeps the order of options with the same number.
    var order []int = {}
    for self.options |i, &o|:
        if o.number < 0 or o.number > 65535 or o.value.len() > 65535:
            return error.InvalidArgument
        at := order.len()
        while at > 0 and self.options[order[at - 1]].number > o.number:
            at -= 1
        order.insert(at, i)
    last := 0
    for order |i|:
        o := self.options[i]
        delta := o.number - last
        last = o.number
        buf.append(byte((nibble(delta) << 4) || nibble(o.value.len())))
        put_extra(&&buf, delta)
        put_extra(&&buf, o.value.len())
        buf.append(o.value)
    if self.payload.len() > 0:
        buf.append(0xff)
        buf.append(self.payload)
    return buf

-- The four bits for the delta or the length `n` of an option. 13 and 14 say that one or two more bytes hold the rest.
-fn nibble(n int) -> int:
    return if (n < 13) n else if (n < 269) 13 else 14

-fn put_extra(buf &&[]byte, n int):
    if n >= 269:
        buf.append(byte((n - 269) >> 8))
        buf.append(byte((n - 269) && 255))
    else n >= 13:
        buf.append(byte(n - 13))

--| Reads a message, which must take all of `data`. The message does not share the bytes of `data`. It keeps the options
--| that this module does not know.
fn decode(data []byte) -> DecodeError!Message:
    n := data.len()
    if n < 4 or data[0] >> 6 != 1:
        return error.BadMessage
    token_len := int(data[0] && 15)
    class := int(data[1] >> 5)
    detail := int(data[1] && 31)
    if token_len > 8 or n < 4 + token_len:
        return error.BadMessage
    var m Message = {code: class * 100 + detail, id: int(data[2]) * 256 + int(data[3])}
    m.kind = switch int(data[0] >> 4) && 3:
        case 0 => Kind.confirmable
        case 1 => Kind.non_confirmable
        case 2 => Kind.acknowledgement
        else => Kind.reset
    -- An empty message is these four bytes alone.
    if m.code == 0:
        if n != 4:
            return error.BadMessage
        return m
    m.token = data[4..4 + token_len].clone()
    r := OptionReader{data: data, pos: 4 + token_len}
    number := 0
    while r.pos < n:
        head := int(data[r.pos])
        r.pos += 1
        if head == 0xff:
            -- The marker of a payload without a payload.
            if r.pos == n:
                return error.BadMessage
            m.payload = data[r.pos..].clone()
            break
        number += r.extra(head >> 4)!
        len := r.extra(head && 15)!
        if number > 65535 or len > n - r.pos:
            return error.BadMessage
        m.options.append(Option{number: number, value: data[r.pos..r.pos + len].clone()})
        r.pos += len
    return m

-type OptionReader:
    data []byte
    pos  int

-- Returns the delta or the length that the four bits `n` and the bytes after them give.
fn (&&OptionReader) extra(n int) -> DecodeError!int:
    if n < 13:
        return n
    size := n - 12
    if n == 15 or self.data.len() - self.pos < size:
        return error.BadMessage
    first := int(self.data[self.pos])
    self.pos += size
    if size == 1:
        return first + 13
    return first * 256 + int(self.data[self.pos - 1]) + 269

--| Gets `url`.
fn get(url str) -> Error!Response:
    return request('GET', url, {})

fn get(url str, opts Options) -> Error!Response:
    return request('GET', url, opts)

--| Sends a request with `method` (`'GET'`, `'POST'`, `'PUT'`, `'DELETE'`, `'FETCH'`, `'PATCH'`, `'IPATCH'`) to `url`.
fn request(method str, url str, opts Options) -> Error!Response:
    target := parse_target(url)!
    end := end_of(&opts)
    cl := open(target)!
    return cl.send(method, target.options, opts, end)

--| Sends requests to one server from one socket. The requests go one after another, as RFC 7252 asks of a client
--| (`NSTART`). Use more clients to send at the same time.
--| ```cy
--| cl := coap.connect('coap://192.168.1.20')!
--| print(cl.get('/sensors/temp')!.text()!)
--| _ = cl.request('PUT', '/led', {payload: 'on'.to_bytes()})!
--| ```
type Client:
    -sock    net.UdpSocket
    --| The address of the server, without a name.
    host     str
    port     int
    -- `UriHost`, when the URL has a name.
    -base    []Option
    -next_id int
    -- How many message IDs the socket has used.
    -used    int = 0
    -buf     []byte
    -- The IDs of the last confirmable messages that were answered, to acknowledge a copy again.
    -seen    []int = {}

--| Returns a client for the server of `url` (`coap://host` or `coap://host:port`). It sends nothing yet.
--| A name uses the first of its addresses, as `net.resolve` orders them.
fn connect(url str) -> Error!Client:
    target := parse_target(url)!
    if target.has_path:
        return error.InvalidUrl
    return open(target)

--| Gets `path`, such as `'/sensors/temp?unit=c'`.
fn (&&Client) get(path str) -> Error!Response:
    return self.request('GET', path, {})

fn (&&Client) get(path str, opts Options) -> Error!Response:
    return self.request('GET', path, opts)

--| Sends a request with `method` to `path`.
fn (&&Client) request(method str, path str, opts Options) -> Error!Response:
    if path.len() > 0 and path[0] != '/':
        return error.InvalidUrl
    target := parse_target('coap://h' + path)!
    return self.send(method, self.base + target.options[1..], opts, end_of(&opts))

fn (&Client) close():
    self.sock.close()

-type Target:
    host     str
    port     int
    options  []Option
    has_path bool

-- Splits a URL into the address and the options (RFC 7252, 6.4).
-fn parse_target(text str) -> Error!Target:
    u := url.parse(text) !else return error.InvalidUrl
    if u.scheme == 'coaps':
        return error.Unsupported
    host := u.host ?else return error.InvalidUrl
    if u.scheme != 'coap' or host == '' or u.user != none or u.fragment != none:
        return error.InvalidUrl
    host = url.decode_component(host) !else return error.InvalidUrl
    var options []Option = {}
    address := host
    if host.split_once('%') |s|:
        address = s.before
    is_name := !is_address(address)
    if is_name:
        options.append(part(UriHost, host.lower())!)
    if u.path != '' and u.path != '/':
        for u.path[1..].split('/') |seg|:
            o := part(UriPath, seg)!
            if o.value == '.'.to_bytes() or o.value == '..'.to_bytes():
                return error.InvalidUrl
            options.append(o)
    if u.query |q|:
        for q.split('&') |arg|:
            options.append(part(UriQuery, arg)!)
    return Target{host: host, port: u.port ?else Port, options: options, has_path: options.len() > int(is_name)}

-fn is_address(host str) -> bool:
    _ = net.parse_ip(host) !else return false
    return true

-- A part of the URL as an option. It is decoded after the URL is split, so `%2F` is a `/` inside of a part.
-fn part(number int, text str) -> Error!Option:
    value := url.decode_component(text) !else return error.InvalidUrl
    if value.len() > 255:
        return error.InvalidUrl
    return Option{number: number, value: value.to_bytes()}

-fn open(t Target) -> Error!Client:
    if t.port == 0:
        return error.InvalidUrl
    -- Written as `recv_from` writes the address of an answer.
    host := net.resolve(t.host, {zone: true})![0]
    address := host
    if host.split_once('%') |s|:
        address = s.before
    ip := net.parse_ip(address)!
    -- Many servers answer such a request, each from its own address.
    if ip.is_multicast():
        return error.Unsupported
    var base []Option = {}
    if find(t.options, UriHost) |name|:
        base.append(Option{number: UriHost, value: name})
    return Client{
        sock: any_port(ip.is_ipv4())!,
        host: host,
        port: t.port,
        base: base,
        next_id: random.secure_int(0..65536),
        buf: [65535]byte(0)[..].to_slice(),
    }

-fn any_port(is_ipv4 bool) -> os.Error!net.UdpSocket:
    return net.udp_bind(if (is_ipv4) '0.0.0.0' else '::', 0)

-fn method_code(method str) -> ?int:
    return switch method:
        case 'GET' => 1
        case 'POST' => 2
        case 'PUT' => 3
        case 'DELETE' => 4
        case 'FETCH' => 5
        case 'PATCH' => 6
        case 'IPATCH' => 7
        else => none

-fn end_of(opts &Options) -> ?time.Duration:
    t := opts.timeout ?else return none
    return time.monotonic() + t

-- Sends the request and joins the blocks of the response (RFC 7959, 2.4).
-fn (&&Client) send(method str, target []Option, opts Options, end ?time.Duration) -> Error!Response:
    code := method_code(method) ?else return error.InvalidArgument
    if opts.payload.len() > MaxPayload:
        return error.TooLarge
    if opts.ack_timeout < time.millis(1) or opts.ack_timeout > time.hours(24) or opts.max_retransmit < 0:
        return error.InvalidArgument
    options := target + opts.options
    if opts.content_format |n|:
        if n < 0 or n > 65535:
            return error.InvalidArgument
        options.append(uint_option(ContentFormat, n))
    if opts.accept |n|:
        if n < 0 or n > 65535:
            return error.InvalidArgument
        options.append(uint_option(Accept, n))
    res := self.exchange(code, options, opts.payload, opts, end)!
    -- With a `Block2` of its own, the program reads the blocks one by one.
    if find(options, Block2) != none:
        return res
    block := block_of(&res)! ?else:
        if res.payload.len() > opts.max_payload:
            return error.TooLarge
        return res
    if block.num != 0 or res.payload.len() > block.size:
        return error.BadResponse
    -- The requests for the other blocks have no payload, and do not observe the resource again.
    var again []Option = {}
    for options |o|:
        if o.number != Observe and o.number != Block1:
            again.append(o)
    tag := find(res.options, ETag)
    body := res.payload
    while block.more:
        -- Every block but the last is full.
        if res.payload.len() != block.size:
            return error.BadResponse
        if body.len() + 1 > opts.max_payload:
            return error.TooLarge
        num := body.len() / block.size
        next := again + {uint_option(Block2, (num << 4) || block.szx)}
        part := self.exchange(code, next, {}, opts, end)!
        -- Such as 4.04 when the resource went away. A response that is an error itself can have blocks too.
        if !part.ok() and part.status != res.status:
            return part
        b := block_of(&part)! ?else return error.BadResponse
        -- Another tag means that the resource changed, and the blocks belong to two versions of it.
        same := part.status == res.status and same_tag(tag, find(part.options, ETag))
        if !same or b.num * b.size != body.len() or part.payload.len() > b.size:
            return error.BadResponse
        body.append(part.payload)
        block = b
        res.payload = part.payload
    if body.len() > opts.max_payload:
        return error.TooLarge
    var kept []Option = {}
    for res.options |o|:
        if o.number != Block2:
            kept.append(o)
    return Response{status: res.status, options: kept, payload: body}

-fn same_tag(a ?[]byte, b ?[]byte) -> bool:
    x := a ?else return b == none
    y := b ?else return false
    return x == y

-type Block:
    num  int
    more bool
    szx  int
    size int

-- The `Block2` option of a response.
-fn block_of(res &Response) -> Error!?Block:
    value := find(res.options, Block2) ?else return none
    n := uint_value(value) ?else return error.BadResponse
    szx := n && 7
    if value.len() > 3 or szx == 7:
        return error.BadResponse
    return Block{num: n >> 4, more: n && 8 != 0, szx: szx, size: 16 << szx}

-- Sends one message and waits for its response (RFC 7252, 4.2 and 5.2).
-fn (&&Client) exchange(code int, options []Option, payload []byte, opts Options,
        end ?time.Duration) -> Error!Response:
    -- A server takes a message with an ID of the last minutes for a copy (RFC 7252, 4.4). A new port starts over.
    if self.used == 65536 and self.sock.port() != 0:
        self.sock = any_port(!self.host.contains(':'))!
        self.used = 0
        self.seen = {}
    self.used += 1
    id := self.next_id
    self.next_id = (id + 1) && 65535
    token := random.secure_bytes(8)
    kind := if (opts.confirmable) Kind.confirmable else Kind.non_confirmable
    msg := Message{kind: kind, code: code, id: id, token: token, options: options, payload: payload}
    data := msg.encode()!
    self.sock.send_to(data, self.host, self.port)!
    -- The first wait is up to 1.5 times as long, so that many clients do not send at the same time.
    wait := opts.ack_timeout + time.millis(random.secure_int(0..opts.ack_timeout.millis() / 2 + 1))
    var resend ?time.Duration = if (opts.confirmable) time.monotonic() + wait else none
    tries := 0
    while:
        var until ?time.Duration = end
        if resend |r|:
            if end == none or r < end.?:
                until = r
        m := self.receive(until)! ?else:
            now := time.monotonic()
            if end |e|:
                if now >= e:
                    return error.TimedOut
            if resend == none or now < resend.?:
                continue
            if tries >= opts.max_retransmit:
                return error.TimedOut
            tries += 1
            -- The network can be back for the next one.
            self.send_again(data)
            wait = wait * 2
            resend = now + wait
            continue
        if m.kind == .reset:
            if m.id == id:
                return error.Reset
            continue
        if m.kind == .acknowledgement and (m.id != id or !opts.confirmable):
            continue
        -- The server has the request and answers later.
        if m.code == 0 and m.kind == .acknowledgement:
            resend = none
            continue
        is_response := m.code >= 200 and m.code < 600 and m.token == token
        if m.kind == .confirmable:
            if !is_response:
                -- A copy of an answered response, whose acknowledgement was lost, or a message that nobody waits for.
                self.reply(if (self.seen.contains(m.id)) Kind.acknowledgement else Kind.reset, m.id)
                continue
            if !understood(&m, options):
                self.reply(.reset, m.id)
                return error.BadResponse
            self.reply(.acknowledgement, m.id)
            if self.seen.len() == 16:
                self.seen.remove(0)
            self.seen.append(m.id)
        if !is_response:
            continue
        if !understood(&m, options):
            return error.BadResponse
        return Response{status: m.code, options: m.options, payload: m.payload}

-fn (&Client) send_again(data []byte):
    self.sock.send_to(data, self.host, self.port) !else return

-- An empty message. That it cannot be sent is no error of the request.
-fn (&Client) reply(kind Kind, id int):
    msg := Message{kind: kind, id: id}
    self.sock.send_to(msg.encode() !else return, self.host, self.port) !else return

-- Returns the next message of the server, or `none` when `until` passes.
-fn (&&Client) receive(until ?time.Duration) -> Error!?Message:
    while:
        if until |t|:
            left := t - time.monotonic()
            if left.is_negative() or left == time.nanos(0):
                return none
            self.sock.set_timeout(left)!
        else:
            self.sock.set_timeout(none)!
        d := self.sock.recv_from(self.buf[..]) !else |err|:
            if err == error.TimedOut:
                return none
            return err
        if d.host != self.host or d.port != self.port or d.truncated:
            continue
        data := self.buf[..d.size]
        m := decode(data) !else:
            -- Reject a confirmable message that cannot be read, and drop another.
            if data.len() >= 4 and data[0] >> 4 == 4:
                self.reply(.reset, int(data[2]) * 256 + int(data[3]))
            continue
        return m

-- Whether each option that must be understood, which has an odd number, is known (RFC 7252, 5.4.1). Those that the
-- request sent are known to the program: libcoap repeats the ones that it rejects in its 4.02.
-fn understood(m &Message, sent []Option) -> bool:
    blocks := 0
    for m.options |&o|:
        if o.number == Block2:
            blocks += 1
        else o.number && 1 == 1 and o.number != Block1 and find(sent, o.number) == none:
            return false
    return blocks < 2

-- The server.

--| The limits of a server, and how it stops.
type ServeOptions:
    --| The most handlers at a time. A request past it is answered with 5.03.
    max_requests int = 256
    --| How many requests the server remembers, for up to 247 seconds, to answer a copy of a request without running the
    --| handler again. When there are more, it forgets the oldest ones.
    max_remembered int = 4096
    --| How long a handler may take before the server tells the client that it has the request and answers later.
    ack_delay time.Duration = time.seconds(1)
    --| How long to wait for the acknowledgement of a late answer before it is sent again. The wait doubles each time.
    ack_timeout time.Duration = time.seconds(2)
    --| How often a late answer is sent again.
    max_retransmit int = 4
    --| An answer to a multicast request waits for a random time up to this, so that the servers of a network do not
    --| answer all at once.
    leisure time.Duration = time.seconds(5)
    --| The options that must be understood and that the handler looks at itself, such as `coap.IfMatch`. A request with
    --| another one is answered with 4.02.
    critical []int = {}
    --| What the server lists at `/.well-known/core` (RFC 6690), where clients look for resources. Without links the
    --| handler gets such a request.
    links []Link = {}
    --| The signals that stop the server, such as `{.interrupt, .terminate}`. They are caught only while the server
    --| waits for them, so a second one ends the program at once.
    signals []os.Signal = {}
    --| A future that stops the server when it completes.
    stop ?Future[void] = none
    --| When the server stops, how long it waits for the requests that are being answered.
    shutdown_timeout time.Duration = time.seconds(10)

--| A resource in the list at `/.well-known/core`.
type Link:
    --| Its path, such as `/sensors/temp`.
    path  str
    --| What it is, such as `temperature-c`. More than one are split by spaces.
    rt    str = ''
    --| The name of its interface (`if`), such as `sensor`.
    iface str = ''
    --| A text for people.
    title str = ''
    --| Its content format, such as `coap.Cbor`.
    ct    ?int = none

--| A request of a client.
type Request:
    --| `GET`, `POST`, `PUT`, `DELETE`, `FETCH`, `PATCH` or `IPATCH`.
    method    str
    --| The path, such as `/sensors/temp`. A `/` inside of a part is written as `%2F` and a `%` as `%25`.
    path      str
    --| The parts of the query, such as `unit=c`. See `param`.
    query     []str
    --| All options, also those of the path and the query.
    options   []Option
    payload   []byte
    --| The address and the port of the client.
    host      str
    port      int
    --| Whether it was sent to a multicast group. Only a 2.xx answer with a payload is sent then.
    multicast bool

--| The value of the query part `name=value`, or `''` for a part `name` alone.
fn (&Request) param(name str) -> ?str:
    for self.query |q|:
        if q == name:
            return ''
        if q.split_once('=') |s|:
            if s.before == name:
                return s.after
    return none

--| The value of the first option `number`.
fn (&Request) option(number int) -> ?[]byte:
    return find(self.options, number)

--| The format of the payload, such as `coap.Cbor`.
fn (&Request) content_format() -> ?int:
    return find_uint(self.options, ContentFormat, 2)

--| The payload as text, or `error.Unicode` when it is not UTF-8.
fn (&Request) text() -> Utf8Error!str:
    return str.from_utf8(self.payload)

--| The payload converted from CBOR to `T`, see `cbor.decode`.
fn (&Request) cbor(%T type) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload)

--| A response with a text.
fn text(body str) -> Response:
    return text(body, 205)

fn text(body str, status int) -> Response:
    return Response{status: status, options: {uint_option(ContentFormat, TextPlain)}, payload: body.to_bytes()}

--| A response with `value` as CBOR, encoded by `cbor.encode`.
fn cbor(value %T) -> cbor_.EncodeError!Response:
    return cbor(value, 205)

fn cbor(value %T, status int) -> cbor_.EncodeError!Response:
    return Response{status: status, options: {uint_option(ContentFormat, Cbor)}, payload: cbor_.encode(value)!}

--| What answers a request in `serve`. A function, or a closure that captures the state of the server.
type Handler = Func[fn(&Request) -> !Response]

--| Answers the requests that come to `sock` with `handler` until the server is stopped (`ServeOptions.signals`,
--| `ServeOptions.stop`). Without either it runs on.
--| ```cy
--| use coap
--| use net
--|
--| fn handle(req &coap.Request) -> !coap.Response:
--|     if req.path == '/temp' and req.method == 'GET':
--|         return coap.text('21.5')
--|     return coap.Response{status: 404}
--|
--| coap.serve(net.udp_bind('0.0.0.0', coap.Port)!, handle, {signals: {.interrupt, .terminate}})!
--| ```
--|
--| Each request has a fiber on this thread, and the handler runs in it. So handlers share the memory of the program
--| without locks. While a handler waits (`net`, `coap`, `time.sleep`, the `await` of a `spawn`), the others go on. A
--| handler that computes keeps all of them waiting, and a panic in a handler ends the server.
--|
--| The server does these on its own:
--| - It answers a copy of a request with the first answer. The handler runs once.
--| - It sends the payload of a `GET` in blocks when it is larger than `MaxPayload` or the client asks for blocks. The
--|   handler runs for each block. An answer of that size to another method is an error of the handler.
--| - It answers a `GET` or `FETCH` with 4.06 when the client accepts only another content format than that of the
--|   response.
--| - It answers a multicast request late, and only with a 2.xx that has a payload. To get such requests, let the socket
--|   join a group first: `sock.join_group('224.0.1.187')!`.
--|
--| An error that a handler returns is written to stderr and answered with 5.00, without its name.
--|
--| To stop, the server takes no more requests, waits up to `ServeOptions.shutdown_timeout` for those being answered,
--| and returns. Handlers that are not done by then are cancelled where they wait.
--|
--| The errors are `error.InvalidArgument` for a limit that is not positive, and those of the socket.
fn serve(sock net.UdpSocket, handler Handler, opts ServeOptions) -> !void:
    check(&opts)!
    has_stop := opts.signals.len() > 0 or opts.stop != none
    group := ^Scope.new()
    server := ^Server{sock: move sock, handler: handler, opts: move opts, group: group,
        next_id: random.secure_int(0..65536)}
    server.group.start(read_all, {server})
    if has_stop:
        server.group.start(wait_stop, {server})
    _ending := Ending{server: server}
    server.group.join()!

-- Ends the server when `serve` returns, and also when the fiber that runs `serve` is cancelled.
-type Ending:
    with NoCopy
    server ^Server

fn (&Ending) @deinit():
    s := self.server
    s.stopping = true
    s.group.abort()
    s.sock.close()
    s.seen = {}
    s.order = {}
    s.late = {}
    s.waiting = {}
    -- The scope and its fibers refer to the server and the server to the scope.
    s.group = ^Scope.new()

-fn check(opts &ServeOptions) -> !void:
    if opts.max_requests <= 0 or opts.max_remembered <= 0 or opts.max_retransmit < 0:
        return error.InvalidArgument
    if opts.ack_delay <= time.millis(0) or opts.ack_timeout < time.millis(1) or opts.ack_timeout > time.hours(24):
        return error.InvalidArgument
    if opts.leisure < time.millis(0) or opts.leisure > time.hours(24) or opts.shutdown_timeout < time.millis(0):
        return error.InvalidArgument

-type Server:
    sock     net.UdpSocket
    handler  Handler
    opts     ServeOptions
    group    ^Scope
    stopping bool = false
    next_id  int
    -- The handlers that run now.
    running  int = 0
    -- The answers that wait: for their acknowledgement, or for their time after a multicast request.
    pending  int = 0
    -- The requests of the last minutes by the client and the message ID, and their keys from the oldest on.
    seen     Map[str, ^Exchange] = {}
    order    []str = {}
    -- Where `order` begins. The entries before it are gone.
    first    int = 0
    -- The confirmable requests without an answer yet, by the time when they get an acknowledgement.
    late     []^Exchange = {}
    -- The late answers that wait for their acknowledgement, by the client and the message ID.
    waiting  Map[str, FutureResolver[void]] = {}

-type Exchange:
    host    str
    port    int
    id      int
    confirmable bool
    -- When the server forgets it.
    expires time.Duration
    -- When the client is told that the answer comes later.
    ack_at  time.Duration
    -- Whether the handler returned.
    done    bool = false
    acked   bool = false
    -- What a copy of the request gets.
    reply   []byte = {}

-const Lifetime = 247
-- The most answers that wait. They hold no place of a handler, so a client that acknowledges nothing keeps nobody out.
-const MaxPending = 1024
-- The most parts of a query for the list of the resources. RFC 6690 has one.
-const MaxFilters = 8

-fn key_of(host str, port int, id int) -> str:
    return '%{host} %{port} %{id}'

-fn read_all(s ^Server) -> !void:
    buf := [65535]byte(0)[..].to_slice()
    while:
        wait := acknowledge(s)
        s.sock.set_timeout(wait) !else |err|:
            if s.stopping:
                return
            return err
        d := s.sock.recv_from(buf[..]) !else |err|:
            if err == error.TimedOut:
                continue
            if s.stopping and err == error.InvalidArgument:
                return
            if err == error.InvalidArgument or err == error.Unsupported:
                return err
            log('receive: %{err}')
            time.sleep(time.millis(100))
            continue
        if !d.truncated:
            take(s, &d, buf[..d.size])
        -- Clients that send without a pause would keep the handlers waiting, because the socket is always ready.
        suspend

-- Acknowledges the requests whose handlers take long. Returns the time until the next one.
-fn acknowledge(s ^Server) -> ?time.Duration:
    now := time.monotonic()
    n := 0
    var wait ?time.Duration = none
    for s.late |ex|:
        if !ex.done:
            if ex.ack_at > now:
                wait = ex.ack_at - now
                break
            ex.acked = true
            ex.reply = empty(.acknowledgement, ex.id)
            send_raw(s, ex.host, ex.port, ex.reply)
        n += 1
    if n > 0:
        s.late = s.late[n..].clone()
    return wait

-fn empty(kind Kind, id int) -> []byte:
    return (Message{kind: kind, id: id}).encode() !else {}

-- A datagram that cannot be sent is like one that is lost.
-fn send_raw(s ^Server, host str, port int, data []byte):
    s.sock.send_to(data, host, port) !else return

-- Reads one datagram.
-fn take(s ^Server, d &net.Datagram, data []byte):
    m := decode(data) !else:
        if data.len() >= 4 and data[0] >> 4 == 4 and !d.multicast:
            send_raw(s, d.host, d.port, empty(.reset, int(data[2]) * 256 + int(data[3])))
        return
    if m.kind == .acknowledgement or m.kind == .reset:
        if s.waiting.get(key_of(d.host, d.port, m.id)) |waiter|:
            if !waiter.is_done():
                waiter.complete()
        return
    -- A ping, or a response that nobody asked for. A multicast request is never confirmable (RFC 7252, 8.1).
    if m.code == 0 or m.code >= 100 or (d.multicast and m.kind == .confirmable):
        if m.kind == .confirmable and !d.multicast:
            send_raw(s, d.host, d.port, empty(.reset, m.id))
        return
    if m.kind == .non_confirmable and refusal(s, &m) == 402:
        -- Without an acknowledgement such a request is rejected, not answered (RFC 7252, 5.4.1).
        if !d.multicast:
            send_raw(s, d.host, d.port, empty(.reset, m.id))
        return
    now := time.monotonic()
    forget(s, now)
    key := key_of(d.host, d.port, m.id)
    if s.seen.get(key) |ex|:
        -- A request whose handler still runs has no reply yet, and its copy is ignored.
        if ex.confirmable and ex.reply.len() > 0:
            send_raw(s, ex.host, ex.port, ex.reply)
        return
    if s.stopping:
        return
    ex := ^Exchange{host: d.host, port: d.port, id: m.id, confirmable: m.kind == .confirmable,
        expires: now + time.seconds(Lifetime), ack_at: now + s.opts.ack_delay}
    if s.running >= s.opts.max_requests:
        -- It is not remembered, so that the client can send it again.
        if ex.confirmable:
            answer_now(s, ex, &m, &Response{status: 503})
        return
    s.seen[key] = ex
    s.order.append(key)
    if ex.confirmable:
        s.late.append(ex)
    s.running += 1
    s.group.start(run, {s, ex, m, d.multicast})

-- Forgets the requests that are old or too many. One whose handler still runs moves to the end instead, because a copy
-- of it would run the handler again.
-fn forget(s ^Server, now time.Duration):
    for 0..s.order.len() - s.first:
        key := s.order[s.first]
        ex := s.seen[key]
        if ex.expires > now and s.order.len() - s.first < s.opts.max_remembered:
            break
        s.first += 1
        if ex.done:
            _ = s.seen.remove(key)
        else:
            s.order.append(key)
    if s.first > 1024 and s.first * 2 > s.order.len():
        s.order = s.order[s.first..].clone()
        s.first = 0

-- Answers one request.
-fn run(s ^Server, ex ^Exchange, m Message, multicast bool):
    res := respond(s, ex, &m, multicast)
    ex.done = true
    s.running -= 1
    s.pending += 1
    if multicast:
        if res.status < 300 and res.payload.len() > 0 and s.pending <= MaxPending:
            time.sleep(time.millis(random.secure_int(0..s.opts.leisure.millis() + 1)))
            answer_now(s, ex, &m, &res)
    else ex.acked:
        answer_late(s, ex, &m, &res)
    else:
        answer_now(s, ex, &m, &res)
    s.pending -= 1
    close_when_idle(s)

-- The socket of a server that stops stays open for the last answers and their acknowledgements.
-fn close_when_idle(s ^Server):
    if s.stopping and s.running + s.pending == 0:
        s.sock.close()

-- The message that answers `m`. A response that cannot be sent becomes a 5.00.
-fn message_for(m &Message, kind Kind, id int, res &Response) -> []byte:
    msg := Message{kind: kind, code: res.status, id: id, token: m.token, options: res.options, payload: res.payload}
    return msg.encode() !else |err|:
        log('a handler answered with options that cannot be sent: %{err}')
        failed := Message{kind: kind, code: 500, id: id, token: m.token}
        return failed.encode() !else {}

-fn next_id(s ^Server) -> int:
    id := s.next_id
    s.next_id = (id + 1) && 65535
    return id

-- Answers in the acknowledgement, or with a message that needs none.
-fn answer_now(s ^Server, ex ^Exchange, m &Message, res &Response):
    ex.reply = if (ex.confirmable) message_for(m, .acknowledgement, m.id, res) else
        message_for(m, .non_confirmable, next_id(s), res)
    send_raw(s, ex.host, ex.port, ex.reply)

-- Answers after the acknowledgement, until the client acknowledges the answer. When too many answers wait, it is sent
-- only once.
-fn answer_late(s ^Server, ex ^Exchange, m &Message, res &Response):
    id := next_id(s)
    data := message_for(m, .confirmable, id, res)
    if s.pending > MaxPending:
        send_raw(s, ex.host, ex.port, data)
        return
    key := key_of(ex.host, ex.port, id)
    waiter := FutureResolver.new(void)
    s.waiting[key] = waiter
    wait := s.opts.ack_timeout + time.millis(random.secure_int(0..s.opts.ack_timeout.millis() / 2 + 1))
    for 0..s.opts.max_retransmit + 1:
        send_raw(s, ex.host, ex.port, data)
        time.await_timeout(waiter.future(), wait) !else:
            wait = wait * 2
            continue
        break
    _ = s.waiting.remove(key)

-- Runs the handler and makes its response one that can be sent.
-fn respond(s ^Server, ex ^Exchange, m &Message, multicast bool) -> Response:
    if refusal(s, m) |status|:
        return Response{status: status}
    req := read_request(ex, m, multicast) ?else:
        return Response{status: 400}
    if m.code > 7:
        return Response{status: 405}
    var res Response = {}
    if s.opts.links.len() > 0 and req.path == '/.well-known/core':
        if req.method != 'GET':
            return Response{status: 405}
        if req.query.len() > MaxFilters:
            return Response{status: 400}
        res = Response{options: {uint_option(ContentFormat, LinkFormat)},
            payload: link_text(s.opts.links, req.query).to_bytes()}
    else:
        res = s.handler(&req) !else |err|:
            log('%{req.method} %{req.path.escape()}: %{err}')
            return Response{status: 500}
    if res.status < 200 or res.status > 531 or res.status % 100 > 31:
        log('%{req.method} %{req.path.escape()}: the status %{res.status} is not one of a response')
        return Response{status: 500}
    -- Another method changed something already, and a 4.06 would tell that it did not.
    if (req.method == 'GET' or req.method == 'FETCH') and res.status < 300 and res.payload.len() > 0:
        if find_uint(m.options, Accept, 2) |accept|:
            if res.content_format() |format|:
                if format != accept:
                    return Response{status: 406}
    return in_blocks(&req, res)

-- The status for a request with options that the server cannot follow.
-fn refusal(s ^Server, m &Message) -> ?int:
    for m.options |i, &o|:
        if o.number && 1 == 0 or s.opts.critical.contains(o.number):
            continue
        if o.number == ProxyUri or o.number == ProxyScheme:
            return 505
        if o.number == UriPath or o.number == UriQuery:
            continue
        if o.number != UriHost and o.number != UriPort and o.number != Accept and o.number != Block2:
            return 402
        -- A value of a wrong length makes the option one that is not understood (RFC 7252, 5.4.3).
        if (o.number == Accept and o.value.len() > 2) or (o.number == Block2 and o.value.len() > 3):
            return 402
        -- These cannot be repeated. The options are in the order of their numbers.
        if i > 0 and m.options[i - 1].number == o.number:
            return 402
    return none

-- Returns `none` when the path or the query is not text.
-fn read_request(ex ^Exchange, m &Message, multicast bool) -> ?Request:
    path := ''
    var query []str = {}
    for m.options |&o|:
        if o.number == UriPath:
            part := str.from_utf8(o.value) !else return none
            path += '/' + part.replace('%', '%25').replace('/', '%2F')
        else o.number == UriQuery:
            query.append(str.from_utf8(o.value) !else return none)
    names := {'GET', 'POST', 'PUT', 'DELETE', 'FETCH', 'PATCH', 'IPATCH'}
    return Request{method: if (m.code <= 7) names[m.code - 1] else '', path: if (path == '') '/' else path,
        query: query, options: m.options, payload: m.payload, host: ex.host, port: ex.port, multicast: multicast}

-- Cuts the block out of the response that the client asked for (RFC 7959, 2.4).
-fn in_blocks(req &Request, res Response) -> Response:
    if res.status >= 300 or res.option(Block2) != none:
        return if (res.payload.len() <= MaxPayload or res.option(Block2) != none) res else too_large(req)
    if req.method != 'GET':
        -- The handler cannot run again for the next block. A payload that fits is sent whole, whatever block was asked.
        return if (res.payload.len() <= MaxPayload) res else too_large(req)
    num, szx := 0, 6
    if req.option(Block2) |value|:
        n := uint_value(value) ?else -1
        if n < 0 or n && 7 == 7:
            return Response{status: 400}
        num = n >> 4
        szx = n && 7
    else res.payload.len() <= MaxPayload:
        return res
    size := 16 << szx
    if num == 0 and res.payload.len() <= size:
        return res
    start := num * size
    if start >= res.payload.len():
        return Response{status: 400}
    more := start + size < res.payload.len()
    options := res.options.clone()
    options.append(uint_option(Block2, (num << 4) || (if (more) 8 else 0) || szx))
    -- The client sees by the tag when the payload changes between two blocks.
    if res.option(ETag) == none:
        options.append(Option{number: ETag, value: hash.sha256(res.payload).bytes[..8].clone()})
    end := if (more) start + size else res.payload.len()
    return Response{status: res.status, options: options, payload: res.payload[start..end].clone()}

-fn too_large(req &Request) -> Response:
    log('%{req.method} %{req.path.escape()}: the payload is larger than %{MaxPayload} bytes')
    return Response{status: 500}

-- The list of the resources that match each part of the query (RFC 6690, 4.1).
-fn link_text(links []Link, query []str) -> str:
    var out []str = {}
    for links |&l|:
        ct := if (l.ct == none) '' else '%{l.ct.?}'
        matches := true
        for query |q|:
            s := q.split_once('=') ?else continue
            found := switch s.before:
                case 'href' => fits(l.path, s.after)
                case 'rt' => any_fits(l.rt, s.after)
                case 'if' => any_fits(l.iface, s.after)
                case 'title' => fits(l.title, s.after)
                case 'ct' => fits(ct, s.after)
                else => false
            matches = matches and found
        if !matches:
            continue
        text := '<%{l.path}>'
        for {{'rt', l.rt}, {'if', l.iface}, {'title', l.title}} |pair|:
            if pair[1] != '':
                text += ';%{pair[0]}="%{pair[1].replace('\\', '\\\\').replace('"', '\\"')}"'
        if ct != '':
            text += ';ct=' + ct
        out.append(text)
    return out.join(',')

-- `want` can end in `*`, which stands for any rest.
-fn fits(value str, want str) -> bool:
    if want.strip_suffix('*') |head|:
        return value != '' and value.starts_with(head)
    return value != '' and value == want

-fn any_fits(values str, want str) -> bool:
    for values.split(' ') |v|:
        if fits(v, want):
            return true
    return false

-fn log(msg str):
    _ = os.stderr().write('coap: %{msg}\n')

-- Waits for a signal or for the future, and stops the server.
-fn wait_stop(s ^Server) -> void:
    wait_reason(s)
    s.stopping = true
    close_when_idle(s)
    s.group.cancel_after(s.opts.shutdown_timeout)

-fn wait_reason(s ^Server):
    if s.opts.signals.len() == 0:
        if s.opts.stop |stop|:
            stop.await()
        return
    trap := os.trap(s.opts.signals)
    stop := s.opts.stop ?else:
        _ = trap.wait()
        return
    while trap.try_wait() == none:
        time.await_timeout(stop, time.millis(20)) !else:
            continue
        return
