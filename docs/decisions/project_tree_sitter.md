# tree-sitter 문법 (`exts/tree-sitter`)

작성일 2026-11-02.

## 배경

`exts/README.md`가 가리키던 instance-id/tree-sitter-cyber(마지막 커밋 2023-04-28 `fd1440e`)는 지금 문법을 거의 파싱하지
못한다. 2023년 문법(`func`, `var x = 1`, `import`, `object`)용이라 `fn`, `:=`, `use`, `type X:`, `#[bind]`, `?else`,
`%{}` 보간 등을 모른다. 라이선스는 그 저장소 `Cargo.toml`의 `license = "MIT"` 한 줄뿐이고 `LICENSE` 파일과 GitHub
라이선스 표시는 없다.

## 결정

- 문법은 `src/tokenizer.zig` · `src/parser.zig`를 기준으로 새로 썼다. 원본에서 가져온 것은 구성(외부 들여쓰기
  scanner, `highlights` · `locals` · `tags` 쿼리, `cy` 확장자 · shebang 감지)뿐이다.
- `LICENSE`는 MIT로 두고, 원저작자(instance.id, 2023)와 이번 재작성(2026)의 저작권 표시를 함께 적었다.
- 생성물 `src/parser.c`(약 12.5 MB) · `grammar.json` · `node-types.json` · `src/tree_sitter/`는 커밋하지 않는다
  (`.gitignore`). 사용 전에 `tree-sitter generate`를 실행한다. nvim-treesitter는 `requires_generate_from_grammar`로
  대응한다.
- 식 안에서 `:` 뒤 한 줄 본문(람다, `?else:`, `!else:`)은 `return` · `break` · `continue` · `pass` · `yield` · 식 ·
  대입만 허용한다. 모든 문장을 허용하면 `parser.c`가 32 MB까지 커진다. 저장소 코드에서 쓰이는 형태는 `return`뿐이다.

## 검증

- 작성 당시(2026-11-02): `tree-sitter test` 코퍼스 15건 통과, 저장소 `.cy` 333개 중 311개가 오류 노드 없이 파싱됐다.
  나머지는 파싱 오류를 기대하는 테스트(`*_error.cy`, `src/test/syntax/`)이거나 옛 문법 파일이었다. 이 대조는 아래
  2026-11-11 갱신에서 `cyber fmt --check` 기준으로 바뀌었다.
- `tree-sitter build`로 공유 라이브러리가 생성되는 것을 확인했다(macOS arm64, 약 1.4 MB).
- 코퍼스(`exts/tree-sitter/test/corpus/`의 `declarations.txt` · `expressions.txt` · `statements.txt`)는 2026-11-29 기준
  24건이다.

## 컴파일러 파서와 다른 점

- 매개변수 목록의 단독 식별자는 이름으로 읽는다(`fn(int) -> bool`의 `int`).
- 호출 인자는 쉼표로만 구분한다(컴파일러는 줄바꿈도 허용).
- 블록을 정하는 방식이 다르다. scanner는 Python처럼 들여쓰기 폭의 스택을 두고 INDENT · DEDENT 토큰을 낸다. 컴파일러에는
  스택도 DEDENT도 없다. 줄 머리의 폭을 `indent` 토큰 하나에 담고, 파서가 지금 블록의 폭과 비교한다.
- 그래서 scanner는 컴파일러가 거절하는 들여쓰기도 받는다. 바깥 블록의 폭과 맞지 않게 돌아온 줄('Unexpected
  indentation.')과 탭과 공백을 섞은 블록('Expected spaces for the indentation.')이 그렇다. scanner는 탭도 한 칸으로
  센다.

## 2026-11-11 갱신 (0.4.6)

- 대조 방법을 바꿨다. `cyber fmt --check`(컴파일러 파서)가 받아들이는 파일만 골라 `tree-sitter parse -q`에 넣는다. 오류
  기대 테스트와 옛 문법 파일이 자동으로 빠진다.
- 차이는 둘이었다. 하나는 `try: … else |err|:`의 캡처다. 문법은 `else err:`였는데 `project_try_block.md`에서 `|err|`로
  정해졌다. 다른 하나는 이번에 생긴 숫자 구분자 `100_000`이다. `catch_clause`와 `number`를 고치고 코퍼스에 `Numbers`를
  더했다.
- 결과(2026-11-11): 컴파일러가 파싱하는 `.cy` 417개(`src` · `examples` · `docs` · `exts`)가 모두 오류 노드 없이
  파싱됐다. tree-sitter CLI는 0.27.2다.
- 쿼리 네 개(`highlights` · `indents` · `locals` · `tags`)는 `tree-sitter query`로 로드되는 것만 확인했다. 에디터에서의
  실제 하이라이트는 확인하지 않았다.

## 2026-11-23 갱신 (Neovim 플러그인)

- Neovim 지원을 별도 저장소 [soomtong/cyber.nvim](https://github.com/soomtong/cyber.nvim)으로 옮겼다. filetype,
  `cyber-lsp` 클라이언트, 파서 빌드, 들여쓰기, `:checkhealth cyber`를 플러그인이 맡는다. Neovim 0.12 이상이 필요하다.
- 문법의 원본은 계속 이 폴더다. 플러그인은 `grammar.js` · `src/scanner.c` · `tree-sitter.json`과 쿼리 세 개(`highlights`
  · `indents` · `locals`)의 복사본을 두고, 플러그인 저장소의 `task sync -- <이 저장소 경로>`로만 갱신한다. 가져온 커밋은
  플러그인의 `grammar/SOURCE`에 적힌다. 여기서 문법이나 쿼리를 고치면 커밋한 뒤 플러그인에서 sync를 돌린다(커밋 안 된
  변경이 있으면 sync가 거부한다).
- nvim-treesitter(`main`)에 직접 등록하는 안내는 `exts/vim/README.md` · `exts/tree-sitter/README.md`에서 뺐다. 그
  안내에는 다음 문제가 있었다.
  - `master`와 호환되지 않는다.
  - `lazy = false`와 `build`가 빠져 있다.
  - `main`에 없는 `ensure_installed`를 쓴다.
  - CLI 버전이 빠져 있다(필요한 버전은 0.25 이상, `exts/tree-sitter/README.md`).
- 에디터에서의 실제 하이라이트는 Neovim 0.12.6에서 확인했다(플러그인의 `task test`, 캡처 `keyword.type` · `string` ·
  `comment`).
