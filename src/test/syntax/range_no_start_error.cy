r := ..3

--cytest: error
--CompileError: Expected a start for the range. Only the range of a slice index can leave it out.
--
--@MainPath():1:6:
--r := ..3
--     ^~~
--