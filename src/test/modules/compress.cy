use t 'test'
use compress
use encoding

-- Round trips in the three formats that pack, at each level.
var data []byte = {}
for 0..2000 |i|:
    data += byte(i % 7 + 'a')
for {compress.Format.gzip, .zlib, .deflate} |format|:
    for 1..=9 |level|:
        packed := compress.pack(format, data, level)
        t.eq(true, packed.len() < data.len())
        t.eq(data, compress.unpack(format, packed)!)
t.eq('hello hello', str(compress.gunzip(compress.gzip('hello hello'))!))
t.eq(0, compress.gunzip(compress.gzip(''))!.len())

-- Made by the `gzip`, `zstd` and `xz` programs.
gz := encoding.hex_decode('1f8b0800501b166b0003cb48cdc9c9070086a6103605000000')!
zst := encoding.hex_decode('28b52ffd045859000068656c6c6f207a7374640a6c57f951')!
xz := encoding.hex_decode('fd377a585a000004e6d6b44604c00d092101160000000000000000005f4f33e401000868656c6c6f20787a0a00000000c1493afa6352145a0001290964921c1d1fb6f37d010000000004595a')!
t.eq('hello', str(compress.gunzip(gz)!))
t.eq('hello zstd\n', str(compress.unpack(.zstd, zst)!))
t.eq('hello xz\n', str(compress.unpack(.xz, xz)!))

-- detect and unpack by the first bytes.
t.eq(compress.Format.gzip, compress.detect(gz).?)
t.eq(compress.Format.zstd, compress.detect(zst).?)
t.eq(compress.Format.xz, compress.detect(xz).?)
t.eq(compress.Format.zlib, compress.detect(compress.pack(.zlib, data)).?)
t.eq(true, compress.detect(compress.pack(.deflate, data)) == none)
t.eq('hello xz\n', str(compress.unpack(xz)!))

-- gzip members joined, as `cat a.gz b.gz` makes.
joined := compress.gzip('one ') + compress.gzip('two')
t.eq('one two', str(compress.gunzip(joined)!))

-- Errors: not the format, cut short, extra bytes, too big.
t.eq(error.Corrupt, compress.gunzip([]byte{1, 2, 3}).unwrap_error())
t.eq(error.Corrupt, compress.gunzip(gz[0..gz.len() - 4]).unwrap_error())
t.eq(error.Corrupt, compress.unpack(.zstd, gz).unwrap_error())
t.eq(error.Corrupt, compress.unpack(.zstd, []byte{}).unwrap_error())
t.eq(error.Corrupt, compress.unpack([]byte{1, 2}).unwrap_error())
t.eq(error.TooBig, compress.unpack(.gzip, compress.gzip(data), 1999).unwrap_error())
t.eq(data, compress.unpack(.gzip, compress.gzip(data), 2000)!)

-- The checksums are checked: a changed byte of the content is Corrupt, not other data.
var bad []byte = compress.gzip(data)
bad[bad.len() - 8] = bad[bad.len() - 8] ~ 1
t.eq(error.Corrupt, compress.gunzip(bad).unwrap_error())
var badz []byte = compress.pack(.zlib, data)
badz[badz.len() - 1] = badz[badz.len() - 1] ~ 1
t.eq(error.Corrupt, compress.unpack(.zlib, badz).unwrap_error())

-- Zeros after a gzip file (padding) are left out; other bytes are Corrupt.
t.eq('one', str(compress.gunzip(compress.gzip('one') + []byte{0, 0, 0, 0})!))
t.eq(error.Corrupt, compress.gunzip(compress.gzip('one') + []byte{0, 1}).unwrap_error())

-- Empty data unpacks with a limit of 0.
t.eq(0, compress.unpack(.gzip, compress.gzip(''), 0)!.len())

-- xz: streams joined, and a stream cut short within its end is Corrupt.
t.eq('hello xz\nhello xz\n', str(compress.unpack(.xz, xz + xz)!))
t.eq(error.Corrupt, compress.unpack(.xz, xz[0..xz.len() - 20]).unwrap_error())
t.eq(error.Corrupt, compress.unpack(.xz, xz + []byte{1, 2, 3, 4}).unwrap_error())

--cytest: pass
