-- The hint shows the default in parentheses: `m.get('a') ?else 0 + 1` would add to the default (N-155).
m := Map[str, int]{}
print(m.get('a') + 1)
--cytest: error
--CompileError: Can not find the symbol `+` for `?int`. Unwrap it with `.?` first, or give a default in parentheses: `(x ?else y)`.
--
--@MainPath():3:7:
--print(m.get('a') + 1)
--      ^~~~~~~~~~~~~~
--
