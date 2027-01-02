--| XML 1.0: a parser to a tree of elements or to a stream of events, short paths to find elements, and a serializer.
--| Sample usage:
--| ```cy
--| use xml
--|
--| doc := xml.parse('<feed><entry id="1"><title>Hello</title></entry></feed>')!
--| for doc.find_all('entry') |e|:
--|     print('%{e.attr("id").?} %{e.find("title").?.text()}')     --> 1 Hello
--| print(xml.encode(doc)!)
--| ```
--| A DTD with declarations (`<!DOCTYPE x [ ... ]>`) is refused, so no entity expands: the entity bombs and the
--| external entities (XXE) of other parsers cannot happen. Only the five predefined entities and character references
--| are read. Similar modules are Python's `xml.etree.ElementTree`, Go's `encoding/xml` and Rust's `quick-xml`.

--| Parsing stops with `error.Syntax` when elements nest deeper than this, unless `ParseOptions.max_depth` says
--| otherwise.
const MaxDepth = 256

--| The URI of the `xml` prefix, which is bound in every document.
const XmlNamespace = 'http://www.w3.org/XML/1998/namespace'

use math
use meta

--| The errors of `parse` and `Reader.next`. `Diag` tells where and why.
type ParseError error:
    --| The input is not well-formed XML, or elements nest deeper than the limit.
    case Syntax
    --| The input is not valid UTF-8.
    case Unicode
    --| The document declares an encoding other than UTF-8 or US-ASCII, or starts with a UTF-16 byte order mark.
    case Encoding
    --| A DOCTYPE with declarations, which are not read.
    case Dtd

--| The errors of `to` when the elements do not fit the type. `Diag.path` tells where.
type ConvertError error:
    --| A text that is not a value of the type: not a number, not a boolean or not a case of the enum.
    case Type
    --| A required field has no attribute, element or text: it has no default value and is neither an optional nor a
    --| list.
    case MissingField
    --| A number does not fit the integer type.
    case Overflow

--| The errors of `decode`: `ParseError || ConvertError`.
type Error error:
    case Syntax
    case Unicode
    case Encoding
    case Dtd
    case Type
    case MissingField
    case Overflow

--| The errors of `encode`.
type EncodeError error:
    --| An element or attribute name that is not an XML name, a comment with `--` or a text with a character that XML
    --| cannot hold.
    case Invalid

--| Where and why parsing or converting failed. `line` and `col` start at 1, and `col` counts bytes. For `to`, `path`
--| names the place, as `/catalog/book[2]/@id`, and `line` and `col` stay 0.
type Diag:
    msg  str = ''
    line int = 0
    col  int = 0
    pos  int = 0
    path str = ''

type ParseOptions:
    --| Keeps the text nodes that hold only whitespace, such as the line breaks between elements.
    whitespace bool = false
    --| Keeps the comments.
    comments bool = false
    max_depth int = MaxDepth

type EncodeOptions:
    --| Puts each element on its own line, indented by this, when the element holds no text. An element with text keeps
    --| its content as it is, so no whitespace is added to text.
    indent str = ''
    --| Writes `<?xml version="1.0" encoding="UTF-8"?>` first.
    declaration bool = false

--| An attribute, with its name as written.
type Attr:
    name  str
    value str

--| A node inside an element.
type Node enum:
    case element Element
    case text    str
    case comment str

--| An element. `name` is as written, with its prefix (`soap:Envelope`). `parse` sets `ns` to the URI of the
--| namespace of the element, or `''`. `encode` does not read `ns`: a namespace is written by its `xmlns` attribute.
type Element:
    name     str
    attrs    []Attr = {}
    children []Node = {}
    ns       str = ''

--| An event of a `Reader`.
type Event enum:
    --| A start tag. An empty element (`<a/>`) gives a `start` and an `end`.
    case start Element
    case end   str
    --| Text, with its entities and CDATA sections read. Adjacent texts can come as more than one event.
    case text  str
    case comment str

--| Returns an element named `name`.
fn element(name str) -> Element:
    return Element{name: name}

--| Returns an element named `name` that holds the text `text`.
fn element(name str, text str) -> Element:
    return Element{name: name, children: {Node.text(text)}}

-- Elements.

--| The name without its prefix.
fn (&Element) local() -> str:
    if self.name.index(':') |i|:
        return self.name[i+1..]
    return self.name

--| The prefix of the name, or `''`.
fn (&Element) prefix() -> str:
    if self.name.index(':') |i|:
        return self.name[..i]
    return ''

--| The value of the attribute `name`, or `none`.
fn (&Element) attr(name str) -> ?str:
    for self.attrs |a|:
        if a.name == name:
            return a.value
    return none

--| Sets the attribute `name`, replacing its value when it is there.
fn (&&Element) set_attr(name str, value str):
    for 0..self.attrs.len() |i|:
        if self.attrs[i].name == name:
            self.attrs[i].value = value
            return
    self.attrs += Attr{name: name, value: value}

--| Adds a child element.
fn (&&Element) add(child Element):
    self.children.append(Node.element(child))

--| Adds a text.
fn (&&Element) add_text(text str):
    self.children.append(Node.text(text))

--| The child elements, in order.
fn (&Element) elements() -> []Element:
    res := []Element{}
    for self.children |n|:
        switch n:
            case .element |e|: res += e
            else: pass
    return res

--| The texts of the element itself joined, without those of the elements inside it. See `all_text`.
fn (&Element) text() -> str:
    var buf []byte = {}
    for self.children |n|:
        switch n:
            case .text |s|: buf.append(s.span())
            else: pass
    return str(buf)

--| All the text inside the element, in document order.
fn (&Element) all_text() -> str:
    var buf []byte = {}
    collect_text(self, &&buf)
    return str(buf)

-fn collect_text(el &Element, buf &&[]byte):
    for el.children |n|:
        switch n:
            case .text |s|: buf.append(s.span())
            case .element |e|: collect_text(&e, buf)
            else: pass

--| The first element that `path` finds, or `none`. See `find_all`.
fn (&Element) find(path str) -> ?Element:
    found := self.find_all(path)
    if found.len() == 0:
        return none
    return found[0]

--| The elements that `path` finds below this element, in document order. A path is a small part of XPath, as in
--| Python's ElementTree:
--| - Steps between `/`: a name as written (`item`, `soap:Body`), `*` for any element, `{uri}local` for a local name
--|   in a namespace, `{uri}*` for any element of a namespace, and `.` for the element itself.
--| - `//` before a step finds it at any depth below: `.//item` or `//item`.
--| - Predicates after a step: `[@id]` (has the attribute), `[@id='7']` (the attribute has the value) and `[2]` (the
--|   second match under one parent, from 1). A position counts the elements that pass the other predicates of the
--|   step, wherever it is written: `item[@id][2]` and `item[2][@id]` are the second `item` with an `id`.
--| A path that does not follow these rules panics.
fn (&Element) find_all(path str) -> []Element:
    steps := parse_path(path)
    var cur []Element = {self.*}
    for steps |st|:
        next := []Element{}
        for cur |el|:
            if st.self_step:
                if matches_preds(&el, &st) and position_ok(&st, 1):
                    next += el
                continue
            if st.deep:
                collect_deep(&el, &st, &&next)
            else:
                select_children(&el, &st, &&next)
        cur = next
    return cur

