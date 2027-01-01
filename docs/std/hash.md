# hash

Computes cryptographic hashes and HMAC: the checksum of a download, the key of a cache, the signature of a webhook.
To store a password, use [crypto](crypto.md).

```cy
use hash
use os
use test

sum := hash.sha256('abc')
test.eq('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', sum.hex())

os.write_file('data.txt', 'abc')!
test.assert(hash.file(.sha256, 'data.txt')!.matches(sum.hex()))
```

## API

| Name | What it does |
| --- | --- |
| `sha256(d)`, `sha512`, `blake3`, `sha1`, `md5` | A `Digest` of a `str` or bytes. |
| `digest(alg, d)` | The same for any `Algorithm`, such as `.sha384` or `.sha3_256`. |
| `file(alg, path)` | The digest of a file, read in blocks. |
| `hmac(alg, key, msg)` | An HMAC, for signed requests. |
| `Hasher(alg)`, `h.update(d)`, `h.finish()`, `h.clone()` | A hash of data that comes in parts. |
| `d.hex()`, `d.bytes` | Lower-case hex, or the raw bytes. `print(d)` writes the hex. |
| `d.matches(hex_text)`, `equal(a, b)` | Compare in constant time. |

`cyber doc --api hash` prints every signature.

## Gotchas

A function returns a `Digest`, not a `str`. `d == 'ab12...'` does not compile. Compare with `d.matches(text)`.

`==` on two digests stops at the first difference, so its time leaks how much matched. Check a secret such as a
webhook signature with `matches` or `hash.equal`.

`matches` accepts hex in either case with white space, and nothing else. A `sha256=` prefix or the file name of a
`sha256sum` line makes it return `false`, not an error.

```cy
use hash
use test

d := hash.hmac(.sha256, 'secret', 'body')
header := 'sha256=' + d.hex()
test.assert(!d.matches(header))
test.assert(d.matches(header.strip_prefix('sha256=').?))
test.assert(d.matches(d.hex().upper() + '\n'))
test.assert(!d.matches(d.hex() + '  app.tar.gz'))
```

`hmac` takes a `str` key as its bytes. When a service gives the key as hex or base64, decode it first with
[encoding](encoding.md). `hmac(.blake3, ...)` panics.

`md5` and `sha1` are broken for signatures and passwords. Use them only to match checksums that others publish. To store a
password, use `crypto.password_hash`.

A `Digest` cannot be a `Map` key or a `Set` value. Use `d.hex()`.

A local named `hash` hides the module, so name a result `sum` or `digest`.

A `Hasher` is `NoCopy`: `h2 := h` moves it, and `h` cannot be used after. `h.clone()` goes on from the same point.
`finish` does not end the hasher, so more `update` calls add to all the data so far.

```cy
use hash
use test

h := hash.Hasher(.sha256)
h.update('a')
other := h.clone()
h.update('bc')
test.eq(hash.sha256('abc').hex(), h.finish().hex())
test.eq(hash.sha256('a').hex(), other.finish().hex())
```

A digest of a `str` counts every byte, also a last line feed. `echo abc | sha256sum` hashes `abc\n`, not `abc`.

## Real programs

No program in [examples](../../examples) uses `hash` yet.

## See also

[Hashes](../docs.md#hashes) in the manual, [encoding](encoding.md) and [random](random.md) for secret bytes.
