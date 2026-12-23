-- docs/agent-guide.md: `except` is `else |e|:`.
try:
    print(1)
except:
    print(2)

--cytest: error
--ParseError: Expected else block.
--
--@MainPath():4:1:
--except:
--^
--
