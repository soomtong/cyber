try:
    print('a')
else |1|:
    print('b')

--cytest: error
--ParseError: Expected a variable for the error.
--
--@MainPath():3:7:
--else |1|:
--      ^
--
