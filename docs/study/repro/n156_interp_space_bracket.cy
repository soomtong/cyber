-- N-156 (fixed after 0.5.14): a space before the `}` of an interpolation breaks an index in the next one.
xs := []int{7, 8}
a := 1
print('%{a} %{xs[0]}')    -- 1 7
print('%{a } %{xs[0]}')   -- 1 7 (was a ParseError: Expected right brace.)
