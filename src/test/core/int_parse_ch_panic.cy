_ = int.parse('a', .ch)

--cytest: panic
--panic: `.ch` is not a base to parse digits in.
--
--[trace]
--core:802:19 Int.parse:
--        case .ch: panic('`.ch` is not a base to parse digits in.')
--                  ^
--@MainPath():1:5 main:
--_ = int.parse('a', .ch)
--    ^
