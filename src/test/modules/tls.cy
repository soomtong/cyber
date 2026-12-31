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

-- An empty record moves the handshake no further and fails it.
empty := tls.client('db.example.com', {verify: .none})!
_ = empty.handshake({})!
t.eq(error.Protocol, empty.handshake({0x16, 0x03, 0x03, 0x00, 0x00}).unwrap_error())
t.eq('TlsUnexpectedMessage', empty.last_error())

-- Each record that comes whole runs the handshake again from the start, so a server that sends many small records is
-- stopped after 64 attempts. These carry a ServerHello of 16 KiB a byte at a time.
small := tls.client('db.example.com', {verify: .none})!
_ = small.handshake({})!
big_hello := []byte{0x02, 0x00, 0x40, 0x00}
var calls int = 1
while calls < 100:
    b := if (calls - 1 < big_hello.len()) big_hello[calls - 1] else byte(0)
    calls += 1
    _ = small.handshake({0x16, 0x03, 0x03, 0x00, 0x01, b}) !else:
        break
t.eq(65, calls)
t.eq('TlsHandshakeTooLong', small.last_error())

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

-- More of RFC 5280: a leaf whose extKeyUsage leaves out serverAuth (ekuleaf, from inter), an issuer with a critical
-- extension that the client does not apply (ncca has nameConstraints, and signs ncleaf), and a root that is no CA
-- (noca, which signs nleaf). The very certificate of a server may be its own pinned root (selfleaf).
ekuleaf := encoding.base64_decode('MIIBTTCB9KADAgECAgECMAoGCCqGSM49BAMCMBAxDjAMBgNVBAMMBWludGVyMCAXDTI2MTIzMTEwMzQ1NVoYDzIxMjYxMjA3MTAzNDU1WjASMRAwDgYDVQQDDAdla3VsZWFmMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEc2pQraChuG7gKILLTS8ys356HAtzyvhVANAcIctVbJ2Vh+7ERM4f3wUj65mbpll0iNtmtwx89cGEUJxhWbA//6M7MDkwDAYDVR0TAQH/BAIwADAUBgNVHREEDTALgglsb2NhbGhvc3QwEwYDVR0lBAwwCgYIKwYBBQUHAwIwCgYIKoZIzj0EAwIDSAAwRQIhAJTp4/exhV+dhj04EINvhfY6PLg7936UEYeQjqUS8lR+AiBhP3W2ps8Ztd9LCO3ucYDtvnYHy6PQk/2z09KO3O27uQ==')!
ncca := encoding.base64_decode('MIIBTTCB9KADAgECAgECMAoGCCqGSM49BAMCMAwxCjAIBgNVBAMMAVIwIBcNMjYxMjMxMTAzNDU1WhgPMjEyNjEyMDcxMDM0NTVaMA8xDTALBgNVBAMMBG5jY2EwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQSEKk8xMhhNOM4wSIBMmh99Xiqrh1n6fmIxH4tLnOF0l+RE3WFaLpX43oqr/FRm6bnSYs1yNPN/TfLjGXDyYVNo0IwQDAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwICBDAdBgNVHR4BAf8EEzARoA8wDYILZXhhbXBsZS5jb20wCgYIKoZIzj0EAwIDSAAwRQIhAJffdVlHdWazPeRdNhw2fUfH9jtkZS394BpIi2K6rbE7AiBJ0zOHTFriFNWyjvkknI1oBOdEr28Yzdo6SUrBJ20lqg==')!
ncleaf := encoding.base64_decode('MIIBNzCB3aADAgECAgECMAoGCCqGSM49BAMCMA8xDTALBgNVBAMMBG5jY2EwIBcNMjYxMjMxMTAzNDU1WhgPMjEyNjEyMDcxMDM0NTVaMBExDzANBgNVBAMMBm5jbGVhZjBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABIRay7vWYyUsLEjCm3sam6VPiAKfRNkZpSBQlKIYuhOzeV1pgiC+FaYdJD95DMQhdnfxcdjwvVxxIUh+TVrmFRajJjAkMAwGA1UdEwEB/wQCMAAwFAYDVR0RBA0wC4IJbG9jYWxob3N0MAoGCCqGSM49BAMCA0kAMEYCIQD59PzFF4YRVNGsawwH5BFi+PFkANRsGZT908leLODqwAIhAJ0s9g1In3pe1cCJinAfSp7wXNFuy67CLNes5EWXZTs7')!
nleaf := encoding.base64_decode('MIIBNTCB3KADAgECAgECMAoGCCqGSM49BAMCMA8xDTALBgNVBAMMBG5vY2EwIBcNMjYxMjMxMTAzNDU1WhgPMjEyNjEyMDcxMDM0NTVaMBAxDjAMBgNVBAMMBW5sZWFmMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEcj5+h2VAsDCKop2BMvBc19y0qysDyPf7AvQjRc7zay07jGcTH2AyEVI81MzwLTNgxPogvfOKlszyXO4q2r//f6MmMCQwDAYDVR0TAQH/BAIwADAUBgNVHREEDTALgglsb2NhbGhvc3QwCgYIKoZIzj0EAwIDSAAwRQIgbzonlEoXrwpye5MkLBy9P5fgRLvNmNAwSOHaks04niACIQDjpPbxB8elTpHYEBzS+QiWzkdxBgBvNihpjzK6EyRISQ==')!
noca_pem := '-----BEGIN CERTIFICATE-----\n' +
    'MIIBPjCB5aADAgECAhRsltPLgVDnM2Wb35ZVdHTuGcOylDAKBggqhkjOPQQDAjAP\n' +
    'MQ0wCwYDVQQDDARub2NhMCAXDTI2MTIzMTEwMzQ1NVoYDzIxMjYxMjA3MTAzNDU1\n' +
    'WjAPMQ0wCwYDVQQDDARub2NhMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEif2X\n' +
    'WMh6oyL0arKLYQSLPlq9GAE6TYfMtpEns10IV3B1HDF+XKN/CYNSK2dBlYAgUBNL\n' +
    '6WE05pmz51MshLVVtqMdMBswDAYDVR0TAQH/BAIwADALBgNVHQ8EBAMCB4AwCgYI\n' +
    'KoZIzj0EAwIDSAAwRQIhAMEbchnEMmNfjDnF3WX5coynumUAsDs4q2txLpFXZUiV\n' +
    'AiAqdApVbV6TAfXjwRofhCbTVaTwWn0XIsGJ9+UWBQf6Pw==\n' +
    '-----END CERTIFICATE-----\n'
