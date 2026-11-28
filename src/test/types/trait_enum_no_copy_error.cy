type Side enum:
    with NoCopy
    case heads

--cytest: error
--CompileError: An enum without payloads can not implement `NoCopy`: each use of a case copies it.
--
--@MainPath():2:10:
--    with NoCopy
--         ^~~~~~
--@MainPath():1:1:
--type Side enum:
--^~~~~~~~~~~~~~~
--