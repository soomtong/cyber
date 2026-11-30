use os

-- `os.read_file` can also return `error.Unicode`, which is not in `os.Error`.
fn load(path str) -> os.Error!str:
    return os.read_file(path)!

_ = load('a.txt')

--cytest: error
--CompileError: `!` would return `error.Unicode` from a function that returns `os.Error!str`, and the error set `os.Error` does not have it. Declare the function with a union that has it, such as `(Utf8Error || os.Error)!str`, or map it to names of `os.Error` with `!else |err|`.
--
--@MainPath():5:12:
--    return os.read_file(path)!
--           ^~~~~~~~~~~~~~~~~~~
--
