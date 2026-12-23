type V enum:
    case a
    case b str

v := V{b='x'}

--cytest: error
--CompileError: `V` is a choice, which `{...}` does not make. Name a case and pass its payload: `.case(value)`.
--
--@MainPath():5:7:
--v := V{b='x'}
--      ^~~~~~~
--
