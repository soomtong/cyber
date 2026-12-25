r := 0..10
for r.step_by(-1) |i|:
    print(i)

--cytest: panic
--panic: Expected a step of 1 or more, found -1.
--
--[trace]
--core:6629:9 @range_step[int]:
--        panic('Expected a step of 1 or more, found %{k}.')
--        ^
--core:6607:53 Range.step_by:
--    return {start: self.start, end: self.end, step: @range_step(k)}
--                                                    ^
--@MainPath():2:5 main:
--for r.step_by(-1) |i|:
--    ^
