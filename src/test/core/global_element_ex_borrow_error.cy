type C:
    n int
fn (&&C) inc():
    self.n += 1
global A Array[C] = {{n: 0}}
A[0].inc()
print(A[0].n)

--cytest: error
--CompileError: Cannot exclusively borrow `A[0]`, a value inside a list or a map that a global holds. The function that gets the borrow can change the global by its name and move the value. Assign to its fields in place, or copy the value into a local and assign it back: `v := A[0]`, change `v`, `A[0] = v`.
--
--@MainPath():6:1:
--A[0].inc()
--^~~~
--
