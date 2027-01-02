use hash
use random

--| Encryption, signatures, password hashes and key derivation, for secrets. For checksums, fingerprints and HMAC, use
--| `hash`.
--| ```cy
--| use crypto
--|
--| key := crypto.new_key()
--| sealed := crypto.seal(key, 'card 4111')
--| print(str(crypto.open(key, sealed)!))          --> card 4111
--|
--| stored := crypto.password_hash('hunter2')     -- $argon2id$v=19$m=19456,t=2,p=1$...
--| crypto.password_verify(stored, 'hunter2')!     -- true
--|
--| pair := crypto.generate(.ed25519)
--| sig := pair.sign('release 1.2')
--| crypto.verify(.ed25519, pair.public, 'release 1.2', sig)   -- true
--| ```
--| It is like Node's `crypto`, Bun's `password`, Python's `cryptography` and Go's `crypto/*`. The kernels are those of
--| Zig's `std.crypto`.

--| Why a value could not be opened or read: `Auth` when a sealed value was changed or the key is wrong, `Format` when a
--| stored password hash or a secret key cannot be read.
type CryptoError error:
    case Auth
    case Format

--| The AEAD ciphers. All take a key of 32 bytes and add a tag of 16 bytes. `.xchacha20_poly1305`, the default of
--| `seal`, has a nonce of 24 bytes, so random nonces do not repeat. The others have nonces of 12 bytes, for protocols
--| that name them. With random nonces, seal at most about 4 billion values with one key of those.
type Cipher enum:
    case xchacha20_poly1305
    case chacha20_poly1305
    case aes256_gcm

--| Returns a new key of 32 bytes from the secure source of the system, for every `Cipher`.
fn new_key() -> []byte:
    return random.secure_bytes(32)

--| The length of the nonce of `c`: 24 bytes for `.xchacha20_poly1305`, 12 for the others.
fn nonce_len(c Cipher) -> int:
    return if (c == .xchacha20_poly1305) 24 else 12

--| Encrypts and authenticates `plain` with XChaCha20-Poly1305 and a random nonce. The result is the nonce, the
--| ciphertext and the tag, 40 bytes longer than `plain`. `open` with the same key returns `plain`.
fn seal(key [&const]byte, plain str) -> []byte:
    return seal(.xchacha20_poly1305, key, plain.span(), ''.span())

fn seal(key [&const]byte, plain [&const]byte) -> []byte:
    return seal(.xchacha20_poly1305, key, plain, ''.span())

--| `seal` with associated data: `ad` is authenticated but not encrypted, and `open` needs the same `ad`. Use it to bind
--| a value to its context, such as the id of the row that holds it.
fn seal(key [&const]byte, plain str, ad str) -> []byte:
    return seal(.xchacha20_poly1305, key, plain.span(), ad.span())

fn seal(key [&const]byte, plain [&const]byte, ad [&const]byte) -> []byte:
    return seal(.xchacha20_poly1305, key, plain, ad)

fn seal(key [&const]byte, plain [&const]byte, ad str) -> []byte:
    return seal(.xchacha20_poly1305, key, plain, ad.span())

fn seal(key [&const]byte, plain str, ad [&const]byte) -> []byte:
    return seal(.xchacha20_poly1305, key, plain.span(), ad)

--| `seal` with the cipher `c`. The random nonce is at the start of the result.
fn seal(c Cipher, key [&const]byte, plain [&const]byte, ad [&const]byte) -> []byte:
    check_key(key)
    n := nonce_len(c)
    nonce := random.secure_bytes(n)
    out := []byte(n + plain.len() + 16, 0)
    for 0..n |i|:
        out[i] = nonce[i]
    aead_seal_(int(c), key, nonce, plain, ad, out[n..])
    return out

--| Checks and decrypts a value of `seal`. `error.Auth` when it was changed, was sealed with another key or `ad`, or is
--| too short.
fn open(key [&const]byte, sealed [&const]byte) -> CryptoError![]byte:
    return open(.xchacha20_poly1305, key, sealed, ''.span())

fn open(key [&const]byte, sealed [&const]byte, ad str) -> CryptoError![]byte:
    return open(.xchacha20_poly1305, key, sealed, ad.span())

fn open(key [&const]byte, sealed [&const]byte, ad [&const]byte) -> CryptoError![]byte:
    return open(.xchacha20_poly1305, key, sealed, ad)

--| `open` of a value that `seal` made with the cipher `c`.
fn open(c Cipher, key [&const]byte, sealed [&const]byte, ad [&const]byte) -> CryptoError![]byte:
    check_key(key)
    n := nonce_len(c)
    if sealed.len() < n + 16:
        return error.Auth
    return decrypt(c, key, sealed[0..n], sealed[n..], ad)

