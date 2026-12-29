-- An enum without payloads cannot have a `@copy`, which never ran (N-262).
type E enum:
    case a
    case b
fn (&E) @copy() -> E:
    return self.*

e := E.a
_ = e

--cytest: error
--CompileError: An enum without payloads cannot have a `@copy`: its values are copied as bits.
--
--@MainPath():5:1:
--fn (&E) @copy() -> E:
--^~~~~~~~~~~~~~~~~~~~~
--@MainPath():2:1:
--type E enum:
--^~~~~~~~~~~~
--
