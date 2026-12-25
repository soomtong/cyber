-- An inverted index maps each word to the documents that hold it, and to where it is in each. It is the data structure
-- behind full text search: a query looks up its words in the index instead of reading every document. The documents
-- are the text files under the given files and directories, or a few built-in ones without them. Then each line of
-- the input is a query:
--   cyber examples/inverted_index.cy docs
--   echo 'error set' | cyber examples/inverted_index.cy docs examples
--   cyber examples/inverted_index.cy
-- A query has words that a document must all hold (`hash map`), words in quotes that must come in that order
-- (`"hash map"`), and words after `-` that it must not hold (`keeps -tree`). Case does not matter. The documents that
-- match are ranked by tf-idf: a word counts more where it is frequent, and more when few documents have it.
use math
use os
use regex

-- The documents of a run without arguments.
const Samples = [_]str{
    'An array keeps its elements next to each other, so the element at an index is found at once.',
    'A linked list keeps each element in a node that points to the next node. Finding an element walks the list.',
    'A hash map finds the value of a key at once on average: the hash of the key picks the place to look.',
    'A binary search tree keeps its keys in order. Finding a key takes a path from the root down the tree.',
    'An inverted index is a hash map from each word to the documents that hold it, like the index of a book.',
}

const MaxShown = 10

-- Where one word is in one document.
type Posting:
    doc int
    -- The places of the word in the document, counted in words, in order.
    at []int

type Doc:
    name str
    text str
    -- The byte where each word of the text starts.
    starts []int

type Index:
    docs  []Doc
    -- The postings of each word, in the order of their documents.
    words Map[str, []Posting]
    -- A word: a run of letters, digits and `_` in any script.
    word regex.Regex
    -- A part of a query: `"a phrase"`, `-word` or `word`. A `-` inside a word (`e-mail`) is no exclusion.
    part regex.Regex

fn new_index() -> !Index:
    return {docs: {}, words: {}, word: regex.compile(`\w+`)!, part: regex.compile(`"([^"]*)"|(?:^|\s)-(\w+)|(\w+)`)!}

fn (&&Index) add(name str, text str):
    doc := self.docs.len()
    var starts []int = {}
    for self.word.find_all(text) |i, m|:
        starts += m.start
        postings := self.words.get_or_put(m.text.lower(), {})
        if postings.len() == 0 or postings.last().doc != doc:
            postings.append(Posting{doc: doc, at: {}})
        postings[postings.len() - 1].at.append(i)
    self.docs += Doc{name: name, text: text, starts: starts}

-- The posting of `word` in document `doc`.
fn (&Index) posting(word str, doc int) -> ?Posting:
    for self.words.get(word) ?else {} |p|:
        if p.doc == doc:
            return p
    return none

-- The places where `phrase` starts, for each document that has it.
fn (&Index) find(phrase []str) -> Map[int, []int]:
    found := Map[int, []int]{}
    for self.words.get(phrase[0]) ?else {} |first|:
        for first.at |p|:
            if self.follows(phrase, first.doc, p):
                found.get_or_put(first.doc, {}).append(p)
    return found

-- Whether the rest of `phrase` comes right after place `p` of document `doc`.
fn (&Index) follows(phrase []str, doc int, p int) -> bool:
    for 1..phrase.len() |k|:
        posting := self.posting(phrase[k], doc) ?else return false
        if !posting.at.contains(p + k):
            return false
    return true

-- A query: phrases that a document must all have, and words that it must not. A word alone is a phrase of one.
type Query:
    phrases [][]str
    without []str

fn (&Index) parse(line str) -> Query:
    var q Query = {phrases: {}, without: {}}
    for self.part.captures_all(line) |c|:
        if c.get(1) |quoted|:
            var phrase []str = {}
            for self.word.find_all(quoted.text) |m|:
                phrase += m.text.lower()
            if phrase.len() > 0:
                q.phrases += phrase
        else c.get(2) |word|:
            q.without += word.text.lower()
        else:
            q.phrases += []str{c[3].lower()}
    return q

type Hit:
    doc   int
    score float
    -- The first place of the first phrase.
    at    int

fn (&Index) search(q &Query) -> []Hit:
    var hits []Hit = {}
    if q.phrases.len() == 0:
        return hits
    places := Array[Map[int, []int]]{}
    for q.phrases |phrase|:
        places << self.find(phrase)
    -- In the order of the documents, so that the stable sort keeps it among equal scores.
    for 0..self.docs.len() |doc|:
        first := places[0].get(doc) ?else continue
        score := 0.0
        for places |&found|:
            starts := found.get(doc) ?else:
                score = -1.0
                break
            tf := float(starts.len()) / float(self.docs[doc].starts.len())
            idf := math.ln(float(self.docs.len()) / float(found.size()))
            score += tf * idf
        for q.without |word|:
            if self.posting(word, doc) != none:
                score = -1.0
        if score >= 0:
            hits += Hit{doc: doc, score: score, at: first[0]}
    hits.sort_by_key(|h| -h.score)
    return hits

-- The line of the text that holds word `at`, with its number.
fn (&Doc) line_of(at int) -> str:
    pos := self.starts[at]
    start := (self.text[..pos].last_index('\n') ?else -1) + 1
    end := pos + (self.text[pos..].index('\n') ?else self.text.len() - pos)
    line_no := self.text[..start].count('\n') + 1
    return 'line %{line_no}: %{self.text[start..end].trim()}'

fn (&Index) show(line str):
    q := self.parse(line)
    hits := self.search(&q)
    if hits.len() == 0:
        print('No document matches.')
        return
    print('%{hits.len()} matching, best first:')
    for hits[..min(hits.len(), MaxShown)] |h|:
        doc := &self.docs[h.doc]
        print('  %{doc.name} (%{h.score.fmt({digits: 3})})  %{doc.line_of(h.at)}')

fn min(a int, b int) -> int:
    return if (a < b) a else b

-- Adds the text files at `p`, which is a file or a directory. A file that is not UTF-8 is taken as binary and left out.
-- In a directory, files and directories whose names start with `.` are left out too. A directory that cannot be read
-- is left out with a message.
fn (&&Index) add_path(p str):
    dir := os.open_dir(p) !else:
        self.add_file(p)
        return
    var paths []str = {}
    walker := dir.walk()
    while true:
        -- After an error, the walk goes on with the rest.
        next := walker.next() !else |err|:
            eprint('Can not read a directory under `%{p}`: %{err}')
            continue
        e := next ?else break
        if e.kind == .file and !hidden(e.path):
            paths += p + '/' + e.path
    paths.sort()
    for paths |path|:
        self.add_file(path)

fn hidden(path str) -> bool:
    for path.split('/') |part|:
        if part.starts_with('.'):
            return true
    return false

fn (&&Index) add_file(path str):
    text := os.read_file(path) !else |err|:
        if err != error.Unicode:
            eprint('Can not read `%{path}`: %{err}')
        return
    self.add(path, text)

fn main() -> !void:
    index := new_index()!
    args := os.args()[1..]
    if args.len() == 0:
        for Samples |i, text|:
            index.add('sample %{i + 1}', text)
    for args |p|:
        if !os.file_exists(p):
            eprint('`%{p}` does not exist.')
            os.exit(1)
        index.add_path(p)
    print('%{index.docs.len()} documents, %{index.words.size()} words.')
    while os.input('search> ')! |line|:
        if line.trim().len() > 0:
            index.show(line)
