use encoding
use os

--| Cryptographic hashes and HMAC, for the checksum of a download, the key of a cache or the signature of a webhook.
--| ```cy
--| use hash
--|
--| print(hash.sha256('abc'))                    --> ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
--| hash.file(.sha256, 'release.tar.gz')!.hex()  -- as `sha256sum` prints it
--| hash.hmac(.sha256, secret, body).matches(signature)
--|
--| h := hash.Hasher(.blake3)
--| h.update('part one')
--| h.update(more_bytes)
--| h.finish()
--| ```
--| The functions take a `str` or bytes (`[]byte`, `[&]byte`) and return a `Digest`. Its `hex()` and `print` are
--| lower-case hex, and its `bytes` are the raw value. MD5 and SHA-1 are broken for signatures and passwords. Use them
--| only to match checksums that others publish. To store a password, use `crypto.password_hash`. It is like Python's `hashlib` and
--| `hmac`, Go's `crypto/sha256` and `crypto/hmac`, and Node's `crypto.createHash`.

--| The hash functions. `.sha256` is the usual choice, `.blake3` the fastest.
type Algorithm enum:
    case md5
    case sha1
    case sha224
    case sha256
    case sha384
    case sha512
    case sha3_256
    case sha3_512
    case blake3

--| The value of a hash. `==` compares the bytes and stops at the first difference, so its time tells how much matched.
--| Compare a secret, such as an HMAC from a request, with `matches` or `hash.equal`, whose time does not tell that.
--| A digest holds a slice, so it cannot be the key of a `Map` or a value of a `Set`. Use `d.hex()` there.
type Digest:
    with Display
    --| The raw value: 16 bytes for MD5, 32 for SHA-256 and BLAKE3, 64 for SHA-512.
    bytes []byte

--| Lower-case hex, two digits for each byte, as `sha256sum` prints it.
fn (&Digest) hex() -> str:
    return encoding.hex_encode(self.bytes)

--| The digest as hex: `print(d)`.
fn (&Digest) text() -> str:
    return self.hex()

--| Returns whether `hex_text` is the hex of this digest, in upper or lower case. The time of the comparison does not
--| depend on where the two differ, so an attacker cannot guess a signature byte by byte. White space between the bytes
--| is skipped, as in `encoding.hex_decode`. Text that is not hex matches nothing.
fn (&Digest) matches(hex_text str) -> bool:
    other := encoding.hex_decode(hex_text) !else return false
    return equal_(self.bytes, other)

--| Returns whether `a` and `b` are the same. The time of the comparison does not depend on where they differ.
fn equal(a &Digest, b &Digest) -> bool:
    return equal_(a.bytes, b.bytes)

--| Returns whether the bytes of `a` and `b` are the same. The time of the comparison depends on their length only.
--| Use it for a signature in base64 (`encoding.base64_decode(sig)!`). It is like Python's `hmac.compare_digest` and
--| Go's `hmac.Equal`.
fn equal(a [&const]byte, b [&const]byte) -> bool:
    return equal_(a, b)

#[bind] -fn state_words_(alg int) -> int
#[bind] -fn digest_len_(alg int) -> int
#[bind] -fn init_(alg int, state [&]int)
#[bind] -fn update_str_(alg int, state [&]int, data str)
#[bind] -fn update_bytes_(alg int, state [&]int, data [&const]byte)
#[bind] -fn final_(alg int, state [&]int, out [&]byte)
#[bind] -fn hmac_(alg int, key [&const]byte, msg [&const]byte, out [&]byte)
#[bind] -fn pbkdf2_(alg int, password [&const]byte, salt [&const]byte, rounds int, out [&]byte)
#[bind] -fn equal_(a [&const]byte, b [&const]byte) -> bool

--| A hash of data that comes in parts, such as a file read in blocks or a stream. Call `update` with each part, then
--| `finish`. The digest is the same as the digest of all the parts joined. `=` does not copy a hasher, because the copy
--| would share its state. `clone()` makes a hasher that goes on from the same point, for the digests of a common start
--| with different ends.
type Hasher:
    with NoCopy
    -alg   Algorithm
    -state []int

--| A new hasher of `alg`.
fn Hasher::@init(alg Algorithm) -> Self:
    state := []int(state_words_(int(alg)), 0)
    init_(int(alg), state)
    return Hasher{alg: alg, state: state}

--| Returns a new hasher with the state of this one. What is added to one does not change the other. It is like Python's
--| `copy()`.
fn (&Hasher) clone() -> Hasher:
    return Hasher{alg: self.alg, state: self.state.clone()}

--| The algorithm of the hasher.
fn (&Hasher) algorithm() -> Algorithm:
    return self.alg

--| Adds the bytes of `data`.
fn (&&Hasher) update(data str):
    update_str_(int(self.alg), self.state, data)

--| Adds `data`.
fn (&&Hasher) update(data [&const]byte):
    update_bytes_(int(self.alg), self.state, data)

--| Returns the digest of what was added so far. You can add more after it and call `finish` again for the digest of all
--| the data.
fn (&Hasher) finish() -> Digest:
    out := []byte(digest_len_(int(self.alg)), 0)
    final_(int(self.alg), self.state, out)
    return Digest{bytes: out}

--| The digest of the bytes of `data`.
fn digest(alg Algorithm, data str) -> Digest:
    h := Hasher(alg)
    h.update(data)
    return h.finish()

