use t 'test'

-- `eq` of texts with line breaks shows the lines that differ. A text of one line keeps the short message.
t.eq('a\nb\nc\n', 'a\nB\nc\n')

--cytest: panic
--panic: Expected and found texts differ:
--@@ -1,3 +1,3 @@
-- a
---b
--+B
-- c
--
--[trace]
--@MainPath():4:1 main:
--t.eq('a\nb\nc\n', 'a\nB\nc\n')
--^
