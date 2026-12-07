use compress

_ = compress.pack(.zstd, []byte{1, 2, 3})

--cytest: panic
--panic: `compress.pack` writes gzip, zlib and deflate, not zstd.
--
--[trace]
--compress:59:9 pack:
--        panic('`compress.pack` writes gzip, zlib and deflate, not %{name}.')
--        ^
--compress:53:12 pack:
--    return pack(format, data, 6)
--           ^
--@MainPath():3:5 main:
--_ = compress.pack(.zstd, []byte{1, 2, 3})
--    ^
