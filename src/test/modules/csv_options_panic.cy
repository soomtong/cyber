use csv

_ = csv.parse('a"b"c\n', {sep: '"'})

--cytest: panic
--panic: `csv.Options` needs an ASCII `sep` and `quote` that differ and are not line breaks.
--
--[trace]
--csv:270:9 check_options:
--        panic('`csv.Options` needs an ASCII `sep` and `quote` that differ and are not line breaks.')
--        ^
--csv:127:5 read_rows:
--    check_options(opts)
--    ^
--csv:98:12 parse:
--    return read_rows(text, &opts, diag, &&lines)
--           ^
--csv:93:12 parse:
--    return parse(text, opts, &&diag)
--           ^
--@MainPath():3:5 main:
--_ = csv.parse('a"b"c\n', {sep: '"'})
--    ^
