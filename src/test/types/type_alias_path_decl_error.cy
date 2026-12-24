type Vec2:
    x float
    y float

type Vec = Vec2

fn Vec :: foo(self):
    pass

--cytest: error
--CompileError: Cannot declare this for a type alias. Declare it for the type itself.
--
--@MainPath():7:11:
--fn Vec :: foo(self):
--          ^~~
--