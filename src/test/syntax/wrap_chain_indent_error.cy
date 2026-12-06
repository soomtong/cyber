fn count(text str) -> int:
    n := text.split(' ')
  .len()
    return n

--cytest: error
--ParseError: Unexpected indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.
--
--@MainPath():3:3:
--  .len()
--  ^
--
