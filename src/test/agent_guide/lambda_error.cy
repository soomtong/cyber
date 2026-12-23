-- docs/agent-guide.md: Python's `lambda` is not Cyber syntax.
f := lambda x: x + 1

--cytest: error
--ParseError: Expected end of line or file. Got ident.
--
--@MainPath():2:13:
--f := lambda x: x + 1
--            ^
--
