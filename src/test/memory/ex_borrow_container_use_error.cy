-- The exclusive borrow in a borrow container can not be used while another local borrows from its owner.
type Foo:
    xs []int

fn (&&Foo) grow():
    for 0..1000 |i|:
        self.xs.append(i)

type Holder:
    r &&Foo

f := Foo{xs: {1, 2, 3}}
h := Holder{r: &&f}
s := &h.r.xs[0]
h.r.grow()
print(s.*)

--cytest: error
--CompileError: This needs exclusive access to `f`, but another borrow of it is alive.
--
--@MainPath():15:1:
--h.r.grow()
--^~~
--
