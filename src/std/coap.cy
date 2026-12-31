use cbor_ 'cbor'
use hash
use net
use os
use random
use time
use url

--| CoAP (RFC 7252), the HTTP of small devices, over UDP: `get` a resource, or send a `request` with a method and a
--| payload. A `Client` sends many requests to one server, `observe` follows a resource, and `serve` is a server.
--|
--| ```cy
--| use coap
--|
--| res := coap.get('coap://192.168.1.20/sensors/temp', {timeout: time.seconds(10)})!
--| print('%{res.status} %{res.text()!}')    --> 205 21.5 C
--| ```
--|
--| A response with any status is a `Response`, even 4.04 and 5.00. Only a request that gets no response is an error.
--| A payload that is too large for one message goes in blocks (RFC 7959), and a response in blocks is joined.
--|
--| There is no encryption (`coaps`): use it in a network that you trust. WebAssembly has no UDP: requests are
--| `error.Unsupported` there.

--| The port of `coap` URLs without one.
const Port = 5683

--| The largest payload of one message that RFC 7252 advises. A larger one goes in blocks of this size.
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
    --| The payload of the response is larger than `Options.max_payload`, or that of the request takes 65536 blocks or
    --| more: 64 MiB in blocks of 1024 bytes, and 1 MiB when the server takes only 16 bytes at a time.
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
    --| The data to send. More than `MaxPayload` bytes go in blocks. For text use `text.to_bytes()`,
    --| and for data `cbor.encode(x)!`.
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

--| The payload converted from CBOR to `T`. On failure, `diag` tells where and why.
fn (&Response) cbor(%T type, diag &&cbor_.Diag) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload, diag)

--| The payload converted from CBOR to `T` with `opts`, such as `{strict: true, ignore_unknown: false}`.
fn (&Response) cbor(%T type, opts cbor_.DecodeOptions) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload, opts)

--| The payload converted with `opts`. On failure, `diag` tells where and why.
fn (&Response) cbor(%T type, opts cbor_.DecodeOptions, diag &&cbor_.Diag) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload, opts, diag)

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
    return decode_max(data, data.len())

-- One with more than `max_options` options counts as one that is not a message.
-fn decode_max(data []byte, max_options int) -> DecodeError!Message:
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
        if number > 65535 or len > n - r.pos or m.options.len() == max_options:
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
    -- For `Observation`: the token of its request, the last notification that was not read yet, and the number of the
    -- newest one with the time when it came.
    -watch   []byte = {}
    -news    ?Response = none
    -news_no int = -1
    -news_at time.Duration = time.nanos(0)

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
    -- Many servers answer such a request, each from its own address. The broadcast address of a subnet cannot be told
    -- from that of a host.
    text := ip.text()
    if ip.is_multicast() or text == '255.255.255.255' or text == '::ffff:255.255.255.255':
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

-- The options of a request, after a check of `opts`.
-fn all_options(target []Option, opts &Options) -> Error![]Option:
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
    return options

-fn (&&Client) send(method str, target []Option, opts Options, end ?time.Duration) -> Error!Response:
    code := method_code(method) ?else return error.InvalidArgument
    options := all_options(target, &opts)!
    -- With a `Block1` of its own, the program sends the blocks one by one.
    if opts.payload.len() > MaxPayload and find(options, Block1) == none:
        res := self.upload(code, options, opts, end)!
        return self.join_blocks(code, options, res, opts, end)
    res := self.exchange(code, options, opts.payload, opts, end, random.secure_bytes(8))!
    return self.join_blocks(code, options, res, opts, end)

-- Sends the payload in blocks and returns the response to the last one, or the first that is an error (RFC 7959, 2.5).
-fn (&&Client) upload(code int, options []Option, opts Options, end ?time.Duration) -> Error!Response:
    total := opts.payload.len()
    szx := 6
    at := 0
    while:
        size := 16 << szx
        if total / size >= 65536:
            return error.TooLarge
        -- The server joins the blocks of one port, and a port has 65536 message IDs. When the server wants smaller
        -- blocks and the IDs do not last for them, the payload starts over from a new port.
        if self.used + (total - at + size - 1) / size > 65536:
            self.new_port()!
            at = 0
        num := at / size
        more := at + size < total
        stop := if (more) at + size else total
        sent := options + {uint_option(Block1, (num << 4) || (if (more) 8 else 0) || szx)}
        if at == 0:
            sent.append(uint_option(Size1, total))
        res := self.exchange(code, sent, opts.payload[at..stop], opts, end, random.secure_bytes(8))!
        got := block_of(&res, Block1)!
        if !res.ok():
            -- The server wants smaller blocks (RFC 7959, 2.9.3).
            if res.status == 413 and at == 0 and got != none and got.?.szx < szx:
                szx = got.?.szx
                continue
            return res
        if !more:
            return res
        block := got ?else return error.BadResponse
        if block.num != num:
            return error.BadResponse
        at = stop
        if block.szx < szx:
            szx = block.szx

