-- N-111 (fixed 2026-12-20): a `generator fn` that takes a `Func` parameter freed the function object twice. Debug
-- printed `2`, `done`, then 'double free: ... freed: (Func) ... @freeObject(obj, 24)'. A lambda passed directly
-- (`g(|x| x + 1)`) was 'Segmentation fault at address 0x0'. The generator retained only `^T` params, though it
-- releases every lent (object-like) param when done. Now it prints `2`, `done`.
type F = Func[fn(int) -> int]
var inc F = |x| x + 1
generator fn g(f F) -> int:
    yield f(1)
it := g(inc)
for it |v|:
    print(v)
print('done')
