use test

-- Uses of a `^T` as a `&T` that stay valid (N-216).
type R:
    s str
    n int

type Own:
    r ^R
    k int
    log str

type Out:
    p &&str

fn mk(s str) -> ^R:
    return ^R{s: s.concat('!'), n: 1}

fn set(w &&^R, s str) -> int:
    w.* = mk(s)
    return 1

fn text(o &R, n int) -> str:
    return '%{o.s}%{n}'

fn name(scope o &R) -> scope &str:
    return &o.s

fn both(a &R, b &R) -> str:
    return a.s + b.s

fn emit(out Out, name &str) -> int:
    out.p.* = name.*
    return 0

fn put(o &R, k &&int):
    k.* += o.n

fn (&&Own) step() -> int:
    put(self.r, &&self.k)
    return self.k

-- The borrow ends with the call or with the last use of the variable.
fn ends():
    r := mk('a')
    test.eq('a!3', text(r, 3))
    test.eq('a!a!', both(r, r))
    _ = set(&&r, 'b')
    var o &R = r
    test.eq('b!', o.s)
    s := name(r)
    test.eq('b!', s.*)
    _ = set(&&r, 'c')
    test.eq('c!1', text(r, r.n))
    for 0..2 |i|:
        test.eq(if (i == 0) 'c!0' else 'd!1', text(r, i))
        _ = set(&&r, 'd')
ends()

-- Another variable, and a reference that a call returns.
fn others():
    r := mk('a')
    q := mk('b')
    k := 1
    put(r, &&k)
    test.eq(2, k)
    test.eq('a!1', text(r, set(&&q, 'x')))
    test.eq('t!2', text(mk('t'), 2))
others()

type Doc:
    name str
    buf str

type Book:
    doc ^Doc
    pages []Doc
    title str

type Job:
    out Out
    name &str

fn pass_on(out Out, name &str) -> int:
    return emit(Out{p: out.p}, name)

fn run(job Job) -> int:
    return emit(job.out, job.name)

-- The function can return a borrow of what the reference points to.
fn same(scope r ^R) -> scope &R:
    return r

fn returned():
    r := mk('a')
    o := same(r)
    test.eq('a!', o.s)
    _ = set(&&r, 'b')
    test.eq('b!', same(r).s)
returned()

-- A value that holds an exclusive borrow of something else, or of another field.
fn values():
    d := Doc{name: 'n', buf: ''}
    _ = emit(Out{p: &&d.buf}, &d.name)
    test.eq('n', d.buf)
    b := Book{doc: ^Doc{name: 'm', buf: ''}, pages: {Doc{name: 'p', buf: ''}}, title: 't'}
    _ = emit(Out{p: &&b.doc.buf}, &b.doc.name)
    test.eq('m', b.doc.buf)
    _ = emit(Out{p: &&b.pages[0].buf}, &b.title)
    test.eq('t', b.pages[0].buf)
    _ = emit(Out{p: &&b.pages[0].buf}, &b.pages[0].name)
    test.eq('p', b.pages[0].buf)
    test.eq(0, pass_on(Out{p: &&b.title}, &b.doc.name))
    test.eq('m', b.title)
    r := mk('a')
    s := ''
    _ = emit(Out{p: &&s}, &r.s)
    test.eq('a!', s)
    _ = run(Job{out: Out{p: &&d.buf}, name: &d.name})
values()

--cytest: pass
