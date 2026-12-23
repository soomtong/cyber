-- Python's `for i, x in enumerate(xs):` says the Cyber form.
xs := {1, 2}
for i, x in enumerate(xs):
    print(x)

--cytest: error
--ParseError: Expected `:` or `|x|:`. The index and the value are written `for xs |i, x|:`, not `for i, x in enumerate(xs):`.
--
--@MainPath():3:6:
--for i, x in enumerate(xs):
--     ^
--
