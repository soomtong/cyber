type Peek enum:
    case some &int
    case none

x := 41
p := Peek.some(&x)
q := ^p

--cytest: error
--CompileError: Cannot lift the borrow container type `Peek`.
--
--@MainPath():7:6:
--q := ^p
--     ^~
--
