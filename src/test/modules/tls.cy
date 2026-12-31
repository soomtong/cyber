use t 'test'
use encoding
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

-- A certificate whose DER is cut short is an error, not a read past the buffer, even before any check of trust.
hello := []byte{0x02, 0, 0, 38, 0x03, 0x03} + []byte(32, 0) + []byte{0, 0xc0, 0x2f, 0}
cert := []byte{0x0b, 0, 0, 8, 0, 0, 5, 0, 0, 2, 0x30, 0x82}
body := hello + cert
record := []byte{0x16, 0x03, 0x03, 0, byte(body.len())} + body
for []tls.Verify{.none, .full} |v|:
    bad := tls.client('db.example.com', {verify: v})!
    _ = bad.handshake({})!
    t.eq(error.Certificate, bad.handshake(record).unwrap_error())
    t.eq('CertificateFieldHasInvalidLength', bad.last_error())
    -- A session that failed takes nothing more.
    t.eq(error.Protocol, bad.handshake({}).unwrap_error())
t.eq(error.Unsupported, tls.client('h', {roots: '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n'}).unwrap_error())

-- An address is no name for SNI (RFC 6066): the hello to one is shorter than to a name of the same length.
by_ip := tls.client('10.0.0.1', {verify: .none})!
by_name := tls.client('a.b.c.de', {verify: .none})!
t.eq(by_name.handshake({})!.out.len() - by_ip.handshake({})!.out.len(), 9 + 8)

