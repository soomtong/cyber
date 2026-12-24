try:
    print('a')
print('b')

--cytest: error
--ParseError: Expected an `else` block after the `try` block.
--
--@MainPath():3:1:
--print('b')
--^
--
