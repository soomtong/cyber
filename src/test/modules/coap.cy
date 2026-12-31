use cbor
use coap
use encoding
use t 'test'

-- The messages of CoAP as bytes (RFC 7252, 3).

fn hex(h str) -> []byte:
    return encoding.hex_decode(h.replace(' ', '')) !else panic('bad hex')

fn bad(h str):
    m := coap.decode(hex(h)) !else |err|:
        t.eq(error.BadMessage, err)
        return
    panic('%{h} was read as %{m}')

-- The examples of appendix A: GET /temperature, and its response 2.05 "22.3 C".
get := coap.Message{code: 1, id: 0x7d34, options: {{number: coap.UriPath, value: 'temperature'.to_bytes()}}}
t.eq('40017d34bb74656d7065726174757265', encoding.hex_encode(get.encode()!))
res := coap.decode(hex('60457d34 ff 32322e332043'))!
t.eq(coap.Kind.acknowledgement, res.kind)
t.eq(205, res.code)
t.eq(0x7d34, res.id)
t.eq('22.3 C', str(res.payload))

-- Options are written in the order of their numbers, and those with one number keep their order.
m := coap.Message{kind: .non_confirmable, code: 2, id: 65535, token: {1, 2, 3, 4, 5, 6, 7, 8}, payload: {0xff},
    options: {
        {number: coap.UriQuery, value: 'b'.to_bytes()},
        {number: coap.UriPath, value: 'x'.to_bytes()},
        {number: coap.UriPath, value: 'a'.to_bytes()},
        {number: coap.UriQuery, value: 'a'.to_bytes()},
    }}
t.eq('5802ffff0102030405060708b178016141620161ffff', encoding.hex_encode(m.encode()!))

-- The edges of the delta and the length: 12, 13, 268, 269 and the largest.
for {0, 12, 13, 268, 269, 65535} |number|:
    for {0, 12, 13, 268, 269, 1000} |len|:
        one := coap.Message{code: 205, id: 1, options: {{number: number, value: 'v'.repeat(len).to_bytes()}}}
        data := one.encode()!
        back := coap.decode(data)!
        t.eq(1, back.options.len())
        t.eq(number, back.options[0].number)
        t.eq(len, back.options[0].value.len())
        -- Every shorter input but the head alone is an error.
        for 5..data.len() |i|:
            t.eq(error.BadMessage, coap.decode(data[..i]).unwrap_error())

-- Numbers as options: no leading zeros, and 0 is empty. A reader allows leading zeros.
t.eq('', encoding.hex_encode(coap.uint_option(12, 0).value))
t.eq('3c', encoding.hex_encode(coap.uint_option(12, 60).value))
t.eq('010000', encoding.hex_encode(coap.uint_option(12, 65536).value))
t.eq(60, coap.uint_value({0, 0, 60}).?)
t.eq(4294967295, coap.uint_value({255, 255, 255, 255}).?)
t.eq(true, coap.uint_value({0, 0, 0, 0, 1}) == none)

-- Not a message.
bad('')
bad('400100')
bad('00010001')                 -- Version 0.
bad('80010001')                 -- Version 2.
bad('49010001 010203040506070809')    -- A token of 9 bytes.
bad('4201000101')               -- The token is cut short.
bad('40010001ff')               -- A payload marker without a payload.
bad('40010001f0')               -- 15 as a delta.
bad('400100010f')               -- 15 as a length.
bad('40010001d0')
bad('40010001e000')
bad('40010001e0ffff')           -- The number 65535 + 269.
bad('40010001e0fef2 10')        -- 65535, and 1 more.
bad('4001000105616263')
bad('4000000100')               -- An empty message has 4 bytes.
bad('41000001aa')

-- What cannot be written.
for {
    coap.Message{code: 832},
    coap.Message{code: 1, id: 65536},
    coap.Message{code: 1, id: -1},
    coap.Message{code: 1, token: {1, 2, 3, 4, 5, 6, 7, 8, 9}},
    coap.Message{code: 1, options: {{number: 65536}}},
    coap.Message{code: 1, options: {{number: -1}}},
    coap.Message{code: 0, payload: {1}},
    coap.Message{code: 132},
} |x|:
    t.eq(error.InvalidArgument, x.encode().unwrap_error())

-- The message has its own bytes.
buf := hex('41010001 aa 1161 ff62')
own := coap.decode(buf)!
for 0..buf.len() |i|:
    buf[i] = 0
t.eq_slice([]byte{0xaa}, own.token)
t.eq_slice([]byte{'a'}, own.option(1).?)
t.eq_slice([]byte{'b'}, own.payload)

-- A URL that cannot be asked fails before anything is sent.
for {'http://127.0.0.1/', 'coap:///x', 'coap://127.0.0.1/a#b', 'coap://u@127.0.0.1/', '127.0.0.1/x',
    'coap://127.0.0.1/%zz', 'coap://127.0.0.1/%ff', 'coap://127.0.0.1/a/../b', 'coap://127.0.0.1:0/',
    'coap://127.0.0.1/' + 'x'.repeat(256)} |u|:
    t.eq(error.InvalidUrl, coap.get(u).unwrap_error())
t.eq(error.Unsupported, coap.get('coaps://127.0.0.1/').unwrap_error())

-- The payload as CBOR, with decode options.
type Point:
    x int
    y int

body := cbor.encode(cbor.map({{key: cbor.Value.str('x'), value: cbor.Value.float(1.0)}, {key: cbor.Value.str('y'), value: cbor.Value.int(2)}, {key: cbor.Value.str('z'), value: cbor.Value.int(3)}}))!
got := coap.Response{payload: body}
t.eq(1, got.cbor(Point)!.x)
t.eq(error.Type, got.cbor(Point, {strict: true}).unwrap_error())
var diag cbor.Diag = {}
t.eq(error.UnknownField, got.cbor(Point, {ignore_unknown: false}, &&diag).unwrap_error())
t.eq('$.z', diag.path)
sent := coap.Request{method: 'POST', path: '/p', query: {}, options: {}, payload: body, host: '127.0.0.1', port: 1, multicast: false}
t.eq(2, sent.cbor(Point)!.y)
t.eq(error.Type, sent.cbor(Point, {strict: true}, &&diag).unwrap_error())
t.eq('$.x', diag.path)
t.eq(error.UnknownField, sent.cbor(Point, {ignore_unknown: false}).unwrap_error())
t.eq(error.Type, sent.cbor(Point, {strict: true}, &&diag).unwrap_error())
-- A clean payload, and `diag` without options.
clean := coap.Response{payload: cbor.encode(Point{x: 1, y: 2})!}
t.eq(2, clean.cbor(Point, {strict: true, ignore_unknown: false}, &&diag)!.y)
t.eq('', diag.path)
t.eq(error.Type, got.cbor(str, &&diag).unwrap_error())
t.eq('Expected a string, found map.', diag.msg)

--cytest: pass
