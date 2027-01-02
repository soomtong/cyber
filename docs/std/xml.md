# xml

Parses XML 1.0 into a tree of elements, finds elements with short paths, reads a document as events, and writes a
tree back. Use it for feeds, property lists, SOAP, build files and SVG. A DTD with declarations is refused, so no
entity expands.

```cy
use xml
use test

feed := xml.parse('<feed><entry id="1"><title>Hello &amp; bye</title></entry></feed>')!
e := feed.find('entry').?
test.eq('1', e.attr('id').?)
test.eq('Hello & bye', e.find('title').?.text())
test.eq('<feed><entry id="1"><title>Hello &amp; bye</title></entry></feed>', xml.encode(feed)!)
```

## API

| Name | What it does |
| --- | --- |
| `parse(src)`, `parse(src, opts)`, `parse(src, opts, &&diag)` | The root `Element` of a document. |
| `reader(src)`, `reader(src, opts)` | A `Reader`: `next()` gives the `?Event` (`start`, `end`, `text`, `comment`). |
| `encode(el)`, `encode(el, opts)` | The XML of an element and everything inside it. |
| `decode(T, src)`, `decode(T, src, &&diag)` | Parses a document and converts its root element to `T`. |
| `to(T, &el)`, `to(T, &el, &&diag)` | Converts an element to a struct or a value, by the names of the fields. |
| `element(name)`, `element(name, text)` | A new element. |
| `Element` | `name`, `attrs`, `children` (`[]Node`), `ns`. |
| `e.find(path)`, `e.find_all(path)` | The first element, or all of them, that a path finds. |
| `e.attr(name)`, `e.set_attr(name, value)` | Reads or sets an attribute. |
| `e.text()`, `e.all_text()` | The texts of the element, or of everything inside it. |
| `e.elements()`, `e.add(child)`, `e.add_text(s)` | The child elements; adds a child. |
| `e.local()`, `e.prefix()` | The two parts of a name such as `soap:Body`. |
| `ParseOptions` | `whitespace`, `comments` (both off), `max_depth` (256). |
| `EncodeOptions` | `indent`, `declaration`. |

`cyber doc --api xml` prints every signature.

## Paths

Steps go between `/`. A step is a name as written, `*`, `.`, `{uri}local` for a local name in a namespace, or
`{uri}*`. `//` before a step finds it at any depth, in document order. Predicates pick among the matches: `[@id]`,
`[@id='7']`, and `[2]` for the second match under one parent. A position counts among the elements that pass the
other predicates of the step, wherever it is written.

```cy
use xml
use test

doc := xml.parse('<r><a id="1"/><g><a id="2"/></g><a id="3" x="y"/></r>')!
test.eq(2, doc.find_all('a').len())
test.eq(3, doc.find_all('.//a').len())
test.eq('3', doc.find('a[2]').?.attr('id').?)
test.eq('3', doc.find('a[@x]').?.attr('id').?)
test.eq('2', doc.find("g/a[@id='2']").?.attr('id').?)
```

A path outside these rules panics: it is a mistake in the script, not in the document.

## Structs

`decode(T, src)` fills a struct from a document, as Go's `encoding/xml` does without tags. A field takes the attribute
or the child element of its name, with the prefix left out, and `_` in a field name also matches `-`. `_text` takes
the text of the element itself. A slice takes every child element of its name. What no field takes is left out.

```cy
use xml
use test

type Price:
    currency str = 'USD'
    _text    float

type Book:
    id     int
    title  str
    author []str
    price  Price
    year   ?int

type Shelf:
    book []Book

src := '''<shelf>
  <book id="1"><title>Go</title><author>A</author><author>B</author><price currency="EUR">3.5</price></book>
  <book id="2"><title>Zig</title><price>4</price><year>2020</year></book>
</shelf>'''
shelf := xml.decode(Shelf, src)!
test.eq(2, shelf.book[0].author.len())
test.eq('EUR', shelf.book[0].price.currency)
test.eq(4.0, shelf.book[1].price._text)
test.eq(2020, shelf.book[1].year.?)

var diag xml.Diag = {}
test.eq(error.Type, xml.decode(Shelf, '<shelf><book id="x"/></shelf>', &&diag).unwrap_error())
test.eq('/shelf/book[1]/@id', diag.path)
```

A field of `str`, `bool`, an integer, a float or an enum reads the attribute first and then the text of the first
child element. A field of a struct reads the first child element, and a field of `xml.Element` keeps it as a tree.
A missing field takes its default value; an optional is `none` and a slice is empty. Without one, it is
`error.MissingField`. A number that does not fit is `error.Overflow`, and a text that is not of the type is
`error.Type`. `diag.path` names the place, as `/shelf/book[2]/price/text()`.

## Gotchas

`<!DOCTYPE x [ ... ]>` is `error.Dtd`: the declarations in it are not read, so entity bombs and external entities
(XXE) cannot happen. A DOCTYPE with only a public or system name, as in a property list or XHTML, is skipped, and
nothing is fetched. Only `&lt;`, `&gt;`, `&amp;`, `&quot;`, `&apos;` and character references are read; another
entity such as `&nbsp;` is `error.Syntax`.

An element that holds only elements and whitespace, as in an indented document, loses its whitespace texts. An
element with other text keeps them all, so the space between `b` and `i` in `<p>big <b>red</b> <i>car</i></p>`
stays. Comments are left out, and the comments outside the root element always are. `{whitespace: true, comments:
true}` keeps them. A `Reader` cannot look ahead: it leaves out a text of only whitespace when no other text came
before it in its element. For a document of mixed content such as XHTML, pass `{whitespace: true}`: the space in
`<p><b>big</b> <i>car</i></p>` is the only text of `p`, so it goes by default. A CDATA section becomes text, joined with the text around it. Line ends become `\n`, and
tabs and line ends in an attribute value become spaces, as XML says.

An element keeps its name as written, with its prefix, and `ns` holds the URI of its namespace. A prefix that is
not bound is `error.Syntax`. `encode` does not read `ns`: write the `xmlns` attribute to declare a namespace.

Only UTF-8 is read. A declared encoding other than UTF-8 or US-ASCII, or a UTF-16 byte order mark, is
`error.Encoding`. A document that holds only ASCII may declare a single-byte encoding such as `ISO-8859-1` or
`windows-1252`, as old feeds do. An XHTML entity such as `&nbsp;` is `error.Syntax`: write `&#160;`.

`decode` does not check the name of the root element, and a field matches a child element in any namespace. Read
`el.ns` from an `xml.Element` field to tell two namespaces apart. When two attributes or elements have the local name
of a field, as `id` and `x:id`, the first in the document wins. The `xmlns` declarations are never fields.

An empty element such as `<year/>` holds no number: an optional field is `none` and a field with a default takes it.
A type with private fields, such as `time.DateTime`, is a compile error, since a document would set what its module
keeps; read a date as `str`. `_text` is of a type that one text holds. `decode` parses with the default
`ParseOptions`; call `parse` and then `to` for others. `to` on a tree that was built deeper than thousands of levels
runs out of stack, and `decode` stops at `max_depth` first. Numbers and booleans may have spaces around them,
and a `bool` reads `true`, `false`, `1` and `0`, as XML Schema writes them; a float also reads `INF`, `-INF` and
`NaN`, and a `str` is kept as written.

`encode` puts indentation only into elements without text, so a text keeps its exact content. A name that is not an
XML name, a comment with `--` and a control character are `error.Invalid`.
