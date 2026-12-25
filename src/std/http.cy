use c
use os
use time

--| HTTP and HTTPS requests: `get` a page, or send a `request` with a method, headers and a body.
--|
--| ```cy
--| use http
--|
--| res := http.get('https://example.com', {timeout: time.seconds(10)})!
--| print('%{res.status} %{res.header('content-type') ?else '?'}')
--| print(res.text()!)
--| ```
--|
--| A response with any status is a `Response`, even 404 and 500. Only a request that gets no response is an error.
--| Redirects are followed, up to `Options.redirects`. A body in `gzip`, `deflate` or `zstd` is unpacked.
--| WebAssembly has no HTTP: requests are `error.Unsupported` there.

--| The errors of a request besides those of `os.Error` (`HostNotFound`, `ConnectionRefused`, `TimedOut`, ...).
type HttpError error:
    --| The URL is not one of `http://host/...` and `https://host/...`, or has a space or a control character. An IPv6
    --| address in brackets (`http://[::1]/`) is not supported yet.
    case InvalidUrl
    --| A redirect beyond `Options.redirects`.
    case TooManyRedirects
    --| The TLS of an `https` URL failed: the certificate is not trusted, or the handshake broke off.
    case TlsFailed
    --| The server answered with something that is not HTTP, or with a control character in the reason.
    case BadResponse
    --| The proxy did not open a tunnel for an `https` URL: its answer to `CONNECT` was not 2xx (407 when it wants a
    --| user and a password, 403, 502, ...). For an `http` URL, the answer of the proxy is a `Response`.
    case ProxyFailed

type Error = os.Error || HttpError

--| How a request is sent.
type Options:
    --| The longest time for the whole request, from connecting to the end of the body. `none` waits as long as it
    --| takes.
    timeout ?time.Duration = none
    --| Headers to send. `Host`, `User-Agent`, `Accept-Encoding` and `Content-Type` replace those of the client.
    --| `Content-Length`, `Transfer-Encoding` and `Connection` are set by the client only: giving one of them here is
    --| `error.InvalidArgument`.
    --| `Authorization`, `Proxy-Authorization` and `Cookie` go only to the scheme, host and port of the URL. After a
    --| redirect elsewhere they are left out. `Host` goes only to the server of the URL.
    headers Map[str, str] = {}
    --| The body to send, with `Content-Length`. A request with a body does not follow redirects.
    body ?str = none
    --| The most redirects to follow. With 0 a redirect is returned as it is (status 301, 302, ...).
    redirects int = 10
    --| The HTTP proxy to send the request through: `http://host:port` or `host:port`, or
    --| `http://user:password@host:port` for a proxy that wants a user. `none` takes the proxy of the environment, and
    --| `''` sends the request without a proxy. A proxy URL of another scheme (`https://`, `socks5://`) is
    --| `error.Unsupported`, and one that does not parse is `error.InvalidArgument`.
    --|
    --| The proxy of the environment comes from these variables, as curl reads them:
    --| - `https_proxy` (or `HTTPS_PROXY`) for `https` URLs.
    --| - `http_proxy` for `http` URLs. `HTTP_PROXY` in capitals is not read: a CGI program has the `Proxy` header of
    --|   its request there.
    --| - `all_proxy` (or `ALL_PROXY`) for both.
    --|
    --| `no_proxy` (or `NO_PROXY`) lists the hosts to reach without the proxy of the environment, split by commas. An
    --| entry is one of these, and any of them but `*` can have a `:port`:
    --| - `*` for all hosts.
    --| - A domain, for itself and the names under it (`example.com` or `.example.com`).
    --| - An IPv4 address or block (`10.0.0.0/8`).
    --|
    --| Requests to `localhost` and the loopback addresses never go to the proxy of the environment. A proxy given here
    --| takes every request, even one to `localhost`.
    --|
    --| An `http` request goes to the proxy as it is. An `https` request goes through a `CONNECT` tunnel, with its TLS
    --| to the server of the URL. Each hop of a redirect picks its proxy again.
    proxy ?str = none

--| A response of the server.
type Response:
    --| The status code: 200, 404, ...
    status  int
    --| The text after the status code: `OK`, `Not Found`, ...
    reason  str
    --| The headers, by name in lower case. A header that came more than once has its values joined with `, `.
    headers Map[str, str]
    body    []byte
    --| The URL that gave this response: the URL of the request, or where its redirects led. A user and a password in
    --| the URL are left out, and bytes that are not ASCII are percent-encoded.
    url       str = ''
    --| The redirects that were followed to get here, in order.
    redirects []Redirect = {}
    --| The number of bytes of the body: those in `body`, or for a 2xx `download` those written to the file.
    size      int = 0

