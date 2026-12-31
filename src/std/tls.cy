--| TLS client sessions over bytes, with the TLS 1.3 and 1.2 of Zig's standard library. A session does not own a
--| socket: the program sends what the session gives and gives it what comes, so that a fiber waits for its socket
--| as it does without TLS. Modules such as `postgres` use it to make a connection private after it starts.
--|
--| ```cy
--| use tls
--|
--| s := tls.client('db.example.com', {})!
--| step := s.handshake({})!       -- the first step has only the hello to send
--| -- send `step.out`, read the answer into `got`, and call `s.handshake(got)` until `step.done`.
--| ```

type TlsError error:
    --| The certificate of the server is not trusted, has expired, or is for another host.
    case Certificate
    --| The server ended the session with an alert.
    case Alert
    --| The bytes from the server do not fit TLS, or the session cannot go on.
    case Protocol
    --| TLS is not available on this platform, or the roots that were given do not load or cannot be kept to.
    case Unsupported

type Error = TlsError

--| What a session checks of the server.
type Verify enum:
    --| The chain of certificates up to a trusted root, and the host name. The default.
    case full
    --| The chain up to a trusted root, any host name.
    case ca
    --| Nothing. The traffic is hidden from onlookers, not from a server in the middle.
    case none

--| How a session trusts the server.
type Options:
    verify Verify = .full
    --| PEM text of the roots to trust instead of the system's, such as the CA of a database service. Text without a
    --| certificate is `error.Unsupported`, never the system's roots. Windows does not take roots of its own yet.
    roots  ?str = none

--| A step of the handshake: the bytes to send now, and whether the handshake ended.
type Step:
    out  []byte
    done bool

--| The plaintext of the records that came, and whether the server closed the session.
type Plain:
    data   []byte
    closed bool

--| A TLS client session.
type Session:
    with NoCopy
    -h    int
    -done bool = false
    -why  str = ''

-type RawStep:
    out  []byte
    code int

#[bind] -fn new_(host [&const]byte, verify int, has_roots bool, roots [&const]byte) -> int
#[bind] -fn free_(h int)
#[bind] -fn handshake_(h int, input [&const]byte) -> RawStep
#[bind] -fn decrypt_(h int, input [&const]byte) -> RawStep
#[bind] -fn encrypt_(h int, data [&const]byte) -> RawStep
#[bind] -fn end_(h int) -> RawStep

--| A session with the server `host`, the name that its certificate must hold.
fn client(host str, opts Options) -> Error!Session:
    roots := opts.roots ?else ''
    h := new_(host.to_bytes(), int(opts.verify), opts.roots != none, roots.to_bytes())
    if h == 0:
        return error.Unsupported
    return Session{h: h}

fn (&Session) @deinit():
    free_(self.h)

--| Adds the bytes `input` from the server and goes on with the handshake. The first call takes none. A handshake
--| longer than 256 KiB or than 64 attempts (each a call that completes a record), or with an empty record, is
--| `error.Protocol`. After the end it gives nothing more to send.
fn (&&Session) handshake(input [&const]byte) -> Error!Step:
    r := handshake_(self.h, input)
    if r.code < 0:
        return self.failed(r.out)
    self.done = r.code == 1
    return Step{out: r.out, done: self.done}

--| Adds the bytes `input` from the server and returns the plaintext of the whole records among them. Bytes of a
--| record that is not whole yet wait for the next call.
fn (&&Session) decrypt(input [&const]byte) -> Error!Plain:
    r := decrypt_(self.h, input)
    if r.code < 0:
        return self.failed(r.out)
    return Plain{data: r.out, closed: r.code == 2}

--| The records to send for `data`.
fn (&&Session) encrypt(data [&const]byte) -> Error![]byte:
    r := encrypt_(self.h, data)
    if r.code < 0:
        return self.failed(r.out)
    return r.out

--| The alert that tells the server the session ends (close_notify), to send before the socket closes. The session
--| takes nothing after it.
fn (&&Session) close() -> Error![]byte:
    r := end_(self.h)
    if r.code < 0:
        return self.failed(r.out)
    return r.out

--| Whether the handshake ended.
fn (&Session) connected() -> bool:
    return self.done

--| The name of the last error, such as `CertificateExpired` or `TlsAlert(handshake_failure)`. After an error the
--| session takes nothing more.
fn (&Session) last_error() -> str:
    return self.why

-fn (&&Session) failed(name []byte) -> Error:
    -- A call to a session that failed keeps the first cause as `last_error`.
    if str(name) == 'TlsSessionFailed' and self.why != '':
        return error.Protocol
    self.why = str(name)
    if self.why.starts_with('Certificate') or self.why == 'TlsCertificateNotVerified':
        return error.Certificate
    if self.why.starts_with('TlsAlert'):
        return error.Alert
    return error.Protocol
