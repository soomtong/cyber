-- Python's `from ... import` says the Cyber form.
from os import path

--cytest: error
--ParseError: Cyber has no `from ... import`. Write `use { a, b } from 'file.cy'`, or `use name` for a whole module.
--
--@MainPath():2:1:
--from os import path
--^
--
