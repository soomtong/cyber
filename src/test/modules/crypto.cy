use t 'test'
use crypto
use encoding

fn h(text str) -> []byte:
    return encoding.hex_decode(text) !else:
        panic(text)

fn hex(b [&const]byte) -> str:
    return encoding.hex_encode(b)

fn range_bytes(lo int, n int) -> []byte:
    out := []byte(n, 0)
    for 0..n |i|:
        out[i] = byte(lo + i)
    return out

fn auth_fails(key []byte, sealed []byte) -> bool:
    _ = crypto.open(key, sealed) !else |e|:
        return e == error.Auth
    return false

fn open_str(key []byte, sealed []byte, ad str) -> str:
    plain := crypto.open(key, sealed, ad) !else |e|:
        return '%{e}'
    return str(plain)

-- seal and open: the nonce is random, so two seals differ, and a change to any byte fails.
key := crypto.new_key()
t.eq(key.len(), 32)
a := crypto.seal(key, 'card 4111')
b := crypto.seal(key, 'card 4111')
t.eq(a.len(), 24 + 9 + 16)
t.assert(hex(a) != hex(b))
t.eq(str(crypto.open(key, a)!), 'card 4111')
for 0..a.len() |i|:
    c := a.clone()
    c[i] = c[i] ~ 1
    t.assert(auth_fails(key, c))
t.assert(auth_fails(crypto.new_key(), a))
t.assert(auth_fails(key, a[0..39]))
t.assert(auth_fails(key, []byte{}))
t.eq(str(crypto.open(key, crypto.seal(key, ''))!), '')

-- Associated data must match.
s := crypto.seal(key, 'v', 'row 7')
t.eq(open_str(key, s, 'row 7'), 'v')
t.eq(open_str(key, s, 'row 8'), 'error.Auth')
t.eq(open_str(key, crypto.seal(key, 'v'.span(), 'row 7'), 'row 7'), 'v')
t.eq(open_str(key, crypto.seal(key, 'v', 'row 7'.span()), 'row 7'), 'v')

-- Each cipher round trips with `seal`, and its nonce is at the start.
for []crypto.Cipher{.xchacha20_poly1305, .chacha20_poly1305, .aes256_gcm} |c|:
    sealed := crypto.seal(c, key, 'hello'.span(), 'ad'.span())
    t.eq(sealed.len(), crypto.nonce_len(c) + 5 + 16)
    t.eq(str(crypto.open(c, key, sealed, 'ad'.span())!), 'hello')

-- RFC 8439 2.8.2: ChaCha20-Poly1305.
sunscreen := "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
k := range_bytes(0x80, 32)
aad := h('50515253c0c1c2c3c4c5c6c7')
ct := crypto.encrypt(.chacha20_poly1305, k, h('070000004041424344454647'), sunscreen.span(), aad)
t.eq(hex(ct[0..16]), 'd31a8d34648e60db7b86afbc53ef7ec2')
t.eq(hex(ct[ct.len() - 16..]), '1ae10b594f09e26a7e902ecbd0600691')
t.eq(str(crypto.decrypt(.chacha20_poly1305, k, h('070000004041424344454647'), ct, aad)!), sunscreen)

-- draft-irtf-cfrg-xchacha A.3.1: XChaCha20-Poly1305.
xct := crypto.encrypt(.xchacha20_poly1305, k, range_bytes(0x40, 24), sunscreen.span(), aad)
t.eq(hex(xct[0..16]), 'bd6d179d3e83d43b9576579493c0e939')
t.eq(hex(xct[xct.len() - 16..]), 'c0875924c1c7987947deafd8780acf49')

-- NIST GCM test cases 13 and 14: AES-256-GCM with a zero key and nonce.
zero32 := []byte(32, 0)
zero12 := []byte(12, 0)
t.eq(hex(crypto.encrypt(.aes256_gcm, zero32, zero12, []byte{}, []byte{})), '530f8afbc74536b9a963b4f1c4cb738b')
t.eq(hex(crypto.encrypt(.aes256_gcm, zero32, zero12, []byte(16, 0), []byte{})),
    'cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919')

