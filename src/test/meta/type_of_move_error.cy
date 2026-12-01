-- A move inside `type.of` would not happen: its expression is never evaluated.
s := 'a' + 'b'
print(type.name(type.of(if (true) move s else 'x')))

--cytest: error
--CompileError: Cannot move `s` inside `type.of`: its expression is only checked, never evaluated. Borrow it with `&s`, or leave out `move`.
--
--@MainPath():3:40:
--print(type.name(type.of(if (true) move s else 'x')))
--                                       ^
--