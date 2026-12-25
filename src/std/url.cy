--| URLs of RFC 3986: read one into its parts, resolve a link against the page it is on, and percent-encode text
--| for a part of a URL. A query string is a `Query` of name and value pairs, as an HTML form sends it.
--| ```cy
--| use url
--|
--| u := url.parse('https://user@example.com:8080/docs/a%20b?q=cyber+lang&page=2#top')!
--| u.scheme                      --> https
--| u.host.?                      --> example.com
--| u.port.?                      --> 8080
--| u.path                        --> /docs/a%20b
--| u.params()!.get('q').?        --> cyber lang
--| u.join('../img/logo.png')!    --> https://user@example.com:8080/img/logo.png
--|
--| q := url.Query{}
--| q.add('q', 'a&b')
--| print('https://example.com/search?' + q.text())   --> https://example.com/search?q=a%26b
--| ```
--| The parts keep the percent-encoding that the text has (`path` is `/docs/a%20b`), and `decode_component` decodes it.
--| The module is like Python's `urllib.parse`, Go's `net/url`, and JavaScript's `URL` and `URLSearchParams`.

--| The errors of `parse` and of decoding.
type Error error:
    --| A control character, a space, or another byte that a URL cannot have in that part.
    case InvalidCharacter
    --| A scheme that does not start with a letter, or a `:` in the first segment of a path, where the text before it
    --| is read as a scheme (`:x`, `1a:b`).
    case InvalidScheme
    --| A port that is not a number from 0 to 65535.
    case InvalidPort
    --| A `%` without two hex digits after it, or escapes that do not make UTF-8.
    case InvalidEscape

--| A URL or a reference to one, in its parts: `scheme://user:password@host:port/path?query#fragment`.
--| Each part but `scheme` and `port` is as the text has it, percent-encoded. A part that is not there is `none`, or
--| `''` for `scheme` and `path`. So `text()` gives the same text back, except for `scheme` and `port`:
--| `http://h/?` keeps its empty query.
--| A struct literal makes a `Url`, and `print` or `text()` writes it:
--| ```cy
--| u := url.Url{scheme: 'https', host: 'example.com', path: '/search', query: 'q=x'}
--| print(u)                      --> https://example.com/search?q=x
--| ```
type Url:
    with Display
    --| Lower case, without its `:`. `''` for a reference without one, such as `/a/b` or `../c`.
    scheme   str = ''
    user     ?str = none
    password ?str = none
    --| The host after `//`, without the `[` and `]` of an IPv6 address. It is `''` in `file:///etc/hosts`, and `none`
    --| when there is no `//`.
    host     ?str = none
    port     ?int = none
    path     str = ''
    --| What follows `?`, without it.
    query    ?str = none
    --| What follows `#`, without it.
    fragment ?str = none

--| Reads `text` into its parts. A reference without a scheme or a host (`/a`, `../b?c`, `#top`) is a `Url` too, for
--| `join`. `parse` does not check what a scheme needs: the result of `parse('https:x')` has no host.
fn parse(text str) -> Error!Url:
    for 0..text.len() |i|:
        b := text[i]
        if b < 0x21 or b == 0x7f:
            return error.InvalidCharacter
    var u Url = {}
    rest := text
    if rest.split_once('#') |s|:
        rest = s.before
        u.fragment = s.after
    if rest.split_once('?') |s|:
        rest = s.before
        u.query = s.after
    -- A scheme is the text up to the first `:` when no `/` comes before it.
    if rest.index(':') |colon|:
        slash := rest.index('/') ?else rest.len()
        if colon < slash:
            scheme := rest[0..colon]
            if !is_scheme(scheme):
                return error.InvalidScheme
            u.scheme = scheme.lower()
            rest = rest[colon + 1..]
    if rest.strip_prefix('//') |after|:
        end := after.index('/') ?else after.len()
        read_authority(&&u, after[0..end])!
        rest = after[end..]
    u.path = rest
    return u