--| Encrypts with a nonce that the caller gives, for a protocol that fixes the nonce, such as a counter. The result is
--| the ciphertext and the tag. A nonce must never repeat with the same key: that reveals the two plaintexts and lets
--| others forge values. Prefer `seal`.
fn encrypt(c Cipher, key [&const]byte, nonce [&const]byte, plain [&const]byte, ad [&const]byte) -> []byte:
    check_key(key)
    check_nonce(c, nonce)
    out := []byte(plain.len() + 16, 0)
    aead_seal_(int(c), key, nonce, plain, ad, out)
    return out

--| Checks and decrypts the ciphertext and tag of `encrypt`. `error.Auth` when they do not match.
fn decrypt(c Cipher, key [&const]byte, nonce [&const]byte, sealed [&const]byte, ad [&const]byte) -> CryptoError![]byte:
    check_key(key)
    check_nonce(c, nonce)
    if sealed.len() < 16:
        return error.Auth
    out := []byte(sealed.len() - 16, 0)
    if !aead_open_(int(c), key, nonce, sealed, ad, out):
        return error.Auth
    return out

-fn check_key(key [&const]byte):
    if key.len() != 32:
        panic('Expected a key of 32 bytes, found %{key.len()}. Make one with `crypto.new_key()`.')

-fn check_nonce(c Cipher, nonce [&const]byte):
    if nonce.len() != nonce_len(c):
        panic('Expected a nonce of %{nonce_len(c)} bytes for `%{c}`, found %{nonce.len()}.')

--| The signature algorithms. `.ed25519` (RFC 8032) is the usual choice: small keys, fast, deterministic.
--| `.ecdsa_p256` is ECDSA over P-256 with SHA-256, the `ES256` of JWT and WebAuthn.
type SignAlg enum:
    case ed25519
    case ecdsa_p256

--| A secret key and its public key. `secret` is 32 bytes: the seed of Ed25519 or the scalar of ECDSA. `public` is 32
--| bytes for Ed25519 and 65 bytes of uncompressed SEC1 (`0x04`, x, y) for ECDSA. Keep `secret` secret; give `public`
--| to those who verify.
type KeyPair:
    alg    SignAlg
    secret []byte
    public []byte

--| Returns a new key pair from the secure source of the system. Panics when the system has no secure source.
fn generate(alg SignAlg) -> KeyPair:
    -- `random.secure_bytes` has no fallback: it panics when the system gives no entropy. A random ECDSA scalar is at
    -- or above the order of the curve with a chance of about 2^-32, so the loop almost never runs twice.
    while:
        pair := key_pair(alg, random.secure_bytes(32)) !else:
            continue
        return pair

--| Returns the key pair of a secret key of 32 bytes that was saved before. `error.Format` when it is not a valid
--| secret key of `alg` (an ECDSA scalar of 0 or not below the order of the curve).
fn key_pair(alg SignAlg, secret [&const]byte) -> CryptoError!KeyPair:
    if secret.len() != 32:
        return error.Format
    public := []byte(if (alg == .ed25519) 32 else 65, 0)
    if !sign_public_(int(alg), secret, public):
        return error.Format
    var copy []byte = {}
    copy += secret
    return {alg: alg, secret: copy, public: public}

--| Signs `msg`. The signature is 64 bytes and the same for the same key and message: Ed25519 as RFC 8032 makes it,
--| ECDSA with a nonce derived from the key and the message in the way of RFC 6979. ECDSA writes `r` and then `s`, as
--| JWS does, not DER, with the low `s`. Others can make another valid signature of the same message from an ECDSA
--| one, so do not use the bytes of a signature as an id. Panics when the fields of the pair were changed so that
--| `secret` does not give `public`.
fn (&KeyPair) sign(msg str) -> []byte:
    return self.sign(msg.span())

fn (&KeyPair) sign(msg [&const]byte) -> []byte:
    out := []byte(64, 0)
    if !sign_(int(self.alg), self.secret, self.public, msg, out):
        panic('The key pair is not valid: its secret key does not give its public key for `%{self.alg}`.')
    return out

--| Whether `sig` is a signature of `msg` by the secret key of `public`. False also for a public key or a signature
--| that cannot be read. An ECDSA key is 65 bytes of uncompressed SEC1; a high `s` verifies too, as JWS allows.
fn verify(alg SignAlg, public [&const]byte, msg str, sig [&const]byte) -> bool:
    return verify_(int(alg), public, msg.span(), sig)

fn verify(alg SignAlg, public [&const]byte, msg [&const]byte, sig [&const]byte) -> bool:
    return verify_(int(alg), public, msg, sig)

--| The password hashes. `.argon2id` is the default and the choice of OWASP. `.bcrypt` and `.scrypt` are for systems
--| that use them.
type PasswordAlg enum:
    case argon2id
    case bcrypt
    case scrypt

