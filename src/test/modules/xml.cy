use math
use t 'test'
use xml

-- A tree, text, attributes, paths.
src := '''<?xml version="1.0" encoding="UTF-8"?>
<!-- a feed -->
<feed xmlns="urn:feed" xmlns:m="urn:media">
  <entry id="1" kind="post"><title>Hello &amp; &lt;bye&gt;</title><m:thumb url="a.png"/></entry>
  <entry id="2"><title><![CDATA[x < y]]> and &#65;&#x42;</title></entry>
  <group><entry id="3"><title>deep</title></entry></group>
</feed>'''
doc := xml.parse(src)!
t.eq('feed', doc.name)
t.eq('urn:feed', doc.ns)
t.eq(3, doc.elements().len())
entries := doc.find_all('entry')
t.eq(2, entries.len())
t.eq('Hello & <bye>', entries[0].find('title').?.text())
t.eq('x < y and AB', entries[1].find('title').?.text())
t.eq('post', entries[0].attr('kind').?)
t.eq(true, entries[1].attr('kind') == none)
t.eq(3, doc.find_all('.//entry').len())
t.eq(3, doc.find_all('//entry').len())
t.eq('deep', doc.find('group/entry/title').?.text())
t.eq('3', doc.find('*/entry').?.attr('id').?)
t.eq('2', doc.find("entry[@id='2']").?.attr('id').?)
t.eq('2', doc.find('entry[2]').?.attr('id').?)
t.eq(1, doc.find_all('entry[@kind]').len())
t.eq(true, doc.find('entry[3]') == none)
t.eq(true, doc.find('nothing') == none)
thumb := doc.find('.//m:thumb').?
t.eq('urn:media', thumb.ns)
t.eq('thumb', thumb.local())
t.eq('m', thumb.prefix())
t.eq('a.png', doc.find('.//{urn:media}thumb').?.attr('url').?)
t.eq(3, doc.find_all('.//{urn:feed}title').len())
t.eq('Hello & <bye>x < y and ABdeep', doc.all_text())
t.eq(1, doc.find_all('.').len())

-- Whitespace and comments are left out unless asked for.
kept := xml.parse('<a> <!--c--> <b/> </a>', {whitespace: true, comments: true})!
t.eq(5, kept.children.len())
t.eq(1, xml.parse('<a> <!--c--> <b/> </a>')!.children.len())
-- Line ends become `\n`, and whitespace in attribute values becomes spaces.
nl := xml.parse('<a v="x\ty\r\nz">1\r\n2\r3</a>')!
t.eq('x y z', nl.attr('v').?)
t.eq('1\n2\n3', nl.text())

-- The reader gives events, and an empty element gives a start and an end.
r := xml.reader('<log><e level="warn">disk</e><e/></log>')
kinds := []str{}
while r.next()! |ev|:
    switch ev:
        case .start |el|: kinds += 'start:' + el.name
        case .end |name|: kinds += 'end:' + name
        case .text |s|: kinds += 'text:' + s
        case .comment: kinds += 'comment'
t.eq({'start:log', 'start:e', 'text:disk', 'end:e', 'start:e', 'end:e', 'end:log'}, kinds)

-- A DOCTYPE without declarations, as in a property list, is skipped.
plist := '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Name</key><string>demo</string></dict></plist>'''
t.eq('demo', xml.parse(plist)!.find('dict/string').?.text())

-- Refused: declarations in a DTD (entity bombs, external entities), and entities other than the five.
bomb := '<?xml version="1.0"?><!DOCTYPE lolz [<!ENTITY lol "lol"><!ENTITY lol2 "&lol;&lol;">]><lolz>&lol2;</lolz>'
t.eq(error.Dtd, xml.parse(bomb).unwrap_error())
xxe := '<!DOCTYPE foo [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><foo>&xxe;</foo>'
t.eq(error.Dtd, xml.parse(xxe).unwrap_error())
t.eq(error.Syntax, xml.parse('<a>&nbsp;</a>').unwrap_error())
t.eq(error.Syntax, xml.parse('<a>&#0;</a>').unwrap_error())
t.eq(error.Syntax, xml.parse('<a>&#xD800;</a>').unwrap_error())
t.eq(error.Syntax, xml.parse('<a>& b</a>').unwrap_error())

