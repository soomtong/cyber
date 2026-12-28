xs := []str{'a%{1}'}
ys := []str{}
ys.@lit_push_span(xs.span())

--cytest: error
--CompileError: Cannot access the private symbol `@lit_push_span` in `[]str`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():3:4:
--ys.@lit_push_span(xs.span())
--   ^~~~~~~~~~~~~~
--
