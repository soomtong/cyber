# encoding

Writes bytes as base64 (standard or URL-safe) or hex, and reads them back. Use it for keys in config files, HTTP
`Authorization` headers, JSON fields and tokens. For percent-encoding use [url](url.md).

```cy
use encoding
use test

test.eq('aGVsbG8=', encoding.base64_encode('hello'))
test.eq('hello', str.from_utf8(encoding.base64_decode('aGVsbG8=')!)!)
test.eq('cafe', encoding.hex_encode([]byte{0xca, 0xfe}))
test.eq(2, encoding.hex_decode('CA FE')!.len())
```

## API

| Name | What it does |
| --- | --- |
| `base64_encode(data)`, `base64_encode(data, {url: true, pad: false})` | Base64 text of a `str` or bytes. |
| `base64_decode(text)`, `base64_decode(text, {url: true})` | The bytes, or an `encoding.Error`. |
| `hex_encode(data)`, `hex_encode(data, {upper: true})` | Two hex digits for each byte. |
| `hex_decode(text)` | The bytes. Either case of digits. |
| `escape_html(s)` | `& < > " '` as entities, for text in HTML and quoted attributes. |

`cyber doc --api encoding` prints every signature.

## Gotchas

Decoding returns `[]byte`, not `str`. Read text with `str.from_utf8(bytes)!`, which fails for bytes that are not
UTF-8.

The two base64 alphabets do not mix. A JWT and a token in a URL need `{url: true}`, on both sides. Without it, `-` and
`_` are `error.InvalidCharacter`.

```cy
use encoding
use test

data := []byte{0xfb, 0xef, 0xff}
test.eq('++//', encoding.base64_encode(data))
test.eq('--__', encoding.base64_encode(data, {url: true}))
test.assert(encoding.base64_decode('--__') == error.InvalidCharacter)
test.eq(3, encoding.base64_decode('--__', {url: true})!.len())
```

Padding is written by default and optional when read. `{url: true}` does not turn it off: add `pad: false`.

Encoding never breaks lines, while the `base64` command does. Decoding skips ASCII white space, so wrapped text
(PEM, MIME) reads as it is. PEM header lines such as `-----BEGIN` are not skipped.

The unused bits of the last character are not checked, so different texts can decode to the same bytes. Compare
decoded bytes, not the base64 texts.

```cy
use encoding
use test

test.eq('hi', str.from_utf8(encoding.base64_decode('aGk=')!)!)
test.eq('hi', str.from_utf8(encoding.base64_decode('aGl=')!)!)
```

`hex_decode` takes white space between bytes only. It rejects `0x` and `:` separators, so strip them first. An odd
number of digits is `error.InvalidLength`.

```cy
use encoding
use test

test.assert(encoding.hex_decode('0xff') == error.InvalidCharacter)
test.assert(encoding.hex_decode('de:ad') == error.InvalidCharacter)
test.assert(encoding.hex_decode('abc') == error.InvalidLength)
```

Base64 is not encryption. Anyone can read the text back.

## Real programs

No program in [examples](../../examples) uses `encoding` yet.

## See also

[Base64 and hex](../docs.md#base64-and-hex) in the manual, [hash](hash.md), [url](url.md) and [binary](binary.md).