selfleaf_pem := '-----BEGIN CERTIFICATE-----\n' +
    'MIIBUTCB+KADAgECAhQd1s9dfwT4MWCU7qam8zErNGhqDjAKBggqhkjOPQQDAjAU\n' +
    'MRIwEAYDVQQDDAlsb2NhbGhvc3QwIBcNMjYxMjMxMTAzNDU1WhgPMjEyNjEyMDcx\n' +
    'MDM0NTVaMBQxEjAQBgNVBAMMCWxvY2FsaG9zdDBZMBMGByqGSM49AgEGCCqGSM49\n' +
    'AwEHA0IABCvX4BViZsdbjrZwk3DB+uyTl987wlJXk2GFSABv0aMiobes5rz3JENy\n' +
    'Y1ErYoZkSgoiIE9yRkLvIg7VZ88JxnijJjAkMAwGA1UdEwEB/wQCMAAwFAYDVR0R\n' +
    'BA0wC4IJbG9jYWxob3N0MAoGCCqGSM49BAMCA0gAMEUCIQCyCjgcbjLnYWTY44hs\n' +
    'dUDMKHpAPVfXQ3P5vCg4VglJawIgc321k7ExNBuFhew93y9olylQXM74oohsYvPs\n' +
    'Aw4Bp54=\n' +
    '-----END CERTIFICATE-----\n'
