-- N-166: a literal expression beside a narrow integer wraps on one side only.
var b byte = 5
x := b + 100 * 3
y := 100 * 3 + b
print(int(x))   -- 49
print(int(y))   -- 305
