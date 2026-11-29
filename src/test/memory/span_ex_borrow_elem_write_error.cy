-- An exclusive borrow of a span is of the span value. Its elements stay behind the shared borrow that the span is.
fn w(s &&[&][]str):
    s[0] = {'z'}

fn f(s [&][]str):
    w(&&s)

ys := [][]str{{'a'}, {'b'}}
r := &ys[0][0]
f(ys.span())
print(r.*)

--cytest: error
--CompileError: Cannot replace a managed value through a span `[&]T`, which is a shared borrow of its elements. Take the slice as `&&[]T`.
--
--@MainPath():3:5:
--    s[0] = {'z'}
--    ^~~~~~~~~~~~
--