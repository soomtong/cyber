a := 1

fn main():
    pass

--cytest: error
--CompileError: A program with a `main` function cannot have statements or local variables at the top level. Move this into `main`.
--
--@MainPath():1:1:
--a := 1
--^~~~~~
--