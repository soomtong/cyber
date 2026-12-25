type Foo:
    xs []int

fn (&&Foo) grow():
    for 0..1000 |i|:
        self.xs.append(i)

f := Foo{xs: {1, 2, 3}}
r := &&f
q := &&r.xs
r.grow()
q.append(5)

--cytest: error
--CompileError: This needs exclusive access to `f`, but another borrow of it is alive.
--
--@MainPath():10:6:
--q := &&r.xs
--     ^~~~~~
--
