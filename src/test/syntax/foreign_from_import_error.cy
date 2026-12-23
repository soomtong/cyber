-- Python's `from ... import` says the Cyber form.
from os import path

--cytest: error
--ParseError: Cyber has no `from ... import`. Write `use name`, or `use name 'file.cy'` for a file.
--
--@MainPath():2:1:
--from os import path
--^
--