-- Asks for the other blocks when `res` is the first one, and joins them (RFC 7959, 2.4).
-fn (&&Client) join_blocks(code int, options []Option, res Response, opts Options,
        end ?time.Duration) -> Error!Response:
    -- With a `Block2` of its own, the program reads the blocks one by one.
    if find(options, Block2) != none:
        return res
    block := block_of(&res, Block2)! ?else:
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
        part := self.exchange(code, next, {}, opts, end, random.secure_bytes(8))!
        -- Such as 4.04 when the resource went away. A response that is an error itself can have blocks too.
        if !part.ok() and part.status != res.status:
            return part
        b := block_of(&part, Block2)! ?else return error.BadResponse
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
        if o.number != Block2 and o.number != Block1:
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

-- The option `Block1` or `Block2` of a response.
-fn block_of(res &Response, number int) -> Error!?Block:
    value := find(res.options, number) ?else return none
    n := uint_value(value) ?else return error.BadResponse
    szx := n && 7
    if value.len() > 3 or szx == 7:
        return error.BadResponse
    return Block{num: n >> 4, more: n && 8 != 0, szx: szx, size: 16 << szx}

-- A server takes a message with an ID of the last minutes for a copy (RFC 7252, 4.4). A new port starts over.
-fn (&&Client) new_port() -> os.Error!void:
    -- A client that is closed stays so.
    if self.sock.port() != 0:
        self.sock = any_port(!self.host.contains(':'))!
        self.used = 0
        self.seen = {}

-- Sends one message and waits for its response (RFC 7252, 4.2 and 5.2).
-fn (&&Client) exchange(code int, options []Option, payload []byte, opts Options,
        end ?time.Duration, token []byte) -> Error!Response:
    -- The server knows an observer by its port, so that one stays.
    if self.used == 65536 and self.watch.len() == 0:
        self.new_port()!
    self.used += 1
    id := self.next_id
    self.next_id = (id + 1) && 65535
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
        -- Until the server has the request, a message with the token of an observation is a notification from before.
        is_ack := m.kind == .acknowledgement and m.id == id
        if (token != self.watch or (opts.confirmable and resend != none and !is_ack)) and self.take_news(&m):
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
            -- The answer can come before this acknowledgement, and was taken for a notification.
            if token == self.watch:
                if self.news |res|:
                    return res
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

-- Keeps `m` when it is a notification for the `Observation` of this client. Returns false for another message.
-fn (&&Client) take_news(m &Message) -> bool:
    if self.watch.len() == 0 or m.token != self.watch or m.code < 200 or m.code >= 600:
        return false
    if !understood(m, {}):
        if m.kind == .confirmable:
            self.reply(.reset, m.id)
        return true
    if m.kind == .confirmable:
        self.reply(.acknowledgement, m.id)
    self.keep_news(Response{status: m.code, options: m.options, payload: m.payload})
    return true

-- Keeps a notification unless it is older than the last one, which UDP can deliver later (RFC 7641, 3.4).
-fn (&&Client) keep_news(res Response):
    now := time.monotonic()
    if find_uint(res.options, Observe, 3) |no|:
        ahead := (no - self.news_no) && 0xffffff
        if self.news_no >= 0 and (ahead == 0 or ahead >= 1 << 23) and now - self.news_at < time.seconds(128):
            return
        self.news_no = no
    self.news_at = now
    self.news = res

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
    for m.options |i, &o|:
        if o.number == Block1 or o.number == Block2:
            if i > 0 and m.options[i - 1].number == o.number:
                return false
        else o.number && 1 == 1 and find(sent, o.number) == none:
            return false
    return true

