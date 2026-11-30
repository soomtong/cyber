use os

-- `error.FileNotFound` is the name of `os` before 0.4.16. The set of `os.remove_file` does not have it.
os.remove_file('missing.txt') !else |err|:
    if err == error.FileNotFound:
        print('missing')
    panic(err)

--cytest: error
--CompileError: `error.FileNotFound` is not in the error set `os.Error`, so the comparison is always false. Did you mean `error.NotFound`? It has 21 names.
--
--@MainPath():5:15:
--    if err == error.FileNotFound:
--              ^~~~~~~~~~~~~~~~~~
--