-- Encodings.
t.eq(error.Encoding, xml.parse('<?xml version="1.0" encoding="ISO-8859-1"?><a>é</a>').unwrap_error())
-- An old feed that declares a single-byte encoding but holds only ASCII reads as it is.
t.eq('x', xml.parse('<?xml version="1.0" encoding="ISO-8859-1"?><a>x</a>')!.text())
t.eq(error.Encoding, xml.parse('<?xml version="1.0" encoding="Shift_JIS"?><a>x</a>').unwrap_error())
t.eq(error.Encoding, xml.parse('\xff\xfe<\x00a\x00/\x00>\x00').unwrap_error())
t.eq(error.Unicode, xml.parse('<a>\xc3</a>').unwrap_error())
t.eq('é', xml.parse('\xef\xbb\xbf<a>é</a>')!.text())

-- Documents that are not well-formed, with where they fail.
var diag xml.Diag = {}
t.eq(error.Syntax, xml.parse('<a>\n  <b></a>', {}, &&diag).unwrap_error())
t.eq(2, diag.line)
t.eq("Expected `</b>`, found `</a>`.", diag.msg)
bad := {
    '', '   ', 'text', '<a>', '<a></b>', '<a/><b/>', '<a/>tail', 'lead<a/>', '<a x="1" x="2"/>', '<a x=1/>',
    '<a x="<"/>', '<a>]]></a>', '<a><!-- x -- y --></a>', '<a>\x01</a>', '<p:a/>', '<a p:x="1"/>', '<a b:c:d="1"/>',
    '<a><?xml version="1.0"?></a>', '<a><!DOCTYPE a></a>', '</a>', '<a><![CDATA[x</a>', '<1a/>', '<a x="1"y="2"/>',
    '<a xmlns:p=""/>', '<a xmlns:xmlns="urn:x"/>', '<a xmlns:p="http://www.w3.org/XML/1998/namespace"/>',
    '<a xmlns:p="urn:x" xmlns:q="urn:x" p:k="1" q:k="2"/>', '<?xml version="2.0"?><a/>', '<?xml version=1.0?><a/>',
    '<?xml encoding="UTF-8" version="1.0"?><a/>', '<!DOCTYPE><a/>', '<!DOCTYPEa><a/>', '<?a+b?><a/>',
    '<a>\xef\xbf\xbe</a>',
}
for bad |s|:
    res := xml.parse(s)
    t.eq(true, res.unwrap_error() == error.Syntax)
-- The depth limit.
deep := '<a>'.repeat(300) + '</a>'.repeat(300)
t.eq(error.Syntax, xml.parse(deep).unwrap_error())
t.eq(299, xml.parse(deep, {max_depth: 300})!.find_all('.//a').len())
-- A reader that failed keeps failing.
rb := xml.reader('<a><b></a>')
_ = rb.next()!
_ = rb.next()!
t.eq(error.Syntax, rb.next().unwrap_error())
t.eq(error.Syntax, rb.next().unwrap_error())

-- Whitespace texts stay in an element that holds other text.
mixed_doc := xml.parse('<p>Hello <b>big</b> <i>world</i></p>')!
t.eq('Hello big world', mixed_doc.all_text())
t.eq('x', xml.parse('<a> <![CDATA[x]]> </a>')!.text().trim())
t.eq(3, xml.parse('<a> <![CDATA[x]]> </a>')!.text().len())
-- Texts next to each other are one node, with comments and processing instructions between them left out.
t.eq(1, xml.parse('<a>x<![CDATA[y]]>z<!--c-->w<?pi ok?>v</a>')!.children.len())
-- `&#13;` stays a carriage return, and a long character reference reads.
t.eq('x\ry', xml.parse('<a>x&#13;y</a>')!.text())
t.eq('A', xml.parse('<a>&#x0000000000000000041;</a>')!.text())
t.eq(error.Syntax, xml.parse('<a>&#99999999999999999999999;</a>').unwrap_error())
-- Many siblings, attributes and namespace declarations stay fast.
many := '<r>' + '<i a="1">t</i>'.repeat(3000) + '</r>'
t.eq(3000, xml.parse(many)!.elements().len())
var attrs_src []byte = {}
attrs_src.append('<r'.span())
for 0..1000 |k|:
    attrs_src.append(' a%{k}="%{k}"'.span())
attrs_src.append('/>'.span())
t.eq('999', xml.parse(str(attrs_src))!.attr('a999').?)
t.eq(error.Syntax, xml.parse('<r k0="" k1="" k2="" k3="" k4="" k5="" k6="" k7="" k8="" k9="" k3=""/>').unwrap_error())
-- Paths: document order, `{uri}*`, quotes and spaces in predicates, and positions.
order := xml.parse('<r><a><item id="1"/></a><item id="2"/><item id="3"><item id="4"/></item></r>')!
ids := []str{}
for order.find_all('.//item') |e|:
    ids += e.attr('id').?
