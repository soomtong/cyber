-- An element that fails frees the elements made before it.
type Name(str)

const T = [3]Name{{'abc'}, Name{'de'}, {1}}

--cytest: error
--CompileError: Expected type `str`, found `int`.
--
--@MainPath():4:41:
--const T = [3]Name{{'abc'}, Name{'de'}, {1}}
--                                        ^
--
