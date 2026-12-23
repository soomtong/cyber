-- `!else |e|` with a value instead of a block says the fix.
fn f() -> !int:
    return error.Bad

x := f() !else |e| 1
print(x)

--cytest: error
--ParseError: Expected `:`. `!else |e|` takes a block, `!else |e|:` with statements below, or a jump such as `!else |e| return ...`. For a fallback value write `!else value`, without `|e|`.
--
--@MainPath():5:20:
--x := f() !else |e| 1
--                   ^
--
