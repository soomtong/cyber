fn eat(s str) -> int:
    return s.len()
fn call(f fn(sink str) -> int) -> int:
    return f('a' + 'b')
_ = call(eat)

--cytest: error
--CompileError: Expected argument `fn(sink str) -> int`, found `fn(str) -> int`, when calling `fn call(fn(sink str) -> int) -> int`.
--
--@MainPath():5:10:
--_ = call(eat)
--         ^~~
--
