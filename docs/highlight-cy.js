// Registers Cyber with highlight.js and highlights the code blocks. gen-docs.cy embeds it in the manual and the
// module pages.
hljs.registerLanguage('cy', function() {
    return {
    keywords: {
        keyword: [
            'fn', 'for', 'fiber', 'suspend', 'yield', 'generator', 'use', 'await', 'global', 'const', 'scope', 'sink',
            'return', 'if', 'else', 'as', 'while', 'var', 'struct', 'cstruct', 'cunion', 'with', 'spawn', 'begin',
            'break', 'continue', 'switch', 'pass', 'or', 'and', 'not', 'error', 'move', 'panic',
            'try', 'enum', 'type', 'case', 'trait'
        ],
        literal: ['true', 'false', 'none', 'self'],
        type: [
            'r8', 'byte', 'r16', 'r32', 'r64', 'i8', 'i16', 'i32', 'i64', 'f32', 'f64', 'float', 'str', 'Array', 'bool', 'int',
            'Map', 'Set', 'symbol', 'void', 'Self', 'Option', 'Result', 'Future', 'Ptr', 'Dyn', 'Func', 'Any'
        ],
    },
    contains: [
        {
            scope: 'string',
            begin: "\"", end: "\""
        },
        {
            scope: 'string',
            begin: "'", end: "'"
        },
        {
            scope: 'string',
            begin: "```", end: "```"
        },
        {
            scope: 'string',
            begin: "`", end: "`"
        },
        {
            scope: 'keyword',
            begin: '\\|',
            end: '\\|',
            contains: [
              {
                scope: 'subst', 
                match: /[^|]+/,
              }
            ]
        },
        /*
        {
            scope: 'symbol',
            begin: '.', end: /\w(?=[^\w])/
        },*/
        {
            scope: 'output',
            begin: '\-\->', end: '$'
        },
        hljs.COMMENT(
        '\-\-', // begin
        '\n', // end
        {
            contains: [
            ]
        }
        ),
        hljs.C_NUMBER_MODE,
    ]
    };
})
hljs.configure({ ignoreUnescapedHTML: true });
hljs.highlightAll();
