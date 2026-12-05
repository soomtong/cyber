type UnixPath:
    text str

-- A body that returns `WinPath` on Windows and `UnixPath` elsewhere would get a method declared for `Path` on only one
-- of the two types, depending on the system. So a method can not be declared for a `const` name whose body returns an
-- existing type. The body here returns one type on every system, so that the message is the same everywhere.
type Path const:
    return UnixPath

fn (&Path) is_abs() -> bool:
    return self.text.starts_with('/')

--cytest: error
--CompileError: `is_abs` can not be declared for `Path`: the `const` body returns the existing type `UnixPath`. Declare it for `UnixPath`.
--
--@MainPath():10:1:
--fn (&Path) is_abs() -> bool:
--^~~~~~~~~~~~~~~~~~~~~~~~~~~~
--@MainPath():7:1:
--type Path const:
--^~~~~~~~~~~~~~~~
--
