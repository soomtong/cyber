use t 'test'
use hash

-- Known values (FIPS 180-4, RFC 1321, BLAKE3).
t.eq('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', hash.sha256('abc').hex())
t.eq('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', hash.sha256('').hex())
t.eq('d41d8cd98f00b204e9800998ecf8427e', hash.md5('').hex())
t.eq('a9993e364706816aba3e25717850c26c9cd0d89d', hash.sha1('abc').hex())
t.eq('6437b3ac38465133ffb63b75273a8db548c558465d79db03fd359c6cd5bd9d85', hash.blake3('abc').hex())
t.eq('3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532', hash.digest(.sha3_256, 'abc').hex())
t.eq('ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f',
    hash.sha512('abc').hex())
t.eq(16, hash.md5('x').bytes.len())
t.eq(28, hash.digest(.sha224, 'x').bytes.len())
t.eq(48, hash.digest(.sha384, 'x').bytes.len())
t.eq(64, hash.digest(.sha3_512, 'x').bytes.len())

-- `print` and `text()` are the hex; a `str` and its bytes hash the same.
t.eq(hash.sha256('abc').hex(), str(hash.sha256('abc')))
t.eq(hash.sha256('abc'), hash.sha256([]byte{0x61, 0x62, 0x63}))
t.assert(hash.sha256('abc') != hash.sha256('abd'))

-- A Hasher in parts gives the digest of the whole, and can go on after `finish`.
h := hash.Hasher(.sha256)
t.eq(hash.Algorithm.sha256, h.algorithm())
h.update('a')
t.eq(hash.sha256('a'), h.finish())
h.update([]byte{0x62})
h.update('c')
t.eq(hash.sha256('abc'), h.finish())
-- A million `a` (FIPS 180-2).
m := hash.Hasher(.sha1)
block := 'a'.repeat(1000)
for 0..1000:
    m.update(block)
t.eq('34aa973cd4c4daa4f61eeb2bdbad27316534016f', m.finish().hex())

-- HMAC (RFC 4231 test case 2, and the example of Wikipedia).
t.eq('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
    hash.hmac(.sha256, 'Jefe', 'what do ya want for nothing?').hex())
d := hash.hmac(.sha256, 'key', 'The quick brown fox jumps over the lazy dog')
t.eq('f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8', d.hex())
t.eq(d, hash.hmac(.sha256, 'key'.to_bytes(), 'The quick brown fox jumps over the lazy dog'))
t.eq(d, hash.hmac(.sha256, 'key', 'The quick brown fox jumps over the lazy dog'.to_bytes()))
t.eq('80070713463e7749b90c2dc24911e275', hash.hmac(.md5, 'key', 'The quick brown fox jumps over the lazy dog').hex())

-- matches: either case, and text that is not hex or not as long matches nothing.
t.eq(true, d.matches('F7BC83F430538424B13298E6AA6FB143EF4D59A14946175997479DBC2D1A3CD8'))
t.eq(false, d.matches('f7bc83f4'))
t.eq(false, d.matches('zz'))
t.eq(false, d.matches(''))
t.eq(true, hash.equal(&d, &d))
e := hash.sha256('x')
t.eq(false, hash.equal(&d, &e))

-- More known values: SHA-384 of `abc`, and the BLAKE3 test vectors of the empty input and of one byte 0.
t.eq('cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7',
    hash.digest(.sha384, 'abc').hex())
t.eq('af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262', hash.blake3('').hex())
t.eq('2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213', hash.blake3([]byte{0}).hex())

-- HMAC with a key longer than a block (RFC 4231 test case 6) and with an empty key.
t.eq('60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54',
    hash.hmac(.sha256, []byte(131, 0xaa), 'Test Using Larger Than Block-Size Key - Hash Key First').hex())
t.eq('b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad', hash.hmac(.sha256, '', '').hex())

-- clone goes on from the same point; the two do not share their state.
common := hash.Hasher(.sha256)
common.update('a')
other := common.clone()
other.update('b')
t.eq(hash.sha256('a'), common.finish())
t.eq(hash.sha256('ab'), other.finish())

-- equal of bytes, and matches skips white space between the bytes.
t.eq(true, hash.equal([]byte{1, 2}, []byte{1, 2}))
t.eq(false, hash.equal([]byte{1, 2}, []byte{1, 3}))
t.eq(false, hash.equal([]byte{1, 2}, []byte{1}))
t.eq(true, hash.Digest{bytes: {1, 2}}.matches(' 01 02\n'))

-- PBKDF2: the HMAC-SHA1 vectors of RFC 6070 and the HMAC-SHA256 vectors of the same inputs, with a salt in bytes.
t.eq('0c60c80f961f0e71f3a9b524af6012062fe037a6', hash.pbkdf2(.sha1, 'password', 'salt', 1, 20).hex())
t.eq('ea6c014dc72d6f8ccd1ed92ace1d41f0d8de8957', hash.pbkdf2(.sha1, 'password', 'salt', 2, 20).hex())
t.eq('4b007901b765489abead49d926f721d065a429c1', hash.pbkdf2(.sha1, 'password', 'salt', 4096, 20).hex())
t.eq('3d2eec4fe41c849b80c8d83662c0e44a8b291a964cf2f07038',
    hash.pbkdf2(.sha1, 'passwordPASSWORDpassword', 'saltSALTsaltSALTsaltSALTsaltSALTsalt', 4096, 25).hex())
t.eq('56fa6aa75548099dcc37d7f03425e0c3', hash.pbkdf2(.sha1, 'pass\0word', 'sa\0lt', 4096, 16).hex())
t.eq('120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    hash.pbkdf2(.sha256, 'password', 'salt', 1, 32).hex())
t.eq('c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    hash.pbkdf2(.sha256, 'password', 'salt'.to_bytes(), 4096, 32).hex())
t.eq(hash.pbkdf2(.sha256, 'password', 'salt', 2, 32), hash.pbkdf2(.sha256, 'password'.to_bytes(), 'salt'.to_bytes(), 2, 32))
t.eq(hash.pbkdf2(.sha256, 'password', 'salt', 2, 32), hash.pbkdf2(.sha256, 'password'.to_bytes(), 'salt', 2, 32))

--cytest: pass
