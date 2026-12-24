s := 'ab'
print("ends: %{s.ends_with(\"b\")}")

--cytest: error
--TokenError: A backslash cannot be used inside `%{...}`, which is code and not part of the string. Write a string there with the other quote: `"%{f('b')}"`.
--
--@MainPath():2:28:
--print("ends: %{s.ends_with(\"b\")}")
--                           ^
--
