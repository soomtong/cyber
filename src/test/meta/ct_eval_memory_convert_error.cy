fn dbl(n int) -> str:
    s := 'ab'
    for 0..n |i|:
        s = s + s
    return s

-- A limit that the conversion of a result reaches frees the values evaluated so far.
const E = dbl(25)
const F = dbl(25)
const G = dbl(25)

--cytest: error
--CompileError: Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB of compile-time values at once. Move the work to run time.
--
--@MainPath():5:12:
--    return s
--           ^
--@MainPath():10:11:
--const G = dbl(25)
--          ^~~~~~~
--
