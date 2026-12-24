fn main():
    pass

fn main(a int):
    pass

--cytest: error
--CompileError: A program can have only one `main` function.
--
--@MainPath():1:1:
--fn main():
--^~~~~~~~~~
--