type R struct:
    with NoCopy
    id int

a := Array[R]{R{id=1}}
a.pop()

--cytest: error
--CompileError: Can not find the symbol `pop` in `Array[R]`. `pop` would copy the element out, and `R` can not be copied. Borrow an element with `&xs[i]` or `for xs |&e|:`, and remove it with `remove(i)`.
--
--@MainPath():6:3:
--a.pop()
--  ^~~
--
