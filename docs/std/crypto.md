# crypto

Encryption, signatures, password hashes and key derivation: what keeps a secret. Checksums, HMAC and PBKDF2 are in
[hash](hash.md).

```cy
use crypto
use test

key := crypto.new_key()
sealed := crypto.seal(key, 'card 4111')
test.eq('card 4111', str(crypto.open(key, sealed)!))

stored := crypto.password_hash('hunter2', {memory: 64, passes: 1})
test.assert(crypto.password_verify(stored, 'hunter2')!)
test.assert(!crypto.password_verify(stored, 'hunter3')!)

pair := crypto.generate(.ed25519)
test.assert(crypto.verify(.ed25519, pair.public, 'release', pair.sign('release')))
```

## API

| Name | What it does |
| --- | --- |
| `new_key()` | 32 secure random bytes, the key of every cipher. |
| `seal(key, plain)`, `seal(key, plain, ad)` | XChaCha20-Poly1305 with a random nonce: nonce, ciphertext, tag. |
| `open(key, sealed)`, `open(key, sealed, ad)` | Checks and decrypts. `error.Auth` when the value was changed or the key or `ad` differs. |
| `seal(cipher, key, plain, ad)`, `open(cipher, ...)` | The same with `.chacha20_poly1305` or `.aes256_gcm`. |
| `encrypt(cipher, key, nonce, plain, ad)`, `decrypt(...)` | With a nonce that the caller gives, for a protocol that fixes it. |
| `password_hash(pw)`, `password_hash(pw, opts)` | A PHC string of argon2id, or bcrypt or scrypt by `PasswordOptions`. |
| `password_verify(stored, pw)` | Whether `pw` matches. `error.Format` for a string it cannot read or costs above the limits. |
| `generate(alg)`, `key_pair(alg, secret)` | A `KeyPair` of `.ed25519` or `.ecdsa_p256`, new or from a saved secret. |
| `pair.sign(msg)`, `verify(alg, public, msg, sig)` | Signatures of 64 bytes. |
| `hkdf(alg, ikm, salt, info, length)` | HKDF over `.sha256`, `.sha384` or `.sha512`. |
| `password_key(pw, salt)`, `password_key(pw, salt, opts)` | A key of 32 bytes for `seal` from a password, by argon2id. |
| `needs_rehash(stored)`, `needs_rehash(stored, opts)` | Whether a stored hash has another algorithm or other costs than `opts`. |

`cyber doc --api crypto` prints every signature.

## Gotchas

`open` returns bytes. Write `str(crypto.open(key, sealed)!)` for text.

`seal` puts a random nonce in front, so sealing the same text twice gives two different values. Compare plaintexts,
not sealed values.

`encrypt` with a nonce that repeats under the same key reveals both plaintexts and lets others forge values. Use
`seal` unless a protocol fixes the nonce. With `.chacha20_poly1305` and `.aes256_gcm` a random nonce of 12 bytes may
repeat after about 4 billion values with one key; the default `.xchacha20_poly1305` has 24 bytes and does not.

A key is 32 bytes, and a password is not a key. `password_hash` stores a password but gives no key;
`password_key(password, salt)` makes one with argon2id. Keep the salt (16 random bytes, at least 8) with what the key
seals: without it the same password gives another key. Never reuse the salt of a stored `password_hash` of the same
password: the key is then the hash in that string, and whoever reads the database can open what it sealed. `hkdf` is
for keys that are already random.

`needs_rehash` compares the algorithm and each cost with `opts`, as PHP's `password_needs_rehash` does: a string of
higher costs also needs a rehash, to go back to `opts`. argon2i, argon2d and bcrypt strings other than `$2b$` need one
too. It reads a string as `password_verify` does, and gives `error.Format` where that does.

bcrypt reads only the first 72 bytes of a password, so `password_hash` with `.bcrypt` panics on a longer one.
`password_verify` reads the first 72 bytes, as other systems do.

`password_verify(stored, password)` takes the stored string first, as Go's `bcrypt.CompareHashAndPassword` does, not as
PHP and Bun do. Both are `str`, so swapped arguments compile, and then give `error.Format`.

`password_verify` rejects a stored string that asks for more than 1 GiB of memory, argon2 `memory * passes` above 4 GiB,
bcrypt rounds above 2^16 or scrypt `128 * r * N * p` above 2 GiB, with `error.Format`, so a string from a database
cannot make a login take more than a few seconds. It also rejects argon2 strings with `keyid` or `data`, salts under
8 bytes and hashes over 64 bytes.

```cy
use crypto
use test

fn format_error(stored str) -> bool:
    _ = crypto.password_verify(stored, 'x') !else |e|:
        return e == error.Format
    return false

test.assert(format_error('plain text'))
test.assert(format_error('$2b$31$WUQKyBCaKpziCwUXHiMVvu40dYVjkTxtWJlftl0PpjY2BxWSvFIEe'))
```

An ECDSA public key is 65 bytes of uncompressed SEC1 and a signature is `r` and then `s`, as JWS writes them. A DER
signature of OpenSSL and a compressed key of 33 bytes do not verify.

Ed25519 signatures follow RFC 8032. ECDSA signatures are the same for the same key and message, but their nonce is
derived as Zig's `std.crypto` does, so they differ from the vectors of RFC 6979. `sign` gives the low `s`, which
verifiers that require it accept; `verify` accepts a high `s` too. Anyone can turn an ECDSA signature into another
valid one, so do not use signature bytes as an id.

A `KeyPair` whose fields were changed so that `secret` does not give `public` panics in `sign`.
