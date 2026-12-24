fn up(s str) -> int:
    return s.upper().len()

-- `str.upper` has no compile-time body.
const A = up('ab')

--cytest: error
--CompileError: `str.upper` cannot run at compile time.
--
--@MainPath():2:12:
--    return s.upper().len()
--           ^~~~~~~~~
--@MainPath():5:11:
--const A = up('ab')
--          ^~~~~~~~
--
