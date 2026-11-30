use os

-- `os.read_file` can also return `error.Unicode`, which is not in `os.Error`.
fn load(path str) -> os.Error!str:
    return os.read_file(path)!

_ = load('a.txt')

--cytest: error
--CompileError: `!` would return `error.Unicode` from a function that returns `Error!str`, and the error set `Error` does not have it. Add it to `Error`, or handle the error here with `!else` or `try`.
--
--@MainPath():5:12:
--    return os.read_file(path)!
--           ^~~~~~~~~~~~~~~~~~~
--
