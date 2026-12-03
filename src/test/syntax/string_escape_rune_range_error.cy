s := '\u{110000}'

--cytest: error
--CompileError: Invalid escape sequence `\u{110000}`. `\u` takes 1 to 6 hex digits of a rune in braces: `\u{E9}`, `\u{1F600}`. A surrogate and a number beyond 10FFFF are no runes.
--
--@MainPath():1:6:
--s := '\u{110000}'
--     ^~~~~~~~~~~~
--