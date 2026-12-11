fn dbl(n int) -> str:
    s := 'ab'
    for 0..n |i|:
        s = s + s
    return s

-- Compile-time evaluation has a memory limit, like the VM: the values alive at once count.
const S = dbl(31)

--cytest: error
--CompileError: Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB of compile-time values at once. Move the work to run time.
--
--@MainPath():4:13:
--        s = s + s
--            ^~~~~
--@MainPath():8:11:
--const S = dbl(31)
--          ^~~~~~~
--
