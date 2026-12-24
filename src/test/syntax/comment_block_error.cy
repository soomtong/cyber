/* note */
x := 1

--cytest: error
--ParseError: A comment starts with `--`, not `/*`. It ends with the line, so start each line of the comment with `--`.
--
--@MainPath():1:1:
--/* note */
--^
--
