type H:
    c [&]int

fn main():
    h := H{c={11, 22, 33}}
    print(h.c[0])

--cytest: error
--CompileError: Cannot assign to local `h` with a value that has a shorter lifetime.
--
--@MainPath():5:10:
--    h := H{c={11, 22, 33}}
--         ^~~~~~~~~~~~~~~~~
--
