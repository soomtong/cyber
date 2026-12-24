x := 'http://a'
if x.len() > 0: // note
    print(x)

--cytest: error
--ParseError: A comment starts with `--`, not `//`.
--
--@MainPath():2:17:
--if x.len() > 0: // note
--                ^
--
