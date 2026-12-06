use t 'test'
use net

-- `spawn f(..)` picks the overload of `f` with as many parameters as there are arguments.
fn add(a int) -> int:
    return a

fn add(a int, b int) -> int:
    return a + b

fn add(a int, b int, c str) -> int:
    return a + b + c.len()

t.eq(5, spawn add(5).await())
t.eq(3, spawn add(1, 2).await())
t.eq(6, spawn add(1, 2, 'abc').await())

-- A path to an overloaded function of a module.
t.eq(80, spawn net.split_host_port('example.com:80').await()!.port)
t.eq(43, spawn net.split_host_port('example.com', 43).await()!.port)

-- A `spawn` of an overload among the arguments of another.
t.eq(13, spawn add(spawn add(4, 5).await(), 4).await())

-- A generic function picks again for each of its instances.
fn twice(%T type, a int) -> int:
    return spawn add(a, a).await() + type.size(T) - type.size(T)

t.eq(4, twice(int, 2))
t.eq(6, twice(byte, 3))

-- `fiber` picks the same way.
global got int = 0

fn note(a int):
    got += a

fn note(a int, b int):
    got += a * b

a := fiber note(2, 5)
b := fiber note(1)
_ = a.resume()
_ = b.resume()
t.eq(11, got)

--cytest: pass
