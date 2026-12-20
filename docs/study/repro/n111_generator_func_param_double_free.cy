-- N-111 (open): a `generator fn` that takes a `Func` parameter frees the function object twice. Debug prints `2`,
-- `done`, then 'double free: ... freed: (Func) ... @freeObject(obj, 24)'. A lambda passed directly (`g(|x| x + 1)`)
-- is 'Segmentation fault at address 0x0'. Seen before the N-109 · N-110 fix too (a7f00158).
type F = Func[fn(int) -> int]
var inc F = |x| x + 1
generator fn g(f F) -> int:
    yield f(1)
it := g(inc)
for it |v|:
    print(v)
print('done')
