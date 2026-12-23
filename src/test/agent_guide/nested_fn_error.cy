-- docs/agent-guide.md: a function is declared at the top level.
if true:
    fn g():
        pass

--cytest: error
--ParseError: `fn` declarations are not allowed here.
--
--@MainPath():3:5:
--    fn g():
--    ^
--