-type PathPred:
    -- 0: `[@a]`, 1: `[@a='v']`, 2: `[n]`.
    kind  int
    name  str = ''
    value str = ''
    index int = 0

-type PathStep:
    test      str = '*'
    deep      bool = false
    self_step bool = false
    preds     []PathPred = {}

-- The end of the step that starts at `i`: the next `/` that is not inside `{...}`, `[...]` or quotes.
-fn step_end(path str, start int) -> int:
    var i int = start
    var quote byte = 0
    var brace bool = false
    var bracket bool = false
    while i < path.len():
        c := path[i]
        if quote != 0:
            if c == quote:
                quote = 0
        else brace:
            if c == '}':
                brace = false
        else bracket:
            if c == '\'' or c == '"':
                quote = c
            else c == ']':
                bracket = false
        else c == '{':
            brace = true
        else c == '[':
            bracket = true
        else c == '/':
            return i
        i += 1
    return i

-fn parse_path(path str) -> []PathStep:
    if path.len() == 0:
        panic('An empty path.')
    steps := []PathStep{}
    var i int = 0
    var deep bool = false
    if path.starts_with('//'):
        deep = true
        i = 2
    else path.starts_with('/'):
        panic('The path `%{path}` starts with `/`: a path starts at the element, as `item` or `.//item`.')
    while true:
        end := step_end(path, i)
        text := path[i..end]
        if text.len() == 0:
            panic('The path `%{path}` has an empty step.')
        steps += parse_step(path, text, deep)
        deep = false
        if end >= path.len():
            break
        i = end + 1
        if i < path.len() and path[i] == '/':
            deep = true
            i += 1
        if i >= path.len():
            panic('The path `%{path}` ends with `/`.')
    return steps

-fn parse_step(path str, text str, deep bool) -> PathStep:
    -- The test ends at the first `[` after a `{...}` part.
    var b int = 0
    if text.starts_with('{'):
        close := text.index('}') ?else panic('The path `%{path}` has a `{` without `}`.')
        b = close + 1
    while b < text.len() and text[b] != '[':
        b += 1
    test := text[..b]
    preds := []PathPred{}
    var i int = b
    while i < text.len():
        if text[i] != '[':
            panic('The path `%{path}` has `%{text[i..]}` after a predicate.')
        -- The `]` that ends it, past quoted values.
        var j int = i + 1
        var quote byte = 0
        while j < text.len() and (quote != 0 or text[j] != ']'):
            c := text[j]
            if quote != 0:
                if c == quote:
                    quote = 0
            else c == '\'' or c == '"':
                quote = c
            j += 1
        if j >= text.len():
            panic('The path `%{path}` has a `[` without `]`.')
        preds += parse_pred(path, text[i+1..j].trim())
        i = j + 1
    if test.len() == 0:
        panic('The path `%{path}` has a predicate without a step before it.')
    if test == '.':
        if deep:
            panic('The path `%{path}` has `//.`.')
        return PathStep{test: '.', self_step: true, preds: preds}
    if test == '..':
        panic('The path `%{path}` has `..`, which `find` does not follow.')
    return PathStep{test: test, deep: deep, preds: preds}

-fn parse_pred(path str, p str) -> PathPred:
    if p.starts_with('@'):
        if p.index('=') |eq|:
            name := p[1..eq].trim()
            v := p[eq+1..].trim()
            if v.len() < 2 or !((v[0] == '\'' and v[v.len()-1] == '\'') or (v[0] == '"' and v[v.len()-1] == '"')):
                panic('The path `%{path}` has `[%{p}]`: the value must be in quotes.')
            return PathPred{kind: 1, name: name, value: v[1..v.len()-1]}
        return PathPred{kind: 0, name: p[1..]}
    n := int.parse(p) !else panic('The path `%{path}` has `[%{p}]`, which is not `[@name]`, `[@name=\'v\']` or `[n]`.')
    if n < 1:
        panic('The path `%{path}` has `[%{p}]`: positions start at 1.')
    return PathPred{kind: 2, index: n}

-fn name_matches(el &Element, test str) -> bool:
    if test == '*':
        return true
    if test.starts_with('{'):
        close := test.index('}') ?else return false
        local := test[close+1..]
        return el.ns == test[1..close] and (local == '*' or el.local() == local)
    return el.name == test

-- Whether `el` passes the predicates of `st` other than positions.
-fn matches_preds(el &Element, st &PathStep) -> bool:
    for st.preds |p|:
        if p.kind == 0 and el.attr(p.name) == none:
            return false
        if p.kind == 1:
            v := el.attr(p.name) ?else return false
            if v != p.value:
                return false
    return true

-fn position_ok(st &PathStep, pos int) -> bool:
    for st.preds |p|:
        if p.kind == 2 and p.index != pos:
            return false
    return true

-- Adds the children of `el` that `st` takes, with the positions counted among those of `el`.
-fn select_children(el &Element, st &PathStep, out &&[]Element):
    var pos int = 0
    for el.children |n|:
        switch n:
            case .element |c|:
                if name_matches(&c, st.test) and matches_preds(&c, st):
                    pos += 1
                    if position_ok(st, pos):
                        out.* += c
            else: pass

-- The same at every depth, in document order: each child before what is inside it.
-fn collect_deep(el &Element, st &PathStep, out &&[]Element):
    var pos int = 0
    for el.children |n|:
        switch n:
            case .element |c|:
                if name_matches(&c, st.test) and matches_preds(&c, st):
                    pos += 1
                    if position_ok(st, pos):
                        out.* += c
                collect_deep(&c, st, out)
            else: pass

-- Parsing.

--| Parses a document and returns its root element. See `parse(src, opts, diag)`.
fn parse(src str) -> ParseError!Element:
    var diag Diag = {}
    return parse(src, ParseOptions{}, &&diag)

--| Parses a document and returns its root element. See `parse(src, opts, diag)`.
fn parse(src str, opts ParseOptions) -> ParseError!Element:
    var diag Diag = {}
    return parse(src, opts, &&diag)

--| Parses a document and returns its root element. On failure, `diag` tells where and why. The XML declaration, a
--| DOCTYPE without declarations, the processing instructions and the comments outside the root element are left out,
--| and so are the other comments unless `opts.comments`. Unless `opts.whitespace`, an element that holds no text other
--| than whitespace loses its whitespace texts, which are the line breaks and indentation between elements. An element
--| with other text keeps all of them, so `<p>big <b>red</b> <i>car</i></p>` keeps the space between `b` and `i`.
fn parse(src str, opts ParseOptions, diag &&Diag) -> ParseError!Element:
    var ropts ParseOptions = opts
    ropts.whitespace = true
    r := reader(src, ropts)
    -- The open elements, and whether each holds text other than whitespace. Each is added to its parent when it ends.
    stack := []Element{}
    texts := []bool{}
    var root ?Element = none
    while true:
        ev := r.next() !else |err|:
            diag.* = r.diag()
            return err
        e := ev ?else break
        switch e:
            case .start |el|:
                stack += el
                texts += false
            case .end:
                var done Element = stack.pop().?
                has_text := texts.pop().?
                if !opts.whitespace and !has_text:
                    drop_space(&&done)
                if stack.len() == 0:
                    root = done
                else:
                    stack[stack.len() - 1].add(done)
            case .text |s|:
                top := stack.len() - 1
                if !texts[top] and !is_all_space(s):
                    texts[top] = true
                stack[top].add_text(s)
            case .comment |s|:
                stack[stack.len() - 1].add_comment(s)
    return root.?