-- RFC 8032 7.1 test 1: Ed25519.
ed := crypto.key_pair(.ed25519, h('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60'))!
t.eq(hex(ed.public), 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a')
sig := ed.sign('')
t.eq(hex(sig), 'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b')
t.assert(crypto.verify(.ed25519, ed.public, '', sig))
t.assert(!crypto.verify(.ed25519, ed.public, 'x', sig))
t.assert(!crypto.verify(.ed25519, ed.public[0..31], '', sig))
t.assert(!crypto.verify(.ed25519, ed.public, '', sig[0..63]))

-- RFC 6979 A.2.5: ECDSA P-256 with SHA-256, message "sample".
ec := crypto.key_pair(.ecdsa_p256, h('c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721'))!
t.eq(hex(ec.public), '0460fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb67903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299')
-- The signature of the RFC verifies. `sign` derives its nonce as `std.crypto` does, which differs from the RFC, so
-- its signature is another one, the same each time.
rfc_sig := h('efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8')
t.assert(crypto.verify(.ecdsa_p256, ec.public, 'sample', rfc_sig))
esig := ec.sign('sample')
t.eq(hex(esig), hex(ec.sign('sample')))
-- The `s` of the RFC is above n/2, and `sign` gives the low one.
t.assert(rfc_sig[32] >= 0x80)
t.assert(esig[32] < 0x80)
-- A compressed SEC1 key is not read.
compressed := []byte(33, 0)
compressed[0] = if (ec.public[64] && 1 == 1) 0x03 else 0x02
for 1..33 |i|:
    compressed[i] = ec.public[i]
t.assert(!crypto.verify(.ecdsa_p256, compressed, 'sample', rfc_sig))
t.assert(crypto.verify(.ecdsa_p256, ec.public, 'sample', esig))
t.assert(!crypto.verify(.ecdsa_p256, ec.public, 'samplE', esig))
t.assert(!crypto.verify(.ecdsa_p256, []byte(65, 0), 'sample', esig))

-- New pairs sign and verify; a signature does not verify with the other algorithm's key.
for []crypto.SignAlg{.ed25519, .ecdsa_p256} |alg|:
    p := crypto.generate(alg)
    t.eq(p.secret.len(), 32)
    t.eq(p.public.len(), if (alg == .ed25519) 32 else 65)
    t.assert(crypto.verify(alg, p.public, 'msg', p.sign('msg')))
    q := crypto.key_pair(alg, p.secret)!
    t.eq(hex(q.public), hex(p.public))

-- A secret key that is not valid.
fn bad_secret(alg crypto.SignAlg, secret []byte) -> bool:
    _ = crypto.key_pair(alg, secret) !else |e|:
        return e == error.Format
    return false

t.assert(bad_secret(.ecdsa_p256, []byte(32, 0)))
t.assert(bad_secret(.ecdsa_p256, []byte(32, 0xff)))
t.assert(bad_secret(.ed25519, []byte(31, 0)))

-- Password hashes round trip, with small costs to keep the test fast.
ph := crypto.password_hash('hunter2', {memory: 64, passes: 1})
t.assert(ph.starts_with('$argon2id$v=19$m=64,t=1,p=1$'))
t.assert(crypto.password_verify(ph, 'hunter2')!)
t.assert(!crypto.password_verify(ph, 'hunter3')!)
t.assert(ph != crypto.password_hash('hunter2', {memory: 64, passes: 1}))
bh := crypto.password_hash('pw', {alg: .bcrypt, rounds_log: 4})
t.assert(bh.starts_with('$2b$04$'))
t.assert(crypto.password_verify(bh, 'pw')!)
t.assert(!crypto.password_verify(bh, 'pW')!)
sh := crypto.password_hash('pw', {alg: .scrypt, ln: 4, r: 8})
t.assert(sh.starts_with('$scrypt$ln=4,r=8,p=1$'))
t.assert(crypto.password_verify(sh, 'pw')!)
t.assert(!crypto.password_verify(sh, 'pw ')!)

-- Strings of other systems: the argon2 reference implementation and OpenBSD's bcrypt.
t.assert(crypto.password_verify('$argon2id$v=19$m=65536,t=2,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc', 'password')!)
t.assert(crypto.password_verify('$argon2i$v=19$m=65536,t=2,p=4$c29tZXNhbHQ$RdescudvJCsgt3ub+b+dWRWJTmaaJObG', 'password')!)
t.assert(crypto.password_verify('$2a$05$CCCCCCCCCCCCCCCCCCCCC.E5YPO9kmyuRGyh0XouQYb4YMJKvyOeW', 'U*U')!)
-- The unused bits of the last character of a bcrypt salt are ignored, as other systems do.
t.assert(crypto.password_verify('$2a$05$CCCCCCCCCCCCCCCCCCCCC/E5YPO9kmyuRGyh0XouQYb4YMJKvyOeW', 'U*U')!)
t.assert(crypto.password_verify('$2y$05$CCCCCCCCCCCCCCCCCCCCC.E5YPO9kmyuRGyh0XouQYb4YMJKvyOeW', 'U*U')!)
t.assert(crypto.password_verify('$2b$08$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe', 'The devil himself')!)

fn format_error(stored str) -> bool:
    _ = crypto.password_verify(stored, 'x') !else |e|:
        return e == error.Format
    return false

-- Strings that cannot be read, or ask for costs above the limits.
t.assert(format_error(''))
t.assert(format_error('hunter2'))
t.assert(format_error('$argon2id$'))
t.assert(format_error('$argon2id$v=19$m=65536,t=2,p=1$c29tZXNhbHQ'))
t.assert(format_error('$argon2id$m=65536,t=2,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc'))
t.assert(format_error('$argon2id$v=19$m=4194304,t=2,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc'))
t.assert(format_error('$argon2id$v=19$m=65536,t=1000,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc'))
t.assert(format_error('$2b$17$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe'))
t.assert(format_error('$argon2id$v=19$m=1048576,t=5,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc'))
t.assert(format_error('$scrypt$ln=20,r=8,p=3$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc'))
t.assert(format_error('$2b$31$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe'))
t.assert(format_error('$2x$08$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe'))
t.assert(format_error('$2b$08$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIE'))
t.assert(format_error('$scrypt$ln=24,r=8,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc'))
t.assert(format_error('$scrypt$ln=4,r=8,p=1000$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc'))

-- A key from a password is the raw argon2id that `password_hash` stores: same password, salt and costs. Only to check
-- the two agree: a program must take a new salt, since this key is the hash in `stored_cheap`.
cheap := crypto.PasswordOptions{memory: 64, passes: 1}
stored_cheap := crypto.password_hash('hunter2', cheap)
phc := stored_cheap.split('$')
salt := encoding.base64_decode(phc[4])!
t.eq(encoding.base64_decode(phc[5])!, crypto.password_key('hunter2', salt, cheap))
pkey := crypto.password_key('hunter2', salt, cheap)
t.eq(32, pkey.len())
t.eq(pkey, crypto.password_key('hunter2', salt, cheap))
t.assert(pkey != crypto.password_key('hunter3', salt, cheap))
t.eq('top secret', str(crypto.open(pkey, crypto.seal(pkey, 'top secret'))!))

-- Rehash when the algorithm or a cost is not that of the options.
t.eq(false, crypto.needs_rehash(stored_cheap, cheap)!)
t.eq(true, crypto.needs_rehash(stored_cheap, {})!)
t.eq(true, crypto.needs_rehash(stored_cheap, {alg: .bcrypt})!)
t.eq(false, crypto.needs_rehash('$2b$10$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe', {alg: .bcrypt})!)
t.eq(true, crypto.needs_rehash('$2b$08$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe', {alg: .bcrypt})!)
t.eq(true, crypto.needs_rehash('$2y$10$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe', {alg: .bcrypt})!)
t.eq(false, crypto.needs_rehash('$scrypt$ln=17,r=8,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc', {alg: .scrypt})!)
t.eq(true, crypto.needs_rehash('$argon2i$v=19$m=19456,t=2,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc', {})!)
t.eq(error.Format, crypto.needs_rehash('hunter2', {}).unwrap_error())
t.eq(true, crypto.needs_rehash(stored_cheap)!)
-- What `password_verify` cannot read is `error.Format` here too.
for {'$argon2id$v=19$m=x,t=2,p=1$c2FsdA$aGFzaA', '$argon2id$v=19$m=19456,t=2,p=1$!!!$???',
        '$argon2id$v=19$m=19456,t=2,p=1$c29tZXNhbHQ$', '$argon2id$v=19$m=+19456,t=2,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc',
        '$argon2id$v=19$m=19456,t=2$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc',
        '$scrypt$ln=17,r=8$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc',
        '$argon2zzz$v=19$m=19456,t=2,p=1$c29tZXNhbHQ$CTFhFdXPJO1aFaMaO6Mm5c8y7cJHAph8ArZWb2GRPPc',
        '$2b$+9$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe', '$2b$10$' + '!'.repeat(53)} |bad|:
    t.eq(error.Format, crypto.needs_rehash(bad).unwrap_error())

-- RFC 5869 A.1: HKDF-SHA256.
okm := crypto.hkdf(.sha256, []byte(22, 0x0b), range_bytes(0, 13), range_bytes(0xf0, 10), 42)
t.eq(hex(okm), '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865')
-- RFC 5869 A.3: no salt and no info.
t.eq(hex(crypto.hkdf(.sha256, []byte(22, 0x0b), []byte{}, '', 42)),
    '8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8')
t.eq(crypto.hkdf(.sha512, key, []byte{}, 'a', 255 * 64).len(), 255 * 64)

--cytest: pass
