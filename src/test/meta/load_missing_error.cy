use meta

const s = meta.load('missing.txt')
print(s.len())

--cytest: error
--CompileError: `meta.load` can not read `missing.txt`: FileNotFound.
--
--@MainPath():3:11:
--const s = meta.load('missing.txt')
--          ^~~~~~~~~~~~~~~~~~~~~~~~
--
