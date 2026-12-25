type Box:
    v int

var b ?Box = Box{v: 1}
b?.v = 2

--cytest: error
--ParseError: Cannot assign through `?.`: there is no place to assign when the option is `none`. Unwrap it with `.?` (`opt.?.x = 1`), which panics on `none`.
--
--@MainPath():5:1:
--b?.v = 2
--^
--