-fn (&&Element) add_comment(text str):
    self.children.append(Node.comment(text))

-- Removes the whitespace texts of an element that holds no other text.
-fn drop_space(el &&Element):
    var kept []Node = {}
    for el.children |n|:
        switch n:
            case .text: pass
            else: kept.append(n)
    el.children = kept

-fn is_all_space(s str) -> bool:
    for 0..s.len() |i|:
        if !is_space(s[i]):
            return false
    return true

--| Returns a reader of the events of a document, for a large document or one where only a few elements matter.
--| ```cy
--| r := xml.reader('<log><e level="warn">disk</e><e level="info">ok</e></log>')
--| while r.next()! |ev|:
--|     switch ev:
--|         case .start |el|: print(el.attr('level') ?else '')
--|         else: pass
--| ```
fn reader(src str) -> Reader:
    return reader(src, ParseOptions{})

--| Returns a reader of the events of a document with the options of `opts`. `start` events carry the attributes
--| and the namespace of the element, and no children. Unless `opts.whitespace`, a text of only whitespace is left out
--| when no other text came before it in its element.
fn reader(src str, opts ParseOptions) -> Reader:
    return Reader{src: src, opts: opts}

-- A namespace declaration of an open element. `prev` is the index of the declaration of the same prefix that it
-- hides, or -1.
-type NsDecl:
    prefix str
    uri    str
    prev   int

--| Reads the events of a document, from `reader`.
type Reader:
    -src        str
    -opts       ParseOptions
    -pos        int = 0
    -msg        str = ''
    -began      bool = false
    -- The names of the open elements, and whether each has had text other than whitespace.
    -open       []str = {}
    -has_text   []bool = {}
    -- The namespace declarations of the open elements, where each element starts in them, and the last declaration
    -- of each prefix (`''` for the default namespace).
    -decls      []NsDecl = {}
    -starts     []int = {}
    -ns_top     Map[str, int] = {}
    -root_seen  bool = false
    -doctype    bool = false
    -- The text read up to the next tag: character data, CDATA sections, and the comments and processing
    -- instructions that are left out between them.
    -tbuf       []byte = {}
    -tstart     int = 0
    -tspace     bool = true
    -- The end of an empty element, given by the next call.
    -pending    ?str = none
    -failed     ?ParseError = none

--| Where and why the last `next` failed.
fn (&Reader) diag() -> Diag:
    var line int = 1
    var line_start int = 0
    for 0..self.pos |i|:
        if self.src[i] == '\n':
            line += 1
            line_start = i + 1
    return Diag{msg: self.msg, line: line, col: self.pos - line_start + 1, pos: self.pos}

-fn (&&Reader) fail(msg str) -> ParseError:
    self.msg = msg
    self.failed = error.Syntax
    return error.Syntax

-fn (&&Reader) fail_with(err ParseError, msg str) -> ParseError:
    self.msg = msg
    self.failed = err
    return err

--| Returns the next event, or `none` after the end of the root element. An error stays: the calls after it return it
--| again.
fn (&&Reader) next() -> ParseError!?Event:
    if self.failed |err|:
        return err
    if !self.began:
        self.prolog()!
    if self.pending |name|:
        self.pending = none
        self.close_scope()
        return Event.end(name)
    while true:
        if self.pos >= self.src.len():
            _ = self.flush()!
            if self.open.len() > 0:
                return self.fail('Expected `</%{self.open.last()}>` before the end of input.')
            if !self.root_seen:
                return self.fail('The document has no root element.')
            return none
        if self.src[self.pos] != '<':
            self.char_data()!
            continue
        rest := self.src[self.pos..]
        if rest.starts_with('<!--'):
            if self.opts.comments and self.open.len() > 0:
                if self.flush()! |t|:
                    return Event.text(t)
                return Event.comment(self.comment()!)
            _ = self.comment()!
            continue
        if rest.starts_with('<![CDATA['):
            if self.open.len() == 0:
                return self.fail('A CDATA section outside the root element.')
            self.cdata()!
            continue
        if rest.starts_with('<?'):
            self.pi()!
            continue
        -- A tag or a DOCTYPE: the text before it comes first.
        if self.flush()! |t|:
            return Event.text(t)
        if rest.starts_with('<!DOCTYPE'):
            self.doctype_decl()!
            continue
        if rest.starts_with('</'):
            return Event.end(self.end_tag()!)
        if rest.starts_with('<!'):
            return self.fail('Expected a comment, a CDATA section or a DOCTYPE after `<!`.')
        return Event.start(self.start_tag()!)
    return none

-- Returns the text read since the last event, or `none` when there is none or it is left out.
-fn (&&Reader) flush() -> ParseError!?str:
    if self.tbuf.len() == 0:
        return none
    s := str(self.tbuf)
    all_space := self.tspace
    self.tbuf = {}
    self.tspace = true
    if self.open.len() == 0:
        if !all_space:
            self.pos = self.tstart
            return self.fail(if (self.root_seen) 'Text after the root element.' else 'Text before the root element.')
        return none
    top := self.has_text.len() - 1
    if all_space:
        if !self.opts.whitespace and !self.has_text[top]:
            return none
    else:
        self.has_text[top] = true
    return s

-- Checks the encoding, the characters and the XML declaration.
-fn (&&Reader) prolog() -> ParseError!void:
    self.began = true
    src := self.src
    if src.starts_with('\xfe\xff') or src.starts_with('\xff\xfe'):
        return self.fail_with(error.Encoding, 'The document is in UTF-16, and only UTF-8 is read: convert it to UTF-8 first.')
    if !str.is_utf8(src.span()):
        self.pos = bad_utf8_at(src)
        return self.fail_with(error.Unicode, 'The input is not valid UTF-8.')
    for 0..src.len() |i|:
        c := src[i]
        if c < 0x20 and c != '\t' and c != '\n' and c != '\r':
            self.pos = i
            return self.fail('The control character %{int(c)} cannot be in XML.')
        -- U+FFFE and U+FFFF are not characters of XML.
        if c == 0xef and i + 2 < src.len() and src[i+1] == 0xbf and (src[i+2] == 0xbe or src[i+2] == 0xbf):
            self.pos = i
            return self.fail('U+FFFE and U+FFFF cannot be in XML.')
    if src.starts_with('\xef\xbb\xbf'):
        self.pos = 3
    if self.src[self.pos..].starts_with('<?xml') and self.pos + 5 < src.len() and is_space(src[self.pos + 5]):
        self.xml_decl()!

