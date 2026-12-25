use test
use meta

-- A struct made by a `type X[T] const:` template. Its field names join a literal and a converted number
-- (`'field' + str(i)`, an `EvalStr` and a `str`), and `X[T]{...}` initializes it.
type Renamed[T Any] const:
    struct_t := type.info(T).!struct
    fields := [struct_t.fields.len()]meta.StructField({name: '', type: void, offset: 0, state_offset: 0})
    for 0..struct_t.fields.len() |i|:
        field := struct_t.fields[i]
        fields[i] = {
            name: 'field' + str(i),
            type: field.type,
            offset: 0,
            state_offset: 0,
        }
    return meta.new_struct(fields, {})

type Foo:
    a int
    b str

v := Renamed[Foo]{field0: 1, field1: 'x'}
test.eq(v.field0, 1)
test.eq(v.field1, 'x')

var w Renamed[Foo] = {field0: 2, field1: 'y'}
test.eq(w.field0 + v.field0, 3)

const Label = str(7) + 'th'
test.eq(Label, '7th')

-- Two `str` values join at compile-time too.
fn twice(s str) -> str:
    return s + s
const Twice = twice('ab')
const Joined = str(1) + str(2)
const Wide = twice('é')
test.eq(Twice, 'abab')
test.eq(Joined, '12')
test.eq(Wide.len(), 4)

--cytest: pass