selfleaf := encoding.base64_decode('MIIBUTCB+KADAgECAhQd1s9dfwT4MWCU7qam8zErNGhqDjAKBggqhkjOPQQDAjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwIBcNMjYxMjMxMTAzNDU1WhgPMjEyNjEyMDcxMDM0NTVaMBQxEjAQBgNVBAMMCWxvY2FsaG9zdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABCvX4BViZsdbjrZwk3DB+uyTl987wlJXk2GFSABv0aMiobes5rz3JENyY1ErYoZkSgoiIE9yRkLvIg7VZ88JxnijJjAkMAwGA1UdEwEB/wQCMAAwFAYDVR0RBA0wC4IJbG9jYWxob3N0MAoGCCqGSM49BAMCA0gAMEUCIQCyCjgcbjLnYWTY44hsdUDMKHpAPVfXQ3P5vCg4VglJawIgc321k7ExNBuFhew93y9olylQXM74oohsYvPsAw4Bp54=')!
t.eq('error.Certificate TlsCertificateNotVerified', chain_error(test_root, {ekuleaf, inter})!)
t.eq('error.Certificate CertificateCriticalExtensionUnsupported', chain_error(test_root, {ncleaf, ncca})!)
t.eq('error.Certificate TlsCertificateNotVerified', chain_error(noca_pem, {nleaf})!)
t.eq('more', chain_error(selfleaf_pem, {selfleaf})!)

-- nameConstraints that are not critical are not applied either, so ncsoft, which has them, signs no certificate that
-- is taken. A leaf whose extKeyUsage holds serverAuth among others is (saleaf).
ncsoft := encoding.base64_decode('MIIBTDCB86ADAgECAgEDMAoGCCqGSM49BAMCMAwxCjAIBgNVBAMMAVIwIBcNMjYxMjMxMTA1MDUzWhgPMjEyNjEyMDcxMDUwNTNaMBExDzANBgNVBAMMBm5jc29mdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABAx8WvDra01RvBFHo9TIFkUFE5eVn0kTWRy+Q2y3o5HI+bBuMh0MVQDau6Av42JohK7RqZ/AeAhGV6FNV57FabqjPzA9MA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgIEMBoGA1UdHgQTMBGgDzANggtleGFtcGxlLmNvbTAKBggqhkjOPQQDAgNIADBFAiAnlg/vAD0mCgfrKW1JayWe9oW5+DUUrr68NfQZ7KU8wgIhAN+vUA/IGvklIj2L1uN1+w2Ziefp/VvgjeegibPG6tyB')!
nsleaf := encoding.base64_decode('MIIBODCB36ADAgECAgEDMAoGCCqGSM49BAMCMBExDzANBgNVBAMMBm5jc29mdDAgFw0yNjEyMzExMDUwNTNaGA8yMTI2MTIwNzEwNTA1M1owETEPMA0GA1UEAwwGbnNsZWFmMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEZd/orZkwKXJz6oZEyEJNnReHlILfLM0iq3p7+ECChVK+vyvblXvnMCu0nO5mA9CIThBDWkajhw5SHfO7+08K9KMmMCQwDAYDVR0TAQH/BAIwADAUBgNVHREEDTALgglsb2NhbGhvc3QwCgYIKoZIzj0EAwIDSAAwRQIhAMblJNnCc0Ll3Miru9gdrXOIhfKvH8Rjg9j7RfGpDNAHAiBO4/vKDOTeWrW9q/Z4BkSDT8W77xJhd+OxyL+ArFvWBw==')!
saleaf := encoding.base64_decode('MIIBVzCB/aADAgECAgEDMAoGCCqGSM49BAMCMBAxDjAMBgNVBAMMBWludGVyMCAXDTI2MTIzMTEwNTA1M1oYDzIxMjYxMjA3MTA1MDUzWjARMQ8wDQYDVQQDDAZzYWxlYWYwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQoSwDA1yg35HyJesIVE6WIhtp4Jc/b44yaurT2s04TkxTHDqbSWyqVzvv1Ap8DafxpQ7nfKZrGXXBpqhfZQ8+Po0UwQzAMBgNVHRMBAf8EAjAAMBQGA1UdEQQNMAuCCWxvY2FsaG9zdDAdBgNVHSUEFjAUBggrBgEFBQcDAgYIKwYBBQUHAwEwCgYIKoZIzj0EAwIDSQAwRgIhAJiGeYMPt77C3Hrc0bObi2S9IERTceYGIZPNkVTPyRZjAiEA85FbFRiQUmBq2I9S7DUYlAdNUDz3xm3gy5OJA3o7buk=')!
t.eq('error.Certificate CertificateCriticalExtensionUnsupported', chain_error(test_root, {nsleaf, ncsoft})!)
t.eq('more', chain_error(test_root, {saleaf, inter})!)
-- A session that checks nothing takes them all.
fn unchecked(certs [][]byte) -> !str:
    s := tls.client('localhost', {verify: .none})!
    _ = s.handshake({})!
    step := s.handshake(flight(certs)) !else |err|:
        return '%{err} %{s.last_error()}'
    return if (step.done) 'done' else 'more'
