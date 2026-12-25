use t 'test'

-- A `Map` is sent to a spawned thread and back: its keys and values are copied into the heap of the other thread.
fn count(words []str) -> Map[str, int]:
    var res Map[str, int] = {}
    for words |w|:
        res[w] = (res.get(w) ?else 0) + 1
    return res

fn total(m Map[str, int]) -> int:
    n := 0
    for m |e|:
        n += e.value
    return n

counts := spawn count({'a', 'b', 'a', 'ünï', 'b', 'a'}).await()
t.eq(3, counts['a'])
t.eq(2, counts['b'])
t.eq(1, counts['ünï'])
t.eq(3, counts.size())

-- An argument: the map goes over and is summed there.
var big Map[str, int] = {}
for 0..500 |i|:
    big['k' + i.fmt()] = i
-- Removed keys leave tombstones, which are sent as they are.
for 0..100 |i|:
    big.remove('k' + i.fmt())
t.eq(400, big.size())
-- A `Map` is `NoCopy`, so it moves into the call.
fn copy(m Map[str, int]) -> Map[str, int]:
    return m
back := spawn copy(move big).await()
t.eq(124750 - 4950, spawn total(move back).await())

-- Lookups in the received copy find keys placed after a tombstone.
var again Map[str, int] = {}
for 0..500 |i|:
    again['k' + i.fmt()] = i
for 0..100 |i|:
    again.remove('k' + i.fmt())
back = spawn copy(move again).await()
for 100..500 |i|:
    t.eq(i, back['k' + i.fmt()])
t.eq(false, back.contains('k5'))
back['new'] = 1
t.eq(401, back.size())

-- An empty map.
t.eq(0, spawn copy({}).await().size())

-- A record that holds a map, as `http.Response` does, comes back from `await`, which moves it out.
type Page:
    status  int
    headers Map[str, str]

fn fetch(status int) -> !Page:
    if status == 0:
        return error.InvalidArgument
    return Page{status: status, headers: {'content-type': 'text/plain'}}

f := spawn fetch(200)
page := f.await()!
t.eq(200, page.status)
t.eq('text/plain', page.headers['content-type'])
t.eq(error.InvalidArgument, spawn fetch(0).await().unwrap_error())

--cytest: pass
