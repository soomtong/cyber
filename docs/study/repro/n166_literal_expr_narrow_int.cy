-- N-166 (fixed after 0.5.14, now a compile error): a literal expression beside a narrow integer wrapped on one side only.
var b byte = 5
x := b + 100 * 3
y := 100 * 3 + b
print(int(x))   -- 49
print(int(y))   -- 305