t.eq('more', unchecked({ncca})!)
t.eq('more', unchecked({ncleaf, ncca})!)
t.eq('more', unchecked({ekuleaf})!)

-- A root bounds the chain too: r0 (pathlen 0) signs d0 itself but no CA (i0, which signs l0), and rc, whose
-- extKeyUsage leaves out serverAuth, signs no server (lc). Nor does ic, an issuer with such extKeyUsage (li).
r0_pem := '-----BEGIN CERTIFICATE-----\n' +
    'MIIBRDCB6qADAgECAhRdRvvcuvz99SbE98SB/EytbCd7ajAKBggqhkjOPQQDAjAN\n' +
    'MQswCQYDVQQDDAJyMDAgFw0yNjEyMzExMTEwMzFaGA8yMTI2MTIwNzExMTAzMVow\n' +
    'DTELMAkGA1UEAwwCcjAwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAATNqjeQoBeg\n' +
    'sUDxKw572q0+exvm65QPwgAVU3P6scARDbC0XQ4JjHVNgPsa0ZgB4MWKHD/ds055\n' +
    'gPYqnEAPFeVDoyYwJDASBgNVHRMBAf8ECDAGAQH/AgEAMA4GA1UdDwEB/wQEAwIC\n' +
    'BDAKBggqhkjOPQQDAgNJADBGAiEAjr9b9iQqqXj6f6R6Iu1SXAaeHiS3qfCEVUgW\n' +
    'CPhmPAoCIQCyhJ22AvSg87SEGnNSWGB/JGIc4makljfDDMlVPbiLLg==\n' +
    '-----END CERTIFICATE-----\n'
rc_pem := '-----BEGIN CERTIFICATE-----\n' +
    'MIIBVTCB/KADAgECAhRW3vWueC3kRUj/cl5Hmd2fP75VQTAKBggqhkjOPQQDAjAN\n' +
    'MQswCQYDVQQDDAJyYzAgFw0yNjEyMzExMTEwMzFaGA8yMTI2MTIwNzExMTAzMVow\n' +
    'DTELMAkGA1UEAwwCcmMwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAASCgrJbKMo/\n' +
    '6OOKrRRFAJk40aAtnwcxtXIGWQEFMeaBAWjR6EMiM8G6W9X0fIXZt2ZfhMZN2otV\n' +
    'NB1SX6DAxLa4ozgwNjAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwICBDAT\n' +
    'BgNVHSUEDDAKBggrBgEFBQcDAjAKBggqhkjOPQQDAgNIADBFAiALSUFx1dZA64Yp\n' +
    'uMCuRfiJo77I1Y34bJo85ImXGTONPAIhAKmtY6i1gqWRiR/7LIGKXuVvdH/CD7ey\n' +
    '52sBGAGXS19Q\n' +
    '-----END CERTIFICATE-----\n'
