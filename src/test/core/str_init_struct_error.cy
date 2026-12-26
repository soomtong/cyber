type Point struct:
    x int
    y int

s := str(Point{x: 1, y: 2})

--cytest: error
--CompileError: Cannot convert `Point` to `str`. Interpolate it in a string for the text that `print` shows, or declare the type `with Display` and give it a `text()` method.
--
--core:5483:13:
--            meta.error('Cannot convert `' + type.name(T) + '` to `str`. Interpolate it in a string for the text that `print` shows, or declare the type `with Display` and give it a `text()` method.')
--            ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `str.@init[Point]` here:
--@MainPath():5:6:
--s := str(Point{x: 1, y: 2})
--     ^~~~~~~~~~~~~~~~~~~~~~
--
