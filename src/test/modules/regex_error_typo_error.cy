use regex

_ = regex.compile('(') !else |err|:
    if err == error.Sytnax:
        print('typo branch')
    return

--cytest: error
--CompileError: `error.Sytnax` is not in the error set `regex.Error`, so the comparison is always false. Did you mean `error.Syntax`? Its names are `Syntax` and `TooBig`.
--
--@MainPath():4:15:
--    if err == error.Sytnax:
--              ^~~~~~~~~~~~
--
