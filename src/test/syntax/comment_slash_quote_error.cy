x := 1
// it's a note
print(x)

--cytest: error
--TokenError: A comment starts with `--`, not `//`.
--
--@MainPath():2:1:
--// it's a note
--^
--