i0 := encoding.base64_decode('MIIBLjCB1KADAgECAgEEMAoGCCqGSM49BAMCMA0xCzAJBgNVBAMMAnIwMCAXDTI2MTIzMTExMTAzMVoYDzIxMjYxMjA3MTExMDMxWjANMQswCQYDVQQDDAJpMDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABJuhcdK/Q5mFic3spoVPMg7UFrdLe5Z+tltkKUyJgXWJoAMKfFaXLIdoiFlZTM+IshorLlxxTMVtKix3O+C9Gz2jIzAhMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgIEMAoGCCqGSM49BAMCA0kAMEYCIQC2ssqLTsaaJMs8WfGo/qX8nKvZ59foy/kU0SVOXyNDdwIhAOoLq79qvsVDbUeRc73YIK0kDVXOxql5z7GZYWX5eVjT')!
l0 := encoding.base64_decode('MIIBLzCB16ADAgECAgEEMAoGCCqGSM49BAMCMA0xCzAJBgNVBAMMAmkwMCAXDTI2MTIzMTExMTAzMVoYDzIxMjYxMjA3MTExMDMxWjANMQswCQYDVQQDDAJsMDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABGyr29gwXh1aewYBrEYpX3blkjhzS9DkZXtL5dEYAtkYe+aPxdUgsr2uZePibMr7YwQouEd2ZA8qfQphu7axbJmjJjAkMAwGA1UdEwEB/wQCMAAwFAYDVR0RBA0wC4IJbG9jYWxob3N0MAoGCCqGSM49BAMCA0cAMEQCIHnEBi/mBEBAfnOSqEnz2IolCXvpTAmkFyXhialRrnH/AiAt6afTvxAswRq8xVSwkaAUHYMmwKq3L8HZLZhw3LwWQg==')!
d0 := encoding.base64_decode('MIIBMDCB16ADAgECAgEEMAoGCCqGSM49BAMCMA0xCzAJBgNVBAMMAnIwMCAXDTI2MTIzMTExMTAzMVoYDzIxMjYxMjA3MTExMDMxWjANMQswCQYDVQQDDAJkMDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABIwrNuF2RrM9mpB5xBlDw0UGvsdCVliyQANLws6trJIWKMc3QJy65WVJf2XnESuYaHhcdk4zLrebOQ5WSBf3RKyjJjAkMAwGA1UdEwEB/wQCMAAwFAYDVR0RBA0wC4IJbG9jYWxob3N0MAoGCCqGSM49BAMCA0gAMEUCIH5RTzJUm1fbLKJuBI2VNKAU4UABT8lILIc2I6ygQCmQAiEA3115btcW4ppUGk4IJ0QyxBXnno1T/2fyIyrcjGbKGzA=')!
lc := encoding.base64_decode('MIIBMDCB16ADAgECAgEEMAoGCCqGSM49BAMCMA0xCzAJBgNVBAMMAnJjMCAXDTI2MTIzMTExMTAzMVoYDzIxMjYxMjA3MTExMDMxWjANMQswCQYDVQQDDAJsYzBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABEZUHar3AW6umspCV+D0PiZjmOpTBC41aPW8jG09VCDCLF7OPPy0SmfiMf7ZcXslmVMGqUqFYeHgJnI+vNXFVtOjJjAkMAwGA1UdEwEB/wQCMAAwFAYDVR0RBA0wC4IJbG9jYWxob3N0MAoGCCqGSM49BAMCA0gAMEUCIHw8RszsFRacZgb4AD/TENeC922YSLISZqsaD4R9HDsBAiEAlAVr2mCQgl34VElnVe+Zv4GWRbnFK4xX2EXIPDg+Q0w=')!
ic := encoding.base64_decode('MIIBQDCB6KADAgECAgEEMAoGCCqGSM49BAMCMAwxCjAIBgNVBAMMAVIwIBcNMjYxMjMxMTExMDMyWhgPMjEyNjEyMDcxMTEwMzJaMA0xCzAJBgNVBAMMAmljMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEzMwUBUueYMtos3feZQZZ3bVXXT2WjwBrSvLsmyhYtNz9Q1qdJYI49Ar4p+769B+vShJVgbEw8mH0SDfmKLs0RaM4MDYwDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAgQwEwYDVR0lBAwwCgYIKwYBBQUHAwIwCgYIKoZIzj0EAwIDRwAwRAIgQUbG8eITZe2KyBhYK0rkCQsVbP+JYsyPtRsCnhyE/RUCIEQJyUX58pHVeUOBqZ9hGudR+U6r0rBzs/3/9MLWJLah')!
li := encoding.base64_decode('MIIBMDCB16ADAgECAgEEMAoGCCqGSM49BAMCMA0xCzAJBgNVBAMMAmljMCAXDTI2MTIzMTExMTAzMloYDzIxMjYxMjA3MTExMDMyWjANMQswCQYDVQQDDAJsaTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABMfnFLlO27eUFp72DHT4Xo9y5rI4JEbqkp/X5VkObCsCa7+3XglVhmFx6zeZx7+S/kr4TuVnFO3Jx6WzbHFXWKijJjAkMAwGA1UdEwEB/wQCMAAwFAYDVR0RBA0wC4IJbG9jYWxob3N0MAoGCCqGSM49BAMCA0gAMEUCIB6xLrv4IBgCSNYjQ9XJv8JPTkiEq/5sQZcN6imc7GZjAiEA1FYHpiy846cYKWst+KCOmyL+G30c78YFBsGy3U+1eB0=')!
t.eq('more', chain_error(r0_pem, {d0})!)
t.eq('error.Certificate TlsCertificateNotVerified', chain_error(r0_pem, {l0, i0})!)
t.eq('error.Certificate TlsCertificateNotVerified', chain_error(rc_pem, {lc})!)
t.eq('error.Certificate TlsCertificateNotVerified', chain_error(test_root, {li, ic})!)

