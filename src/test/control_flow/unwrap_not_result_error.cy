fn b() -> str:
    return 'a'
print(b()!)

--cytest: error
--CompileError: Expected an instance of the template `Result`, found `str`. `!`, `!else` and `try` handle a `!T`. `str` has no error case, so use the value as it is.
--
--@MainPath():3:7:
--print(b()!)
--      ^~~
--