--| The costs of a password hash. The defaults are the minimums of the OWASP cheat sheet: argon2id with 19 MiB, 2
--| passes and 1 lane, bcrypt with 2^10 rounds, scrypt with N = 2^17, r = 8, p = 1. The limits hold for
--| `password_verify` too, so that a stored string cannot ask for more than 1 GiB or a check of more than a few seconds.
type PasswordOptions:
    alg        PasswordAlg = .argon2id
    --| argon2id: KiB of memory, 8 per lane to 1048576 (1 GiB).
    memory     int = 19456
    --| argon2id: passes over the memory, 1 to 32, with `memory * passes` at most 4 GiB.
    passes     int = 2
    --| argon2id: lanes, 1 to 64. scrypt: p, 1 to 16, with 128 * r * N * p at most 2 GiB.
    lanes      int = 1
    --| bcrypt: the log2 of the rounds, 4 to 16.
    rounds_log int = 10
    --| scrypt: the log2 of N, with 128 * r * N at most 1 GiB.
    ln         int = 17
    --| scrypt: r, 1 to 32.
    r          int = 8

--| Hashes a password for storage with argon2id and a random salt. The result is a PHC string such as
--| `$argon2id$v=19$m=19456,t=2,p=1$<salt>$<hash>`, which holds everything `password_verify` needs.
fn password_hash(password str) -> str:
    return password_hash(password, {})

--| `password_hash` with other costs or another algorithm. bcrypt gives a crypt string (`$2b$10$...`) and reads at most
--| 72 bytes of a password, so a longer one panics. scrypt gives a PHC string (`$scrypt$ln=17,r=8,p=1$...`).
fn password_hash(password str, opts PasswordOptions) -> str:
    switch opts.alg:
        case .argon2id:
            check_argon2(&opts)
            return password_hash_(0, password, opts.passes, opts.memory, opts.lanes)
        case .bcrypt:
            check_cost('rounds_log', opts.rounds_log, 4, 16)
            if password.len() > 72:
                panic('bcrypt reads only the first 72 bytes of a password, found %{password.len()}. Use `.argon2id`.')
            return password_hash_(1, password, opts.rounds_log, 0, 0)
        case .scrypt:
            check_scrypt(&opts)
            return password_hash_(2, password, opts.ln, opts.r, opts.lanes)

-fn check_argon2(opts &PasswordOptions):
    check_cost('memory', opts.memory, 8, 1048576)
    check_cost('passes', opts.passes, 1, 32)
    check_cost('lanes', opts.lanes, 1, 64)
    if opts.memory < 8 * opts.lanes:
        panic('Expected at least 8 KiB of memory for each lane, found %{opts.memory} for %{opts.lanes}.')
    if opts.memory * opts.passes > 4 << 20:
        panic('Expected `memory * passes` of at most 4 GiB, found %{opts.memory} KiB and %{opts.passes} passes.')

-fn check_scrypt(opts &PasswordOptions):
    check_cost('r', opts.r, 1, 32)
    check_cost('lanes', opts.lanes, 1, 16)
    check_cost('ln', opts.ln, 1, 30)
    if 128 * opts.r * (1 << opts.ln) > 1 << 30:
        panic('Expected 128 * r * 2^ln of at most 1 GiB, found r = %{opts.r} and ln = %{opts.ln}.')
    if 128 * opts.r * (1 << opts.ln) * opts.lanes > 2 << 30:
        panic('Expected 128 * r * 2^ln * p of at most 2 GiB, found p = %{opts.lanes}.')

-fn check_cost(name str, v int, lo int, hi int):
    if v < lo or v > hi:
        panic('Expected `%{name}` from %{lo} to %{hi}, found %{v}.')

--| Whether `password` is the one that `stored` was made from. `stored` is a string of `password_hash`, or one of
--| another system: argon2id, argon2i or argon2d (`$argon2id$v=19$...`), bcrypt (`$2a$`, `$2b$`, `$2y$`) or scrypt
--| (`$scrypt$`). The derived hash is compared in constant time. `error.Format` when `stored` cannot be read or asks for
--| costs above the limits of `PasswordOptions`, and for argon2 strings with `keyid` or `data`, salts under 8 bytes or
--| hashes over 64 bytes. The stored string comes first, as in Go's `bcrypt.CompareHashAndPassword`.
fn password_verify(stored str, password str) -> CryptoError!bool:
    res := password_verify_(stored, password)
    if res < 0:
        return error.Format
    return res == 1

