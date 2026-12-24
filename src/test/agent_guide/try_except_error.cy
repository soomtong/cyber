-- docs/agent-guide.md: `except` is `else |e|:`.
try:
    print(1)
except:
    print(2)

--cytest: error
--ParseError: Expected an `else` block after the `try` block.
--
--@MainPath():4:1:
--except:
--^
--