--| Follows the resource at `url` (RFC 7641): the server sends its state now and each time that it changes.
--| ```cy
--| obs := coap.observe('coap://192.168.1.20/sensors/temp')!
--| while obs.next()! |res|:
--|     print(res.text()!)
--| ```
--| The options are those of `get`. Each observation has a socket of its own.
fn observe(url str) -> Error!Observation:
    return observe(url, {})

fn observe(url str, opts Options) -> Error!Observation:
    if opts.payload.len() > 0 or find(opts.options, Observe) != none or find(opts.options, Block2) != none:
        return error.InvalidArgument
    target := parse_target(url)!
    options := all_options(target.options, &opts)!
    cl := open(target)!
    cl.watch = random.secure_bytes(8)
    obs := Observation{cl: move cl, options: options, opts: opts}
    -- That the server is there and knows the resource shows here, and `next` returns this state first.
    obs.register()!
    obs.read_at = time.monotonic()
    return obs

--| A resource that `observe` follows.
type Observation:
    with NoCopy
    -cl      Client
    -options []Option
    -opts    Options
    -- Whether the server sends more.
    -open    bool = true
    -- For how many seconds the last state counts.
    -max_age int = 60
    -- When `observe` or `next` last read from the socket, and whether `next` must ask the server again because of an
    -- error.
    -read_at time.Duration = time.nanos(0)
    -again   bool = false
    -- Whether `next` returned a state.
    -started bool = false

--| Returns the state of the resource: first the one when `observe` was called, and then waits for the next change.
--| When the resource changes faster than the program reads, states in between are left out. The program acknowledges a
--| state only in `next`, and the server sends the following one after that. So after a pause the first state can be an
--| older one, and the last one follows at once. After a pause of more than 30 seconds, also between `observe` and the
--| first `next`, it asks the server again and returns that state instead.
--|
--| It returns `none` after the last state: when the server does not let this resource be observed, or after a response
--| that is an error, such as 4.04 when the resource went away.
--|
--| It waits as long as nothing changes. When the time passed for which the last state counts (its `MaxAge` option, or
--| 60 seconds), it asks the server again and returns the answer, also when it is the same. So a server that is gone is
--| `error.TimedOut`, after `Options.timeout` at most. A later `next` tries again.
fn (&&Observation) next() -> Error!?Response:
    tries := 0
    if self.open:
        self.catch_up()!
    while:
        res := self.cl.news ?else:
            if !self.open:
                return none
            self.wait_news()!
            continue
        self.cl.news = none
        if !res.ok() or find(res.options, Observe) == none:
            self.open = false
        self.max_age = find_uint(res.options, MaxAge, 4) ?else 60
        full := self.cl.join_blocks(1, self.options, res, self.opts, end_of(&self.opts)) !else |err|:
            -- The resource changed between two blocks, and its new state is there or can be asked for.
            tries += 1
            if err != error.BadResponse or tries > 3 or !self.open:
                -- The state is lost, so the next call asks for it.
                self.open = true
                self.again = true
                return err
            if self.cl.news == none:
                self.register()!
            continue
        self.read_at = time.monotonic()
        self.started = true
        return full

--| Tells the server to send no more, and closes the socket. An observation that goes out of scope does the same.
fn (&&Observation) close():
    if self.cl.sock.port() == 0:
        return
    if self.open:
        self.open = false
        -- Nobody waits for the answer. When it is lost, the server stops as nobody acknowledges its next message.
        bye := Message{kind: .non_confirmable, code: 1, id: self.cl.next_id, token: self.cl.watch,
            options: self.options + {uint_option(Observe, 1)}}
        data := bye.encode() !else {}
        if data.len() > 0:
            self.cl.send_again(data)
    self.cl.news = none
    self.cl.close()

fn (&&Observation) @deinit():
    self.close()

-- Reads what came since the last call.
-fn (&&Observation) catch_up() -> Error!void:
    now := time.monotonic()
    -- The server gives up on a client that acknowledges nothing for a minute.
    if self.again or now - self.read_at > time.seconds(30):
        -- A state from before the pause is not the answer to the new request.
        self.cl.news = none
        self.register()!
        return
    -- The first state is the one when `observe` was called.
    if !self.started:
        return
    for 0..1000:
        m := self.cl.receive(time.monotonic() + time.millis(1))! ?else return
        self.take(&m)

