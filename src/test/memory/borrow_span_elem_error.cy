-- A borrow of a span's element borrows what the span borrows, after the span's last use too (N-45).
xs := {'a'.repeat(30)}
sp := xs.span()
r := &sp[0]
xs = {'zz'}
print(r.*)

--cytest: error
--CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.
--
--@MainPath():5:1:
--xs = {'zz'}
--^~~~~~~~~~~
--
