type Side enum:
    with Display
    case heads

--cytest: error
--CompileError: `Side` does not implement `fn text(Display) -> str` from `Display`.
--
--@MainPath():2:10:
--    with Display
--         ^~~~~~~
--@MainPath():1:1:
--type Side enum:
--^~~~~~~~~~~~~~~
--