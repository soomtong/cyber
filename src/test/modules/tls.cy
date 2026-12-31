use t 'test'
use tls

-- A session begins with the hello, a handshake record of TLS.
s := tls.client('db.example.com', {})!
t.eq(false, s.connected())
step := s.handshake({})!
t.eq(false, step.done)
t.eq(true, step.out.len() > 100)
t.eq(0x16, int(step.out[0]))
t.eq(0x03, int(step.out[1]))

-- Bytes that are not TLS fail the handshake, and the session tells which error.
t.eq(error.Protocol, s.handshake('HTTP/1.1 400 Bad Request\r\n\r\n'.to_bytes()).unwrap_error())
t.eq(true, s.last_error() != '')

-- Before the handshake there is nothing to encrypt or decrypt with.
fresh := tls.client('db.example.com', {verify: .none})!
t.eq(error.Protocol, fresh.encrypt('x'.to_bytes()).unwrap_error())
t.eq(error.Protocol, fresh.decrypt({}).unwrap_error())
t.eq('TlsNotConnected', fresh.last_error())

-- Roots that are not PEM certificates do not load.
t.eq(error.Unsupported, tls.client('h', {roots: 'not a certificate'}).unwrap_error())
-- Empty roots are no roots, not the system's.
t.eq(error.Unsupported, tls.client('h', {roots: ''}).unwrap_error())

--cytest: pass
