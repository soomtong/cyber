-- A constant of another module is copied at each use too.
use m 'test_mods/const_point.cy'

m.K.inc()

--cytest: error
--CompileError: Cannot exclusively borrow the constant `K`. It is copied at each use; declare it with `global` to change it.
--
--@MainPath():4:1:
--m.K.inc()
--^~~
--