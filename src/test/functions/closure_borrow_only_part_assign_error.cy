type T struct:
    n int

fn (&&T) run():
    f := fn():
        self.n = 3
    f()

t := T{n: 1}
t.run()

--cytest: error
--CompileError: A lambda captures a copy of a local, but `self` of the type `&&T` holds borrows. Declare it with `^T`, or borrow it before the lambda (`b := &self`) and use `b` in the lambda.
--
--@MainPath():6:9:
--        self.n = 3
--        ^~~~
--
