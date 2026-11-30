k := 0
for (0..10).step_by(k) |i|:
    print(i)

--cytest: panic
--panic: Expected a step of 1 or more, found 0.
--
--[trace]
--core:5248:9 @range_step[int]:
--        panic('Expected a step of 1 or more, found %{k}.')
--        ^
--@MainPath():2:21 main:
--for (0..10).step_by(k) |i|:
--                    ^
