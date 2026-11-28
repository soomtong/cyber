type Side enum:
    case heads
    with Display

--cytest: error
--ParseError: A `with` line comes before the cases of an enum.
--
--@MainPath():3:5:
--    with Display
--    ^
--