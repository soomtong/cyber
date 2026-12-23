-- Python's `import` says the Cyber form, also inside a function.
fn f():
    import math

--cytest: error
--ParseError: Cyber has no `import`. Write `use name`, or `use name 'file.cy'` for a file.
--
--@MainPath():3:5:
--    import math
--    ^
--
