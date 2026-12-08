#[runs_script]
fn f():
    pass

--cytest: error
--CompileError: `#[runs_script]` is only for the functions of the standard modules.
--
--@MainPath():1:1:
--#[runs_script]
--^~~~~~~~~~~~~~
--
