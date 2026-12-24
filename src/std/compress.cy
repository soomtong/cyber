--| Packs and unpacks gzip, zlib and raw deflate data, and unpacks zstd and xz data. Each function works on the whole
--| data in memory.
--| ```cy
--| use compress
--| use os
--|
--| packed := compress.gzip('hello hello hello')
--| print(str(compress.gunzip(packed)!))                 --> hello hello hello
--|
--| log := compress.unpack(os.read_file_bytes('app.log.gz')!)!   -- gzip, zlib, zstd or xz, by its first bytes
--| ```
--| Similar functions are in Python's `gzip` and `zlib`, Node's `zlib.gzipSync`, Bun's `Bun.gzipSync` and Go's
--| `compress/gzip`.

--| The formats. Only the first three can be packed.
type Format enum:
    --| RFC 1952: `.gz` files and `Content-Encoding: gzip`.
    case gzip
    --| RFC 1950: deflate with a short header and a checksum (PNG, `Content-Encoding: deflate`).
    case zlib
    --| RFC 1951: deflate without a header, as inside a zip file.
    case deflate
    --| Zstandard (RFC 8878), `.zst` files. Unpacking only.
    case zstd
    --| `.xz` files. Unpacking only.
    case xz

--| The errors of unpacking.
type Error error:
    --| The data is not in the format, or it is cut short or damaged.
    case Corrupt
    --| The unpacked data is longer than the limit.
    case TooBig

--| The most bytes that unpacking returns when the call gives no limit: 1 GiB. A small file that unpacks to far more
--| (a zip bomb) fails with `error.TooBig` instead of taking all memory.
const DefaultLimit = 1 << 30

--| Returns `data` packed as gzip at level 6.
fn gzip(data str) -> []byte:
    return pack(.gzip, data.to_bytes(), 6)

--| Returns the bytes of `data` packed as gzip at level 6.
fn gzip(data [&const]byte) -> []byte:
    return pack(.gzip, data, 6)

--| Returns the unpacked bytes of gzip `data`. When `data` has several members one after another, as `cat a.gz b.gz`
--| makes, the result is their contents joined.
fn gunzip(data [&const]byte) -> Error![]byte:
    return unpack(.gzip, data, DefaultLimit)

--| Returns `data` packed in `format` at level 6.
fn pack(format Format, data [&const]byte) -> []byte:
    return pack(format, data, 6)

--| Returns `data` packed in `format` at `level`, from 1 (fastest) to 9 (smallest). Panics for another level, and for
--| zstd and xz, which can only be unpacked.
fn pack(format Format, data [&const]byte, level int) -> []byte:
    if format == .zstd or format == .xz:
        name := if (format == .zstd) 'zstd' else 'xz'
        panic('`compress.pack` writes gzip, zlib and deflate, not %{name}.')
    if level < 1 or level > 9:
        panic('A level of `compress.pack` is from 1 to 9, not %{level}.')
    return pack_(data, int(format), level)

--| Returns `data` unpacked from `format`, up to `DefaultLimit` bytes.
fn unpack(format Format, data [&const]byte) -> Error![]byte:
    return unpack(format, data, DefaultLimit)

--| Returns `data` unpacked from `format`. Fails with `error.TooBig` past `limit` bytes. Panics for a negative `limit`.
fn unpack(format Format, data [&const]byte, limit int) -> Error![]byte:
    if limit < 0:
        panic('The limit of `compress.unpack` is 0 or more, not %{limit}.')
    raw := unpack_(data, int(format), limit)
    switch raw.fail:
        case 0:
            return raw.out
        case 2:
            return error.TooBig
        case 3:
            panic('OutOfMemory')
        else:
            return error.Corrupt

--| Returns `data` unpacked from the format that `detect` finds in its first bytes. Returns `error.Corrupt` when it
--| finds none.
fn unpack(data [&const]byte) -> Error![]byte:
    format := detect(data) ?else return error.Corrupt
    return unpack(format, data, DefaultLimit)

--| Returns the format that the first bytes of `data` name. Gzip, zstd and xz start with magic bytes, and zlib with a
--| header that has a checksum. Raw deflate has neither, so it is never found.
fn detect(data [&const]byte) -> ?Format:
    if data.len() >= 2 and data[0] == 0x1f and data[1] == 0x8b:
        return .gzip
    if data.len() >= 4 and data[0] == 0x28 and data[1] == 0xb5 and data[2] == 0x2f and data[3] == 0xfd:
        return .zstd
    if data.len() >= 6 and data[0] == 0xfd and data[1] == '7' and data[2] == 'z' and data[3] == 'X' and
            data[4] == 'Z' and data[5] == 0:
        return .xz
    -- A zlib header has method 8 (deflate) and no preset dictionary, and its two bytes as a big endian number are
    -- divisible by 31. Text can look the same (`x^`, `hC`), so this is a guess that unpacking checks.
    if data.len() >= 2 and (data[0] && 0x0f) == 8 and (data[0] >> 4) <= 7 and (data[1] && 0x20) == 0 and
            (int(data[0]) * 256 + int(data[1])) % 31 == 0:
        return .zlib
    return none

-type RawResult:
    out  []byte
    fail int

#[bind] -fn pack_(data [&const]byte, format int, level int) -> []byte
#[bind] -fn unpack_(data [&const]byte, format int, limit int) -> RawResult
