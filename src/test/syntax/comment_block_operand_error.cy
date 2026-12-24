b := 2
x := 6 / 2 /* b
print(x)

--cytest: error
--ParseError: A comment starts with `--`, not `/*`. It ends with the line, so start each line of the comment with `--`.
--
--@MainPath():2:12:
--x := 6 / 2 /* b
--           ^
--