-- `<?xml version="1.0" encoding="..." standalone="..."?>`, with its parts in this order.
-fn (&&Reader) xml_decl() -> ParseError!void:
    start := self.pos
    end := self.find_from(self.pos, '?>') ?else return self.fail('Expected `?>` to end the XML declaration.')
    body := self.src[start + 5..end]
    names := []str{}
    values := []str{}
    var i int = 0
    while true:
        var spaced bool = false
        while i < body.len() and is_space(body[i]):
            i += 1
            spaced = true
        if i >= body.len():
            break
        if !spaced:
            self.pos = start + 5 + i
            return self.fail('Expected a space between the parts of the XML declaration.')
        n0 := i
        while i < body.len() and str.is_ascii_alpha(body[i]):
            i += 1
        name := body[n0..i]
        while i < body.len() and is_space(body[i]):
            i += 1
        if i >= body.len() or body[i] != '=':
            self.pos = start + 5 + i
            return self.fail('Expected `=` after `%{name}` in the XML declaration.')
        i += 1
        while i < body.len() and is_space(body[i]):
            i += 1
        if i >= body.len() or (body[i] != '"' and body[i] != '\''):
            self.pos = start + 5 + i
            return self.fail('Expected a quoted value for `%{name}` in the XML declaration.')
        q := body[i]
        close := body[i+1..].index(q) ?else:
            self.pos = start + 5 + i
            return self.fail('Expected the closing quote in the XML declaration.')
        names += name
        values += body[i+1..i+1+close]
        i += close + 2
    want := {'version', 'encoding', 'standalone'}
    var w int = 0
    for 0..names.len() |k|:
        while w < want.len() and want[w] != names[k]:
            w += 1
        if w >= want.len():
            self.pos = start
            return self.fail('The XML declaration has `%{names[k]}`: it takes `version`, `encoding` and `standalone`, in this order.')
        w += 1
    if names.len() == 0 or names[0] != 'version':
        self.pos = start
        return self.fail('The XML declaration has no `version`.')
    v := values[0]
    if !v.starts_with('1.') or v.len() < 3 or !all_digits(v[2..]):
        self.pos = start
        return self.fail('The XML declaration has the version `%{v}`: only XML 1.x is read.')
    if names.len() > 1 and names[1] == 'encoding':
        enc := values[1]
        if !encoding_ok(enc, self.src):
            self.pos = start
            return self.fail_with(error.Encoding, 'The document declares the encoding `%{enc}`, and only UTF-8 is read: convert it to UTF-8 first.')
    self.pos = end + 2

-- UTF-8, or an encoding that is the same as ASCII for a document with only ASCII bytes, such as an old feed that
-- declares `ISO-8859-1`.
-fn encoding_ok(enc str, src str) -> bool:
    low := enc.lower()
    if low == 'utf-8' or low == 'utf8' or low == 'us-ascii' or low == 'ascii':
        return true
    compatible := low.starts_with('iso-8859-') or low.starts_with('windows-125') or low.starts_with('latin') or
        low.starts_with('cp125')
    return compatible and src.is_ascii()

-fn all_digits(s str) -> bool:
    if s.len() == 0:
        return false
    for 0..s.len() |i|:
        if !str.is_ascii_digit(s[i]):
            return false
    return true

-fn (&Reader) find_from(from int, needle str) -> ?int:
    at := self.src[from..].index(needle) ?else return none
    return from + at

-fn (&&Reader) comment() -> ParseError!str:
    start := self.pos + 4
    end := self.find_from(start, '-->') ?else return self.fail('Expected `-->` to end the comment.')
    body := self.src[start..end]
    if body.contains('--') or body.ends_with('-'):
        self.pos = start + (body.index('--') ?else body.len() - 1)
        return self.fail('A comment cannot hold `--` or end with `-`.')
    self.pos = end + 3
    return newlines(body)

-fn (&&Reader) add_text(s str, space bool):
    if self.tbuf.len() == 0:
        self.tstart = self.pos
    self.tbuf.append(s.span())
    if !space:
        self.tspace = false

-- A CDATA section is text, and never only whitespace.
-fn (&&Reader) cdata() -> ParseError!void:
    start := self.pos + 9
    end := self.find_from(start, ']]>') ?else return self.fail('Expected `]]>` to end the CDATA section.')
    self.add_text(newlines(self.src[start..end]), false)
    self.pos = end + 3

-fn (&&Reader) pi() -> ParseError!void:
    start := self.pos + 2
    var i int = start
    while i < self.src.len() and is_name_char(self.src[i]):
        i += 1
    target := self.src[start..i]
    if target.len() == 0 or !is_name_start(target[0]):
        self.pos = start
        return self.fail('Expected the name of a processing instruction after `<?`.')
    if target.lower() == 'xml':
        return self.fail('The XML declaration can only be at the start of the document.')
    if !self.src[i..].starts_with('?>') and (i >= self.src.len() or !is_space(self.src[i])):
        self.pos = i
        return self.fail('Expected a space or `?>` after the name of the processing instruction.')
    end := self.find_from(i, '?>') ?else return self.fail('Expected `?>` to end the processing instruction.')
    self.pos = end + 2

-- A DOCTYPE. One with an internal subset (`[...]`) is refused: it can declare entities.
-fn (&&Reader) doctype_decl() -> ParseError!void:
    if self.root_seen or self.open.len() > 0 or self.doctype:
        return self.fail('A DOCTYPE can only come once, before the root element.')
    self.doctype = true
    var i int = self.pos + 9
    if i >= self.src.len() or !is_space(self.src[i]):
        self.pos = i
        return self.fail('Expected a space and the name of the root element after `<!DOCTYPE`.')
    while i < self.src.len() and is_space(self.src[i]):
        i += 1
    if i >= self.src.len() or !is_name_start(self.src[i]):
        self.pos = i
        return self.fail('Expected the name of the root element in the DOCTYPE.')
    while i < self.src.len():
        c := self.src[i]
        if c == '"' or c == '\'':
            close := self.src[i+1..].index(c) ?else:
                self.pos = i
                return self.fail('Expected a closing quote in the DOCTYPE.')
            i += close + 2
            continue
        if c == '[':
            self.pos = i
            return self.fail_with(error.Dtd, 'The DOCTYPE declares a DTD, which is not read: no entity in it could expand.')
        if c == '>':
            self.pos = i + 1
            return
        i += 1
    return self.fail('Expected `>` to end the DOCTYPE.')

-- Character data up to the next `<`, with its references read. Line ends become `\n` in the text as written, and
-- not in what a reference gives, so `&#13;` stays a carriage return.
-fn (&&Reader) char_data() -> ParseError!void:
    var i int = self.pos
    var plain int = i
    var space bool = true
    while i < self.src.len():
        c := self.src[i]
        if c == '<':
            break
        if c == '&':
            self.add_text(newlines(self.src[plain..i]), space)
            self.pos = i
            ref := self.entity()!
            self.add_text(ref, false)
            i = self.pos
            plain = i
            continue
        if c == '>' and i >= 2 and self.src[i-2] == ']' and self.src[i-1] == ']':
            self.pos = i - 2
            return self.fail('`]]>` cannot be in text.')
        if !is_space(c):
            space = false
        i += 1
    self.add_text(newlines(self.src[plain..i]), space)
    self.pos = i

-- The longest reference that is read: a name, or `#x` with leading zeros.
-const RefMax = 40

