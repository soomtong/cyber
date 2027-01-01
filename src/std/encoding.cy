--| Text forms of bytes: base64 (RFC 4648, standard and URL-safe) and hex. For data that has to pass through
--| text, such as a key in a config file, an HTTP `Authorization` header, a JSON field or a checksum:
--| ```cy
--| use encoding
--|
--| encoding.base64_encode('hello')               --> aGVsbG8=
--| encoding.base64_encode('hi?', {url: true, pad: false})   --> aGk_
--| encoding.base64_decode('aGVsbG8=')!           -- the bytes of `hello`
--| encoding.hex_encode('hi')                     --> 6869
--| encoding.hex_decode('68 69')!                 -- {0x68, 0x69}
--| ```
--| Encoding takes a `str` or bytes and returns a `str`. Decoding returns bytes, which `str.from_utf8` reads as text.
--| Decoding skips ASCII white space: space, tab, `\n`, `\r`, `\v` and `\f`. So base64 broken into lines (PEM, MIME) and
--| hex with spaces between the bytes decode as they are. The module is like Python's `base64` and `bytes.hex`, Go's
--| `encoding/base64` and `encoding/hex`, and JavaScript's `Uint8Array.toBase64` and `toHex`.

--| The errors of decoding.
type Error error:
    --| A character that is neither of the alphabet nor white space: `+` or `/` in URL-safe base64, `-` or `_`
    --| in standard base64, or a letter past `f` in hex.
    case InvalidCharacter
    --| Base64 whose last group has one character, or a hex digit without its pair before white space or the end.
    case InvalidLength
    --| `=` that does not fill the last group of base64 to four characters, or `=` with something other than white
    --| space after it.
    case InvalidPadding

type Base64Options:
    --| The URL-safe alphabet, with `-` and `_` for `+` and `/`: for URLs, file names and JWTs.
    url bool = false
    --| Whether the encoding ends with `=` to make its length a multiple of four. Decoding takes the text with or
    --| without it.
    pad bool = true

type HexOptions:
    --| Upper-case digits `A` to `F`; decoding takes either case.
    upper bool = false

#[bind] -fn b64_encode_str_(src str, url bool, pad bool) -> str
#[bind] -fn b64_encode_bytes_(src [&const]byte, url bool, pad bool) -> str
#[bind] -fn b64_decode_(src str, dst [&]byte, url bool) -> int
#[bind] -fn hex_encode_str_(src str, upper bool) -> str
#[bind] -fn hex_encode_bytes_(src [&const]byte, upper bool) -> str
#[bind] -fn hex_decode_(src str, dst [&]byte) -> int

--| The base64 text of the bytes of `s`: `base64_encode('hello')` is `aGVsbG8=`.
fn base64_encode(s str) -> str:
    return b64_encode_str_(s, false, true)

fn base64_encode(s str, opts Base64Options) -> str:
    return b64_encode_str_(s, opts.url, opts.pad)

--| The base64 text of `data`.
fn base64_encode(data [&const]byte) -> str:
    return b64_encode_bytes_(data, false, true)

fn base64_encode(data [&const]byte, opts Base64Options) -> str:
    return b64_encode_bytes_(data, opts.url, opts.pad)

--| The bytes of base64 `text`, with or without its `=` padding. `{url: true}` reads the URL-safe alphabet.
fn base64_decode(text str) -> Error![]byte:
    return base64_decode(text, {})

fn base64_decode(text str, opts Base64Options) -> Error![]byte:
    var buf []byte = []byte(text.len() / 4 * 3 + 2, 0)
    n := b64_decode_(text, buf.span(), opts.url)
    if n < 0:
        return decode_error(n)
    buf.size_down(n)
    return buf

--| Two hex digits for each byte of `s`, lower-case unless `{upper: true}`: `hex_encode('hi')` is `6869`.
fn hex_encode(s str) -> str:
    return hex_encode_str_(s, false)

fn hex_encode(s str, opts HexOptions) -> str:
    return hex_encode_str_(s, opts.upper)

--| Two hex digits for each byte of `data`.
fn hex_encode(data [&const]byte) -> str:
    return hex_encode_bytes_(data, false)

fn hex_encode(data [&const]byte, opts HexOptions) -> str:
    return hex_encode_bytes_(data, opts.upper)

--| The bytes of hex `text`, digits of either case. White space may stand between two bytes (`de ad be ef`).
fn hex_decode(text str) -> Error![]byte:
    var buf []byte = []byte(text.len() / 2, 0)
    n := hex_decode_(text, buf.span())
    if n < 0:
        return decode_error(n)
    buf.size_down(n)
    return buf

-fn decode_error(code int) -> Error:
    return switch code:
        case -1 => error.InvalidCharacter
        case -2 => error.InvalidLength
        else => error.InvalidPadding

--| Returns `s` with the five characters that have a meaning in HTML written as entities: `&` as `&amp;`, `<` as
--| `&lt;`, `>` as `&gt;`, `"` as `&quot;` and `'` as `&#39;`, as lodash's `_.escape` writes them. Go's
--| `html.EscapeString`, Python's `html.escape` and Bun's `escapeHTML` escape the same five with other entities, which
--| browsers read the same. The result is safe as the text of an element and as an attribute value in quotes. It is
--| not safe inside `<script>`, `<style>`, an event attribute such as `onclick`, or an attribute without quotes, and it
--| does not check a URL in `href` or `src` (a `javascript:` URL stays one).
--| ```cy
--| print(encoding.escape_html('<a href="x">Tom & Jerry\'s</a>'))
--| --> &lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&#39;s&lt;/a&gt;
--| ```
fn escape_html(s str) -> str:
    first := s.index_any(html_special.span()) ?else return s
    var out []byte = {}
    out.ensure_cap(s.len() + s.len() / 8 + 16)
    i := 0
    at := first
    while:
        -- The text up to the next special character goes in one piece.
        out.append(s[i..at].span())
        switch s[at]:
            case '&': out.append('&amp;'.span())
            case '<': out.append('&lt;'.span())
            case '>': out.append('&gt;'.span())
            case '"': out.append('&quot;'.span())
            else: out.append('&#39;'.span())
        i = at + 1
        at = i + (s[i..].index_any(html_special.span()) ?else break)
    out.append(s[i..].span())
    -- Only ASCII bytes were replaced, so the text is as valid UTF-8 as it was.
    return str(out)

-const html_special = '&<>"\''
