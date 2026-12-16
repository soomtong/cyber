type U cunion:
    case w i64
    case b byte

fn mku() -> U:
    return U.w(1)

mku().b += 3

--cytest: error
--CompileError: Cannot assign to a field of a temporary value. Assign the value to a variable first.
--
--@MainPath():8:1:
--mku().b += 3
--^~~~~
--
