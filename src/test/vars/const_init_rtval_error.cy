global a int = 123

const b = a

--cytest: error
--CompileError: The value of a global variable is not known at compile time.
--
--@MainPath():3:11:
--const b = a
--          ^
--