use binary

data := []byte{1, 2, 3, 4}
_ = binary.read(r32, data, 0)

--cytest: error
--CompileError: `binary.read` of `r32` needs an `Endian`: `.little` or `.big`.
--
--binary:46:9:
--        meta.error('`binary.read` of `' + type.name(T) + '` needs an `Endian`: `.little` or `.big`.')
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `read[r32]` here:
--@MainPath():4:5:
--_ = binary.read(r32, data, 0)
--    ^~~~~~~~~~~~~~~~~~~~~~~~~
--