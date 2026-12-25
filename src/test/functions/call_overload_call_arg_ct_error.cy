-- Each `#for` iteration checks the call again, with the type of that field: the order of the fields does not decide.
use meta

fn h(x ?int) -> str:
    return 'option'
fn h(x !int) -> str:
    return 'result'

type Foo:
    a ?int
    b int

fn f(foo Foo):
    #st := type.info(Foo).!struct
    #for 0..st.fields.len() |i|:
        #field := st.fields[i]
        print(h(meta.access(foo, #{field.name})))

f(Foo{a: 1, b: 2})

--cytest: error
--CompileError: The call is ambiguous: both `fn h(?int) -> str` and `fn h(!int) -> str` match, and neither is more specific. Write `h(?int(meta.access(foo, #{field.name})))` or `h(as[!int] meta.access(foo, #{field.name}))`.
--
--@MainPath():17:15:
--        print(h(meta.access(foo, #{field.name})))
--              ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