-- An entity or character reference at `pos`. Leaves `pos` after it.
-fn (&&Reader) entity() -> ParseError!str:
    start := self.pos
    var semi int = start + 1
    while semi < self.src.len() and semi - start <= RefMax and self.src[semi] != ';':
        semi += 1
    if semi >= self.src.len() or self.src[semi] != ';':
        return self.fail('Expected `;` to end the reference after `&`. A `&` in text is written `&amp;`.')
    name := self.src[start+1..semi]
    self.pos = semi + 1
    switch name:
        case 'lt': return '<'
        case 'gt': return '>'
        case 'amp': return '&'
        case 'quot': return '"'
        case 'apos': return '\''
        else: pass
    if name.starts_with('#'):
        var cp int = 0
        var digits str = name[1..]
        var base int = 10
        if digits.starts_with('x'):
            digits = digits[1..]
            base = 16
        if digits.len() == 0:
            self.pos = start
            return self.fail('The character reference `&%{name};` has no digits.')
        for 0..digits.len() |k|:
            d := digit_value(digits[k], base) ?else:
                self.pos = start
                return self.fail('The character reference `&%{name};` is not a number.')
            cp = cp * base + d
            if cp > 0x10ffff:
                break
        if !is_xml_char(cp):
            self.pos = start
            return self.fail('The character reference `&%{name};` is not a character that XML can hold.')
        return str.init_rune(cp)
    self.pos = start
    return self.fail('Unknown entity `&%{name};`. Only `&lt;`, `&gt;`, `&amp;`, `&quot;`, `&apos;` and character references are read: write `&#160;` for `&nbsp;`.')

-fn (&&Reader) read_name(what str) -> ParseError!str:
    start := self.pos
    if start >= self.src.len() or !is_name_start(self.src[start]):
        return self.fail('Expected %{what}, found %{self.found()}.')
    var i int = start + 1
    while i < self.src.len() and is_name_char(self.src[i]):
        i += 1
    self.pos = i
    return self.src[start..i]

-fn (&Reader) found() -> str:
    if self.pos >= self.src.len():
        return 'the end of input'
    c := self.src[self.pos]
    if c < 0x80:
        return '`%{str.init_rune(int(c))}`'
    return 'a character that is not ASCII'

-fn (&&Reader) skip_space() -> bool:
    start := self.pos
    while self.pos < self.src.len() and is_space(self.src[self.pos]):
        self.pos += 1
    return self.pos > start

-- The URI of the `xmlns` prefix, which cannot be declared.
-const XmlnsNamespace = 'http://www.w3.org/2000/xmlns/'

-- Past this many attributes, duplicates are found with a map.
-const AttrScan = 8

-fn (&&Reader) start_tag() -> ParseError!Element:
    if self.root_seen and self.open.len() == 0:
        return self.fail('A second root element. A document has one.')
    if self.open.len() >= self.opts.max_depth:
        return self.fail('Elements nest deeper than %{self.opts.max_depth}.')
    tag_start := self.pos
    self.pos += 1
    name := self.read_name('an element name')!
    check_qname(self, name)!
    var el Element = Element{name: name}
    var seen Map[str, int] = {}
    var prefixed int = 0
    self.starts += self.decls.len()
    while true:
        spaced := self.skip_space()
        if self.pos >= self.src.len():
            self.close_scope()
            return self.fail('Expected `>` to end the start tag of `%{name}`.')
        c := self.src[self.pos]
        if c == '>' or (c == '/' and self.pos + 1 < self.src.len() and self.src[self.pos + 1] == '>'):
            break
        if !spaced:
            self.close_scope()
            return self.fail('Expected a space before the attribute, found %{self.found()}.')
        at := self.pos
        aname := self.read_name('an attribute name or `>`') !else |err|:
            self.close_scope()
            return err
        check_qname(self, aname) !else |err|:
            self.close_scope()
            return err
        _ = self.skip_space()
        if self.pos >= self.src.len() or self.src[self.pos] != '=':
            self.close_scope()
            return self.fail('Expected `=` after the attribute `%{aname}`.')
        self.pos += 1
        _ = self.skip_space()
        value := self.attr_value() !else |err|:
            self.close_scope()
            return err
        var dup bool = false
        if el.attrs.len() < AttrScan:
            for el.attrs |a|:
                if a.name == aname:
                    dup = true
        else:
            if el.attrs.len() == AttrScan:
                for el.attrs |a|:
                    seen[a.name] = 0
            dup = seen.contains(aname)
            seen[aname] = 0
        if dup:
            self.pos = at
            self.close_scope()
            return self.fail('The attribute `%{aname}` comes twice.')
        el.attrs += Attr{name: aname, value: value}
        if aname == 'xmlns' or aname.starts_with('xmlns:'):
            prefix := if (aname == 'xmlns') '' else aname[6..]
            var bad str = ''
            if prefix == 'xmlns':
                bad = 'The prefix `xmlns` cannot be declared.'
            else prefix == 'xml':
                if value != XmlNamespace:
                    bad = 'The prefix `xml` can only be bound to its own namespace.'
            else value == XmlNamespace or value == XmlnsNamespace:
                bad = 'The namespace `%{value}` is reserved for the prefix `xml` or `xmlns`.'
            else prefix.len() > 0 and value.len() == 0:
                bad = 'The prefix of `%{aname}` cannot be bound to an empty URI.'
            if bad.len() > 0:
                self.pos = at
                self.close_scope()
                return self.fail(bad)
            self.declare(prefix, value)
        else aname.contains(':'):
            prefixed += 1
    empty := self.src[self.pos] == '/'
    self.pos += if (empty) 2 else 1
    el.ns = self.resolve(el.prefix(), true) ?else:
        self.pos = tag_start
        self.close_scope()
        return self.fail('The prefix `%{el.prefix()}` of `%{name}` is not bound to a namespace.')
    if prefixed > 0:
        -- Two attributes with the same local name in the same namespace are the same attribute.
        var expanded Map[str, int] = {}
        for el.attrs |a|:
            i := a.name.index(':') ?else continue
            p := a.name[..i]
            if p == 'xmlns':
                continue
            uri := self.resolve(p, false) ?else:
                self.pos = tag_start
                self.close_scope()
                return self.fail('The prefix `%{p}` of the attribute `%{a.name}` is not bound to a namespace.')
            key := uri + '\x00' + a.name[i+1..]
            if expanded.contains(key):
                self.pos = tag_start
                self.close_scope()
                return self.fail('The attribute `%{a.name}` is the same as another one: their prefixes name one namespace.')
            expanded[key] = 0
    self.root_seen = true
    if empty:
        self.pending = name
    else:
        self.open += name
        self.has_text += false
    return el

-- At most one `:`, not at either end.
-fn check_qname(r &&Reader, name str) -> ParseError!void:
    if !qname_ok(name):
        return r.fail('`%{name}` is not a valid name: a prefix and a local name are joined by one `:`.')

-fn qname_ok(name str) -> bool:
    if name.index(':') |i|:
        return i > 0 and i < name.len() - 1 and !name[i+1..].contains(':')
    return true

-fn (&&Reader) declare(prefix str, uri str):
    prev := self.ns_top.get(prefix) ?else -1
    self.ns_top[prefix] = self.decls.len()
    self.decls += NsDecl{prefix: prefix, uri: uri, prev: prev}

-- The namespace of `prefix` in the open elements. `''` without a prefix and a default namespace. `none` for a
-- prefix that is not bound.
-fn (&Reader) resolve(prefix str, element bool) -> ?str:
    if prefix == 'xml':
        return XmlNamespace
    if self.ns_top.get(prefix) |i|:
        return self.decls[i].uri
    if prefix.len() == 0 and element:
        return ''
    return none