-- Only a CA signs certificates (basicConstraints, RFC 5280). The certificates of TLS 1.2 come in clear text and are
-- checked before the key exchange, so a recorded flight of the server tests the chain. Root R (100 years) signs
-- inter (CA) and notca (not a CA) and p0 (CA, pathlen 0); inter signs good, notca signs evil, p0 signs p1 (CA), which
-- signs deep, all for localhost.
good := encoding.base64_decode('MIIBNDCB3KADAgECAgEBMAoGCCqGSM49BAMCMBAxDjAMBgNVBAMMBWludGVyMCAXDTI2MTIzMTEwMDcxNVoYDzIxMjYxMjA3MTAwNzE1WjAPMQ0wCwYDVQQDDARnb29kMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEMvcmcq+ZI+EW3jHoIN99wQ/ALnzVdpkp0VFWHTZf1Mm7bQqTbZhPo71Me9uAoNWzMWaTeJyEJp5JpOHaGmfADKMmMCQwDAYDVR0TAQH/BAIwADAUBgNVHREEDTALgglsb2NhbGhvc3QwCgYIKoZIzj0EAwIDRwAwRAIgYYDWPt6yrzY6x/T+M0beupoObLpXELye/HhHc5nj58sCIB9J1Rej06pYLOtvP4EcgI1N9VaxL6i/FoMAOwPxL0sO')!
inter := encoding.base64_decode('MIIBLzCB1qADAgECAgEBMAoGCCqGSM49BAMCMAwxCjAIBgNVBAMMAVIwIBcNMjYxMjMxMTAwNzE1WhgPMjEyNjEyMDcxMDA3MTVaMBAxDjAMBgNVBAMMBWludGVyMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEZcIN60fKJbNgIH7Yq6o09eAvoqdIA9XEObZHXXwsZXDXG8yzxoCkcxIlXKoEBSNSClYOHmyi47GVn3HtrdCjZKMjMCEwDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAgQwCgYIKoZIzj0EAwIDSAAwRQIhALtRUedLLiH5BviKQJP9AM+dHZQf5u3Sbvv2uOQP2FmAAiB2Rpnugp7UHMDoNYDW+i8hVMcSjnT234SJX0Z7NPcbnQ==')!
evil := encoding.base64_decode('MIIBNTCB3KADAgECAgEBMAoGCCqGSM49BAMCMBAxDjAMBgNVBAMMBW5vdGNhMCAXDTI2MTIzMTEwMDcxNVoYDzIxMjYxMjA3MTAwNzE1WjAPMQ0wCwYDVQQDDARldmlsMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEGt2pOcYXXQaAe5XbP/qiRiUIASM68ZIlmOutosiK6ACvSt7XLYqRtlW3vN7ps2EIc5LPD8CnZzwRtcD11gQ6QaMmMCQwDAYDVR0TAQH/BAIwADAUBgNVHREEDTALgglsb2NhbGhvc3QwCgYIKoZIzj0EAwIDSAAwRQIgKfdnGoZS7jSXd2B7hxsUuiWx8h7RFq8UGTuCEGd0jm4CIQD5T9mlTghEfKLiQ3Xl18RqQPtCzqiM8bChZUzBI6lsWg==')!
notca := encoding.base64_decode('MIIBMTCB2aADAgECAgEBMAoGCCqGSM49BAMCMAwxCjAIBgNVBAMMAVIwIBcNMjYxMjMxMTAwNzE1WhgPMjEyNjEyMDcxMDA3MTVaMBAxDjAMBgNVBAMMBW5vdGNhMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE6RlFk8TS/dzry3FgrRexIT3M9HifjaLpWi5fktqBk3SphsmL+M6oqaXwOi1bf/K9TYz8F4TiAObtKQV/bMlmyqMmMCQwDAYDVR0TAQH/BAIwADAUBgNVHREEDTALgglsb2NhbGhvc3QwCgYIKoZIzj0EAwIDRwAwRAIgJN6RXBArZzEAOJFSayjPrKyQouVCvOtupoiqeQQ7zNECIAZRQFMbOKUNprTXmT1fZYDNP4ADHfICIkiIrvTbL951')!
deep := encoding.base64_decode('MIIBMzCB2aADAgECAgEBMAoGCCqGSM49BAMCMA0xCzAJBgNVBAMMAnAxMCAXDTI2MTIzMTEwMDcxNloYDzIxMjYxMjA3MTAwNzE2WjAPMQ0wCwYDVQQDDARkZWVwMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE+bkczyWYwclNxjOtVAffq5Y75O5ma+0ShYSYfr8uaMb7g3B6krW8Yr6HQzm7S93zAf4C4/VsNL9BXHkRg2JVv6MmMCQwDAYDVR0TAQH/BAIwADAUBgNVHREEDTALgglsb2NhbGhvc3QwCgYIKoZIzj0EAwIDSQAwRgIhAMGlMPBucS7GWrI4mkPgblWjljnKGLtvtt7OVL+bXsTHAiEAqLeus61sDGYaMlhdXoWJ3aunzOKl9z/YMN+Frf1sMOo=')!
p1 := encoding.base64_decode('MIIBLTCB1KADAgECAgEBMAoGCCqGSM49BAMCMA0xCzAJBgNVBAMMAnAwMCAXDTI2MTIzMTEwMDcxNVoYDzIxMjYxMjA3MTAwNzE1WjANMQswCQYDVQQDDAJwMTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABLVhOfeX2XGXmJFsWmLVdiK/Hp+c34Nj9eAD/SKCNL12CJ9XmD4bkU5UmQ60Cz1u/jHyYHPGl9jjonwmS487k0CjIzAhMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgIEMAoGCCqGSM49BAMCA0gAMEUCIEQ1MCM2VUoHdrpdQMvmyqTYAR3nklUUgHQAYrnCGg1LAiEAmglvYNrE40xPOC70xWFut17//aaEabW8+awziVk7lAo=')!
p0 := encoding.base64_decode('MIIBLzCB1qADAgECAgEBMAoGCCqGSM49BAMCMAwxCjAIBgNVBAMMAVIwIBcNMjYxMjMxMTAwNzE1WhgPMjEyNjEyMDcxMDA3MTVaMA0xCzAJBgNVBAMMAnAwMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEQyStuU98Hv7fv+kFk5XSTTXXiy0lk2SJfTabkAsoKoniVDESBZUV227I5UcOpiYj4v5AZKyRDjDSHdOa5ChMo6MmMCQwEgYDVR0TAQH/BAgwBgEB/wIBADAOBgNVHQ8BAf8EBAMCAgQwCgYIKoZIzj0EAwIDSAAwRQIhAJ/YtrEYcjOjTCuey3JTuvYW8Yl0o7DZnozuD0wQ/4VFAiAeQfmhw4KPslH48rdhqXlnA651YSuReOCLZxR/SxsHqg==')!
test_root := '-----BEGIN CERTIFICATE-----\n' +
    'MIIBPzCB5aADAgECAhR8TZUxYefNoNUtUf7L2gtRi+CnZjAKBggqhkjOPQQDAjAM\n' +
    'MQowCAYDVQQDDAFSMCAXDTI2MTIzMTEwMDcxNVoYDzIxMjYxMjA3MTAwNzE1WjAM\n' +
    'MQowCAYDVQQDDAFSMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEhR+h3UOr4MSO\n' +
    'nT2rX+yzZHWRzLDb21im3GZkSBT3SVBjVVEzfmtLArBUkoXvz3hWV3CZgaRDVM4K\n' +
    'VKtL+ku2wKMjMCEwDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAgQwCgYI\n' +
    'KoZIzj0EAwIDSQAwRgIhAJqZ0THnFocoUYbwoWHWTECD2+IFJKDWNxb58A0Bv5g7\n' +
    'AiEA8OYKqqJtVKbiG2iqsg2FGIYDY5wTgI7upv3ZPFc/qAw=\n' +
    '-----END CERTIFICATE-----\n'

fn u24(n int) -> []byte:
    return []byte{byte(n >> 16), byte((n >> 8) && 0xff), byte(n && 0xff)}

fn flight(certs [][]byte) -> []byte:
    var list []byte = {}
    for certs |c|:
        list += u24(c.len()) + c
    msg := []byte{0x0b} + u24(list.len() + 3) + u24(list.len()) + list
    body := []byte{0x02, 0, 0, 38, 0x03, 0x03} + []byte(32, 1) + []byte{0, 0xc0, 0x2f, 0} + msg
    return []byte{0x16, 0x03, 0x03, byte(body.len() >> 8), byte(body.len() && 0xff)} + body

