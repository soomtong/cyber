-- N-82: a `void` global panics the compiler: 'integer does not fit in destination type' (`bc_emit.finishAll`).
global Count int = 0
global GV void = tick()
fn tick() -> void:
    Count += 1
print(Count)
