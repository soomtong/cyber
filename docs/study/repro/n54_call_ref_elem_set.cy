-- N-54: `getRef()[0] = ...`에서 panic해야 한다. 호출이 돌려준 참조로 원소를 통째로 대입하면 검사하지 않는다
type E:
    tags []str
global p ^[]E = ^[]E{E{tags: {'a%{1}'.repeat(30)}}}
fn getRef() -> ^[]E:
    return p
fn tk(s &str):
    getRef()[0] = E{tags: {}}
    print(s.*)
tk(&p[0].tags[0])
