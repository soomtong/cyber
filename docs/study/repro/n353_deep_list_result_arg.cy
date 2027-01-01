-- HOLE (pre-existing; the kept-local form is a compile error, the straight-arg form is neither refused nor marked):
-- the result is in a list two list levels below the list that the call lends. Only the top list is marked.
type It:
    v str
type E:
    items []It
type M:
    es []E
type H:
    ms []M
global ge []M = {}
fn (scope &H) g() -> scope &It:
    return &self.ms[0].es[0].items[0]
fn show(r &It):
    ge[0].es[0].items = {}
    print(r.v)
fn main():
    ms := []M{M{es: {E{items: {It{v: 'abc' + str(5)}, It{v: 'x'}}}}}}
    ge = ms
    t := H{ms: ms}
    show(t.g())