fn chain_error(root str, certs [][]byte) -> !str:
    s := tls.client('localhost', {roots: root})!
    _ = s.handshake({})!
    step := s.handshake(flight(certs)) !else |err|:
        return '%{err} %{s.last_error()}'
    return if (step.done) 'done' else 'more'

t.eq('more', chain_error(test_root, {good, inter})!)
t.eq('error.Certificate TlsCertificateNotVerified', chain_error(test_root, {evil, notca})!)
t.eq('error.Certificate TlsCertificateNotVerified', chain_error(test_root, {deep, p1, p0})!)

-- An alert without a name is no panic: `last_error` gives its number. Then the session keeps that cause.
fn alert_name(description int) -> !str:
    a := tls.client('db.example.com', {verify: .none})!
    _ = a.handshake({})!
    t.eq(error.Alert, a.handshake([]byte{0x15, 0x03, 0x03, 0, 2, 2, byte(description)}).unwrap_error())
    name := a.last_error()
    t.eq(error.Protocol, a.encrypt('x'.to_bytes()).unwrap_error())
    t.eq(name, a.last_error())
    return name
t.eq('TlsAlert(handshake_failure)', alert_name(0x28)!)
t.eq('TlsAlert(99)', alert_name(0x63)!)

-- A signature longer than the RSA key of the certificate is an error, not a copy past the buffer.
rsa_cert := encoding.base64_decode('MIIDBDCCAeygAwIBAgIUQx+ZilmJA39/N4rqeiJaL3p6XzQwDQYJKoZIhvcNAQELBQAwFDESMBAGA1UEAwwJbG9jYWxob3N0MB4XDTI2MTIzMTA5MDY1NloXDTI3MDEzMDA5MDY1NlowFDESMBAGA1UEAwwJbG9jYWxob3N0MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAnXaoXIqXbYd+Maiqs2jnAWqDC5+sMlYpzvgAYgDgEKxkj58x0GepeBfHOmhWKO+Ie9mHKx2cB0VbDurMiMuJNJ0W46dipObtBNgu9iF5mnsfJziCxEDCvjUR/fsbqOS5T76uSGptmUryjIo3OfKHkdIEg726OsRBzGJM1mf5hr05rTUCUbgQuP3iWiSX/TrdBbSbeguVz7Kb/dXwO9Q+FUs/ulj88cahUZ9fBh9TEoTT6+1u8BqfmLVPdOjG4x7ug5eONLgpBBiz92e78F62pSSmoomut0j8GSmydwQwVr4w396PWFAGJbkdfazGgAg94kOFUOtbg8NSX3gUSHRs2wIDAQABo04wTDAdBgNVHQ4EFgQUTO0j8pQ5Fc13Sa4tY+aYSnc+VaIwDwYDVR0TAQH/BAUwAwEB/zAaBgNVHREEEzARgglsb2NhbGhvc3SHBH8AAAEwDQYJKoZIhvcNAQELBQADggEBAEwAd4g7RVAt+h0C2OoUNz+Ce1IzxmQzZdIZJXp5ffpMnsszG+7h/gJY4eATgWyKk3nqfNuau/vVG0Tsjt1WR8YICaR9Y0H6BifLv8jMY1ofq2lK4mODQfuWL++MzZ/ZkTczqfoHMfaEn5X29gDzPDGAHwse6rVi3VQonl9uhugNzCM8khdTWJOiINpq3BNmMBEzRHvxY1oNkTkmfaFlgy/MaD7gcbIARMr5COMYd+h6yo/5h5RDWbh6j2ByS0Qj5SZG+0LVkynw99kVSX+Zk3tyOaljPSpbhG3YA4Qn06u5WE3rfPU0o5VFYIxLz51NQKhGBlbN+zPoj/Vir9w7iKc=')!
kx := []byte{0x03, 0x00, 0x1d, 32} + []byte(32, 9) + []byte{0x04, 0x01, 0x01, 0x2c} + []byte(300, 7)
kx_msg := []byte{0x0c} + u24(kx.len()) + kx
rsa_flight := flight({rsa_cert})
kx_record := []byte{0x16, 0x03, 0x03, byte(kx_msg.len() >> 8), byte(kx_msg.len() && 0xff)} + kx_msg
long_sig := tls.client('localhost', {verify: .none})!
_ = long_sig.handshake({})!
t.eq(false, long_sig.handshake(rsa_flight)!.done)
t.eq(error.Protocol, long_sig.handshake(kx_record).unwrap_error())
t.eq('TlsBadRsaSignatureBitCount', long_sig.last_error())

-- A name longer than DNS allows cannot be sent.
long_name := tls.client('a'.repeat(300), {verify: .none})!
t.eq(error.Protocol, long_name.handshake({}).unwrap_error())

--cytest: pass
