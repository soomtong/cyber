-- docs/agent-guide.md: a declared `fn main()` runs without a call.
fn main():
    print(1)

main()

--cytest: error
--CompileError: A program with a `main` function cannot have statements or local variables at the top level. Move this into `main`.
--
--@MainPath():5:1:
--main()
--^~~~~~
--