--| Derives a key for `seal` and `open` (32 bytes) from a password, with argon2id and the costs of `password_hash`.
--| `salt` is at least 8 random bytes, 16 from `random.secure_bytes(16)` as a rule, stored next to what the key seals:
--| the same password and salt give the same key. Like Go's `argon2.IDKey` and libsodium's `crypto_pwhash`. Never take
--| the salt of a stored `password_hash` of the same password: the key would then be the hash in that string.
--| ```cy
--| salt := random.secure_bytes(16)
--| box := crypto.seal(crypto.password_key(pw, salt), secret)
--| ```
fn password_key(password str, salt [&const]byte) -> []byte:
    return password_key(password, salt, {})

--| `password_key` with other argon2id costs, under the limits of `PasswordOptions`. `opts.alg` must be `.argon2id`, and
--| the costs of the other algorithms are not read.
fn password_key(password str, salt [&const]byte, opts PasswordOptions) -> []byte:
    if opts.alg != .argon2id:
        panic('A key is derived with `.argon2id`, found `%{opts.alg}`.')
    if salt.len() < 8:
        panic('Expected a salt of at least 8 bytes, found %{salt.len()}.')
    check_argon2(&opts)
    out := []byte(32, 0)
    password_key_(password, salt, opts.passes, opts.memory, opts.lanes, out)
    return out

--| `needs_rehash` against the default costs of `password_hash`.
fn needs_rehash(stored str) -> CryptoError!bool:
    return needs_rehash(stored, {})

--| Whether `stored` should be made again with `opts`, as after raising the costs: its algorithm or one of its costs is
--| not that of `opts`, as PHP's `password_needs_rehash` says, also when it is higher. argon2i, argon2d and the bcrypt
--| strings other than `$2b$` need a rehash too. The lengths of the salt and the hash are not compared. Check the
--| password with `password_verify` first, then store `password_hash(password, opts)` in its place. `error.Format`
--| when `password_verify` could not read `stored` either. Costs in `opts` outside the limits panic.
fn needs_rehash(stored str, opts PasswordOptions) -> CryptoError!bool:
    switch opts.alg:
        case .argon2id: check_argon2(&opts)
        case .bcrypt: check_cost('rounds_log', opts.rounds_log, 4, 16)
        case .scrypt: check_scrypt(&opts)
    costs := []int(3, 0)
    kind := password_info_(stored, costs)
    switch kind:
        case 0:
            return opts.alg != .argon2id or costs[0] != opts.memory or costs[1] != opts.passes or costs[2] != opts.lanes
        case 1:
            return opts.alg != .bcrypt or costs[0] != opts.rounds_log
        case 2:
            return opts.alg != .scrypt or costs[0] != opts.ln or costs[1] != opts.r or costs[2] != opts.lanes
        case 3:
            return true
        else:
            return error.Format

--| Derives `length` bytes from the input key material `ikm` by HKDF (RFC 5869) over `.sha256`, `.sha384` or
--| `.sha512`. `salt` may be empty; `info` names what the key is for, so that one `ikm` gives different keys for
--| different uses. At most 255 times the length of the hash. It is not for passwords: use `password_hash`.
fn hkdf(alg hash.Algorithm, ikm [&const]byte, salt [&const]byte, info str, length int) -> []byte:
    return hkdf(alg, ikm, salt, info.span(), length)

fn hkdf(alg hash.Algorithm, ikm [&const]byte, salt [&const]byte, info [&const]byte, length int) -> []byte:
    var hash_len int = 0
    switch alg:
        case .sha256: hash_len = 32
        case .sha384: hash_len = 48
        case .sha512: hash_len = 64
        else: panic('HKDF takes `.sha256`, `.sha384` or `.sha512`, found `%{alg}`.')
    if length < 1 or length > 255 * hash_len:
        panic('Expected a length of 1 to %{255 * hash_len} bytes, found %{length}.')
    out := []byte(length, 0)
    hkdf_(int(alg), ikm, salt, info, out)
    return out

#[bind] -fn aead_seal_(cipher int, key [&const]byte, nonce [&const]byte, plain [&const]byte, ad [&const]byte, out [&]byte)
#[bind] -fn aead_open_(cipher int, key [&const]byte, nonce [&const]byte, sealed [&const]byte, ad [&const]byte, out [&]byte) -> bool
#[bind] -fn sign_public_(alg int, secret [&const]byte, out [&]byte) -> bool
#[bind] -fn sign_(alg int, secret [&const]byte, public [&const]byte, msg [&const]byte, out [&]byte) -> bool
#[bind] -fn verify_(alg int, public [&const]byte, msg [&const]byte, sig [&const]byte) -> bool
#[bind] -fn password_hash_(alg int, password str, a int, b int, c int) -> str
#[bind] -fn password_verify_(stored str, password str) -> int
#[bind] -fn password_info_(stored str, out [&]int) -> int
#[bind] -fn password_key_(password str, salt [&const]byte, t int, m int, p int, out [&]byte)
#[bind] -fn hkdf_(alg int, ikm [&const]byte, salt [&const]byte, info [&const]byte, out [&]byte)
