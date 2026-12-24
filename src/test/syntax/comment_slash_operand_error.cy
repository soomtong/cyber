x := 7 // 2
print(x)

--cytest: error
--ParseError: A comment starts with `--`, not `//`. To divide integers, use `/`, which rounds toward zero.
--
--@MainPath():1:8:
--x := 7 // 2
--       ^
--
