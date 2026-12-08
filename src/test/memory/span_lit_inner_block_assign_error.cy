fn main():
    var h [&]int = {1, 2}
    for 0..2 |i|:
        h = {11 + i, 22}
    print(h[0])

--cytest: error
--CompileError: Cannot assign a `[&]T` literal to `h` in an inner block: its elements end with the block, and `h` outlives it. Assign it in the block of `h`, or use a slice.
--
--@MainPath():4:13:
--        h = {11 + i, 22}
--            ^~~~~~~~~~~~
--
