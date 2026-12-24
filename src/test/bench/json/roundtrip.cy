use json
use os

-- Parses a JSON array of 5,000 objects, reads two fields of each and writes the array back.
fn make_text() -> str:
    items := []str{}
    for 0..5000 |i|:
        active := if (i % 3 == 0) 'true' else 'false'
        items += '{"id":%{i},"name":"item %{i}","active":%{active},"price":%{i}.5,"tags":["a","b"]}'
    return '[' + items.join(',') + ']'

fn run(text &str) -> str:
    doc := json.parse(text.*) !else panic('The text is not JSON.')
    sum := 0
    for doc.as_array().? |item|:
        if item['active'].as_bool().?:
            sum += item['id'].as_int().?
    return '%{sum} %{json.stringify(doc).len()}'

text := make_text()

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(&text)
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
