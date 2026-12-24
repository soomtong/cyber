if true: foo = 123: foo = 234

--cytest: error
--ParseError: Expected the end of the line or file, found colon.
--
--@MainPath():1:19:
--if true: foo = 123: foo = 234
--                  ^
--