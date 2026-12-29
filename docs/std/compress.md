# compress

Packs and unpacks gzip, zlib and raw deflate data, and unpacks zstd and xz, all in memory. Use it for `.gz` logs,
compressed downloads and compressed fields. It does not read zip or tar archives.

```cy
use compress
use test

packed := compress.gzip('hello hello hello')
test.eq('hello hello hello', str(compress.gunzip(packed)!))
test.eq('hello hello hello', str(compress.unpack(packed)!))
```

## API

| Name | What it does |
| --- | --- |
| `gzip(data)`, `gunzip(data)` | The common pair. `gzip` takes a `str` or bytes. |
| `pack(format, data)`, `pack(format, data, level)` | Packs as `.gzip`, `.zlib` or `.deflate`, level 1 to 9 (6). |
| `unpack(format, data)`, `unpack(format, data, limit)` | Unpacks `.gzip`, `.zlib`, `.deflate`, `.zstd`, `.xz`. |
| `unpack(data)` | Unpacks the format that `detect` finds. |
| `detect(data)` | The `?Format` by the first bytes. |

`cyber doc --api compress` prints every signature.

## Gotchas

The result is `[]byte`, and the input of the unpacking functions is bytes too. `gunzip('...')` with a `str` is a
compile error: use `s.to_bytes()`. `str(bytes)` makes a string without a check of the encoding.

Everything is in memory, with no streaming. Unpacking stops at 1 GiB (`DefaultLimit`) with `error.TooBig`. That is a
lot for one script, so give a smaller limit for data from outside. `gunzip` and `unpack(data)` take no limit.

```cy
use compress
use test

packed := compress.gzip('0123456789')
test.assert(compress.unpack(.gzip, packed, 9) == error.TooBig)
test.eq(10, compress.unpack(.gzip, packed, 10)!.len())
```

`unpack(data)` returns `error.Corrupt` for data in no known format, such as plain text. The fallback
`compress.unpack(data) !else data` also hides a damaged file and `error.TooBig`, and hands on the packed bytes. Ask
`detect` first.

```cy
use compress
use test

packed := compress.gzip('hello')
cut := packed[..packed.len() - 3]
test.assert(compress.unpack(cut) == error.Corrupt)
test.eq(cut.len(), (compress.unpack(cut) !else cut).len())
```

```cy
use compress
use test

fn read_maybe_packed(data []byte) -> !str:
    if compress.detect(data) == none:
        return str(data)
    return str(compress.unpack(data)!)

test.eq('plain', read_maybe_packed('plain'.to_bytes())!)
test.eq('packed', read_maybe_packed(compress.gzip('packed'))!)
```

`detect` is a guess: a zlib header is two bytes, and some text starts with them. It never finds raw deflate.

```cy
use compress
use test

guess := compress.detect('x^2 + 1'.to_bytes())
test.assert(guess != none)
test.assert(guess.? == .zlib)
```

zstd and xz can only be unpacked: `pack(.zstd, ...)` and a level outside 1 to 9 panic. Their checksums are not checked,
so damaged zstd or xz data can unpack without an error. Those of gzip and zlib are checked. `.lzma` files and xz with a
BCJ filter are `error.Corrupt`.

Gzip members one after another, as `cat a.gz b.gz` makes, unpack to their contents joined.

[http](http.md) unpacks a compressed response body itself, so do not unpack it a second time.

## Real programs

No program in [examples](../../examples) uses `compress` yet.

## See also

[Compression](../docs.md#compression) in the manual, [encoding](encoding.md) and [hash](hash.md).
