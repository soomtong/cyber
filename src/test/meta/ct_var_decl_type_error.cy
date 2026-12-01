-- The value of `#var x T = e` must be a `T`.
fn h() -> int:
    #var y str = 1
    return 0

print(h())

--cytest: error
--CompileError: Expected type `str`. Found `int`.
--
--@MainPath():3:18:
--    #var y str = 1
--                 ^
--