t.eq({'1', '2', '3', '4'}, ids)
t.eq('1', order.find('.//item').?.attr('id').?)
t.eq(2, doc.find_all('{urn:feed}*').len() - 1)
t.eq(1, xml.parse('<r><a k="]"/><a k="/"/></r>')!.find_all("a[@k = ']']").len())
t.eq(1, xml.parse('<r><a k="]"/><a k="/"/></r>')!.find_all("a[@k='/']").len())
t.eq(1, order.find_all('.[1]').len())
t.eq(0, order.find_all('.[2]').len())

-- Writing: escapes, empty elements, indentation only where there is no text, and a round trip.
var out xml.Element = xml.element('root')
out.set_attr('note', 'a "b" & <c>\n')
out.set_attr('note', 'a "b" & <c>\tend\n')
out.add(xml.element('title', '1 < 2 & 3 > 2'))
out.add(xml.element('empty'))
var mixed xml.Element = xml.element('p')
mixed.add_text('Hello ')
mixed.add(xml.element('b', 'world'))
out.add(mixed)
text := xml.encode(out)!
t.eq('<root note="a &quot;b&quot; &amp; &lt;c>&#9;end&#10;"><title>1 &lt; 2 &amp; 3 &gt; 2</title><empty/><p>Hello <b>world</b></p></root>', text)
back := xml.parse(text)!
t.eq('a "b" & <c>\tend\n', back.attr('note').?)
t.eq('1 < 2 & 3 > 2', back.find('title').?.text())
t.eq('Hello world', back.find('p').?.all_text())
pretty := xml.encode(out, {indent: '  ', declaration: true})!
t.eq(true, pretty.starts_with('<?xml version="1.0" encoding="UTF-8"?>\n<root'))
t.eq(true, pretty.contains('\n  <title>1 &lt; 2'))
t.eq(true, pretty.contains('<p>Hello <b>world</b></p>'))
t.eq(xml.encode(xml.parse(pretty)!)!, text)

-- A carriage return reads back, and indentation stays out of elements inside text.
t.eq('x\ry', xml.parse(xml.encode(xml.element('a', 'x\ry'))!)!.text())
var p2 xml.Element = xml.element('p')
p2.add_text('t')
var b2 xml.Element = xml.element('b')
b2.add(xml.element('i', 'x'))
p2.add(b2)
var wrap xml.Element = xml.element('doc')
wrap.add(p2)
t.eq('<doc>\n  <p>t<b><i>x</i></b></p>\n</doc>', xml.encode(wrap, {indent: '  '})!)

-- Names, comments and characters that XML cannot hold.
t.eq(error.Invalid, xml.encode(xml.element('1bad')).unwrap_error())
t.eq(error.Invalid, xml.encode(xml.element('a b')).unwrap_error())
t.eq(error.Invalid, xml.encode(xml.element('a', 'x\x01')).unwrap_error())
t.eq(error.Invalid, xml.encode(xml.element('a', 'x\xef\xbf\xbf')).unwrap_error())
t.eq(error.Invalid, xml.encode(xml.element('a:b:c')).unwrap_error())
t.eq(error.Invalid, xml.encode(xml.element(':a')).unwrap_error())
t.eq(error.Invalid, xml.encode(xml.element('a\xff')).unwrap_error())
var ns_empty xml.Element = xml.element('a')
ns_empty.set_attr('xmlns:p', '')
t.eq(error.Invalid, xml.encode(ns_empty).unwrap_error())
var c xml.Element = xml.element('a')
c.children += xml.Node.comment('x -- y')
t.eq(error.Invalid, xml.encode(c).unwrap_error())

-- Decoding into structs: attributes and child elements by name, `_text`, lists of repeated elements, defaults,
-- optionals, enums, `-` for `_`, prefixes left out, and `Element` for a part kept as a tree.
type Price:
    currency str = 'USD'
    _text    float

type Kind enum:
    case paper
    case ebook

type Book:
    id        int
    title     str
    author    []str
    price     Price
    last_name ?str
    year      ?i16
    kind      Kind = .paper
    in_stock  bool = true

type Catalog:
    name str
    book []Book
    note ?xml.Element

