-- docs/agent-guide.md: a declared `fn main()` runs without a call.
fn main():
    print(1)

main()

--cytest: error
--CompileError: Body statement is not allowed when main function is declared.
--
--@MainPath():5:1:
--main()
--^~~~~~
--
