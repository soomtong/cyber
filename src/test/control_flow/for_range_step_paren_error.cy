n := 10
for 0..n.step_by(2) |i|:
    print(i)

--cytest: error
--ParseError: The range goes in parentheses: write `(a..b).step_by(k)`.
--
--@MainPath():2:8:
--for 0..n.step_by(2) |i|:
--       ^
--
