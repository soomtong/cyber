-- A typed const read by the type it has (N-280).
type Box:
    a [Z.n]int
    n int

const Z Box = Box{a: {1}, n: 1}

fn main():
    print(Z.n)

--cytest: error
--CompileError: A struct cannot contain itself, directly or through its fields.
--
--@MainPath():6:9:
--const Z Box = Box{a: {1}, n: 1}
--        ^~~
--@MainPath():2:1:
--type Box:
--^~~~~~~~~
--
