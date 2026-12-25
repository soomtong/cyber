use t 'test'
use url

-- Parts, and `text()` gives the same text back.
u := url.parse('https://user:pw@Example.com:8080/docs/a%20b?q=cyber+lang&page=2#top')!
t.eq('https', u.scheme)
t.eq('user', u.user.?)
t.eq('pw', u.password.?)
t.eq('Example.com', u.host.?)
t.eq(8080, u.port.?)
t.eq('/docs/a%20b', u.path)
t.eq('q=cyber+lang&page=2', u.query.?)
t.eq('top', u.fragment.?)
for {'https://user:pw@Example.com:8080/docs/a%20b?q=cyber+lang&page=2#top', 'http://h/?', 'http://h#', 'file:///etc/hosts',
        'mailto:ada@example.com', 'urn:isbn:0451450523', '/a/b?c', '../x', '#f', '', 'http://[::1]:80/x',
        'http://[fe80::1]/', 'http://h:/p', 'a/b:c'} |text|:
    t.eq(text.replace('http://h:/p', 'http://h/p'), url.parse(text)!.text())
t.eq('https', url.parse('HTTPS://x')!.scheme)
t.eq('', url.parse('file:///etc/hosts')!.host.?)
t.eq(true, url.parse('mailto:a@b')!.host == none)
t.eq('a@b', url.parse('mailto:a@b')!.path)
t.eq('::1', url.parse('http://[::1]:80/x')!.host.?)
t.eq(true, url.parse('http://h:/p')!.port == none)
t.eq('', url.parse('http://h')!.path)
t.eq('x@y', url.parse('http://x@y@h/')!.user.?)

-- Errors.
t.eq(error.InvalidCharacter, url.parse('http://a b/').unwrap_error())
t.eq(error.InvalidCharacter, url.parse('http://h/\n').unwrap_error())
t.eq(error.InvalidCharacter, url.parse('http://a<b/').unwrap_error())
t.eq(error.InvalidCharacter, url.parse('http://[::1/').unwrap_error())
t.eq(error.InvalidCharacter, url.parse('http://[::1]x/').unwrap_error())
-- Brackets hold an IPv6 address only.
t.eq(error.InvalidCharacter, url.parse('http://[zz]/').unwrap_error())
t.eq(error.InvalidScheme, url.parse(':x').unwrap_error())
t.eq(error.InvalidScheme, url.parse('1a:b').unwrap_error())
t.eq(error.InvalidPort, url.parse('http://h:x/').unwrap_error())
t.eq(error.InvalidPort, url.parse('http://h:65536/').unwrap_error())
t.eq(error.InvalidPort, url.parse('http://h:+1/').unwrap_error())
t.eq(65535, url.parse('http://h:65535/')!.port.?)

-- A struct literal makes a URL; a path without `/` after a host gets one.
t.eq('https://example.com/search?q=x', str(url.Url{scheme: 'https', host: 'example.com', path: '/search', query: 'q=x'}))
t.eq('http://h/p', url.Url{scheme: 'http', host: 'h', path: 'p'}.text())

t.eq(443, url.parse('https://h')!.port_or_default().?)
t.eq(80, url.parse('ws://h')!.port_or_default().?)
t.eq(8443, url.parse('https://h:8443')!.port_or_default().?)
t.eq(true, url.parse('gopher://h')!.port_or_default() == none)

