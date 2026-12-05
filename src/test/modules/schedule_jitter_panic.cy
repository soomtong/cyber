use schedule
use time

_ = schedule.spaced(time.millis(10)).jitter(1.5)

--cytest: panic
--panic: Expected a jitter from 0.0 to 1.0, found 1.5.
--
--[trace]
--schedule:97:9 Policy.jitter:
--        panic('Expected a jitter from 0.0 to 1.0, found %{f}.')
--        ^
--@MainPath():4:5 main:
--_ = schedule.spaced(time.millis(10)).jitter(1.5)
--    ^
--