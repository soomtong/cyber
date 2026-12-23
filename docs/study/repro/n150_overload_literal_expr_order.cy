-- N-150: the declaration order of two overloads picks the function and the value of `7 / 2`.
fn g(x float) -> str: return 'float %{x}'
fn g(x int) -> str: return 'int %{x}'
fn h(x int) -> str: return 'int %{x}'
fn h(x float) -> str: return 'float %{x}'
print(g(7 / 2))   -- float 3.5
print(h(7 / 2))   -- int 3
