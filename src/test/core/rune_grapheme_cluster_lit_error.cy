a := u'👨‍👨‍👦‍👦'

--cytest: error
--CompileError: Expected one valid UTF-8 rune.
--
--@MainPath():1:6:
--a := u'👨‍👨‍👦‍👦'
--     ^~~~~~~~~~
--