-- join: the examples of RFC 3986, section 5.4.
base := url.parse('http://a/b/c/d;p?q')!
for []([2]str){
    {'g:h', 'g:h'},
    {'g', 'http://a/b/c/g'},
    {'./g', 'http://a/b/c/g'},
    {'g/', 'http://a/b/c/g/'},
    {'/g', 'http://a/g'},
    {'//g', 'http://g'},
    {'?y', 'http://a/b/c/d;p?y'},
    {'g?y', 'http://a/b/c/g?y'},
    {'#s', 'http://a/b/c/d;p?q#s'},
    {'g#s', 'http://a/b/c/g#s'},
    {'g?y#s', 'http://a/b/c/g?y#s'},
    {';x', 'http://a/b/c/;x'},
    {'g;x', 'http://a/b/c/g;x'},
    {'g;x?y#s', 'http://a/b/c/g;x?y#s'},
    {'', 'http://a/b/c/d;p?q'},
    {'.', 'http://a/b/c/'},
    {'./', 'http://a/b/c/'},
    {'..', 'http://a/b/'},
    {'../', 'http://a/b/'},
    {'../g', 'http://a/b/g'},
    {'../..', 'http://a/'},
    {'../../', 'http://a/'},
    {'../../g', 'http://a/g'},
    {'../../../g', 'http://a/g'},
    {'../../../../g', 'http://a/g'},
    {'/./g', 'http://a/g'},
    {'/../g', 'http://a/g'},
    {'g.', 'http://a/b/c/g.'},
    {'.g', 'http://a/b/c/.g'},
    {'g..', 'http://a/b/c/g..'},
    {'..g', 'http://a/b/c/..g'},
    {'./../g', 'http://a/b/g'},
    {'./g/.', 'http://a/b/c/g/'},
    {'g/./h', 'http://a/b/c/g/h'},
    {'g/../h', 'http://a/b/c/h'},
    {'g;x=1/./y', 'http://a/b/c/g;x=1/y'},
    {'g;x=1/../y', 'http://a/b/c/y'},
    {'g?y/./x', 'http://a/b/c/g?y/./x'},
    {'g?y/../x', 'http://a/b/c/g?y/../x'},
    {'g#s/./x', 'http://a/b/c/g#s/./x'},
    {'g#s/../x', 'http://a/b/c/g#s/../x'},
} |row|:
    t.eq(row[1], base.join(row[0])!.text())
t.eq('g:h', base.join('g:h')!.text())
t.eq('http:g', base.join('http:g')!.text())
t.eq('https://example.com/', url.parse('https://example.com')!.join('/')!.text())
t.eq('https://example.com/a', url.parse('https://example.com')!.join('a')!.text())

-- Queries.
q := url.parse('http://h/?q=a+b&tag=x&tag=y%26z&empty=&flag&&n=%C3%A9')!.params()!
t.eq('a b', q.get('q').?)
t.eq({'x', 'y&z'}, q.get_all('tag'))
t.eq('', q.get('empty').?)
t.eq('', q.get('flag').?)
t.eq('é', q.get('n').?)
t.eq(true, q.get('none') == none)
t.eq(true, q.has('flag'))
t.eq(6, q.params.len())
q.set('tag', 'only')
t.eq({'only'}, q.get_all('tag'))
q.remove('flag')
q.add('new', 'a b&c=d/é')
t.eq('q=a+b&tag=only&empty=&n=%C3%A9&new=a+b%26c%3Dd%2F%C3%A9', q.text())
q.set('z', '1')
t.eq('1', q.get('z').?)
t.eq(q.text(), url.parse_query(q.text())!.text())
t.eq(0, url.parse('http://h/')!.params()!.params.len())
var built url.Query = {}
built.add('k', '~-._')
t.eq('k=~-._', str(built))
t.eq(error.InvalidEscape, url.parse_query('a=%zz').unwrap_error())
t.eq(error.InvalidEscape, url.parse_query('a=%4').unwrap_error())
t.eq(error.InvalidEscape, url.parse_query('a=%ff').unwrap_error())

-- Components.
t.eq('a%20b%2Fc%3F%C3%A9', url.encode_component('a b/c?é'))
t.eq('AZaz09-._~', url.encode_component('AZaz09-._~'))
t.eq('a b/c?é', url.decode_component('a%20b%2Fc%3F%C3%A9')!)
t.eq('a+b', url.decode_component('a+b')!)
t.eq('', url.encode_component(''))
t.eq(error.InvalidEscape, url.decode_component('%').unwrap_error())
t.eq(error.InvalidEscape, url.decode_component('%c3').unwrap_error())

-- A host without brackets has no `:`, and brackets hold an IPv6 address.
t.eq(error.InvalidCharacter, url.parse('http://h:80:90/').unwrap_error())
t.eq(error.InvalidCharacter, url.parse('http://::1/').unwrap_error())
t.eq(error.InvalidCharacter, url.parse('http://[]/').unwrap_error())
t.eq(error.InvalidCharacter, url.parse('http://[v1.x]/').unwrap_error())

-- text() keeps a path that starts with `//`, or whose first segment has a `:`, from being read back as more.
evil := url.parse('/a/b')!.join('..//evil.com/x')!
t.eq('/.//evil.com/x', evil.text())
t.eq(true, url.parse(evil.text())!.host == none)
t.eq('./a:b', url.Url{path: 'a:b'}.text())
t.eq('', url.parse(url.Url{path: 'a:b'}.text())!.scheme)

-- A relative base gives a relative path.
t.eq('c', url.parse('a/b')!.join('../c')!.text())
t.eq('c', url.parse('a/b')!.join('../../c')!.text())

--cytest: pass
