-- Whitespace before the `}` or after the `{` of an interpolation does not reach the next bracket (N-156).
xs := []int{7, 8}
m := Map[str, int]{'a': 3}
a := 1
print('%{a } %{xs[0]}')
print('%{ a } %{ xs[1] } %{xs[0]}')
print('%{a }%{m["a"] }%{xs[1]}')
print("""%{a } %{xs[0]}""")
print('%{ {1, 2}[1] }')
--cytest: pass
--1 7
--1 8 7
--138
--1 7
--2
