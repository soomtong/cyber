-- N-56 remaining hole: write through a slice returned by a call
type E:
    tags []str
fn id(es []E) -> []E:
    return es
xs := []E{E{tags: {'tag long string that is on the heap for sure'}}}
r := &xs[0].tags[0]
id(xs)[0] = E{tags: {'replaced long string that is on the heap'}}
print(r.*)
