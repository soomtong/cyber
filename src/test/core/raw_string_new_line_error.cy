var fruit = 'app
le'

--cytest: error
--TokenError: A string in single quotes must end on its line. Write `\n` for a line break, or use a multi-line string: `'''...'''`.
--
--@MainPath():1:17:
--var fruit = 'app
--                ^
--