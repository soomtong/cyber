type Foo:
    a int
    b str

fn take(f &&Foo) -> str:
    return move f.b

f := Foo{a: 1, b: 'x'}
print(take(&&f))

--cytest: error
--CompileError: Cannot move a member from a borrow. Move it from the variable that owns the value.
--
--@MainPath():6:17:
--    return move f.b
--                ^~~
--
