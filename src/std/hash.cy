use encoding
use os

--| Cryptographic hashes and HMAC: a checksum of a download, the key of a cache, the signature of a webhook.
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
--| The functions take a `str` or bytes (`[]byte`, `[&]byte`) and give a `Digest`, whose `hex()` and `print` are
--| lower-case hex and whose `bytes` are the raw value. MD5 and SHA-1 are broken for signatures and passwords: use
--| them only to match checksums that others publish. This module does not hash passwords. Python's `hashlib` and
--| `hmac`, Go's `crypto/sha256` and `crypto/hmac`, Node's `crypto.createHash`.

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

--| The value of a hash. `==` compares the bytes, and stops at the first difference: compare a secret, such as an
--| HMAC from a request, with `matches` or `hash.equal`, whose time does not tell how much matched. A slice can not
--| be the key of a `Map` or a value of a `Set`: use `d.hex()` there.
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

--| Whether `hex_text`, in either case, is this digest. It compares in a time that does not depend on where they
--| differ, so an attacker can not guess a signature byte by byte. White space between the bytes is skipped, as
--| `encoding.hex_decode` does, and text that is not hex matches nothing.
fn (&Digest) matches(hex_text str) -> bool:
    other := encoding.hex_decode(hex_text) !else return false
    return equal_(self.bytes, other)

--| Whether `a` and `b` are the same, compared in a time that does not depend on where they differ.
fn equal(a &Digest, b &Digest) -> bool:
    return equal_(a.bytes, b.bytes)

--| Whether the bytes of `a` and `b` are the same, compared in a time that depends on their length only: for a
--| signature in base64 (`encoding.base64_decode(sig)!`). Python's `hmac.compare_digest`, Go's `hmac.Equal`.
fn equal(a [&const]byte, b [&const]byte) -> bool:
    return equal_(a, b)

#[bind] -fn state_words_(alg int) -> int
#[bind] -fn digest_len_(alg int) -> int
#[bind] -fn init_(alg int, state [&]int)
#[bind] -fn update_str_(alg int, state [&]int, data str)
#[bind] -fn update_bytes_(alg int, state [&]int, data [&const]byte)
#[bind] -fn final_(alg int, state [&]int, out [&]byte)
#[bind] -fn hmac_(alg int, key [&const]byte, msg [&const]byte, out [&]byte)
#[bind] -fn equal_(a [&const]byte, b [&const]byte) -> bool

--| A hash of data that comes in parts, such as a file read in blocks or a stream: `update` with each part, then
--| `finish`. The digest is the same as of all the parts joined. A hasher is not copied by `=`, which would share
--| its state: `clone()` makes one that goes on from the same point, for the digests of a common start with
--| different ends.
type Hasher:
    with NoCopy
    -alg   Algorithm
    -state []int

--| A new hasher of `alg`.
fn Hasher :: @init(alg Algorithm) -> Self:
    state := []int(state_words_(int(alg)), 0)
    init_(int(alg), state)
    return Hasher{alg=alg, state=state}

--| A new hasher with the state of this one: what is added to one does not change the other. Python's `copy()`.
fn (&Hasher) clone() -> Hasher:
    return Hasher{alg=self.alg, state=self.state.clone()}

--| The algorithm of the hasher.
fn (&Hasher) algorithm() -> Algorithm:
    return self.alg

--| Adds the bytes of `data`.
fn (&&Hasher) update(data str):
    update_str_(int(self.alg), self.state, data)

--| Adds `data`.
fn (&&Hasher) update(data [&const]byte):
    update_bytes_(int(self.alg), self.state, data)

--| The digest of what was added so far. More can be added after it, for the digest of all of it.
fn (&Hasher) finish() -> Digest:
    out := []byte(digest_len_(int(self.alg)), 0)
    final_(int(self.alg), self.state, out)
    return Digest{bytes=out}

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

--| The SHA-1 digest of `data`. Broken for signatures: for checksums of old releases and git object names.
fn sha1(data str) -> Digest:
    return digest(.sha1, data)

--| The SHA-1 digest of the bytes `data`.
fn sha1(data [&const]byte) -> Digest:
    return digest(.sha1, data)

--| The MD5 digest of `data`. Broken for signatures: for checksums that others publish only.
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

--| The digest of the file at `path`, read in blocks, so a file larger than memory hashes too.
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

--| HMAC of RFC 2104: a digest of `msg` that only a holder of `key` can make, as a webhook or an API signs a
--| request. `.blake3` has a keyed mode of its own instead, and panics here.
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
    return Digest{bytes=out}
