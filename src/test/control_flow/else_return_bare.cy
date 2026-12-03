use test

-- A `return` without a value ends an expression in a function that returns nothing.
global seen []int = {}

fn add(o ?int):
    seen.append(o ?else return)

fn add_twice(o ?int):
    seen.append(max(o ?else return, 0))
    seen.append(o ?else return)

add(1)
add(none)
add_twice(2)
add_twice(none)
test.eq(seen, {1, 2, 2})

--cytest: pass