-fn (&&Observation) take(m &Message):
    if !self.cl.take_news(m) and m.kind == .confirmable:
        self.cl.reply(.reset, m.id)

-- Asks for the state and for the next ones. The token stays, so the server knows that it is the same observer.
-fn (&&Observation) register() -> Error!void:
    self.again = true
    res := self.cl.exchange(1, self.options + {uint_option(Observe, 0)}, {}, self.opts, end_of(&self.opts),
        self.cl.watch)!
    -- The answer counts whatever its number is: a server that started again counts from the beginning.
    self.cl.news_no = -1
    self.cl.keep_news(res)
    self.again = false

-- Waits for a notification, and asks again when the last state is too old (RFC 7641, 3.3.1).
-fn (&&Observation) wait_news() -> Error!void:
    -- Some more time for a notification that is on its way.
    grace := self.opts.ack_timeout * 2 + time.millis(random.secure_int(0..self.opts.ack_timeout.millis() * 2 + 1))
    until := self.cl.news_at + time.seconds(self.max_age) + grace
    while self.cl.news == none:
        m := self.cl.receive(until)! ?else:
            self.register()!
            return
        self.take(&m)

-- The server.

--| The limits of a server, and how it stops.
type ServeOptions:
    --| The most handlers at a time. A request past it is answered with 5.03. Those that run for a `Notifier` wait
    --| instead, and leave a quarter of the places to requests.
    max_requests int = 256
    --| How many requests the server remembers, for up to 247 seconds, to answer a copy of a request without running the
    --| handler again. When there are more, it forgets the oldest ones.
    max_remembered int = 4096
    --| The largest payload of a request, whose blocks the server joins (RFC 7959). A larger one is answered with 4.13.
    --| At most 64 payloads wait for more blocks at a time, 16 of one address. A further one is answered with 5.03.
    max_payload int = 1048576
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
    --| Tells the clients that observe a resource when it changes, see `Notifier`.
    notifier ?Notifier = none
    --| The signals that stop the server, such as `{.interrupt, .terminate}`. They are caught only while the server
    --| waits for them, so a second one ends the program at once.
    signals []os.Signal = {}
    --| A future that stops the server when it completes.
    stop ?Future[void] = none
    --| When the server stops, how long it waits for the requests that are being answered.
    shutdown_timeout time.Duration = time.seconds(10)

--| Lets clients observe the resources of a server (RFC 7641). When one changes, call `changed` with its path. The
--| server then runs the handler again for each client that observes it, as for a `GET`, and sends the response.
--| ```cy
--| news := coap.Notifier.new({'/temp', '/rooms/*'})
--| -- In the program:
--| room.temp = 22.5
--| news.changed('/temp')
--| -- And for the server:
--| coap.serve(move sock, handler, {notifier: news})!
--| ```
--| It belongs to one server and to the thread of it. A copy is the same notifier.
type Notifier:
    -state ^NotifierState

-type NotifierState:
    paths  []str
    -- The paths that changed since the server looked.
    dirty  Map[str, bool] = {}
    -- Set while the server waits for a change.
    wake   ?FutureResolver[void] = none
    in_use bool = false

--| `paths` are the resources that clients can observe. One that ends in `*` stands for all that begin like it.
fn Notifier::new(paths []str) -> Notifier:
    return Notifier{state: ^NotifierState{paths: paths}}

--| Tells that the resource at `path` changed. Paths are written as in `Request.path`. Changes that come faster than a
--| client acknowledges them are sent as one, with the last state. It panics for a path that is not one of `paths`.
fn (&Notifier) changed(path str):
    n := self.state
    if !n.covers(path):
        panic('`%{path}` is not a path of this `Notifier`.')
    if n.in_use:
        n.dirty[path] = true
        wake_up(n)

-fn wake_up(n ^NotifierState):
    if n.wake |wake|:
        n.wake = none
        wake.complete()

-fn (&NotifierState) covers(path str) -> bool:
    for self.paths |p|:
        if fits(path, p):
            return true
    return false

--| A resource in the list at `/.well-known/core`. One that a `Notifier` covers is marked there as `obs`.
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

--| The payload converted from CBOR to `T`. On failure, `diag` tells where and why.
fn (&Request) cbor(%T type, diag &&cbor_.Diag) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload, diag)

