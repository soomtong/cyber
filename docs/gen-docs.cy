#!cyber

-- Usage: ./gen-docs.cy
-- Import styles instead of inlining: ./gen-docs.cy -import-style
-- Override version string: `-version`

-- 1. First generates `api.html` from `api_template.html`.
-- 2. Generates single `docs.html` from `docs.md`.
-- 3. Generates `std-html/`, a page for each module page of `docs/std`. The site serves it as `std/`.
--    CSS/JS are also embedded into the docs.html.
-- NOTE: docs.md does not handle custom header ids since Github md doesn't support it.

use cy
use os
use path
use meta
use math
use md '../src/tools/md4c.cy'

args := os.parse_args({'version', 'import-style', 'skip-api'})
version := args.get('version') ?else 'DEV'
skip_api := args.contains('skip-api')
import_style := args.get('import-style') != none

-- `path` splits at `/` only, and on Windows the path of this script has `\`.
curDir := path.dir(if (meta.system() == .windows) meta.mod_uri().replace('\\', '/') else meta.mod_uri())
user_css = '<link rel="stylesheet" href="./style.css">'
if !import_style:
    css := os.read_file('%{curDir}/style.css')!
    user_css = '<style>%{css}</style>'
site_js = os.read_file('%{curDir}/site.js')!
highlight_setup = os.read_file('%{curDir}/highlight-cy.js')!

if !skip_api:
    gen_api_docs(version)!

src := os.read_file('%{curDir}/docs.md')!
csrc := str.initz(src)

render(csrc)

-- The contents: each chapter (level 1) with its sections (level 2).
toc_parts := []str{}
chapter_open := false
for navItems |item|:
    if item.level == 1:
        if chapter_open:
            toc_parts += '</ul></li>'
        toc_parts += '<li><a href="#%{item.id}">%{item.html}</a><ul>'
        chapter_open = true
    else chapter_open:
        toc_parts += '<li><a href="#%{item.id}">%{item.html}</a></li>'
if chapter_open:
    toc_parts += '</ul></li>'

hljsJS := os.read_file('%{curDir}/highlight.min.js')!

toc_links := toc_parts.join('\n')
manual_out := out
html := """<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Cyber Manual</title>
    <meta name="description" content="The reference manual of Cyber, a statically typed scripting language on a bytecode VM.">
    %{theme_script}
    %{user_css}
</head>
<body data-playground="play/">
%{topbar('manual', version, '')}
<aside class="sidebar">
    <div class="search">
        <input id="search-input" type="search" placeholder="Search the manual" autocomplete="off" spellcheck="false" aria-label="Search the manual">
        <kbd>/</kbd>
    </div>
    <div id="search-results" class="search-results"></div>
    <nav class="toc" aria-label="Contents">
        <ul>
        %{toc_links}
        </ul>
    </nav>
</aside>
<main>
    %{manual_out}
</main>
<script>%{hljsJS}</script>
<script>%{highlight_setup}</script>
<script>%{site_js}</script>
</body>
</html>"""
-- print out
os.write_file('%{curDir}/docs.html', html)!
gen_std_pages(curDir, version, hljsJS, if (import_style) '<link rel="stylesheet" href="../style.css">' else user_css)!
print('Done.')

--| Renders Markdown into `out`, and its headings into `navItems`.
fn render(csrc str):
    parser := md.PARSER{
        enter_block: enterBlock,
        leave_block: leaveBlock,
        enter_span: enterSpan,
        leave_span: leaveSpan,
        text: text,
        abi_version: 0,
        flags: md.FLAG_TABLES,
    }
    res := md.md_parse(csrc.ptr, as csrc.len(), &parser, none)
    if res != 0:
        eprint('parse error: %{res}')
        os.exit(1)

--| Writes `std-html/<module>.html` for each page of `docs/std`, and `std-html/index.html` for its README.
--| The pages are one directory below the rest of the site.
fn gen_std_pages(curDir str, version str, hljs str, css str) -> !void:
    out_dir := '%{curDir}/std-html'
    os.create_dir_all(out_dir)!

    names := []str{}
    for os.read_dir('%{curDir}/std')! |e|:
        if e.name.ends_with('.md') and e.name != 'README.md':
            names += e.name[..e.name.len() - 3]
    names.sort(|a, b| a < b)

    std_page = true
    pages := []str{'index'}
    for names |name|:
        pages += name
    for pages |page|:
        source := if (page == 'index') 'README' else page
        out = ''
        navItems = {}
        idCounts = {}
        render(str.initz(os.read_file('%{curDir}/std/%{source}.md')!))

        -- The contents: every module page, and the sections of this one below its name.
        toc_parts := []str{}
        for pages |other|:
            label := if (other == 'index') 'Modules' else other
            if other != page:
                toc_parts += '<li><a href="%{other}.html">%{label}</a></li>'
                continue
            top := ''
            subs := ''
            for navItems |item|:
                if item.level == 1:
                    top = item.id
                else:
                    subs += '<li><a href="#%{item.id}">%{item.html}</a></li>'
            toc_parts += '<li class="open"><a href="#%{top}">%{label}</a><ul>%{subs}</ul></li>'
        os.write_file('%{out_dir}/%{page}.html', std_html(page, version, toc_parts.join('\n'), hljs, css))!
    std_page = false

fn std_html(page str, version str, toc_links str, hljs str, css str) -> str:
    title := if (page == 'index') 'Cyber Modules' else '%{page} - Cyber Modules'
    return """<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>%{title}</title>
    <meta name="description" content="The standard modules of Cyber: what each is for, what goes wrong, and programs that use it.">
    %{theme_script}
    %{css}
</head>
<body>
%{topbar('modules', version, '../')}
<aside class="sidebar">
    <div class="search">
        <input id="search-input" type="search" placeholder="Search this page" autocomplete="off" spellcheck="false" aria-label="Search this page">
        <kbd>/</kbd>
    </div>
    <div id="search-results" class="search-results"></div>
    <nav class="toc" aria-label="Contents">
        <ul>
        %{toc_links}
        </ul>
    </nav>
</aside>
<main>
    %{out}
</main>
<script>%{hljs}</script>
<script>%{highlight_setup}</script>
<script>%{site_js}</script>
</body>
</html>"""

--| A link of a module page as the site serves it. The pages link each other and files of the repository, so that
--| the same links work on GitHub.
fn site_href(href str) -> str:
    if href.contains('://') or href.starts_with('#'):
        return href
    if !std_page:
        return href.replace('std/README.md', 'std/index.html')
    if href.starts_with('../../'):
        return 'https://github.com/soomtong/cyber/blob/master/' + href[6..]
    return href.replace('README.md', 'index.html').replace('.md', '.html')

-- Sets the theme before the first paint: the stored choice, or else the system setting.
const theme_script = "<script>(function(){var t;try{t=localStorage.getItem('cyber-theme')}catch(e){}if(t!=='light'&&t!=='dark'){t=window.matchMedia&&matchMedia('(prefers-color-scheme: light)').matches?'light':'dark'}document.documentElement.dataset.theme=t})()</script>"

--| The bar at the top of each page. `current` is the page that is marked: `manual`, `modules` or `api`.
--| `root` leads from the page to the top of the site.
fn topbar(current str, version str, root str) -> str:
    manual_c := if (current == 'manual') ' class="current"' else ''
    api_c := if (current == 'api') ' class="current"' else ''
    modules_c := if (current == 'modules') ' class="current"' else ''
    return """<header class="topbar">
    <button id="menu-button" class="icon-button" type="button" aria-label="Contents">&#9776;</button>
    <a class="brand" href="%{root}index.html">Cyber</a>
    <span class="version">%{version}</span>
    <nav aria-label="Site">
        <a href="%{root}docs.html"%{manual_c}>Manual</a>
        <a href="%{root}std/index.html"%{modules_c}>Modules</a>
        <a href="%{root}play/tour.html">Tour</a>
        <a href="%{root}play/">Playground</a>
        <a href="%{root}api.html"%{api_c}>API</a>
        <a href="https://github.com/soomtong/cyber" target="_blank" rel="noopener">GitHub</a>
    </nav>
    <span class="spacer"></span>
    <button id="theme-button" class="icon-button" type="button" aria-label="Switch between the dark and the light theme" title="Theme">&#9680;</button>
</header>"""

global out str = ''
global htmlContent str = ''
global textContent str = ''
global state State = .main
global parsing_toc bool = false
global tocLinks []Link = {}
global navItems []NavItem = {}
global bufContent bool = false
global user_css str = ''
global site_js str = ''
global highlight_setup str = ''

-- Set while the pages of `docs/std` are rendered. Their links are rewritten by `site_href`.
global std_page bool = false

-- Maps id names to the next unique count from 1.
-- Mimics Githubs duplicate header id generation.
global idCounts Map[str, int] = {}

type State enum:
    case main
    case header
    case html

type Link:
    href  str
    title str
    text  str

--| A heading of the manual for the contents in the sidebar.
type NavItem:
    level int
    id    str
    html  str

--| Escapes text for HTML. md4c passes the text of the document as it is written.
fn escape_html(s str) -> str:
    if !s.contains('&') and !s.contains('<') and !s.contains('>'):
        return s
    return s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')

--| A title without the period that ends the headings of `docs.md`.
fn heading_title(html str) -> str:
    if html.ends_with('.'):
        return html[..html.len() - 1]
    return html

fn resetState():
    state = State.main
    bufContent = false

#[extern]
fn enterBlock(block_t md.BLOCKTYPE, detail_p Ptr[void], userdata Ptr[void]) -> i32:
    if parsing_toc:
        switch block_t:
            case md.BLOCK_HTML:
                textContent = ''
                bufContent = true
                return 0
            case md.BLOCK_UL: return 0
            case md.BLOCK_LI: return 0
            else:
                print('unsupported enter block %{block_t}')
                return 1
        return 0

    switch block_t:
        case md.BLOCK_DOC: 
            return 0
        case md.BLOCK_QUOTE:
            out += '<blockquote>'
            return 0 
        case md.BLOCK_TABLE:
            out += '<table>'
            return 0 
        case md.BLOCK_THEAD:
            out += '<thead>'
            return 0 
        case md.BLOCK_TBODY:
            out += '<tbody>'
            return 0 
        case md.BLOCK_TR:
            out += '<tr>'
            return 0 
        case md.BLOCK_TH:
            out += '<th>'
            return 0 
        case md.BLOCK_TD:
            out += '<td>'
            return 0 
        case md.BLOCK_H:
            textContent = ''
            htmlContent = ''
            state = State.header
            bufContent = true
            return 0
        case md.BLOCK_P:
            out += '<p>'
            return 0
        case md.BLOCK_CODE:
            detail := as[Ptr[md.BLOCK_CODE_DETAIL]] detail_p
            lang := get_attr_text(detail.lang)
            out += '<pre><code class="language-%{lang}">'
            return 0
        case md.BLOCK_UL:
            out += '<ul>\n'
            return 0
        case md.BLOCK_OL:
            out += '<ol>\n'
            return 0
        case md.BLOCK_LI:
            out += '<li>'
            return 0
        case md.BLOCK_HTML:
            return 0
        else:
            print('unsupported enter block %{block_t}')
            return 1

#[extern]
fn leaveBlock(block_t md.BLOCKTYPE, detail_p Ptr[void], userdata Ptr[void]) -> i32:
    if parsing_toc:
        if block_t == md.BLOCK_HTML:
            if textContent.starts_with('<!--') and textContent.contains('TOC-END'):
                parsing_toc = false
            resetState()
        return 0

    switch block_t:
        case md.BLOCK_DOC:
            return 0
        case md.BLOCK_QUOTE:
            out += '</blockquote>'
            return 0 
        case md.BLOCK_TABLE:
            out += '</table>'
            return 0 
        case md.BLOCK_THEAD:
            out += '</thead>'
            return 0 
        case md.BLOCK_TBODY:
            out += '</tbody>'
            return 0 
        case md.BLOCK_TR:
            out += '</tr>'
            return 0 
        case md.BLOCK_TH:
            out += '</th>'
            return 0 
        case md.BLOCK_TD:
            out += '</td>'
            return 0 
        case md.BLOCK_H:
            detail := as[Ptr[md.BLOCK_H_DETAIL]] detail_p
            textContent = textContent.trim(' \n')

            id := textContent.replace(' ', '-')
            id = id.replace('.', '')
            id = id.replace('/', '')
            id = id.replace('$', '')
            id = id.replace('[', '')
            id = id.replace(']', '')
            id = id.replace('#', '')
            id = id.lower()
            if idCounts.get(id) |count|:
                newId := '%{id}-%{count}'
                idCounts[id] = 1 + idCounts[id]
                id = newId
            else:
                idCounts[id] = 1

            if id == 'table-of-contents':
                parsing_toc = true
            else:
                title := heading_title(htmlContent)
                level := int(detail.level)
                if level <= 2:
                    navItems += {level: level, id: id, html: title}
                out += '<h%{level} id="%{id}"><a class="anchor" href="#%{id}" aria-hidden="true" tabindex="-1">#</a>%{title}</h%{level}>\n'

            resetState()
            return 0
        case md.BLOCK_P:
            out += '</p>\n'
            return 0
        case md.BLOCK_CODE:
            out += '</code></pre>\n'
            return 0
        case md.BLOCK_UL:
            out += '</ul>\n'
            return 0
        case md.BLOCK_OL:
            out += '</ol>\n'
            return 0
        case md.BLOCK_LI:
            out += '</li>\n'
            return 0
        case md.BLOCK_HTML:
            return 0
        else:
            print('unsupported leave block %{block_t}')
            return 1

#[extern]
fn enterSpan(span_t md.SPANTYPE, detail_p Ptr[void], userdata Ptr[void]) -> i32:
    switch span_t:
        case md.SPAN_EM:
            out += '<em>'
            return 0
        case md.SPAN_STRONG:
            out += '<strong>'
            return 0
        case md.SPAN_CODE:
            if bufContent:
                htmlContent += '<code>'
            else:
                out += '<code>'
            return 0
        case md.SPAN_A:
            detail := as[Ptr[md.SPAN_A_DETAIL]] detail_p

            var href str = get_attr_text(detail.href)
            title := get_attr_text(detail.title)

            if parsing_toc:
                tocLinks += {href: href, title: title, text: ''}
                textContent = ''
                bufContent = true
                return 0

            out += '<a href="%{site_href(href)}" title="%{title}">'
            return 0
        else:
            print('unsupported enter span %{span_t}')
            return 1

#[extern]
fn leaveSpan(span_t md.SPANTYPE, detail Ptr[void], userdata Ptr[void]) -> i32:
    switch span_t:
        case md.SPAN_EM:
            out += '</em>'
            return 0
        case md.SPAN_STRONG:
            out += '</strong>'
            return 0
        case md.SPAN_CODE:
            if bufContent:
                htmlContent += '</code>'
            else:
                out += '</code>'
            return 0
        case md.SPAN_A:
            if parsing_toc:
                bufContent = false
                tocLinks[tocLinks.len()-1].text = textContent
                return 0

            out += '</a>'
            return 0
        else:
            print('unsupported leave span %{span_t}')
            return 1

#[extern]
fn text(text_t md.SPANTYPE, ptr Ptr[byte], len r32, userdata Ptr[void]) -> i32:
    s := str(ptr[0..len])
    -- An entity (`&amp;`) and inline HTML are already HTML. Everything else is text.
    h := if (text_t == md.TEXT_ENTITY or text_t == md.TEXT_HTML) s else escape_html(s)
    if bufContent:
        textContent += s
        htmlContent += h
    else:
        out += h
    return 0

fn get_attr_text(attr md.ATTRIBUTE) -> str:
    if attr.size == 0:
        return ''
    return str(attr.text[0..attr.size])

type ModulePair:
    path    str
    section str

fn func_params_text(parse_res &cy.ParseResult, param_nodes []^cy.Node) -> str:
    params := []str{}
    for param_nodes |param_n|:
        param := param_n.!func_param
        param_t := ''
        if param.type |spec|:
            param_t = ' <span class="type">%{parse_res.node_text(spec)}</span>'

        scope_s := if (param.scope_param) '<span class="keyword">scope</span> ' else ''
        name := '%{scope_s}%{parse_res.node_text(param.name_type)}'
        params += '%{name}%{param_t}'
    return params.join(', ')

fn gen_func_decl(parse_res &cy.ParseResult, id str, decl cy.FuncDecl, tparams_s str, docs str) -> str:
    if decl.hidden: return ''

    name := decl.name.name()
    ret_s := ''
    if decl.ret |ret|:
        scope_s := if (decl.scope_ret) '<span class="keyword">scope</span> ' else ''
        ret_s = '-> %{scope_s}<span class="type">' + parse_res.node_text(decl.ret.?) + '</span>'

    if decl.sig_t == .method:
        params_s := func_params_text(parse_res, decl.params[1..])

        self := decl.params[0].!func_param
        self_scope_s := if (self.scope_param) '<span class="keyword">scope</span> ' else ''
        self_t := '%{self_scope_s}%{parse_res.node_text(self.type.?)}'
        id_s := if (id.len() > 0) ' id="%{id}"' else ''
        return '<blockquote%{id_s}><code><span class="keyword">fn</span> (<span class="type">%{self_t}</span>) <span class="decl">%{name}</span>%{tparams_s}(%{params_s}) %{ret_s}</code><br />%{docs}</blockquote>'
    else:
        parent_s := ''
        if decl.parent |parent|:
            parent_s = '<span class="type">%{parse_res.node_text(parent)}</span>::'
        params_s := func_params_text(parse_res, decl.params)
        return '<blockquote id="%{id}"><code><span class="keyword">fn</span> %{parent_s}<span class="decl">%{name}</span>%{tparams_s}(%{params_s}) %{ret_s}</code><br />%{docs}</blockquote>'

fn gen_mods_nav(group_name str, mods []ModulePair) -> str:
    res := '<div class="sub-title">%{group_name}</div>'
    res += '<ul>'
    for mods |m|:
        res += '<li><a href="#%{m.section}">mod %{m.section}</a></li>'
    res += '</ul>'
    return res

global decl_ids Map[^cy.Node, int] = {}
global next_decl_id int = 1

fn gen_index_entry(entry IndexEntry) -> str:
    base_stmt := entry.stmt
    if meta.choice_tag(base_stmt.*) == .template:
        template := base_stmt.!template
        base_stmt = template.child_decl

    id := 'decl%{decl_ids[base_stmt]}'
    kind := ''

    switch base_stmt.*:
        case .func_decl |decl|:
            kind = 'fn'

        case .const_decl |decl|:
            kind = 'const'

        case .global_decl |decl|:
            kind = 'global'

        case .type_alias_decl:
            return '<div><code><a href="#%{id}"><span class="keyword">type</span> %{entry.name} =</a></code></div>'

        case .enum_decl
        case .trait_decl
        case .custom_type_decl
        case .struct_decl
        case .cunion_decl
        case .type_const_decl:
            kind = 'type'

        else:
            panic('unexpected')

    child_syms := ''
    if entry.children.len() > 0:
        child_syms = ' (%{entry.children.len()})'

    return '<div><code><a href="#%{id}"><span class="keyword">%{kind}</span> %{entry.name}</a>%{child_syms}</code></div>'

type IndexEntry:
    stmt ^cy.Node
    name str

    -- For type declaration children.
    children []^cy.Node = {}

fn symbol_order(stmt ^cy.Node) -> int:
    base_stmt := stmt
    if meta.choice_tag(stmt.*) == .template:
        template := stmt.!template
        base_stmt = template.child_decl

    switch base_stmt.*:
        case .func_decl: return 2
        case .const_decl: return 0
        case .global_decl: return 1
        case .type_alias_decl
        case .trait_decl
        case .custom_type_decl
        case .struct_decl
        case .enum_decl
        case .type_const_decl
        case .cunion_decl: return 3
        else:
            panic('unexpected')

fn get_base_type(node ^cy.Node) -> ^cy.Node:
    switch node.*:
        case .ident:
            return node
        case .generic_expand |n|:
            return get_base_type(n.left)
        case .borrow |n|:
            return get_base_type(n.child)
        case .ex_borrow |n|:
            return get_base_type(n.child)
        case .ref |n|:
            return get_base_type(n.child)
        else:
            panic('unsupported %{meta.choice_tag(node.*)}')

fn gen_mods_content(cur_dir str, mods []ModulePair) -> !str:
    res := ''
    for mods |m|:
        eprint('gen docs for: %{m.path}')
        src := os.read_file('%{cur_dir}/%{m.path}')!

        parse_res := cy.parse(src)
        stmts := parse_res.root.?.!root.stmts
        gen := '<h1 id="%{m.section}"><code><span class="keyword">mod</span> <span class="decl">%{m.section}</span></code></h1>'

        index_entries := []IndexEntry{}
        type_to_entry := Map[str, int]{}

        for stmts |stmt|:
            base_stmt := stmt
            if meta.choice_tag(stmt.*) == .template:
                template := stmt.!template
                base_stmt = template.child_decl

            decl_ids[base_stmt] = next_decl_id
            next_decl_id += 1

            switch base_stmt.*:
                case .func_decl |decl|:
                    if decl.hidden:
                        continue
                    if decl.sig_t == .method:
                        rec_t := decl.params[0].!func_param.type.?
                        rec_t = get_base_type(rec_t)
                        entry_id := type_to_entry.get(rec_t.name()) ?else:
                            panic('Missing type entry. %{rec_t.name()}')
                        index_entries[entry_id].children += base_stmt
                        continue

                    if decl.parent |parent|:
                        parent = get_base_type(parent)
                        entry_id := type_to_entry.get(parent.name()) ?else:
                            panic('Missing type entry. %{parent.name()}')
                        index_entries[entry_id].children += base_stmt
                        continue

                    index_entries += {stmt: stmt, name: decl.name.name()}

                case .const_decl |decl|:
                    if decl.hidden:
                        continue
                    if decl.parent |parent|:
                        parent = get_base_type(parent)
                        entry_id := type_to_entry.get(parent.name()) ?else:
                            panic('Missing type entry. %{parent.name()}')
                        index_entries[entry_id].children += base_stmt
                        continue
                    index_entries += {stmt: stmt, name: decl.name.name()}

                case .global_decl |decl|:
                    if decl.parent |parent|:
                        parent = get_base_type(parent)
                        entry_id := type_to_entry.get(parent.name()) ?else:
                            panic('Missing type entry. %{parent.name()}')
                        index_entries[entry_id].children += base_stmt
                        continue
                    index_entries += {stmt: stmt, name: decl.name.name()}

                case .type_alias_decl |decl|:
                    if decl.parent |parent|:
                        parent = get_base_type(parent)
                        entry_id := type_to_entry.get(parent.name()) ?else:
                            panic('Missing type entry. %{parent.name()}')
                        index_entries[entry_id].children += base_stmt
                        continue
                    index_entries += {stmt: stmt, name: decl.name.name()}

                case .cunion_decl |decl|:
                    entry_id := index_entries.len()
                    index_entries += {stmt: stmt, name: decl.name.name()}
                    type_to_entry[decl.name.name()] = entry_id

                case .type_const_decl |decl|:
                    entry_id := index_entries.len()
                    index_entries += {stmt: stmt, name: decl.name.name()}
                    type_to_entry[decl.name.name()] = entry_id

                case .enum_decl |decl|:
                    entry_id := index_entries.len()
                    index_entries += {stmt: stmt, name: decl.name.name()}
                    type_to_entry[decl.name.name()] = entry_id

                case .trait_decl |decl|:
                    entry_id := index_entries.len()
                    index_entries += {stmt: stmt, name: decl.name.name()}
                    type_to_entry[decl.name.name()] = entry_id

                case .custom_type_decl |decl|:
                    entry_id := index_entries.len()
                    index_entries += {stmt: stmt, name: decl.name.name()}
                    type_to_entry[decl.name.name()] = entry_id

                case .struct_decl |decl|:
                    entry_id := index_entries.len()
                    index_entries += {stmt: stmt, name: decl.name.name()}
                    type_to_entry[decl.name.name()] = entry_id

                else:
                    continue

        -- Sort based on symbol kind then natural order.
        index_entries.sort(|a, b|):
            a_sym := symbol_order(a.stmt)
            b_sym := symbol_order(b.stmt)
            if a_sym < b_sym:
                return true
            if a_sym > b_sym:
                return false
            return a.name.lower().compare(b.name.lower()) == .lt

        column_size := index_entries.len()/4
        if index_entries.len()%4 != 0:
            column_size += 1

        gen += '<table class="index-table"><tbody><tr>'

        -- First double column.
        gen += '<td>'
        gen += '<div class="double">'
        gen += '<div>'
        for index_entries[0..column_size] |stmt|:
            gen += gen_index_entry(stmt)
        gen += '</div>'

        i := column_size
        end := math.min(i + column_size, index_entries.len())
        gen += '<div>'
        for index_entries[i..end] |stmt|:
            gen += gen_index_entry(stmt)
        gen += '</div>'
        gen += '</div>'
        gen += '</td>'

        -- Second double column.
        gen += '<td>'
        gen += '<div class="double">'
        i = end
        end = math.min(i + column_size, index_entries.len())
        gen += '<div>'
        for index_entries[i..end] |stmt|:
            gen += gen_index_entry(stmt)
        gen += '</div>'

        end = math.min(i + column_size, index_entries.len())
        gen += '<div>'
        gen += '<div>'
        i = end
        end = math.min(i + column_size, index_entries.len())
        for index_entries[i..end] |stmt|:
            gen += gen_index_entry(stmt)
        gen += '</div>'
        gen += '</div>'
        gen += '</td>'
        gen += '</tr></tbody></table>'

        -- Generate each declaration entry.
        for index_entries |entry|:
            gen += gen_decl(entry.stmt, &parse_res)

            -- Order: type level decls, then methods.
            entry.children.sort(|a, b|):
                a_method := meta.choice_tag(a.*) == .func_decl and a.!func_decl.sig_t == .method
                b_method := meta.choice_tag(b.*) == .func_decl and b.!func_decl.sig_t == .method
                if !a_method and b_method:
                    return true
                if a_method and !b_method:
                    return false
                return a.decl_name().lower().compare(b.decl_name().lower()) == .lt

            for entry.children |child|:
                gen += gen_decl(child, &parse_res)

        res += gen
    return res 

fn gen_api_docs(version str) -> !void:
    core_mods := []ModulePair{
        {path: '../src/builtins/core.cy', section: 'core'},
        {path: '../src/builtins/c.cy', section: 'c'},
        {path: '../src/builtins/cy.cy', section: 'cy'},
        {path: '../src/builtins/meta.cy', section: 'meta'},
    }

    std_mods := []ModulePair{
        {path: '../src/std/cli.cy', section: 'cli'},
        {path: '../src/std/libc.cy', section: 'libc'},
        {path: '../src/std/io.cy', section: 'io'},
        {path: '../src/std/json.cy', section: 'json'},
        {path: '../src/std/math.cy', section: 'math'},
        {path: '../src/std/os.cy', section: 'os'},
        {path: '../src/std/peg.cy', section: 'peg'},
        {path: '../src/std/regex.cy', section: 'regex'},
        {path: '../src/std/time.cy', section: 'time'},
        {path: '../src/std/test.cy', section: 'test'},
        {path: '../src/std/toon.cy', section: 'toon'},
        {path: '../src/std/path.cy', section: 'path'},
        {path: '../src/std/random.cy', section: 'random'},
        {path: '../src/std/retry.cy', section: 'retry'},
        {path: '../src/std/encoding.cy', section: 'encoding'},
        {path: '../src/std/hash.cy', section: 'hash'},
        {path: '../src/std/url.cy', section: 'url'},
        {path: '../src/std/term.cy', section: 'term'},
        {path: '../src/std/glob.cy', section: 'glob'},
        {path: '../src/std/csv.cy', section: 'csv'},
        {path: '../src/std/binary.cy', section: 'binary'},
        {path: '../src/std/cbor.cy', section: 'cbor'},
        {path: '../src/std/numeric.cy', section: 'numeric'},
        {path: '../src/std/coap.cy', section: 'coap'},
        {path: '../src/std/compress.cy', section: 'compress'},
    }

    cur_dir := path.dir(if (meta.system() == .windows) meta.mod_uri().replace('\\', '/') else meta.mod_uri())
    template := os.read_file('%{cur_dir}/api_template.html')!

    nav := ''
    content := ''

    nav += gen_mods_nav('core modules', core_mods)
    content += gen_mods_content(cur_dir, core_mods)!

    nav += gen_mods_nav('std modules', std_mods)
    content += gen_mods_content(cur_dir, std_mods)!

    head := theme_script + user_css

    html := template.replace('<!--NAV-->', nav)
    html = html.replace('<!--HEAD-->', head)
    html = html.replace('<!--CONTENT-->', content)
    html = html.replace('<!--TOPBAR-->', topbar('api', version, ''))
    html = html.replace('<!--SCRIPT-->', '<script>%{site_js}</script>')

    os.write_file('%{cur_dir}/api.html', html)!

fn gen_impls(res &cy.ParseResult, impls []^cy.Node) -> str:
    if impls.len() == 0:
        return ''

    s := '<br /><code>&nbsp;&nbsp;&nbsp;&nbsp;<span class="keyword">with</span> '
    s += '<span class="decl">%{res.node_text(impls[0].!impl_decl.trait)}</span>'
    for impls[1..] |impl|:
        s += ', <span class="decl">%{res.node_text(impl.!impl_decl.trait)}</span>'
    s += '</code>'

    return s

fn gen_decl(_stmt ^cy.Node, parse_res &cy.ParseResult) -> str:
    gen := ''

    stmt := _stmt

    tparams_s := ''
    if meta.choice_tag(stmt.*) == .template:
        template := stmt.!template
        tparams_s = '[%{func_params_text(parse_res, template.params)}]'
        stmt = template.child_decl

    id := 'decl%{decl_ids[stmt]}'

    switch stmt.*:
        case .func_decl |decl|:
            docs := parse_res.stmt_docs(stmt) ?else ''

            gen += gen_func_decl(parse_res, id, decl, tparams_s, docs)

        case .const_decl |decl|:
            parent_s := ''
            if decl.parent |parent|:
                parent_s = '<span class="type">%{parse_res.node_text(parent)}</span>::'

            type_s := ''
            if decl.type |_type|:
                type_s = ' <span class="type">%{parse_res.node_text(_type)}</span>'

            init_s := ''
            if decl.right |right|:
                init_s = ' = %{parse_res.node_text(right)}'

            docs := parse_res.stmt_docs(stmt) ?else ''
            gen += '<blockquote id="%{id}"><code><span class="keyword">const</span> %{parent_s}<span class="decl">%{decl.name.name()}</span>%{type_s}%{init_s}<br/>%{docs}</code></blockquote>'

        case .global_decl |decl|:
            parent_s := ''
            if decl.parent |parent|:
                parent_s = '<span class="type">%{parse_res.node_text(parent)}</span>::'

            type_s := ' <span class="type">%{parse_res.node_text(decl.type)}</span>'

            init_s := ''
            if decl.right |right|:
                init_s = ' = %{parse_res.node_text(right)}'

            docs := parse_res.stmt_docs(stmt) ?else ''
            gen += '<blockquote id="%{id}"><code><span class="keyword">global</span> %{parent_s}<span class="decl">%{decl.name.name()}</span>%{type_s}%{init_s}<br/>%{docs}</code></blockquote>'

        case .struct_decl |decl|:
            docs := parse_res.stmt_docs(stmt) ?else ''
            implements := gen_impls(parse_res, decl.impls)
            gen += '<blockquote id="%{id}" class="type"><code><span class="keyword">type</span> <span class="decl">%{decl.name.name()}</span>%{tparams_s} <span class="keyword">struct</span></code>%{implements}<br/>%{docs}</blockquote>'

        case .cunion_decl |decl|:
            docs := parse_res.stmt_docs(stmt) ?else ''
            id := decl.name.name()
            gen += '<blockquote id="%{id}" class="type"><code><span class="keyword">type</span> <span class="decl">%{decl.name.name()}</span>%{tparams_s} <span class="keyword">cunion</span></code><br/>%{docs}</blockquote>'

        case .custom_type_decl |decl|:
            docs := parse_res.stmt_docs(stmt) ?else ''
            gen += '<blockquote id="%{id}" class="type"><code><span class="keyword">type</span> <span class="decl">%{decl.name.name()}</span>%{tparams_s} _</code><br/>%{docs}</blockquote>'

        case .type_alias_decl |decl|:
            parent_s := ''
            if decl.parent |parent|:
                parent_s = '<span class="type">%{parse_res.node_text(parent)}</span>::'
            target := '<span class="type">%{parse_res.node_text(decl.target)}</span>'

            gen += '<blockquote id="%{id}" class="type"><code><span class="keyword">type</span> %{parent_s}<span class="decl">%{decl.name.name()}</span>%{tparams_s} = %{target}</code></blockquote>'

        case .type_const_decl |decl|:
            gen += '<blockquote id="%{id}" class="type"><code><span class="keyword">type</span> <span class="decl">%{decl.name.name()}</span>%{tparams_s} <span class="keyword">const</span></code></blockquote>'

        case .enum_decl |decl|:
            docs := parse_res.stmt_docs(stmt) ?else ''
            gen += '<blockquote id="%{id}" class="type"><code><span class="keyword">type</span> <span class="decl">%{decl.name.name()}</span>%{tparams_s} <span class="keyword">enum:</span></code><br/>%{docs}'
            for decl.members |member_n|:
                member := member_n.!enum_member
                payload_s := ''
                if member.payload |payload|:
                    payload_s = ' <span class="type">%{parse_res.node_text(payload)}</span>'

                gen += '<code>&nbsp;&nbsp;<span class="keyword">case</span> %{member.name.name()}%{payload_s}</code><br />'
            gen += '</blockquote>'

        case .trait_decl |decl|:
            docs := parse_res.stmt_docs(stmt) ?else ''
            gen += '<blockquote id="%{id}" class="type"><code><span class="keyword">type</span> <span class="decl">%{decl.name.name()}</span>%{tparams_s} <span class="keyword">trait</span></code><br/>%{docs}</blockquote>'
            for decl.funcs |func|:
                docs := parse_res.stmt_docs(func) ?else ''
                gen += gen_func_decl(parse_res, '', func.!func_decl, '', docs)

        case .ct_stmt
        case .import_stmt:
            pass

        else:
            panic('Unsupported %{stmt.*}')
    return gen