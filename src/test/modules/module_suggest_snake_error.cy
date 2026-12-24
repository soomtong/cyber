use os

ok := os.fileExists('a')

--cytest: error
--CompileError: Cannot find the symbol `fileExists` in `os`. Did you mean `file_exists`?
--
--@MainPath():3:10:
--ok := os.fileExists('a')
--         ^~~~~~~~~~
--
