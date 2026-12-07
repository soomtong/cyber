use hash

-- A Hasher is NoCopy: `=` moves it, so the two can not share a state.
h := hash.Hasher(.sha256)
g := h
g.update('b')
h.update('a')

--cytest: error
--CompileError: `h` was moved at 5:6. Borrow it with `&h` or clone it to use it here.
--
--@MainPath():7:1:
--h.update('a')
--^
--