--| The payload converted from CBOR to `T` with `opts`. For a payload from a client, `{strict: true,
--| ignore_unknown: false}` refuses a float for an integer and a member that no field takes.
fn (&Request) cbor(%T type, opts cbor_.DecodeOptions) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload, opts)

--| The payload converted with `opts`. On failure, `diag` tells where and why. A handler that returns the error
--| answers 5.00, so answer 4.00 itself: `p := req.cbor(T, opts, &&diag) !else: return coap.text(diag.path, 400)`.
fn (&Request) cbor(%T type, opts cbor_.DecodeOptions, diag &&cbor_.Diag) -> cbor_.Error!T:
    return cbor_.decode(T, self.payload, opts, diag)

--| A response with a text.
fn text(body str) -> Response:
    return text(body, 205)

--| A response with a text and `status`, such as 400 for 4.00.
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
--| - It takes a request with more than 256 options for one that is not a CoAP message: a confirmable one is rejected
--|   with a reset, and another one gets no answer.
--| - It sends the payload of a `GET` in blocks when it is larger than `MaxPayload` or the client asks for blocks. The
--|   handler runs for each block. An answer of that size to another method is an error of the handler.
--| - It joins a payload that comes in blocks, up to `ServeOptions.max_payload` bytes, before the handler runs.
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
--| The errors are `error.InvalidArgument` for a limit that is not positive and for a `Notifier` that another server
--| uses, and those of the socket.
fn serve(sock net.UdpSocket, handler Handler, opts ServeOptions) -> !void:
    check(&opts)!
    if opts.notifier |n|:
        if n.state.in_use:
            return error.InvalidArgument
        n.state.in_use = true
    has_stop := opts.signals.len() > 0 or opts.stop != none
    group := ^Scope.new()
    server := ^Server{sock: move sock, handler: handler, opts: move opts, group: group,
        next_id: random.secure_int(0..65536)}
    server.group.start(read_all, {server})
    if has_stop:
        server.group.start(wait_stop, {server})
    if server.opts.notifier |n|:
        server.group.start(watch_changes, {server, n.state})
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
    s.uploads = {}
    s.observers = {}
    s.queue = {}
    if s.opts.notifier |n|:
        n.state.in_use = false
        n.state.wake = none
        n.state.dirty = {}
    -- The scope and its fibers refer to the server and the server to the scope.
    s.group = ^Scope.new()

-fn check(opts &ServeOptions) -> !void:
    if opts.max_requests <= 0 or opts.max_remembered <= 0 or opts.max_retransmit < 0 or
        opts.max_payload < 0:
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
    waiting  Map[str, ^Waiter] = {}
    -- The payloads whose blocks are not all there, by the client and the resource.
    uploads  Map[str, ^Upload] = {}
    -- The clients that observe a resource, by the client and the token.
    observers Map[str, ^Observer] = {}
    -- The notifications that are being sent.
    notifying int = 0
    -- The notifications that wait for the place of a handler.
    queue    []FutureResolver[void] = {}
    -- The number of the next notification, 24 bits.
    news_no  int = 0

-type Waiter:
    done  FutureResolver[void]
    -- Whether the client rejected the answer.
    reset bool = false

-type Upload:
    host    str
    body    []byte
    expires time.Duration

-type Observer:
    -- Its request, which the handler answers again for each change.
    m    Message
    path str
    ex   ^Exchange
    -- Whether an answer to it is on its way, and whether the resource changed since that was made.
    busy  bool = true
    dirty bool = false
    gone  bool = false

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
    -- Set while a late answer waits for its acknowledgement.
    waiter  ?^Waiter = none
    -- The message ID of the last answer that was sent without waiting for its acknowledgement.
    sent_id int = -1

