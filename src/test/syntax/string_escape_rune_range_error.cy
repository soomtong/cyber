s := '\u{110000}'

--cytest: error
--CompileError: Invalid escape sequence `\u{110000}`. `\u` takes 1 to 6 hex digits of a rune in braces: `\u{E9}`, `\u{1F600}`. A surrogate or a number above 10FFFF is not a rune.
--
--@MainPath():1:6:
--s := '\u{110000}'
--     ^~~~~~~~~~~~
--