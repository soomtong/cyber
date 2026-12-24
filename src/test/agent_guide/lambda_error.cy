-- docs/agent-guide.md: Python's `lambda` is not Cyber syntax.
f := lambda x: x + 1

--cytest: error
--ParseError: Expected the end of the line or file, found ident.
--
--@MainPath():2:13:
--f := lambda x: x + 1
--            ^
--