-const Lifetime = 247
-- The most options of a request. One datagram has room for 65,000 empty ones, and nobody else gets an answer while the
-- server reads them.
-const MaxOptions = 256
-- The most answers that wait. They hold no place of a handler, so a client that acknowledges nothing keeps nobody out.
-const MaxPending = 1024
-- The most parts of a query for the list of the resources. RFC 6690 has one.
-const MaxFilters = 8
-- The most payloads that wait for more blocks, and for how many seconds one waits for the next block: as long as the
-- client sends it again.
-const MaxUploads = 64
-const MaxHostUploads = 16
-const UploadTime = 93
-- The most clients that observe. A further one gets an answer without `Observe`, so it knows that no more come.
-const MaxObservers = 1024
-const MaxHostObservers = 256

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
    m := decode_max(data, MaxOptions) !else:
        if data.len() >= 4 and data[0] >> 4 == 4 and !d.multicast:
            send_raw(s, d.host, d.port, empty(.reset, int(data[2]) * 256 + int(data[3])))
        return
    if m.kind == .acknowledgement or m.kind == .reset:
        if s.waiting.get(key_of(d.host, d.port, m.id)) |waiter|:
            if !waiter.done.is_done():
                waiter.reset = m.kind == .reset
                waiter.done.complete()
        else m.kind == .reset:
            -- The client rejects an answer that waits for no acknowledgement. When it was the first one of an
            -- observation, the client wants no more (RFC 7641, 3.6).
            for s.observers.values() |ob|:
                if ob.ex.sent_id == m.id and ob.ex.port == d.port and ob.ex.host == d.host:
                    forget_observer(s, ob)
                    break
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
            _ = s.seen.try_remove(key)
        else:
            s.order.append(key)
    if s.first > 1024 and s.first * 2 > s.order.len():
        s.order = s.order[s.first..].clone()
        s.first = 0

-- Answers one request.
-fn run(s ^Server, ex ^Exchange, m Message, multicast bool):
    -- Before the handler runs, so that no change after it is missed.
    ob := observer_of(s, ex, &m, multicast)
    res := respond(s, ex, &m, multicast)
    if ob |o|:
        if res.ok():
            res = numbered(s, res)
        else:
            forget_observer(s, o)
    ex.done = true
    leave(s)
    s.pending += 1
    if multicast:
        if res.status < 300 and res.payload.len() > 0 and s.pending <= MaxPending:
            time.sleep(time.millis(random.secure_int(0..s.opts.leisure.millis() + 1)))
            answer_now(s, ex, &m, &res)
    else ex.acked:
        if !answer_late(s, ex, &m, &res):
            if ob |o|:
                forget_observer(s, o)
    else:
        answer_now(s, ex, &m, &res)
    s.pending -= 1
    if ob |o|:
        o.busy = false
        if o.dirty:
            start_notify(s, o)
    close_when_idle(s)

-- The socket of a server that stops stays open for the last answers and their acknowledgements.
-fn close_when_idle(s ^Server):
    if s.stopping and s.running + s.pending + s.notifying == 0:
        s.sock.close()

-- Returns the new observer when `m` asks to observe a resource, and forgets it when `m` asks for no more.
-fn observer_of(s ^Server, ex ^Exchange, m &Message, multicast bool) -> ?^Observer:
    n := s.opts.notifier ?else return none
    want := find_uint(m.options, Observe, 3) ?else return none
    if m.code != 1 or multicast:
        return none
    key := observer_key(ex, m)
    if s.observers.get(key) |old|:
        forget_observer(s, old)
    req := read_request(ex, m, false) ?else return none
    if want != 0 or !n.state.covers(req.path) or s.observers.size() >= MaxObservers or s.stopping:
        return none
    of_host := 0
    for s.observers.values() |o|:
        of_host += int(o.ex.host == ex.host)
    -- The request is kept, so a large one is not.
    size := 0
    for m.options |&o|:
        size += o.value.len() + 16
    if of_host >= MaxHostObservers or size > 2048:
        return none
    -- A later block of the state is no request to observe.
    if (find_uint(m.options, Block2, 3) ?else 0) >> 4 != 0:
        return none
    kept := Message{kind: m.kind, code: m.code, id: m.id, token: m.token, options: m.options}
    ob := ^Observer{m: kept, path: req.path, ex: ex}
    s.observers[key] = ob
    return ob

-fn observer_key(ex ^Exchange, m &Message) -> str:
    return '%{ex.host} %{ex.port} %{m.token}'

-fn forget_observer(s ^Server, ob ^Observer):
    if !ob.gone:
        ob.gone = true
        _ = s.observers.try_remove(observer_key(ob.ex, &ob.m))
        -- Ends the answer that waits for its acknowledgement.
        if ob.ex.waiter |waiter|:
            if !waiter.done.is_done():
                waiter.reset = true
                waiter.done.complete()