--| The digest of `data`.
fn digest(alg Algorithm, data [&const]byte) -> Digest:
    h := Hasher(alg)
    h.update(data)
    return h.finish()

--| The SHA-256 digest of `data`: `digest(.sha256, data)`.
fn sha256(data str) -> Digest:
    return digest(.sha256, data)

--| The SHA-256 digest of the bytes `data`.
fn sha256(data [&const]byte) -> Digest:
    return digest(.sha256, data)

--| The SHA-512 digest of `data`.
fn sha512(data str) -> Digest:
    return digest(.sha512, data)

--| The SHA-512 digest of the bytes `data`.
fn sha512(data [&const]byte) -> Digest:
    return digest(.sha512, data)

--| The SHA-1 digest of `data`. SHA-1 is broken for signatures. Use it for checksums of old releases and git object
--| names.
fn sha1(data str) -> Digest:
    return digest(.sha1, data)

--| The SHA-1 digest of the bytes `data`.
fn sha1(data [&const]byte) -> Digest:
    return digest(.sha1, data)

--| The MD5 digest of `data`. MD5 is broken for signatures. Use it only for checksums that others publish.
fn md5(data str) -> Digest:
    return digest(.md5, data)

--| The MD5 digest of the bytes `data`.
fn md5(data [&const]byte) -> Digest:
    return digest(.md5, data)

--| The BLAKE3 digest of `data`, 32 bytes.
fn blake3(data str) -> Digest:
    return digest(.blake3, data)

--| The BLAKE3 digest of the bytes `data`.
fn blake3(data [&const]byte) -> Digest:
    return digest(.blake3, data)

--| The digest of the file at `path`. The file is read in blocks, so it can be larger than memory.
#[runs_script]
fn file(alg Algorithm, path str) -> os.Error!Digest:
    f := os.open_file(path)!
    h := Hasher(alg)
    buf := []byte(64 * 1024, 0)
    while:
        n := f.read(buf)!
        if n == 0:
            break
        h.update(buf[0..n])
    return h.finish()

--| HMAC of RFC 2104: a digest of `msg` that only a holder of `key` can make. A webhook or an API signs its requests
--| this way. Panics for `.blake3`, which has a keyed mode of its own instead.
fn hmac(alg Algorithm, key str, msg str) -> Digest:
    return hmac(alg, key.to_bytes(), msg.to_bytes())

--| HMAC of the bytes `msg` with `key`.
fn hmac(alg Algorithm, key str, msg [&const]byte) -> Digest:
    return hmac(alg, key.to_bytes(), msg)

--| HMAC of `msg` with the bytes `key`, such as a key from `encoding.hex_decode`.
fn hmac(alg Algorithm, key [&const]byte, msg str) -> Digest:
    return hmac(alg, key, msg.to_bytes())

--| HMAC of the bytes `msg` with the bytes `key`. The message is hashed in one piece.
fn hmac(alg Algorithm, key [&const]byte, msg [&const]byte) -> Digest:
    if alg == .blake3:
        panic('HMAC is not defined for BLAKE3, which has a keyed mode of its own.')
    out := []byte(digest_len_(int(alg)), 0)
    hmac_(int(alg), key, msg, out)
    return Digest{bytes: out}

--| A key of `length` bytes derived from `password` and `salt` by PBKDF2 (RFC 8018) with HMAC over `alg`, repeated
--| `rounds` times. It is the key of SCRAM logins and of systems that store passwords with it. More rounds make guessing
--| slower: OWASP suggests 600000 with `.sha256`. A new store of passwords should use `crypto.password_hash`. Compare the key of a login with `matches`. It is like Python's
--| `hashlib.pbkdf2_hmac`, Go's `pbkdf2.Key` and Node's `crypto.pbkdf2Sync`.
--|
--| print(hash.pbkdf2(.sha256, 'password', 'salt', 1, 32).hex())
--| --> 120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b
fn pbkdf2(alg Algorithm, password str, salt str, rounds int, length int) -> Digest:
    return pbkdf2(alg, password.to_bytes(), salt.to_bytes(), rounds, length)

--| PBKDF2 of `password` with the bytes `salt`, such as the salt of a SCRAM login.
fn pbkdf2(alg Algorithm, password str, salt [&const]byte, rounds int, length int) -> Digest:
    return pbkdf2(alg, password.to_bytes(), salt, rounds, length)

--| PBKDF2 of the bytes `password` with the bytes `salt`, such as a salt from `encoding.base64_decode`.
fn pbkdf2(alg Algorithm, password [&const]byte, salt [&const]byte, rounds int, length int) -> Digest:
    if alg == .blake3:
        panic('PBKDF2 is not defined for BLAKE3, which has no HMAC.')
    if rounds < 1 or rounds > 0xffffffff:
        panic('Expected 1 to 4294967295 rounds, found %{rounds}.')
    if length < 1 or length > 0xffffffff:
        panic('Expected a length of 1 to 4294967295 bytes, found %{length}.')
    out := []byte(length, 0)
    pbkdf2_(int(alg), password, salt, rounds, out)
    return Digest{bytes: out}

--| PBKDF2 of the bytes `password` with `salt`.
fn pbkdf2(alg Algorithm, password [&const]byte, salt str, rounds int, length int) -> Digest:
    return pbkdf2(alg, password, salt.to_bytes(), rounds, length)
