-- A borrow of a span's element borrows what the span borrows, after the span's last use too (N-45).
xs := {'a'.repeat(30)}
sp := xs.span()
r := &sp[0]
xs = {'zz'}
print(r.*)

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `xs`.
--
--@MainPath():5:1:
--xs = {'zz'}
--^~~~~~~~~~~
--
