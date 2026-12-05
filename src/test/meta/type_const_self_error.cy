use meta

-- The type is what the body returns, so the body can not name it. This used to read an unset
-- type and panic with 'incorrect alignment'.
type S const:
    info := type.info(S)
    return int

var x S = 1

--cytest: error
--CompileError: The type `S` can not be used before its `const` body returns it.
--
--@MainPath():6:23:
--    info := type.info(S)
--                      ^
--@MainPath():5:1:
--type S const:
--^~~~~~~~~~~~~
--
