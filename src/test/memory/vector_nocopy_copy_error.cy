type R struct:
    with NoCopy
    id int

fn main():
    v := [2]R{R{id: 1}, R{id: 2}}
    w := v
    print(v[0].id)
    print(w[0].id)

--cytest: error
--CompileError: `v` was moved at 7:10. Borrow it with `&v` or clone it to use it here.
--
--@MainPath():8:11:
--    print(v[0].id)
--          ^
--
