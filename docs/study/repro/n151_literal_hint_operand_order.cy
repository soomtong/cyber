-- N-151: swapping the operands of `+` changes the value: the target type reaches only one side.
i := 7
var a float = 7 / 2 + i / 2
var b float = i / 2 + 7 / 2
print(a)   -- 6.5
print(b)   -- 6.0
