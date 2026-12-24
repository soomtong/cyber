r := 1..

--cytest: error
--CompileError: Expected an end for the range. Only the range of a slice index can leave it out.
--
--@MainPath():1:6:
--r := 1..
--     ^~~
--