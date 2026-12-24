if true: foo = 123 foo = 234

--cytest: error
--ParseError: Expected the end of the line or file, found ident.
--
--@MainPath():1:20:
--if true: foo = 123 foo = 234
--                   ^
--