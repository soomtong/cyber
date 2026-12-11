fn churn(n int) -> int:
    s := 'ab'
    for 0..24 |i|:
        s = s + s
    t := ''
    for 0..n |i|:
        t = s + s
    return n

-- Every value that compile-time evaluation allocates counts, also those freed again.
const N = churn(100)

--cytest: error
--CompileError: Compile-time evaluation allocates too much memory. A compile can allocate at most 4096 MiB at compile time, counting the values freed again. Move the work to run time.
--
--@MainPath():7:13:
--        t = s + s
--            ^~~~~
--@MainPath():11:11:
--const N = churn(100)
--          ^~~~~~~~~~
--
