a := Object(^123)
print(a.downcast(^float).*)

--cytest: panic
--panic: Expected `^float` (type id 13) for the downcast, found type id 6.
--
--[trace]
--@MainPath():2:7 main:
--print(a.downcast(^float).*)
--      ^
--