catalog := xml.decode(Catalog, '''<catalog name="shop" xmlns:x="urn:x">
  <book id="1"><title>Go</title><author>A</author><author> B </author><price currency="EUR"> 3.5 </price>
    <last-name>X</last-name><in-stock>0</in-stock></book>
  <x:book id=" 2 " kind="ebook"><x:title>Zig</x:title><price>4</price><year>2020</year><other>left out</other></x:book>
  <note><b>kept</b></note>
</catalog>''')!
t.eq('shop', catalog.name)
t.eq(2, catalog.book.len())
bk1, bk2 := catalog.book[0], catalog.book[1]
t.eq(1, bk1.id)
t.eq('Go', bk1.title)
t.eq(2, bk1.author.len())
t.eq(' B ', bk1.author[1])
t.eq('EUR', bk1.price.currency)
t.eq(3.5, bk1.price._text)
t.eq('X', bk1.last_name.?)
t.assert(bk1.year == none)
t.eq(false, bk1.in_stock)
t.eq(2, bk2.id)
t.eq('Zig', bk2.title)
t.eq(0, bk2.author.len())
t.eq('USD', bk2.price.currency)
t.eq(2020, bk2.year.?)
t.eq(Kind.ebook, bk2.kind)
t.eq(true, bk2.in_stock)
t.eq('kept', catalog.note.?.find('b').?.text())
t.eq(42, xml.decode(int, '<n> 42 </n>')!)
t.eq(' x ', xml.decode(str, '<n> x </n>')!)
t.eq(-math.inf, xml.decode(float, '<n>-INF</n>')!)

-- A recursive type, bounded by the depth of the document.
type Tree:
    name str
    node []Tree

tree := xml.decode(Tree, '<n name="a"><node name="b"><node name="c"/></node><node name="d"/></n>')!
t.eq('c', tree.node[0].node[0].name)
t.eq('d', tree.node[1].name)

-- `to` converts a tree that was parsed or built.
var built xml.Element = xml.element('book')
built.set_attr('id', '7')
built.add(xml.element('title', 'Nim'))
built.add(xml.element('price', '1'))
t.eq('Nim', xml.to(Book, &built)!.title)

-- Errors name the place.
var d xml.Diag = {}
t.eq(error.Type, xml.decode(Catalog, '<c name="x"><book id="1"><title>t</title><price>1</price></book><book id="q"/></c>',
    &&d).unwrap_error())
t.eq('/c/book[2]/@id', d.path)
t.eq('Expected an integer, found `q`.', d.msg)
t.eq(error.MissingField, xml.decode(Catalog, '<c name="x"><book id="1"><price>1</price></book></c>', &&d).unwrap_error())
t.eq('/c/book[1]', d.path)
t.eq('Missing `title`: no attribute or element has the name.', d.msg)
t.eq(error.Type, xml.decode(Catalog, '<c name="x"><book id="1"><title>t</title><price>zz</price></book></c>',
    &&d).unwrap_error())
t.eq('/c/book[1]/price/text()', d.path)
t.eq(error.MissingField, xml.decode(Price, '<price currency="x"/>', &&d).unwrap_error())
t.eq('Missing the text of the element.', d.msg)
t.eq(error.Overflow, xml.decode(i8, '<n>300</n>', &&d).unwrap_error())
t.eq('The number does not fit `i8`.', d.msg)
t.eq(error.Overflow, xml.decode(r8, '<n>-1</n>').unwrap_error())
t.eq(error.Type, xml.decode(bool, '<n>yes</n>', &&d).unwrap_error())
t.eq('Expected a boolean, found `yes`.', d.msg)
t.eq(error.Type, xml.decode(Kind, '<n>cd</n>', &&d).unwrap_error())
t.eq('Expected a case of `Kind`, found `cd`.', d.msg)
t.eq(error.Type, xml.decode(float, '<n>1e999</n>').unwrap_error())
t.eq(error.Type, xml.decode(int, '<n>`bad\n</n>', &&d).unwrap_error())
t.eq('Expected an integer.', d.msg)
t.eq(error.MissingField, xml.decode(Catalog, '<c name="x"><book id="1"><title>t</title></book></c>', &&d).unwrap_error())
t.eq('Missing `price`: no element has the name.', d.msg)
t.eq(error.Overflow, xml.decode(int, '<n>9223372036854775808</n>').unwrap_error())
t.eq(r64(0xffffffffffffffff), xml.decode(r64, '<n>18446744073709551615</n>')!)
t.eq(error.Overflow, xml.decode(r64, '<n>18446744073709551616</n>').unwrap_error())
t.eq(error.Type, xml.decode(float, '<n>inf</n>').unwrap_error())
t.eq(1500.0, xml.decode(float, '<n>1.5e3</n>')!)

-- Namespace declarations are not attributes of a field, and an empty element holds no number.
type Named:
    name str
    id   ?int
    year ?int
    size int = 5

named := xml.decode(Named, '<c xmlns:name="urn:n" xmlns:id="urn:i"><name:name>shop</name:name><id>3</id><year/><size/></c>')!
t.eq('shop', named.name)
t.eq(3, named.id.?)
t.assert(named.year == none)
t.eq(5, named.size)
t.eq(error.Syntax, xml.decode(Tree, '<n', &&d).unwrap_error())
t.eq(1, d.line)
t.eq('', d.path)

--cytest: pass