-- A server sends one Certificate message, with a certificate in it. A chain that it does not end at a trusted root
-- fails at once (only Windows asks the system then), so a second message cannot go on from it.
cert_msg := fn(certs [][]byte) -> []byte:
    whole := flight(certs)
    n := whole.len() - 47
    return []byte{0x16, 0x03, 0x03, byte(n >> 8), byte(n && 0xff)} + whole[47..]
fn first_error(root str, records [][]byte) -> !str:
    s := tls.client('localhost', {roots: root})!
    _ = s.handshake({})!
    var all []byte = {}
    for records |r|:
        all += r
    step := s.handshake(all) !else |err|:
        return '%{err} %{s.last_error()}'
    return if (step.done) 'done' else 'more'
t.eq('error.Certificate TlsCertificateNotVerified', first_error(test_root, {flight({good})})!)
t.eq('error.Certificate TlsCertificateNotVerified', first_error(test_root, {flight({good}), cert_msg({inter})})!)
t.eq('error.Certificate TlsCertificateNotVerified', first_error(test_root, {flight({})})!)

-- A session id longer than 32 bytes is an error; its length was added in a byte and overflowed.
long_id := []byte{0x02, 0, 0, 38, 0x03, 0x03} + []byte(32, 1) + []byte{0xff, 0xc0, 0x2f, 0}
t.eq('error.Protocol TlsIllegalParameter', first_error(test_root, {[]byte{0x16, 0x03, 0x03, 0, 42} + long_id})!)

--cytest: pass

-- A CertificateRequest before the ServerHello is out of turn.
early := tls.client('db.example.com', {verify: .none})!
_ = early.handshake({})!
t.eq(error.Protocol, early.handshake({0x16, 0x03, 0x03, 0x00, 0x05, 0x0d, 0x00, 0x00, 0x01, 0x00}).unwrap_error())
t.eq('TlsUnexpectedMessage', early.last_error())
