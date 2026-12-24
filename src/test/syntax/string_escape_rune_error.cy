s := 'a\u{D800}b'

--cytest: error
--CompileError: Invalid escape sequence `\u{D800}`. `\u` takes 1 to 6 hex digits of a rune in braces: `\u{E9}`, `\u{1F600}`. A surrogate or a number above 10FFFF is not a rune.
--
--@MainPath():1:6:
--s := 'a\u{D800}b'
--     ^~~~~~~~~~~~
--