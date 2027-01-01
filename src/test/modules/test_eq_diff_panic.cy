use t 'test'

-- `eq` of values that take more than one line shows the lines that differ.
type P:
    x    int
    name str

t.eq(P{x: 1, name: 'a'}, P{x: 2, name: 'a'})

--cytest: panic
--panic: Expected and found values differ:
--@@ -1,4 +1,4 @@
-- P{
---  x: 1
--+  x: 2
--   name: 'a'
-- }
--
--[trace]
--@MainPath():8:1 main:
--t.eq(P{x: 1, name: 'a'}, P{x: 2, name: 'a'})
--^
