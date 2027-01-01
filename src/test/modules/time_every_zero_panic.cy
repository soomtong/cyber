use time
for time.every(time.seconds(0)):
    pass

--cytest: panic
--panic: Expected a duration over 0, found 0s.
--
--[trace]
--time:444:9 every:
--        panic('Expected a duration over 0, found %{d}.')
--        ^
--@MainPath():2:5 main:
--for time.every(time.seconds(0)):
--    ^