-- The response with the number of a notification. Numbers grow, so that the client sees which one is the last.
-fn numbered(s ^Server, res Response) -> Response:
    no := s.news_no
    s.news_no = (no + 1) && 0xffffff
    return Response{status: res.status, options: res.options + {uint_option(Observe, no)}, payload: res.payload}

-- Starts to notify the observers of the paths that changed.
-fn watch_changes(s ^Server, n ^NotifierState):
    while !s.stopping:
        if n.dirty.size() == 0:
            wake := FutureResolver.new(void)
            n.wake = wake
            wake.future().await()
            continue
        paths := n.dirty.keys()
        n.dirty = {}
        for s.observers.values() |ob|:
            if paths.contains(ob.path):
                ob.dirty = true
                if !ob.busy:
                    start_notify(s, ob)

-fn start_notify(s ^Server, ob ^Observer):
    if ob.gone or s.stopping:
        return
    ob.busy = true
    s.notifying += 1
    s.group.start(notify, {s, ob})

-- Waits for the place of a handler. Returns false when the server stops. Requests can take the last quarter.
-fn enter(s ^Server) -> bool:
    while !s.stopping:
        if s.running < places(s):
            s.running += 1
            return true
        turn := FutureResolver.new(void)
        s.queue.append(turn)
        turn.future().await()
    return false

-fn places(s ^Server) -> int:
    return s.opts.max_requests - s.opts.max_requests / 4

-fn leave(s ^Server):
    s.running -= 1
    if s.running < places(s) and s.queue.len() > 0:
        turn := s.queue[0]
        s.queue.remove(0)
        turn.complete()

-- Sends the state until it is the last one. The client acknowledges each before the next, so a slow client gets fewer.
-fn notify(s ^Server, ob ^Observer):
    while ob.dirty and !ob.gone and !s.stopping:
        if !enter(s):
            break
        if ob.gone:
            leave(s)
            break
        ob.dirty = false
        res := respond(s, ob.ex, &ob.m, false)
        leave(s)
        if ob.gone:
            break
        ok := res.ok()
        if ok:
            res = numbered(s, res)
        if !answer_late(s, ob.ex, &ob.m, &res) or !ok:
            forget_observer(s, ob)
    ob.busy = false
    s.notifying -= 1
    close_when_idle(s)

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
    if ex.confirmable:
        ex.reply = message_for(m, .acknowledgement, m.id, res)
    else:
        ex.sent_id = next_id(s)
        ex.reply = message_for(m, .non_confirmable, ex.sent_id, res)
    send_raw(s, ex.host, ex.port, ex.reply)

-- Answers after the acknowledgement, until the client acknowledges the answer. When too many answers wait, it is sent
-- only once. Returns false when the client rejected the answer or did not acknowledge it.
-fn answer_late(s ^Server, ex ^Exchange, m &Message, res &Response) -> bool:
    id := next_id(s)
    data := message_for(m, .confirmable, id, res)
    -- The IDs start over after 65536 messages, so the one of an earlier answer does not count for ever.
    ex.sent_id = -1
    if s.pending > MaxPending:
        ex.sent_id = id
        send_raw(s, ex.host, ex.port, data)
        return true
    key := key_of(ex.host, ex.port, id)
    waiter := ^Waiter{done: FutureResolver.new(void)}
    got := false
    s.waiting[key] = waiter
    ex.waiter = waiter
    wait := s.opts.ack_timeout + time.millis(random.secure_int(0..s.opts.ack_timeout.millis() / 2 + 1))
    for 0..s.opts.max_retransmit + 1:
        send_raw(s, ex.host, ex.port, data)
        time.await_timeout(waiter.done.future(), wait) !else:
            wait = wait * 2
            continue
        got = !waiter.reset
        break
    _ = s.waiting.try_remove(key)
    ex.waiter = none
    return got

