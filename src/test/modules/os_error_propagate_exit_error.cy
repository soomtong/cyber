use os

-- `Cmd.read` returns `os.RunError`: `ExitStatus` and `TooBig` are not in `os.Error`.
fn branch() -> os.Error!str:
    return os.cmd({'git', 'branch', '--show-current'}).read()!

_ = branch()

--cytest: error
--CompileError: `!` would return `error.ExitStatus` and `error.TooBig` from a function that returns `os.Error!str`, and the error set `os.Error` does not have them. Declare the function with a union that has them, such as `(os.Error || os.ExitError || os.OutputError)!str`, or map them to names of `os.Error` with `!else |err|`.
--
--@MainPath():5:12:
--    return os.cmd({'git', 'branch', '--show-current'}).read()!
--           ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
