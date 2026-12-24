type S struct:
    a S

o := S{}

--cytest: error
--CompileError: A struct cannot contain itself, directly or through its fields.
--
--@MainPath():2:7:
--    a S
--      ^
--@MainPath():1:1:
--type S struct:
--^~~~~~~~~~~~~~
--