--| A redirect that a request followed. `url` is the URL that answered with a 3xx `status`. `location` is the URL that
--| its `Location` header led to, which is the `url` of the next redirect or of the response.
type Redirect:
    status   int
    url      str
    location str

--| The value of the header `name`, whatever its case.
fn (&Response) header(name str) -> ?str:
    return self.headers.get(name.lower())

--| The body as text, or `error.Unicode` when it is not UTF-8.
fn (&Response) text() -> Utf8Error!str:
    return str.from_utf8(self.body)

--| Whether the status is 2xx.
fn (&Response) ok() -> bool:
    return self.status >= 200 and self.status < 300

--| Gets `url`.
fn get(url str) -> Error!Response:
    return request('GET', url, {})

fn get(url str, opts Options) -> Error!Response:
    return request('GET', url, opts)

--| Gets `url` into the file at `path` without holding the body in memory, for a large download.
--| Only the body of a 2xx response goes to the file, and `Response.size` tells its number of bytes. Another status
--| (404, 500) and a 2xx without a body (204) leave the file alone. The body of a 404 is in `Response.body`, as `get`
--| gives it, so check `ok()`.
--| The body is written to a new file beside `path`, which replaces `path` once it is whole. So a download that fails
--| or runs out of time leaves `path` as it was.
--| `path` must be a regular file or not there yet. A directory is `error.IsADirectory`, and a device, a pipe or a
--| symbolic link is `error.InvalidArgument`.
--| Python has `urlretrieve` for this, and curl has `curl -o`.
--| ```cy
--| fn fetch_data() -> !int:
--|     res := http.download('https://example.com/data.zip', 'data.zip', {timeout: time.minutes(10)})!
--|     if !res.ok():
--|         return error.Failed
--|     return res.size
--| ```
fn download(url str, path str) -> Error!Response:
    return download(url, path, {})

fn download(url str, path str, opts Options) -> Error!Response:
    if path.len() == 0 or path.contains('\x00'):
        return error.InvalidArgument
    return send('GET', url, opts, path)

--| Sends a request with `method` (`'GET'`, `'POST'`, `'PUT'`, `'DELETE'`, `'HEAD'`, `'PATCH'`, `'OPTIONS'`) to
--| `url`.
fn request(method str, url str, opts Options) -> Error!Response:
    return send(method, url, opts, '')

-- `path` is the file of `download`, or `''`.
-fn send(method str, url str, opts Options, path str) -> Error!Response:
    if !{'GET', 'POST', 'PUT', 'DELETE', 'HEAD', 'PATCH', 'OPTIONS'}.contains(method):
        return error.InvalidArgument
    -- A space or a control character would end the request line early and start a header of its own.
    for 0..url.len() |i|:
        b := url[i]
        if b <= 0x20 or b == 0x7f:
            return error.InvalidUrl
    var lines []str = {}
    for opts.headers |e|:
        if !is_token(e.key) or e.value.contains('\n') or e.value.contains('\r') or e.value.contains('\x00'):
            return error.InvalidArgument
        -- The framing of the request is the client's.
        name := e.key.lower()
        if name == 'content-length' or name == 'transfer-encoding' or name == 'connection':
            return error.InvalidArgument
        lines += e.key + ': ' + e.value
    timeout_ns := -1
    if opts.timeout |t|:
        if t.is_negative():
            return error.TimedOut
        timeout_ns = if (t.secs() > 1000000000) 1000000000 * 1000000000 else t.secs() * 1000000000 + t.subsec_nanos()
    var proxies Proxies = {}
    if opts.proxy |p|:
        proxies = {http: p, https: p, local: 1}
    else:
        proxies = env_proxies()
    for {proxies.http, proxies.https, proxies.no_proxy} |text|:
        if text.contains('\x00'):
            return error.InvalidArgument
    raw := fetch_raw(method, url, lines.join('\n'), opts.body ?else '', if (opts.body == none) 0 else 1, timeout_ns,
        if (opts.redirects < 0) 0 else opts.redirects, path, proxies)
    if raw.fail != 0:
        return fetch_error(raw.fail)
    headers := Map[str, str]{}
    for raw.headers.split('\n') |line|:
        colon := line.index(':') ?else continue
        name := line[0..colon].lower()
        value := line[colon + 1..].trim(' ')
        if headers.get(name) |prev|:
            headers[name] = prev + ', ' + value
        else:
            headers[name] = value
    var redirects []Redirect = {}
    for raw.redirects.split('\n') |line|:
        parts := line.split('\t')
        if parts.len() != 3:
            continue
        redirects += Redirect{status: int.parse(parts[0]) !else 0, url: parts[1], location: parts[2]}
    return Response{status: raw.status, reason: raw.reason, headers: move headers, body: raw.body.to_bytes(), url: raw.url,
        redirects: move redirects, size: raw.size}

