-- A later argument can not grow the list that an earlier argument borrows an element of.
fn two(x &str, n int):
    print(x.*)
fn grow(xs &&[]str) -> int:
    xs.append('z')
    return xs.len()
xs := []str{'a', 'b'}
two(&xs[0], grow(&&xs))

--cytest: error
--CompileError: Cannot borrow `xs` exclusively in a call that also borrows `xs[0]`: the call can grow or clear it and move what the borrow points to. Read `xs[0]` into a local first.
--
--@MainPath():8:18:
--two(&xs[0], grow(&&xs))
--                 ^~~~
--
