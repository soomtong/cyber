use test
use meta

type Point:
    x    int
    y    float
    name str

-- `type.info` of a struct at the top level of a file, before anything else used the struct. Its fields were not
-- resolved yet, and reading them ended the compiler with a segfault.
#info := type.info(Point).!struct
#n := info.fields.len()
#meta.log(n)

fn field_names() -> []str:
    names := []str{}
    #struct_info := type.info(Point).!struct
    #for 0..struct_info.fields.len() |i|:
        #field := struct_info.fields[i]
        names += #{field.name}
    return names

test.eq(field_names(), {'x', 'y', 'name'})

--cytest: pass
