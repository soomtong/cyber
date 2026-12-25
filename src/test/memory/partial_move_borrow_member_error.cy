type Foo:
    a int
    b str

f := Foo{a: 1, b: 'x'}
r := &f
s := move r.b

--cytest: error
--CompileError: Cannot move a member from a borrow. Move it from the variable that owns the value.
--
--@MainPath():7:11:
--s := move r.b
--          ^~~
--