-- Drops the declarations of the element that ends.
-fn (&&Reader) close_scope():
    start := self.starts.pop() ?else return
    while self.decls.len() > start:
        d := self.decls.pop().?
        if d.prev < 0:
            self.ns_top.remove(d.prefix)
        else:
            self.ns_top[d.prefix] = d.prev

-fn (&&Reader) attr_value() -> ParseError!str:
    if self.pos >= self.src.len() or (self.src[self.pos] != '"' and self.src[self.pos] != '\''):
        return self.fail('Expected a quoted attribute value, found %{self.found()}.')
    q := self.src[self.pos]
    self.pos += 1
    var buf []byte = {}
    while true:
        if self.pos >= self.src.len():
            return self.fail('Expected the closing quote of the attribute value.')
        c := self.src[self.pos]
        if c == q:
            self.pos += 1
            return str(buf)
        if c == '<':
            return self.fail('`<` cannot be in an attribute value: write `&lt;`.')
        if c == '&':
            buf.append(self.entity()!.span())
            continue
        -- Whitespace is normalized to spaces, and `\r\n` to one space, as the specification says.
        if c == '\r' and self.pos + 1 < self.src.len() and self.src[self.pos + 1] == '\n':
            self.pos += 1
            continue
        if c == '\t' or c == '\n' or c == '\r':
            buf.append(byte(' '))
        else:
            buf.append(c)
        self.pos += 1
    return ''

-fn (&&Reader) end_tag() -> ParseError!str:
    self.pos += 2
    name := self.read_name('an element name after `</`')!
    _ = self.skip_space()
    if self.pos >= self.src.len() or self.src[self.pos] != '>':
        return self.fail('Expected `>` to end the end tag of `%{name}`.')
    if self.open.len() == 0:
        return self.fail('The end tag `</%{name}>` has no start tag.')
    want := self.open.last()
    if name != want:
        return self.fail('Expected `</%{want}>`, found `</%{name}>`.')
    self.pos += 1
    _ = self.open.pop()
    _ = self.has_text.pop()
    self.close_scope()
    return name

-- Conversion to Cyber values.

--| Parses a document and converts its root element to `T`, see `to`.
fn decode(%T type, src str) -> Error!T:
    var diag Diag = {}
    return decode(T, src, &&diag)

--| Parses a document and converts its root element to `T`. On failure, `diag` tells where and why.
fn decode(%T type, src str, diag &&Diag) -> Error!T:
    root := parse(src, ParseOptions{}, diag)!
    return to(T, &root, diag)

--| Converts an element to `T`, as Go's `encoding/xml` does without tags. `T` is a struct, and each field takes what
--| its name matches among the attributes and the child elements, by the local name without a prefix. A `_` of the
--| field also matches a `-` of the name, so `last_name` reads `<last-name>`:
--| - A field of `str`, `bool`, an integer, a float or an enum takes the attribute, or the text of the first child
--|   element when there is no attribute. Numbers and booleans (`true`, `false`, `1`, `0`) may have spaces around
--|   them, and a `str` is kept as written.
--| - A field of a struct or of `Element` takes the first child element.
--| - A field of a slice takes every child element of the name, in order, and is empty without one.
--| - The field `_text` takes the text of the element itself, as `Element.text()` gives it.
--| - An optional is `none` when nothing matches.
--|
--| A field that nothing matches takes its default value. Without one, it is `error.MissingField`. Attributes and
--| elements that no field takes are left out, and so are comments and the order of the children.
fn to(%T type, el &Element) -> ConvertError!T:
    var diag Diag = {}
    return to(T, el, &&diag)

--| `to` with a `Diag`, whose `msg` and `path` tell why and where it failed.
fn to(%T type, el &Element, diag &&Diag) -> ConvertError!T:
    diag.* = {}
    return to_el(T, el, diag) !else |err|:
        diag.path = '/' + el.name + diag.path
        return err

