type FsError error:

x := 1

--cytest: error
--ParseError: An error set needs at least one name: `case Name` on an indented line.
--
--@MainPath():1:20:
--type FsError error:
--                   ^
--
