fn f() -> !void:
    return
f()

--cytest: error
--CompileError: The error case of `!void` is not handled. Add `!` after the call to unwrap it, or handle the error with `!else` or `try`.
--
--@MainPath():3:1:
--f()
--^~~
--