i := 10
res := switch i:
    case 0 => 'one'
    case 1 => 'two'

--cytest: error
--CompileError: The `switch` does not handle all cases. Add an `else`.
--
--@MainPath():2:8:
--res := switch i:
--       ^~~~~~~~~
--