-- On failure, `diag.path` is the place below `el`: `''` for `el` itself.
-fn to_el(%T type, el &Element, diag &&Diag) -> ConvertError!T:
    #if T == Element:
        return el.*
    #else T == str or T == bool or T == float or T == f32:
        return scalar(T, el.text(), diag)
    #else type.is_instance_of(T, Slice):
        meta.error('`xml.to` takes a slice only as a field, found `' + type.name(T) + '`.')
    #else type.is_instance_of(T, Map):
        meta.error('`xml.to` does not support `' + type.name(T) + '`.')
    #else:
        #switch type.info(T):
            #case .struct |info|:
                -- Fields are initialized one by one. When one fails, it and the rest get zero values so that `res` is
                -- whole and is destructed as usual.
                var res T = undef
                #for 0..info.fields.len() |i|:
                    begin:
                        #field := info.fields[i]
                        -- A private field keeps a rule of its type, which a document must not set.
                        #if field.private:
                            meta.error('`xml.to` does not fill `' + type.name(T) + '`, which has the private field `' + field.name + '`.')
                        #if field.name == '_text':
                            check_text(field.type)
                        #has_default := meta.has_field_default(T, field.name)
                        if #{has_default} and !has_field(field.type, el, #{field.name}):
                            #if has_default:
                                @ptr_init(*meta.access(res, field.name), meta.field_default(T, field.name))
                        else:
                            elem := field_to(field.type, el, #{field.name}, diag) !else |err|:
                                #for i..info.fields.len() |j|:
                                    #rest := info.fields[j]
                                    @ptr_init(*meta.access(res, rest.name), zero(rest.type))
                                return err
                            @ptr_init(*meta.access(res, field.name), elem)
                return res
            #case .option:
                meta.error('`xml.to` takes an optional only as a field, found `' + type.name(T) + '`.')
            #else:
                return scalar(T, el.text(), diag)

-- `_text` holds one text: a `str`, a number, a `bool`, an enum or an optional of one.
-fn check_text(%T type):
    #if T == str or T == bool or T == float or T == f32:
        return
    #else T == Element or type.is_instance_of(T, Slice) or type.is_instance_of(T, Map):
        meta.error('The field `_text` takes a text, found `' + type.name(T) + '`.')
    #else:
        #switch type.info(T):
            #case .option |info|:
                check_text(info.child)
            #case .int:
                return
            #case .raw:
                return
            #case .enum:
                return
            #else:
                meta.error('The field `_text` takes a text, found `' + type.name(T) + '`.')

-- Whether `name` of an attribute or an element matches the field `field`, whose `_` may be written `-`.
-fn matches(name str, field str) -> bool:
    var local str = name
    if name.index(':') |i|:
        local = name[i+1..]
    if local == field:
        return true
    if local.len() != field.len() or !field.contains('_'):
        return false
    for 0..local.len() |i|:
        a, b := local[i], field[i]
        if a != b and !(b == '_' and a == '-'):
            return false
    return true

-- Whether a field of `T` named `name` finds something in `el`.
-fn has_field(%T type, el &Element, name str) -> bool:
    if name == '_text':
        return el.text().len() > 0
    #if T == Element or type.is_instance_of(T, Slice):
        return has_child(el, name)
    #else T == str:
        return has_attr(el, name) or has_child(el, name)
    #else T == bool or T == float or T == f32:
        return has_attr(el, name) or has_text_child(el, name)
    #else:
        #switch type.info(T):
            #case .option |info|:
                return has_field(info.child, el, name)
            #case .struct:
                return has_child(el, name)
            #else:
                return has_attr(el, name) or has_text_child(el, name)

-fn has_attr(el &Element, name str) -> bool:
    for el.attrs |a|:
        if !is_xmlns(a.name) and matches(a.name, name):
            return true
    return false

-- A namespace declaration, which no field takes.
-fn is_xmlns(name str) -> bool:
    return name == 'xmlns' or name.starts_with('xmlns:')

-- An empty element, as `<year/>`, holds no number: an optional is then `none` and a default is used.
-fn has_text_child(el &Element, name str) -> bool:
    for el.children |c|:
        switch c:
            case .element |e|:
                if matches(e.name, name):
                    return e.text().len() > 0
            else: pass
    return false

-fn has_child(el &Element, name str) -> bool:
    for el.children |c|:
        switch c:
            case .element |e|:
                if matches(e.name, name):
                    return true
            else: pass
    return false

-fn field_to(%T type, el &Element, name str, diag &&Diag) -> ConvertError!T:
    #if T == Element:
        return child_to(T, el, name, false, diag)
    #else T == str or T == bool or T == float or T == f32:
        return scalar_field(T, el, name, diag)
    #else type.is_instance_of(T, Slice):
        var res T = {}
        #Elem := type.of(res[0])
        k := 0
        for el.children |c|:
            switch c:
                case .element |e|:
                    if matches(e.name, name):
                        k += 1
                        v := to_el(Elem, &e, diag) !else |err|:
                            diag.path = '/%{e.name}[%{k}]' + diag.path
                            return err
                        res.append(v)
                else: pass
        return res
    #else:
        #switch type.info(T):
            #case .option |info|:
                if !has_field(info.child, el, name):
                    return none
                payload := field_to(info.child, el, name, diag)!
                return payload
            #case .struct:
                return child_to(T, el, name, false, diag)
            #else:
                return scalar_field(T, el, name, diag)

-- A field of a value that one text holds: the text of `el`, an attribute or the text of a child element.
-fn scalar_field(%T type, el &Element, name str, diag &&Diag) -> ConvertError!T:
    if name == '_text':
        text := el.text()
        #if T != str:
            if text.len() == 0:
                diag.msg = 'Missing the text of the element.'
                return error.MissingField
        return scalar(T, text, diag) !else |err|:
            diag.path = '/text()'
            return err
    for el.attrs |a|:
        if !is_xmlns(a.name) and matches(a.name, name):
            return scalar(T, a.value, diag) !else |err|:
                diag.path = '/@' + a.name
                return err
    return child_to(T, el, name, true, diag)

-- The first child element that matches `name`, converted.
-fn child_to(%T type, el &Element, name str, attrs bool, diag &&Diag) -> ConvertError!T:
    for el.children |c|:
        switch c:
            case .element |e|:
                if matches(e.name, name):
                    return to_el(T, &e, diag) !else |err|:
                        diag.path = '/' + e.name + diag.path
                        return err
            else: pass
    diag.path = ''
    diag.msg = if (attrs) 'Missing `%{name}`: no attribute or element has the name.' else 'Missing `%{name}`: no element has the name.'
    return error.MissingField

-fn scalar(%T type, s str, diag &&Diag) -> ConvertError!T:
    #if T == str:
        return s
    #else T == bool:
        switch trim_space(s):
            case 'true', '1': return true
            case 'false', '0': return false
            else: return mismatch(diag, s, 'a boolean')
    #else T == float:
        return parse_float(s, diag)
    #else T == f32:
        x := parse_float(s, diag)!
        if math.is_finite(x) and !math.is_finite(float(f32(x))):
            diag.msg = 'The number does not fit `f32`.'
            return error.Overflow
        return f32(x)
    #else:
        #switch type.info(T):
            #case .int |info|:
                x := int.parse(trim_space(s)) !else return bad_int(diag, s, T)
                #if info.bits < 64:
                    if x < -(1 << (info.bits - 1)) or x >= (1 << (info.bits - 1)):
                        return overflow(diag, T)
                return T(x)
            #case .raw |info|:
                t := trim_space(s)
                if t.len() > 1 and t[0] == '-' and is_digits(t[1..]):
                    return overflow(diag, T)
                x := parse_unsigned(if (t.len() > 0 and t[0] == '+') t[1..] else t) ?else return bad_int(diag, s, T)
                #if info.bits < 64:
                    if x >= (r64(1) << r64(info.bits)):
                        return overflow(diag, T)
                    return @bitTrunc(T, x)
                #else:
                    return x
            #case .enum:
                name := trim_space(s)
                #for 0..meta.enum_values(T).len() |i|:
                    begin:
                        #Case := meta.enum_values(T)[i]
                        if name == #{meta.enum_case(Case).name}:
                            return Case
                return mismatch(diag, s, 'a case of `%{#{type.name(T)}}`')
            #else:
                meta.error('`xml.to` does not support `' + type.name(T) + '`.')

-- Without the XML whitespace around it.
-fn trim_space(s str) -> str:
    return s.trim({' ', '\t', '\n', '\r'})

-- A float, with `INF`, `-INF` and `NaN` as XML Schema writes them.
-fn parse_float(s str, diag &&Diag) -> ConvertError!float:
    t := trim_space(s)
    switch t:
        case 'INF', '+INF': return math.inf
        case '-INF': return -math.inf
        case 'NaN': return math.nan
        else: pass
    -- Only digits, a sign, a point and an exponent, as XML Schema writes a number.
    for 0..t.len() |i|:
        c := t[i]
        if !((c >= '0' and c <= '9') or c == '+' or c == '-' or c == '.' or c == 'e' or c == 'E'):
            return mismatch(diag, s, 'a number')
    x := float.parse(t) !else return mismatch(diag, s, 'a number')
    -- A finite number too large for a float is not read as infinity.
    if !math.is_finite(x):
        return mismatch(diag, s, 'a number')
    return x

-- Not an integer, or one with too many digits for any integer type.
-fn bad_int(diag &&Diag, s str, %T type) -> ConvertError:
    t := trim_space(s)
    digits := if (t.len() > 0 and (t[0] == '-' or t[0] == '+')) t[1..] else t
    if is_digits(digits):
        return overflow(diag, T)
    return mismatch(diag, s, 'an integer')

-fn is_digits(s str) -> bool:
    if s.len() == 0:
        return false
    for 0..s.len() |i|:
        if s[i] < '0' or s[i] > '9':
            return false
    return true

-- Decimal digits as an `r64`, up to 2^64 - 1.
-fn parse_unsigned(s str) -> ?r64:
    if !is_digits(s):
        return none
    v := r64(0)
    for 0..s.len() |i|:
        d := r64(s[i] - '0')
        if v > (r64(0xffffffffffffffff) - d) / 10:
            return none
        v = v * 10 + d
    return v

-fn mismatch(diag &&Diag, s str, expected str) -> ConvertError:
    diag.msg = if (shows(s)) 'Expected %{expected}, found `%{s}`.' else 'Expected %{expected}.'
    return error.Type

-fn overflow(diag &&Diag, %T type) -> ConvertError:
    diag.msg = 'The number does not fit `%{#{type.name(T)}}`.'
    return error.Overflow

-- Whether text from the input can go in a message: at most 64 bytes with no control byte and no backtick.
-fn shows(s str) -> bool:
    if s.len() > 64:
        return false
    for 0..s.len() |i|:
        c := s[i]
        if c < 0x20 or c == 0x7f or c == '`':
            return false
        if c == 0xc2 and i + 1 < s.len() and s[i + 1] < 0xa0:
            return false
    return true

-- A value of a type that `to` supports, to fill a struct that failed part way.
-fn zero(%T type) -> T:
    #if T == str:
        return ''
    #else T == bool:
        return false
    #else T == float:
        return 0.0
    #else T == f32:
        return f32(0.0)
    #else T == Element:
        return Element{name: ''}
    #else type.is_instance_of(T, Slice):
        var res T = {}
        return res
    #else:
        #switch type.info(T):
            #case .int:
                return T(0)
            #case .raw:
                return T(0)
            #case .option:
                return none
            #case .enum:
                return #{meta.enum_values(T)[0]}
            #case .struct |info|:
                var res T = undef
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    @ptr_init(*meta.access(res, field.name), zero(field.type))
                return res
            #else:
                meta.error('`xml.to` does not support `' + type.name(T) + '`.')

-- Characters.

-fn is_space(c byte) -> bool:
    return c == ' ' or c == '\t' or c == '\n' or c == '\r'

-- The bytes that can start a name. Every byte of a character that is not ASCII is taken, which accepts a few
-- characters that the specification leaves out.
-fn is_name_start(c byte) -> bool:
    return str.is_ascii_alpha(c) or c == '_' or c == ':' or c >= 0x80

-fn is_name_char(c byte) -> bool:
    return is_name_start(c) or str.is_ascii_digit(c) or c == '-' or c == '.'

-fn is_xml_char(cp int) -> bool:
    return cp == 0x9 or cp == 0xa or cp == 0xd or (cp >= 0x20 and cp <= 0xd7ff) or
        (cp >= 0xe000 and cp <= 0xfffd) or (cp >= 0x10000 and cp <= 0x10ffff)

-fn digit_value(c byte, base int) -> ?int:
    if str.is_ascii_digit(c):
        return int(c - '0')
    if base == 16:
        if c >= 'a' and c <= 'f':
            return int(c - 'a') + 10
        if c >= 'A' and c <= 'F':
            return int(c - 'A') + 10
    return none

-- Line ends as `\n`.
-fn newlines(s str) -> str:
    if !s.contains('\r'):
        return s
    return s.replace('\r\n', '\n').replace('\r', '\n')

-fn bad_utf8_at(src str) -> int:
    var i int = 0
    while i < src.len():
        c := src[i]
        n := if (c < 0x80) 1 else if (c >> 5 == 6) 2 else if (c >> 4 == 14) 3 else if (c >> 3 == 30) 4 else 0
        if n == 0 or i + n > src.len() or !str.is_utf8(src[i..i+n].span()):
            return i
        i += n
    return src.len()

-- Serializing.

--| Returns the XML of `el` and everything inside it. See `encode(el, opts)`.
fn encode(el Element) -> EncodeError!str:
    return encode(el, EncodeOptions{})

--| Returns the XML of `el` and everything inside it.
--| - Text escapes `&`, `<` and `>`. Attribute values escape `&`, `<`, `"`, tabs and line ends, so they read back the
--|   same.
--| - An empty element is written `<a/>`.
--| - A name that is not an XML name, a comment with `--` and a character that XML cannot hold are `error.Invalid`.
fn encode(el Element, opts EncodeOptions) -> EncodeError!str:
    var buf []byte = {}
    if opts.declaration:
        buf.append('<?xml version="1.0" encoding="UTF-8"?>'.span())
        if opts.indent.len() > 0:
            buf.append(byte('\n'))
    write_element(&&buf, &el, &opts, 0, opts.indent.len() > 0)!
    return str(buf)

-- `indent` is off inside an element with text, so that no whitespace goes into text at any depth.
-fn write_element(buf &&[]byte, el &Element, opts &EncodeOptions, depth int, indent bool) -> EncodeError!void:
    if !is_name(el.name):
        return error.Invalid
    buf.append(byte('<'))
    buf.append(el.name.span())
    for el.attrs |a|:
        if !is_name(a.name) or (a.name.starts_with('xmlns:') and a.value.len() == 0):
            return error.Invalid
        buf.append(byte(' '))
        buf.append(a.name.span())
        buf.append('="'.span())
        escape(buf, a.value, true)!
        buf.append(byte('"'))
    if el.children.len() == 0:
        buf.append('/>'.span())
        return
    buf.append(byte('>'))
    -- Indent only an element without text, so that no whitespace goes into text.
    var has_text bool = false
    for el.children |n|:
        switch n:
            case .text: has_text = true
            else: pass
    pretty := indent and !has_text
    for el.children |n|:
        if pretty:
            buf.append(byte('\n'))
            for 0..depth + 1:
                buf.append(opts.indent.span())
        switch n:
            case .element |c|: write_element(buf, &c, opts, depth + 1, pretty)!
            case .text |s|: escape(buf, s, false)!
            case .comment |s|:
                if s.contains('--') or s.ends_with('-'):
                    return error.Invalid
                check_chars(s)!
                buf.append('<!--'.span())
                buf.append(s.span())
                buf.append('-->'.span())
    if pretty:
        buf.append(byte('\n'))
        for 0..depth:
            buf.append(opts.indent.span())
    buf.append('</'.span())
    buf.append(el.name.span())
    buf.append(byte('>'))

-fn escape(buf &&[]byte, s str, attr bool) -> EncodeError!void:
    check_chars(s)!
    var plain int = 0
    for 0..s.len() |i|:
        c := s[i]
        rep := switch c:
            case '&' => '&amp;'
            case '<' => '&lt;'
            case '>' => if (attr) '' else '&gt;'
            case '"' => if (attr) '&quot;' else ''
            case '\t' => if (attr) '&#9;' else ''
            case '\n' => if (attr) '&#10;' else ''
            case '\r' => '&#13;'
            else => ''
        if rep.len() > 0:
            buf.append(s[plain..i].span())
            buf.append(rep.span())
            plain = i + 1
    buf.append(s[plain..].span())

-- Characters that XML cannot hold, even escaped: control characters other than tab and line ends.
-fn check_chars(s str) -> EncodeError!void:
    for 0..s.len() |i|:
        c := s[i]
        if c < 0x20 and c != '\t' and c != '\n' and c != '\r':
            return error.Invalid
        if c == 0xef and i + 2 < s.len() and s[i+1] == 0xbf and (s[i+2] == 0xbe or s[i+2] == 0xbf):
            return error.Invalid
    if !str.is_utf8(s.span()):
        return error.Invalid

-- An XML name with at most one `:` between a prefix and a local name.
-fn is_name(s str) -> bool:
    if s.len() == 0 or !is_name_start(s[0]) or !qname_ok(s) or !str.is_utf8(s.span()):
        return false
    for 1..s.len() |i|:
        if !is_name_char(s[i]):
            return false
    return true