-- Runs the handler and makes its response one that can be sent.
-fn respond(s ^Server, ex ^Exchange, m &Message, multicast bool) -> Response:
    if refusal(s, m) |status|:
        return Response{status: status}
    req := read_request(ex, m, multicast) ?else:
        return Response{status: 400}
    if m.code > 7:
        return Response{status: 405}
    var last ?Option = none
    if req.option(Block1) |value|:
        if join_upload(s, &&req, uint_value(value) ?else 7) |early|:
            return early
        last = Option{number: Block1, value: value}
        var kept []Option = {}
        for req.options |o|:
            if o.number != Block1:
                kept.append(o)
        req.options = kept
    else req.payload.len() > s.opts.max_payload:
        return too_long(s)
    var res Response = {}
    if s.opts.links.len() > 0 and req.path == '/.well-known/core':
        if req.method != 'GET':
            return Response{status: 405}
        if req.query.len() > MaxFilters:
            return Response{status: 400}
        res = Response{options: {uint_option(ContentFormat, LinkFormat)},
            payload: link_text(s, req.query).to_bytes()}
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
    res = in_blocks(&req, res)
    if last |block|:
        -- Tells the client which block this answers.
        res = Response{status: res.status, options: res.options + {block}, payload: res.payload}
    return res

-fn too_long(s ^Server) -> Response:
    return Response{status: 413, options: {uint_option(Size1, s.opts.max_payload)}}

-- Adds a block to its payload. Returns the answer when more blocks come or this one does not fit, and `none` when
-- `req.payload` is whole (RFC 7959, 2.5).
-fn join_upload(s ^Server, req &&Request, block int) -> ?Response:
    szx := block && 7
    more := block && 8 != 0
    size := 16 << szx
    at := (block >> 4) * size
    if szx == 7 or req.payload.len() > size or (more and req.payload.len() != size):
        return Response{status: 400}
    now := time.monotonic()
    key := '%{req.host} %{req.port} %{req.method} %{req.path} %{req.query}'
    if at == 0:
        _ = s.uploads.try_remove(key)
        if !more:
            return if (req.payload.len() > s.opts.max_payload) too_long(s) else none
        of_host := 0
        for s.uploads.keys() |k|:
            if s.uploads[k].expires <= now:
                _ = s.uploads.try_remove(k)
            else s.uploads[k].host == req.host:
                of_host += 1
        if s.uploads.size() >= MaxUploads or of_host >= MaxHostUploads:
            return Response{status: 503}
        s.uploads[key] = ^Upload{host: req.host, body: {}, expires: now}
    up := s.uploads.get(key) ?else return Response{status: 408}
    if up.body.len() != at or (at > 0 and up.expires <= now):
        _ = s.uploads.try_remove(key)
        return Response{status: 408}
    if at + req.payload.len() > s.opts.max_payload:
        _ = s.uploads.try_remove(key)
        return too_long(s)
    up.body.append(req.payload)
    up.expires = now + time.seconds(UploadTime)
    if more:
        return Response{status: 231, options: {uint_option(Block1, block)}}
    _ = s.uploads.try_remove(key)
    req.payload = up.body
    return none

-- The status for a request with options that the server cannot follow.
-fn refusal(s ^Server, m &Message) -> ?int:
    for m.options |i, &o|:
        if o.number && 1 == 0 or s.opts.critical.contains(o.number):
            continue
        if o.number == ProxyUri or o.number == ProxyScheme:
            return 505
        if o.number == UriPath or o.number == UriQuery:
            continue
        if o.number != UriHost and o.number != UriPort and o.number != Accept and o.number != Block2 and
            o.number != Block1:
            return 402
        -- A value of a wrong length makes the option one that is not understood (RFC 7252, 5.4.3).
        if (o.number == Accept and o.value.len() > 2) or
            ((o.number == Block2 or o.number == Block1) and o.value.len() > 3):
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
-fn link_text(s ^Server, query []str) -> str:
    var out []str = {}
    for s.opts.links |&l|:
        ct := if (l.ct == none) '' else '%{l.ct.?}'
        matches := true
        for query |q|:
            arg := q.split_once('=') ?else continue
            found := switch arg.before:
                case 'href' => fits(l.path, arg.after)
                case 'rt' => any_fits(l.rt, arg.after)
                case 'if' => any_fits(l.iface, arg.after)
                case 'title' => fits(l.title, arg.after)
                case 'ct' => fits(ct, arg.after)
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
        if s.opts.notifier |n|:
            if n.state.covers(l.path):
                text += ';obs'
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
    if s.opts.notifier |n|:
        wake_up(n.state)
    for s.queue |turn|:
        turn.complete()
    s.queue = {}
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
