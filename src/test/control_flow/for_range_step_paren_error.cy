n := 10
for 0..n.step_by(2) |i|:
    print(i)

--cytest: error
--ParseError: Write `(a..b).step_by(k)`: the range goes in parentheses.
--
--@MainPath():2:8:
--for 0..n.step_by(2) |i|:
--       ^
--
