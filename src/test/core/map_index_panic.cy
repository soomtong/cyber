a := Map[str, str]{}
_ = a['foo']

--cytest: panic
--panic: The map does not have this key.
--
--[trace]
--@MainPath():2:5 main:
--_ = a['foo']
--    ^
--