-- The proxies of a request. `http` is the proxy of `http` URLs and `https` that of `https` URLs, `''` for none.
-- `no_proxy` lists the hosts to reach without a proxy. `local` is 1 when `localhost` goes to the proxy too.
-type Proxies:
    http     str = ''
    https    str = ''
    no_proxy str = ''
    local    int = 0

-- The proxies of the environment, as `Options.proxy` tells.
-fn env_proxies() -> Proxies:
    all := env_first('all_proxy', 'ALL_PROXY')
    https := env_first('https_proxy', 'HTTPS_PROXY')
    http := os.get_env('http_proxy') ?else ''
    return {http: if (http.len() > 0) http else all, https: if (https.len() > 0) https else all,
        no_proxy: env_first('no_proxy', 'NO_PROXY'), local: 0}

-- The value of the environment variable `a` when it is not empty, or else the value of `b`, or `''`.
-fn env_first(a str, b str) -> str:
    if os.get_env(a) |v|:
        if v.len() > 0:
            return v
    return os.get_env(b) ?else ''

-- Whether `s` is a header name: a token of RFC 9110.
-fn is_token(s str) -> bool:
    if s.len() == 0:
        return false
    for 0..s.len() |i|:
        b := s[i]
        if (b >= '0' and b <= '9') or (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z'):
            continue
        if "!#$%&'*+-.^_`|~".index(b) == none:
            return false
    return true

-type FetchRaw:
    status  int
    reason  str
    headers str
    body    str
    url     str
    redirects str
    size    int
    fail    int

-- `fetch_now` calls `_fetch` again while `fail` is 18, which means that the VM asked the thread to stop. The
-- checkpoint of its loop then stops the thread, so that result is never taken for the result of the request.
-- In a fiber only the fiber waits: the request runs on a thread of the worker pool
-- (`docs/decisions/project_io_blocking_model.md` 규칙 4). Cancelling the fiber meanwhile does not stop the request,
-- which runs until it ends or its `timeout` passes. The entry fiber of a scope's thread runs the request on its own
-- thread (`@offload_blocking`).
-fn fetch_raw(method str, url str, headers str, body str, has_body int, timeout_ns int, redirects int, path str,
        proxies Proxies) -> FetchRaw:
    if time._offload_blocking():
        return (spawn fetch_now(method, url, headers, body, has_body, timeout_ns, redirects, path, proxies)).await()
    return fetch_now(method, url, headers, body, has_body, timeout_ns, redirects, path, proxies)

-fn fetch_now(method str, url str, headers str, body str, has_body int, timeout_ns int, redirects int, path str,
        proxies Proxies) -> FetchRaw:
    while:
        c.blocking_begin()
        raw := _fetch(method, url, headers, body, has_body, timeout_ns, redirects, path, proxies.http, proxies.https,
            proxies.no_proxy, proxies.local)
        c.blocking_end()
        if raw.fail != 18:
            return raw

#[bind] -fn _fetch(method str, url str, headers str, body str, has_body int, timeout_ns int, redirects int, path str,
    proxy_http str, proxy_https str, no_proxy str, proxy_local int) -> FetchRaw

-- `fail` is the `Fail` of `http.zig`.
-fn fetch_error(fail int) -> Error:
    return switch fail:
        case 1 => error.InvalidUrl
        case 2 => error.HostNotFound
        case 3 => error.ConnectionRefused
        case 4 => error.ConnectionReset
        case 5 => error.Unreachable
        case 6 => error.TimedOut
        case 7 => error.TlsFailed
        case 8 => error.TooManyRedirects
        case 9 => error.BadResponse
        case 10 => error.OutOfMemory
        case 12 => error.Unsupported
        case 13 => error.NotFound
        case 14 => error.PermissionDenied
        case 15 => error.NoSpace
        case 16 => error.IsADirectory
        case 17 => error.InvalidArgument
        case 19 => error.ProxyFailed
        case 20 => error.InvalidArgument
        else => error.Unknown
