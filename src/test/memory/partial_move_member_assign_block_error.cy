type Foo:
    a int
    b str

f := Foo{a: 123, b: 'abc'}
b := move f.b
if true:
    f.b = 'xyz'

--cytest: error
--CompileError: A moved member can only be assigned in the block that declares its variable.
--
--@MainPath():8:7:
--    f.b = 'xyz'
--      ^
--
