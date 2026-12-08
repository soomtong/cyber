-- A string is immutable: its bytes can not be lent where they can be written.
fn w(d [&]byte):
    d[0] = byte('J')

s := 'hello'
w(s.span())

--cytest: error
--CompileError: Expected argument `[&]byte`, found `[&const]byte`, when calling `fn w([&]byte) -> void`.
--
--@MainPath():6:3:
--w(s.span())
--  ^~~~~~~~
--
