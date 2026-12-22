-- N-133: a right side that replaces the `^T` global sends the value of a Map write or `<<` to the old object.
type N:
    m  Map[str, int] = {}
    xs []int = {}

fn mk() -> ^N:
    return ^N{}

global R ^N = mk()

fn swap(v int) -> int:
    R = mk()
    return v

R.m['a'] = swap(5)
print(R.m.contains('a'))    -- 0.5.13: false (value went to the old object), after the fix: true
R.xs << swap(1)
print(R.xs.len())           -- 0.5.13: 0, after the fix: 1
