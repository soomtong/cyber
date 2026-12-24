if true:
return 123

--cytest: error
--ParseError: Expected an indented statement in the block. Write `pass` for an empty block.
--
--@MainPath():2:1:
--return 123
--^
--