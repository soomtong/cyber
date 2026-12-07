use binary

data := []byte{1, 2, 3}
_ = binary.read(r32, data, 1, .little)

--cytest: panic
--panic: 4 bytes at 1 do not fit in 3 bytes.
--
--[trace]
--binary:89:9 check_range:
--        panic('%{n} %{unit} at %{at} do not fit in %{len} bytes.')
--        ^
--binary:32:5 read[r32]:
--    check_range(at, #{n}, data.len())
--    ^
--@MainPath():4:5 main:
--_ = binary.read(r32, data, 1, .little)
--    ^
