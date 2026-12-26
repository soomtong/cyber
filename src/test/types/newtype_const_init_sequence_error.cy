use meta

-- `@init_sequence` comes before the fields of a tuple, as at run time, and cannot run at compile time yet.
type L(n int)

fn L::@init_sequence(init [&]int) -> L:
    return meta.init_type(L, {n: init.len() * 100})

type H:
    l L

const C H = {l: {7}}

--cytest: error
--CompileError: Cannot make a `L` from this initializer at compile time.
--
--@MainPath():12:17:
--const C H = {l: {7}}
--                ^~~
--
