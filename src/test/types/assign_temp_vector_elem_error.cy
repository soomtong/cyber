-- An element of a vector in a temporary is a part of the temporary, so a write into one of its fields would be lost
-- (N-261).
type P:
    n int
fn mkA() -> [2]P:
    return {P{n: 1}, P{n: 2}}

mkA()[0].n = 4

--cytest: error
--CompileError: Cannot assign to a field of a temporary value. Assign the value to a variable first.
--
--@MainPath():8:1:
--mkA()[0].n = 4
--^~~~~~~~
--
