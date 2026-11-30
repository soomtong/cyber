use os

-- `Cmd.read` returns `os.RunError`: `ExitStatus` and `TooBig` are not in `os.Error`.
fn branch() -> os.Error!str:
    return os.cmd({'git', 'branch', '--show-current'}).read()!

_ = branch()

--cytest: error
--CompileError: `!` would return `error.ExitStatus` and `error.TooBig` from a function that returns `Error!str`, and the error set `Error` does not have them. Add them to `Error`, or handle the error here with `!else` or `try`.
--
--@MainPath():5:12:
--    return os.cmd({'git', 'branch', '--show-current'}).read()!
--           ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