-- Bytes that RFC 3986 does not allow in a host, besides control characters and spaces.
-fn is_host_delim(b byte) -> bool:
    return b == '<' or b == '>' or b == '"' or b == '{' or b == '}' or b == '|' or b == '\\' or b == '^' or
        b == '`' or b == '[' or b == ']'

-fn is_scheme(s str) -> bool:
    if s.len() == 0 or !is_alpha(s[0]):
        return false
    for 1..s.len() |i|:
        b := s[i]
        if !(is_alpha(b) or is_digit(b) or b == '+' or b == '-' or b == '.'):
            return false
    return true

-fn is_alpha(b byte) -> bool:
    return (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z')

-fn is_digit(b byte) -> bool:
    return b >= '0' and b <= '9'

-- `user:password@host:port`.
-fn read_authority(u &&Url, auth str) -> Error!void:
    host_port := auth
    if auth.split_once_last('@') |s|:
        host_port = s.after
        if s.before.split_once(':') |up|:
            u.user = up.before
            u.password = up.after
        else:
            u.user = s.before
    port_text := ''
    has_port := false
    if host_port.strip_prefix('[') |v6|:
        close := v6.index(']') ?else return error.InvalidCharacter
        -- `[]` is no host, and `[v1.x]` (IPvFuture) is not read.
        if close == 0 or v6[0] == 'v' or v6[0] == 'V':
            return error.InvalidCharacter
        -- An IPv6 address: hex digits, `:`, the `.` of an embedded IPv4 address and a zone (`%25eth0`).
        if v6[0..close].count(':') < 2:
            return error.InvalidCharacter
        u.host = v6[0..close]
        after := v6[close + 1..]
        if after.len() > 0:
            port_text = after.strip_prefix(':') ?else return error.InvalidCharacter
            has_port = true
    else host_port.split_once_last(':') |s|:
        -- `h:80:90` and `::1` without the brackets.
        if s.before.contains(':'):
            return error.InvalidCharacter
        u.host = s.before
        port_text = s.after
        has_port = true
    else:
        u.host = host_port
    host := u.host.?
    for 0..host.len() |i|:
        if is_host_delim(host[i]):
            return error.InvalidCharacter
    -- `http://h:/` has an empty port, which is none.
    if has_port and port_text.len() > 0:
        for 0..port_text.len() |i|:
            if !is_digit(port_text[i]):
                return error.InvalidPort
        port := int.parse(port_text) !else return error.InvalidPort
        if port > 65535:
            return error.InvalidPort
        u.port = port

--| The URL as text. The text that `parse` read comes back, with the scheme in lower case, the port in its shortest form
--| and without the `:` of an empty port. `HTTP://h:080/a` gives `http://h:80/a`, and `http://h:/a` gives
--| `http://h/a`.
fn (&Url) text() -> str:
    res := ''
    if self.scheme.len() > 0:
        res += self.scheme + ':'
    if self.host |host|:
        res += '//'
        if self.user |user|:
            res += user
            if self.password |pw|:
                res += ':' + pw
            res += '@'
        res += if (host.contains(':')) '[' + host + ']' else host
        if self.port |port|:
            res += ':' + str(port)
        if self.path.len() > 0 and !self.path.starts_with('/'):
            res += '/'
    else self.path.starts_with('//'):
        -- Without `/.`, the path would be read back as a host.
        res += '/.'
    else self.scheme.len() == 0 and first_segment(self.path).contains(':'):
        -- Without `./`, `a:b` would be read back as a scheme.
        res += './'
    res += self.path
    if self.query |q|:
        res += '?' + q
    if self.fragment |f|:
        res += '#' + f
    return res

-fn first_segment(path str) -> str:
    s := path.split_once('/') ?else return path
    return s.before

--| Returns the port, or the default port of the scheme when the URL has none: 80 for `http` and `ws`, 443 for `https`
--| and `wss`, 21 for `ftp`. For another scheme without a port it returns `none`.
fn (&Url) port_or_default() -> ?int:
    if self.port |p|:
        return p
    return switch self.scheme:
        case 'http', 'ws' => 80
        case 'https', 'wss' => 443
        case 'ftp' => 21
        else => none

--| Returns the pairs of the query, decoded: `+` is a space and `%xx` a byte. Without a query, the `Query` is empty.
fn (&Url) params() -> Error!Query:
    return parse_query(self.query ?else '')

--| Returns the URL that `ref` leads to from this one, as a browser follows a link (RFC 3986, section 5.2). A relative
--| path replaces the last segment of the path, and `.` and `..` segments are removed.
--| ```cy
--| base := url.parse('https://example.com/docs/guide/intro.html')!
--| base.join('setup.html')!      --> https://example.com/docs/guide/setup.html
--| base.join('../api/')!         --> https://example.com/docs/api/
--| base.join('/')!               --> https://example.com/
--| base.join('//cdn.example.com/x.js')!   --> https://cdn.example.com/x.js
--| ```
fn (&Url) join(ref str) -> Error!Url:
    r := parse(ref)!
    var res Url = r
    if r.scheme.len() > 0:
        res.path = remove_dots(r.path)
        return res
    res.scheme = self.scheme
    if r.host != none:
        res.path = remove_dots(r.path)
        return res
    res.user = self.user
    res.password = self.password
    res.host = self.host
    res.port = self.port
    if r.path.len() == 0:
        res.path = self.path
        if r.query == none:
            res.query = self.query
    else r.path.starts_with('/'):
        res.path = remove_dots(r.path)
    else:
        merged := merge(self, r.path)
        res.path = remove_dots(merged)
        -- A relative base gives a relative path: `a/b` and `../c` give `c`.
        if !merged.starts_with('/') and res.path.starts_with('/'):
            res.path = res.path[1..]
    return res

-- Section 5.2.3: the base path without its last segment, then `path`.
-fn merge(base &Url, path str) -> str:
    if base.host != none and base.path.len() == 0:
        return '/' + path
    if base.path.split_once_last('/') |s|:
        return s.before + '/' + path
    return path

-- Section 5.2.4.
-fn remove_dots(path str) -> str:
    input := path
    out := ''
    while input.len() > 0:
        if input.strip_prefix('../') |r|:
            input = r
        else input.strip_prefix('./') |r|:
            input = r
        else input.strip_prefix('/./') |r|:
            input = '/' + r
        else input == '/.':
            input = '/'
        else input.strip_prefix('/../') |r|:
            input = '/' + r
            out = drop_last_segment(out)
        else input == '/..':
            input = '/'
            out = drop_last_segment(out)
        else input == '.' or input == '..':
            input = ''
        else:
            start := if (input.starts_with('/')) 1 else 0
            end := (input[start..].index('/') ?else input.len() - start) + start
            out += input[0..end]
            input = input[end..]
    return out

-fn drop_last_segment(out str) -> str:
    s := out.split_once_last('/') ?else return ''
    return s.before

--| A name and a value of a query.
type Param:
    name  str
    value str

--| The pairs of a query string, `a=1&b=x+y`, in their order. A name can be there more than once (`tag=a&tag=b`).
--| `text()` encodes them as an HTML form does: a space is `+`, and a byte outside `A-Z a-z 0-9 - . _ ~` is `%XX`.
--| `url.Query{}` is empty, and `for q.params |p|:` goes through the pairs.
type Query:
    with Display
    params []Param = {}

--| Reads the query string `text` (without the `?`) into its pairs, decoded. An empty pair (`a=1&&b=2`) is skipped, and
--| a pair without `=` has the value `''`.
fn parse_query(text str) -> Error!Query:
    var q Query = {}
    for text.split('&') |pair|:
        if pair.len() == 0:
            continue
        name, value := pair, ''
        if pair.split_once('=') |s|:
            name, value = s.before, s.after
        q.params += Param{name: decode_form(name)!, value: decode_form(value)!}
    return q

--| The value of the first pair named `name`.
fn (&Query) get(name str) -> ?str:
    for self.params |p|:
        if p.name == name:
            return p.value
    return none

--| The values of the pairs named `name`, in their order.
fn (&Query) get_all(name str) -> []str:
    var res []str = {}
    for self.params |p|:
        if p.name == name:
            res += p.value
    return res

--| Whether a pair is named `name`.
fn (&Query) has(name str) -> bool:
    return self.get(name) != none

--| Adds a pair at the end, even when `name` is there already.
fn (&&Query) add(name str, value str):
    self.params += Param{name: name, value: value}

--| Sets `name` to `value`. The first pair of that name takes the value, and the other pairs of that name are removed.
--| When no pair has the name, a new pair is added at the end.
fn (&&Query) set(name str, value str):
    var res []Param = {}
    found := false
    for self.params |p|:
        if p.name != name:
            res += p
        else !found:
            res += Param{name: name, value: value}
            found = true
    if !found:
        res += Param{name: name, value: value}
    self.params = res

--| Removes every pair named `name`.
fn (&&Query) remove(name str):
    var res []Param = {}
    for self.params |p|:
        if p.name != name:
            res += p
    self.params = res

--| The query string, without `?`: `q=a+b&page=2`.
fn (&Query) text() -> str:
    var parts []str = {}
    for self.params |p|:
        parts += encode_form(p.name) + '=' + encode_form(p.value)
    return parts.join('&')

--| Returns `s` with every byte outside `A-Z a-z 0-9 - . _ ~` written as `%XX`. Use it for one part of a URL: a segment
--| of a path, or a name or a value of a query. It is like JavaScript's `encodeURIComponent` and Python's
--| `quote(s, safe='')`.
fn encode_component(s str) -> str:
    return encode(s, false)

--| Returns `s` with each `%XX` read as a byte. The bytes must be UTF-8. `+` stays `+`, but `parse_query` reads it as a
--| space.
fn decode_component(s str) -> Error!str:
    return decode(s, false)

-fn encode_form(s str) -> str:
    return encode(s, true)

-fn decode_form(s str) -> Error!str:
    return decode(s, true)

-fn is_unreserved(b byte) -> bool:
    return is_alpha(b) or is_digit(b) or b == '-' or b == '.' or b == '_' or b == '~'

-fn encode(s str, form bool) -> str:
    var out []byte = {}
    digits := '0123456789ABCDEF'
    for 0..s.len() |i|:
        b := s[i]
        if is_unreserved(b):
            out += b
        else form and b == ' ':
            out += byte('+')
        else:
            out += byte('%')
            out += digits[b >> 4]
            out += digits[b && 15]
    return str.from_utf8(out) !else ''

-fn hex_value(b byte) -> ?int:
    if b >= '0' and b <= '9':
        return int(b - '0')
    if b >= 'a' and b <= 'f':
        return int(b - 'a') + 10
    if b >= 'A' and b <= 'F':
        return int(b - 'A') + 10
    return none

-fn decode(s str, form bool) -> Error!str:
    if s.index('%') == none and (!form or s.index('+') == none):
        return s
    var out []byte = {}
    i := 0
    while i < s.len():
        b := s[i]
        if b == '%':
            if i + 2 >= s.len():
                return error.InvalidEscape
            hi := hex_value(s[i + 1]) ?else return error.InvalidEscape
            lo := hex_value(s[i + 2]) ?else return error.InvalidEscape
            out += byte(hi * 16 + lo)
            i += 3
            continue
        out += if (form and b == '+') byte(' ') else b
        i += 1
    return str.from_utf8(out) !else return error.InvalidEscape
