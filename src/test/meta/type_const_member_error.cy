use meta

type UnixPath:
    text str

type WinPath:
    text str

type Path const:
    if meta.system() == .windows:
        return WinPath
    return UnixPath

-- The method would be declared for only one of the two types, depending on the system.
fn (&Path) is_abs() -> bool:
    return self.text.starts_with('/')

--cytest: error
--CompileError: `is_abs` can not be declared for `Path`: the `const` body returns the existing type `UnixPath`. Declare it for `UnixPath`.
--
--@MainPath():15:1:
--fn (&Path) is_abs() -> bool:
--^~~~~~~~~~~~~~~~~~~~~~~~~~~~
--@MainPath():9:1:
--type Path const:
--^~~~~~~~~~~~~~~~
--
