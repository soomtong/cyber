use t 'test'
use encoding

-- base64 of RFC 4648, section 10.
for {'', 'f', 'fo', 'foo', 'foob', 'fooba', 'foobar'} |s|:
    enc := encoding.base64_encode(s)
    t.eq(s, str.from_utf8(encoding.base64_decode(enc)!)!)
t.eq('', encoding.base64_encode(''))
t.eq('Zg==', encoding.base64_encode('f'))
t.eq('Zm8=', encoding.base64_encode('fo'))
t.eq('Zm9vYmFy', encoding.base64_encode('foobar'))
t.eq('Zg', encoding.base64_encode('f', {pad: false}))
t.eq('Zm8', encoding.base64_encode('fo', {pad: false}))

-- The URL-safe alphabet: `-` and `_` for `+` and `/`.
data := []byte{0xfb, 0xff, 0xbf}
t.eq('+/+/', encoding.base64_encode(data))
t.eq('-_-_', encoding.base64_encode(data, {url: true}))
t.eq(data, encoding.base64_decode('-_-_', {url: true})!)
t.eq(error.InvalidCharacter, encoding.base64_decode('-_-_').unwrap_error())
t.eq(error.InvalidCharacter, encoding.base64_decode('+/+/', {url: true}).unwrap_error())

-- Decoding: the padding is optional, white space is skipped.
t.eq('hello', str.from_utf8(encoding.base64_decode('aGVsbG8')!)!)
t.eq('hello', str.from_utf8(encoding.base64_decode('aGVs\r\n bG8=\n')!)!)
t.eq('hello', str.from_utf8(encoding.base64_decode('aGVsbG8= ')!)!)
t.eq(error.InvalidLength, encoding.base64_decode('aGVsb').unwrap_error())
t.eq(error.InvalidPadding, encoding.base64_decode('aGVsbG8==').unwrap_error())
t.eq(error.InvalidPadding, encoding.base64_decode('aG=Vs').unwrap_error())
t.eq(error.InvalidPadding, encoding.base64_decode('Zg=').unwrap_error())
t.eq(error.InvalidPadding, encoding.base64_decode('=').unwrap_error())
t.eq(error.InvalidCharacter, encoding.base64_decode('aGV*').unwrap_error())
t.eq(error.InvalidCharacter, encoding.base64_decode('aGVsbG8\x00').unwrap_error())
t.eq(0, encoding.base64_decode('  ')!.len())

-- Bytes that are not UTF-8.
all := []byte(256, 0)
for 0..256 |i|:
    all[i] = byte(i)
t.eq(all, encoding.base64_decode(encoding.base64_encode(all))!)
t.eq(all, encoding.hex_decode(encoding.hex_encode(all))!)

-- hex
t.eq('6869', encoding.hex_encode('hi'))
t.eq('00ff10', encoding.hex_encode([]byte{0, 255, 16}))
t.eq('00FF10', encoding.hex_encode([]byte{0, 255, 16}, {upper: true}))
t.eq('', encoding.hex_encode(''))
t.eq([]byte{0xde, 0xad, 0xbe, 0xef}, encoding.hex_decode('DEADbeef')!)
t.eq([]byte{0xde, 0xad, 0xbe, 0xef}, encoding.hex_decode('de ad\nbe ef')!)
t.eq(error.InvalidLength, encoding.hex_decode('abc').unwrap_error())
t.eq(error.InvalidLength, encoding.hex_decode('abc\n').unwrap_error())
t.eq(error.InvalidLength, encoding.hex_decode('6 ').unwrap_error())
t.eq([]byte{0x68, 0x69}, encoding.hex_decode('68\x0b69')!)
t.eq(error.InvalidLength, encoding.hex_decode('a b').unwrap_error())
t.eq(error.InvalidCharacter, encoding.hex_decode('zz').unwrap_error())
t.eq(0, encoding.hex_decode('')!.len())

--cytest: pass
