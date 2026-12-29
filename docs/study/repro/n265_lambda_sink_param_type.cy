-- N-265 (fixed): a lambda drops `sink` from the type of its parameters, so it does not fit a function type with `sink`:
-- 'Expected type `fn(sink ?int) -> int`, found `fn(?int) -> int`.' A function declaration keeps it.
var h fn(sink ?int) -> int = fn(sink x ?int) => 1
print(h(1))
