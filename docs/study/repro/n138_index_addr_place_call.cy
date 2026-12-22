-- N-138: an in-place call on the place a user `@index_addr` returns always panics on a global.
type Row:
    arr []int = {}
type V:
    rows Array[Row] = {}
fn (scope &V) @index_addr(i int) -> scope &Row:
    return &self.rows[i]
global v V = V{}
v.rows << Row{}
v[0].arr << 4
print(v[0].arr.len())
