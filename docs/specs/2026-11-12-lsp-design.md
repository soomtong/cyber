# LSP 서버 설계와 단계 계획

2026-11-12 작성. 기준 버전 0.4.9(`03d24f4e`). 상태: P0 ~ P4 구현(2026-11-12 ~ 13, 아래 "P0 구현" ~ "P4 구현" 절). 그
뒤에 구현한 것은 다음과 같다.

- P5의 code action · inlay hint와 린트 진단(2026-11-18, 12절)
- 파서 복구(2026-11-18, 13절)
- 호출 자리의 매개변수 이름 inlay(2026-11-19, 12절)
- 선언의 워크스페이스 rename(2026-11-19, 14절)
- 범위 포맷 · call hierarchy · 본문 안 문장 단위 복구(2026-11-19, 15 · 16절)
- 선언의 오류 복구(2026-11-20, 17절)

앞선 결정은 `docs/decisions/project_fmt.md`의 "내장 도구의 기준"이다. LSP는 CLI에 넣지 않고 라이브러리 위의 별도
프로그램으로 둔다는 결정이다. 사실 근거는 `docs/study/01-pipeline-front-end.md` 6절과
`docs/decisions/project_compile_error_report.md`이다.

---

## 1. 개요

Cyber용 LSP 서버 `cyber-lsp`를 `libcyber` 위의 별도 프로그램으로 만들고, Zig로 쓴다. 컴파일러 프런트엔드(토크나이저 ·
파서 · sema)를 그대로 쓰고, 문서가 바뀔 때마다 파일 전체를 다시 검사한다. 증분 분석과 질의 기반 재작성은 하지 않는다.

계획의 전제가 되는 현재 상태(0.4.9):

| 항목 | 현재 상태 | LSP에 주는 영향 |
| --- | --- | --- |
| 진단 | 파서 · sema가 첫 오류에서 `error.CompileError`로 풀린다. `Compiler.reports`는 항상 한 개(F-78) | 오류 복구 전에는 진단이 파일당 한 개 |
| 위치 | `Report.loc`은 토큰 · 파싱 오류면 바이트 위치, sema 오류면 `*ast.Node`. 열은 바이트 단위 | 범위와 UTF-16 변환이 필요 |
| 심볼 해석 | sema가 노드 → `Sym` 대응을 남기지 않는다. `ir.Expr.node` · `ir.Stmt.node`로 IR에서 노드로만 간다 | hover · 정의로 가기에는 해석 기록이 필요 |
| 분석 범위 | `semaChunkFuncs`가 청크의 모든 함수 본문을 분석한다. 템플릿은 확장될 때만 | 확장되지 않은 템플릿 본문은 진단이 없다 |
| 있는 것 | `cl_vm_validate`(실행 없이 컴파일), `cl_vm_format`, `cl_vm_set_loader`, `Node.pos()` · `Node.end()` | 진단 · 포맷 · 저장 전 버퍼 overlay는 바로 가능 |
| 에디터 | `exts/vscode`는 TextMate 문법만, `exts/tree-sitter`는 문법과 쿼리 네 개 | VS Code 클라이언트를 더한다 |

0.4.9에서 달라진 문법(`scope |s|:` 블록, 0.4.7 · 0.4.8의 `generator fn` · `fiber` · `suspend`)은 P0와 무관하다. P1에서는
`documentSymbol` · `foldingRange`가 `scope` 블록 노드를 다뤄야 한다. 에디터 문법은 따로 맞춘다.
`exts/tree-sitter/grammar.js`에는 `scope |s|:` 블록 문장이 없고, `exts/vscode`의 TextMate 문법에는 `fiber` · `suspend` ·
`generator`가 없다.

## 2. 핵심 디자인

1. 프로세스 구조: 서버는 `src/lsp/`에 두고 `cy` 모듈을 직접 import한다. AST와 `Sym`을 읽어야 해서 C API만으로는
   모자라다. 빌드 단계는 `zig build lsp`, 산출물은 `zig-out/bin/cyber-lsp`다. 전송은 stdio와 `Content-Length`
   프레이밍으로 하고, JSON은 `std.json`으로 다룬다.
2. 문서 모델: full sync로 시작한다. 열린 버퍼는 loader 콜백으로 덮고 나머지는 `default_loader`가 디스크에서 읽는다.
3. 분석 단위: 변경 뒤 약 150ms를 기다렸다가 파일 전체를 컴파일한다. 결과의 문서 버전이 지금과 다르면 버린다.
4. 위치 인코딩: LSP 3.17 `positionEncoding`으로 `utf-8`을 협상한다. 받지 않는 클라이언트에만 UTF-16으로 바꾼다.
   컴파일러는 바이트 위치만 낸다(P0의 `pos` · `end_pos`).
5. 격리: 컴파일러 panic(F-80 같은 것)과 컴파일 타임 평가의 무한 루프가 서버를 끝낼 수 있다. 분석은 워커 스레드에서
   돌리고 컴파일 타임 평가에 연료를 건다. 서버가 죽으면 클라이언트가 다시 띄운다.

### 단계

| 단계 | 내용 | 컴파일러 변경 |
| --- | --- | --- |
| P0 | 리포트의 범위(시작 · 끝)와 목록 · 문맥 사슬을 데이터로 노출 | 작음 |
| P1 | 서버 뼈대, `publishDiagnostics`, `formatting`, AST 기반 `documentSymbol` · `foldingRange`, VS Code 클라이언트 | 없음 |
| P2 | 오류 복구: 파서는 들여쓰기 기준 블록 동기화, sema는 함수 단위로 계속 진행 | 중간. 가장 위험 |
| P3 | 해석 기록으로 `hover` · `definition` · `references` · `completion` · `signatureHelp` | 중간 |
| P4 | core 청크를 든 VM 재사용, `semanticTokens`, workspace 심볼 | 작음 |
| P5 | `rename`, code action, inlay hint | 없음 |

## 3. pros vs cons

| 접근 | 장점 | 단점 |
| --- | --- | --- |
| A. 컴파일러 재사용(선택) | 진단이 `cyber` 실행 결과와 같다. 버전이 함께 잠긴다. 타입 정보가 정확하다 | fail-fast 구조를 고쳐야 한다. 컴파일러 버그가 서버 종료가 된다 |
| B. tree-sitter 구문 전용 | 오류 복구가 이미 있다. 컴파일러를 건드리지 않는다 | 타입 · 오버로드 · 템플릿을 모른다. 문법이 이미 컴파일러와 두 군데서 다르다(`project_tree_sitter.md`) |
| C. Cyber로 작성 | dogfooding | JSON이 없다. `cy.parse`가 노드 페이로드를 `void`로 숨긴다. sema에 닿지 못한다 |

A에서 감수하는 것:

- 편집 중인 미완성 코드(`a.`)에서 completion을 주려면 파서가 불완전한 식을 노드로 남겨야 한다(P3).
- sema를 함수 단위로 복구하면 실패한 함수의 proc · block 스택을 되감아야 한다. 그러면 반쯤 만들어진 상태가 남는
  버그(`first_compile_failed`와 같은 종류)가 생기기 쉽다(P2).

## 4. 선례와 이 설계의 자리

- LSP(2016): 에디터 m개 × 언어 n개를 프로토콜 하나로 줄였다. 뿌리는 Roslyn의 "서비스로서의 컴파일러"다.
- RLS → rust-analyzer: RLS는 배치 컴파일러의 분석 덤프를 썼고, 응답이 느려 밀려났다. rust-analyzer는 질의
  기반(salsa)으로 프런트엔드를 다시 썼다.
- zls: 컴파일러가 sema를 내주지 않아 분석기를 따로 유지한다. 그 대가는 comptime의 정확도다.
- Cyber: 파일은 스크립트 크기이고 컴파일러는 약 6만 줄이다. 그래서 RLS식 재사용의 약점(느림)은 작다. zls식 이중 구현의
  약점(불일치)은 `#` 컴파일 타임 평가 때문에 크다. 그래서 A를 고르고 질의 기반 재작성은 하지 않는다.

P0와 P2는 LSP가 없어도 에이전트 루프에 쓸모가 있다(`01-pipeline-front-end.md` 6절의 "한 번 실행에 여러 진단").

## 5. P0 구현 (2026-11-12)

LSP의 `Diagnostic`은 `range`(시작 · 끝), `message`, `relatedInformation`(다른 위치와 설명)으로 이뤄진다.
`cl_vm_compile_error`는 시작 위치와 첫 줄 안의 길이, 사슬의 머리만 준다. P0는 나머지를 데이터로 낸다.

- `debug.ReportLoc`에 `pos` · `end_pos`(소스의 바이트 오프셋)와 `end_line` · `end_col`을 더했다. `len`은 그대로다.
  - sema 오류: 범위는 노드의 `pos()` ~ `end()`다. 여러 줄에 걸친 노드는 끝 줄까지 간다(`len`은 지금처럼 첫 줄에서
    끊는다).
  - 토큰 · 파싱 오류: 위치 하나만 알고 있으므로 범위는 그 자리의 코드포인트 하나다. 줄 끝이나 소스 끝이면 빈 범위다.
    토큰 전체로 넓히는 일은 서버가 한다. 파싱이 끝난 뒤에는 토큰 배열이 남지 않는다.
- C API(`cyber.h`):
  - `size_t cl_vm_compile_report_count(CLVM* vm)`: 마지막 eval · compile · validate의 컴파일 오류 수. 지금은 0 또는
    1이고 P2부터 늘어난다.
  - `bool cl_vm_compile_report(CLVM* vm, size_t idx, CLReport* out)`.
  - `bool cl_vm_compile_report_note(CLVM* vm, size_t idx, size_t note_idx, CLReport* out)`: 리포트에 달린 사슬을
    순서대로 준다. `kind`는 `CL_REPORT_NOTE`다. `First declared at:` 같은 문맥은 `msg`가 있고, 템플릿 확장을 부른 지점은
    `msg`가 비어 있다. 끝을 넘으면 false를 돌려준다.
  - `CLReport{ kind, msg, uri, has_loc, line, col, end_line, end_col, pos, end_pos }`. 줄 · 열은 0부터 세고, 열은 바이트
    단위이며, 끝은 범위에 들지 않는다. `msg` · `uri`는 VM 소유이고 다음 eval · compile · validate · reset까지 유효하다.
- `cl_vm_compile_error` · `CLCompileError`는 그대로 둔다(ABI). 첫 리포트의 머리를 준다.

하지 않은 것:

- UTF-16 열. 서버가 `pos` · `end_pos`와 소스로 바꾼다(2절 4번).
- 진단의 심각도 · 코드. 컴파일러는 오류만 낸다.
- `cy.VM`(Cyber 쪽)에 같은 API. 필요해지면 더한다.

확인: lib 테스트 `Compile reports give the range and the notes of a compile error.`

## 6. P1 구현 (2026-11-12)

`zig build lsp`가 `zig-out/bin/cyber-lsp`를 만든다. 테스트는 `zig build lsp-test`로 돌리고, `zig build test`에도 들어
있다.

구조는 2절 1번에서 달라졌다. 서버는 `cy` 모듈을 통째로 import하지 않는다. CLI와 같은 꼴이다.

- 진입점은 `src/lsp_main.zig`, 나머지는 `src/lsp/`에 있다. 서버는 `cli.zig`(표준 모듈 `os` · `io` 등의 resolver ·
  loader)를 써야 하는데, Zig 모듈은 루트 파일의 디렉터리 밖을 import하지 못한다. 그래서 루트 파일을 `src/`에 둔다.
- 컴파일은 `libcyber`의 C API로 한다(`cl_vm_compile` + P0의 `cl_vm_compile_report*`). 개요는 `cyber fmt`처럼 서버 쪽에서
  `cy.Parser`만 돌려 AST를 읽는다. VM과 컴파일러의 상태는 라이브러리 쪽에만 있다.
- P3에서 `Sym`을 읽어야 할 때는 해석 기록을 C API로 내는 쪽을 먼저 본다. 서버가 컴파일러 내부 구조체를 직접 읽지 않게
  하려는 것이다.

| 파일 | 내용 |
| --- | --- |
| `src/lsp_main.zig` | 인자, 메시지 루프, 종료 코드(`shutdown` 뒤 `exit`면 0, 아니면 1) |
| `src/lsp/transport.zig` | `Content-Length` 프레이밍, stdin 읽기와 대기 |
| `src/lsp/server.zig` | 요청 처리, 문서 저장, 진단, VM 콜백, uri ↔ 경로 |
| `src/lsp/position.zig` | 바이트 오프셋 ↔ 줄 · 문자(UTF-8 · UTF-16) |
| `src/lsp/symbols.zig` | 개요(파서), 접기(들여쓰기) |
| `src/lsp/test.zig` | 서버에 메시지를 하나씩 넣는 세션 테스트 |

동작:

- 수명 주기: `initialize` · `initialized` · `shutdown` · `exit`를 처리한다. `initialize` 전의 요청에는 `-32002`, 모르는
  요청에는 `-32601`, `shutdown` 뒤의 요청에는 `-32600`으로 답한다. 알림은 조용히 넘긴다.
- 동기화: full sync(`change: 1`)다. `didOpen` · `didChange` · `didSave` · `didClose`를 처리한다.
- 진단: 문서를 `cl_vm_compile(vm, 경로, 본문, skip_codegen)`으로 컴파일한다. 문서를 전체 프로그램으로 보고 VM을 먼저
  리셋하므로 검사 사이에 남는 상태가 없다. 실행하지 않고 코드도 생성하지 않는다. 리포트는 `Diagnostic`이 되고, 딸린
  위치는 `relatedInformation`이 된다(클라이언트가 받는다고 했을 때만). 템플릿 확장 호출 지점의 설명은
  `Template expanded here.`다.
- 디바운스: 변경이 오면 표시만 해 두고, 클라이언트가 150ms 동안 조용하면 표시된 문서를 검사한다. 스레드 없이 stdin을
  `poll`로 기다린다. Windows는 `poll`이 없어 메시지마다 바로 검사한다. 검사는 메시지 사이에서만 돌고 항상 마지막 본문을
  보므로 버전 비교는 필요 없다.
- 모듈: 열린 문서는 loader가 편집기의 본문으로 준다. resolver는 열린 문서를 자기 자신으로 해석하므로 저장한 적 없는
  문서도 검사된다. 그 밖은 CLI와 같다. 문서 하나가 바뀌면 열린 문서 모두를 다시 검사한다. 누가 누구를 쓰는지는 추적하지
  않는다.
- 다른 파일의 오류: 문서가 쓰는 모듈에 오류가 있으면 그 모듈의 uri로 진단을 내고, 문서에는 0:0에 'In `경로`: 메시지'를
  관련 정보와 함께 낸다.
  - 그 모듈이 열려 있으면 모듈의 진단은 모듈 자신의 검사에서만 낸다. 두 검사가 같은 문서의 진단을 서로 덮지 않게 하려는
    것이다.
  - 지난 검사에서 진단을 낸 모듈이 그새 열렸으면, 문서를 다시 검사하거나 닫을 때 그 모듈의 진단을 빈 목록으로 지우지
    않는다.
  - 모듈을 닫으면 그 진단은 지워지고, 그 모듈을 쓰는 문서의 다음 검사가 디스크의 모듈로 다시 낸다.
- 포맷: `cl_vm_format` 결과로 문서 전체를 바꾸는 편집 하나를 보낸다. 이미 포맷된 문서면 빈 목록, 구문 오류면 `null`이다.
- 개요: 타입(필드 · case · 트레이트 함수를 자식으로), 함수, 메서드(`Vec2.len`), 상수, 전역 변수, main 블록의 `:=` 지역
  변수를 싣는다. 파싱되지 않는 문서는 빈 목록이다.
- 접기: 들여쓰기만 본다. 파싱되지 않아도 동작하고 `scope |s|:` 같은 새 블록 문장에도 그대로 맞는다.
- stdout은 프로토콜 전용이다. VM의 print · eprint · log 콜백은 버리고 `clSilent`를 켠다.

확인한 것(5절 뒤에 남겨 둔 질문):

- 컴파일 시간: ReleaseFast에서 검사 한 번(VM 리셋 + core 로드 + sema)이 약 5ms, Debug 빌드는 약 85ms다. P4의 VM 재사용은
  서두를 이유가 없다.
- 검사 중 부작용: 컴파일 타임 평가는 루프(`while`)를 지원하지 않고, 재귀는 `Maximum resolve depth reached.`로 끝난다.
  `os.write_file` 같은 호스트 함수는 컴파일 타임에 불리지 않았다(인자 타입에서 컴파일 오류). `#[extern]` 선언은
  `skip_codegen`이라 라이브러리를 열지 않는다. `use 'https://…'`는 CLI처럼 네트워크에서 읽는다.
- 서버를 끝내는 입력이 있었다. `#print('x')`가 컴파일러 panic이었다(F-112, 같은 날 수정). 컴파일러의 panic은 워커
  스레드로 막지 못하고, 막으려면 자식 프로세스를 써야 한다. 그래서 격리보다 panic을 컴파일 오류로 바꾸는 쪽을 먼저 한다.
- 표준 모듈 안의 오류: `core`처럼 서버에 내장된 모듈은 클라이언트가 열 문서가 없다. 그래서 그 모듈로는 진단을 내지 않고,
  문서 안에서 거기에 이른 자리(가장 바깥 템플릿 확장 호출)에 'In `core`: 메시지'를 낸다. 관련 정보도 열 수 있는 위치만
  싣는다.

에디터:

- `exts/vscode`: `extension.js`가 `vscode-languageclient`로 서버를 띄운다. 설정은 `cyber.lsp.enabled` ·
  `cyber.lsp.path`다. TextMate 문법은 키워드 목록만 지금 문법으로 바꿨다. VS Code 안에서의 확인은 아래 "VS Code에서의
  확인" 절(2026-11-13)에 있다.
- `exts/tree-sitter`의 `scope |s|:` 블록 문장은 아직 없다. `tree-sitter` CLI로 코퍼스를 돌려야 해서 따로 한다.

하지 않은 것:

- 증분 동기화(`change: 2`), 범위 포맷, 워크스페이스 폴더.
- 릴리스 번들 · `install.sh`에 `cyber-lsp` 넣기. 2026-11-13에 Linux · macOS 번들에 넣었다(`project_fork_release_ci.md`의
  "번들에 언어 서버").

## 7. P2 구현: sema 복구 (2026-11-12)

`cl_vm_set_error_recovery(vm, true)`를 켜면 컴파일러가 오류 뒤에도 안전한 곳에서 계속한다. 기본은 꺼짐이고 `cyber` CLI의
동작은 그대로다. `cyber-lsp`는 켠다.

규칙은 본문 하나에 오류 하나다. (2026-11-19에 본문 안에서도 문장 단위로 잇게 바꿨다. 16절.)

- 본문은 main 블록, 함수, 메서드, 함수 템플릿의 인스턴스(인스턴스마다 따로)다. 람다는 자기를 둘러싼 본문에 속한다.
- 본문은 첫 오류에서 버리고 다음 본문으로 간다. 본문 안에서 문장 단위로 잇지 않는다. 실패한 `x := …` 뒤의 `x`가
  `Undeclared variable`로 줄줄이 따라 나오는 일을 만들지 않기 위해서다. 함수는 main의 지역 변수를 못 보므로 본문
  사이에는 그런 연쇄가 없다.
- 구문 오류와 선언의 오류(타입, 시그니처, 전역 변수 초기화)는 지금처럼 컴파일을 끝낸다. 본문 밖에서는 반쯤 해석된 심볼을
  되돌릴 방법이 없다. (구문 오류는 2026-11-18에 13절, 선언의 오류는 2026-11-20에 17절에서 여럿을 보고하게 바꿨다.)
- 결과 코드는 그대로 `CL_ERROR_COMPILE`이고 아무것도 실행하지 않는다. 본문 sema가 끝난 뒤 리포트가 하나라도 있으면
  거기서 끝내고, 트레이트 구현 검사와 코드 생성으로 가지 않는다. 리포트는 main 블록의 것이 먼저이고, 그다음은 청크의
  함수 순서다. 상한은 100개다.

구현:

- `sema.StackMark`: sema가 본문 하나를 보는 동안 청크에 쌓는 것들의 깊이를 기록하고 `restore`로 되돌린다. proc · block ·
  지역 변수 · resolve context · 값/타입 스택 · IR 블록 등 스무 개 남짓이다. proc과 resolve context는 자기 `deinit`을
  거쳐 내린다. 템플릿은 선언한 청크에서 해석되므로, 본문 하나를 보기 전에 모든 청크의 mark를
  뜬다(`compiler.RecoverMarks`).
- `compiler.semaChunkFuncsRecover`: 함수 루프에서 실패한 본문을 `recoverBody`로 되돌리고 `emitted`로 표시해 다시 보지
  않는다. `OutOfMemory`와 할당 실패는 복구하지 않는다.
- 실패한 템플릿 인스턴스: 인스턴스는 순환 참조 때문에 해석 전에 캐시에 들어간다. 해석이 실패하면 반쯤 만들어진 심볼이
  캐시에 남고, 다음 본문이 같은 인스턴스를 물으면 그것을 받았다. 예를 들어 `Foo[int]`를 두 함수가 쓰면 둘째가
  `error.OutOfMemory`였다. 이제 `Instance.failed`를 세우고, 다시 물으면 그 본문을 새 리포트 없이 버린다. 오류는 실패한
  자리에 이미 있다. 시그니처가 해석되지 않은 함수 템플릿 인스턴스는 본문 검사에서 건너뛴다(`func.isResolved()`).
- IR은 되돌리지 않는다. 오류가 있는 컴파일은 코드를 만들지 않고, 버린 본문의 IR은 청크 arena의 것이다.

확인:

- lib 테스트 `With error recovery every body reports its first error.` ·
  `With error recovery a template that failed to expand is reported once.`, 서버 테스트
  `Every body with an error gets a diagnostic.`
- 저장소의 `.cy` 469개(`src/test` · `examples` · `docs` · `src/tools`, 오류 기대 테스트 215개 포함)를 Debug 서버에 넣어
  죽거나 멈추는 것이 없음을 봤다. 처음에는 하나가 죽었다(`types/trait_func_type_arg_error.cy`, 위의 해석 안 된
  인스턴스).
- 통과하는 스크립트에 오류를 여러 줄 심은 변형 202개(없는 변수 · 없는 필드 · 잘못된 호출)도 죽거나 멈추지 않았다.
  128개가 진단을 둘 이상 냈다.
- 메모리: 오류가 있는 문서를 300번 검사하니 RSS가 약 250kB 늘었다. 오류가 없는 문서도 같은 만큼 는다. 복구가 아니라
  검사(컴파일 · 리셋)마다 약 0.9kB가 새는 것이다(F-114, 2026-11-13 수정).

남은 위험: 복구는 "본문 sema가 실패해도 전역 상태(심볼 · 타입 · 템플릿 캐시)는 쓸 수 있다"는 가정에 선다. 이 가정이
깨지는 곳을 둘 찾아 고쳤고 더 있을 수 있다. 깨지면 서버 프로세스가 죽고 클라이언트가 다시 띄운다. CLI는 복구를 켜지
않으므로 영향이 없다.

## 8. P3 구현: 해석 기록, hover, definition (2026-11-13)

sema가 이름을 해석하는 자리에서 "이 범위는 이것을 가리킨다"를 적어 두고, 호스트는 위치로 묻는다. 6절에 적은 대로 서버는
컴파일러 구조체를 읽지 않고 C API로만 받는다.

- `cl_vm_set_symbol_info(vm, true)`: 기록을 켠다(기본 꺼짐, `cl_vm_reset`을 넘어 유지). main 소스만 기록한다. 모듈의
  것을 알고 싶은 호스트는 그 모듈을 main으로 컴파일한다. 서버가 문서마다 그렇게 한다.
- `bool cl_vm_symbol_at(vm, pos, &info)`: 마지막 컴파일의 main 소스에서 바이트 오프셋 `pos`에 있는 것을 준다. 결과는
  `CLSymbolInfo{ pos, end_pos, detail, has_def, def_uri, def_pos, def_end_pos }`다.
  - 시그니처를 다시 조립하지 않고 소스의 줄을 그대로 쓰므로 매개변수 이름이 보인다. `detail`은 한 줄이고, 대상에 따라
    다음과 같다.
    - 선언이 있는 심볼은 선언의 첫 줄(`fn add(a int, b int) -> int`, `type Vec2`, `const limit = 10`). 앞의 `#[…]`
      속성과 끝의 `:`는 뺀다.
    - 지역 변수 · 매개변수 · 필드는 `이름 타입`.
    - enum · choice case는 `case Color.green`.
    - 그 밖의 식은 타입 이름.
  - 선언 위치는 지역 변수 · 매개변수 · 필드면 이름이고, 나머지는 선언 전체다. 표준 모듈의 것은 `def_uri`가 `core` ·
    `math` 같은 이름이다.
  - 이름 바로 뒤의 위치도 그 이름으로 친다(커서가 단어 끝에 있을 때). 컴파일이 실패해도 오류 전에 해석된 것은 남는다.

기록하는 자리(`src/refs.zig`, sema 쪽 훅은 모두 `Compiler.record_refs`가 켜졌을 때만):

| 자리 | 기록 |
| --- | --- |
| `sema.semaExpr` | 식 노드의 범위와 타입 |
| `sema.lookupIdent` · `lookupStaticIdent` | 식별자 → 지역 변수 또는 심볼. 타입 자리의 이름과 호출되는 함수 이름도 여기를 지난다 |
| `module.getResolvedSym` · `semaAccessFieldName` | `a.b`의 `b` → 필드 · 메서드 · 모듈 멤버 |
| `sema.pushLocalVar`와 타입 추론이 끝나는 세 곳 | 지역 변수의 선언 자리와 타입(`x := …`는 초기화 식 뒤에 타입이 정해진다) |

- 노드의 원문이 찾은 이름과 같을 때만 적는다. 리터럴을 대신해 `@init_sequence`를 찾는 것 같은 내부 조회가 그 리터럴의
  참조로 남지 않게 하기 위해서다.
- 지역 변수의 선언 위치는 `Local`에 필드를 더하지 않고 이름 slice의 주소에서 얻는다. 선언된 지역 변수의 이름은 소스의
  slice이고, 숨은 지역 변수의 이름은 그렇지 않다.
- 조회는 위치를 품는 가장 작은 범위를 고른다. 같은 범위면 식의 타입보다 심볼 · 지역 변수가 앞서고, 나중에 적힌 것이
  앞선다.
- 필드에는 선언 노드가 없다. 부모 타입의 `struct_decl`에서 인덱스로 이름 노드를 찾는다.

서버:

- `textDocument/hover`는 `detail`을 `cyber` 코드 블록으로 주고, `textDocument/definition`은 선언의 `Location`을 준다.
  표준 모듈 안의 선언은 열 문서가 없어 `null`이다.
- VM은 컴파일 하나만 들고 있다. 요청이 온 문서가 마지막에 컴파일한 문서가 아니거나 그 뒤로 무엇이든 바뀌었으면, 그
  문서를 다시 컴파일하고 답한다(`Server.compiled`). 검사 한 번이 수 ms라 캐시를 두지 않는다. 디바운스 전에 온 요청도 새
  본문으로 답한다.

확인:

- lib 테스트 `cl_vm_symbol_at describes the names of the main source.`, 서버 테스트
  `Hover describes a name and go to definition finds its declaration.`
- 저장소 `.cy` 462개의 모든 줄에서 세 칸마다 hover와 definition을 물었다(Debug 서버, 216,672 요청, hover 응답 50,105 ·
  정의 12,368). 죽는 것이 없다. 처음에는 둘이 죽었고 원인은 `ast.Node.end()`였다. 함수가 없는
  트레이트(`type NoCopy trait`)에서 `funcs.len - 1`이 넘쳤다(F-115, 수정). 이 노드에 컴파일 오류가 나도 같은 자리에서
  죽었을 것이다.

하지 않은 것:

- 오버로드 중 실제로 고른 함수. 함수 이름은 심볼(오버로드 묶음)로 기록되고 `detail`은 첫 선언에 `(+N overloads)`를
  붙인다.
- 템플릿 본문 안의 이름은 인스턴스마다 기록되고, 마지막 인스턴스의 것이 보인다(`x T`가 `x int`로).
- 문서 주석. 선언 위의 `--|` 줄을 hover에 싣는 일은 서버가 `def_pos`와 소스로 할 수 있다.
- capture된 지역 변수, `use`의 경로 문자열. (필드 초기화의 이름은 P4에서 기록한다.)

### references · documentHighlight · rename (2026-11-13)

같은 기록을 대상 기준으로 뒤집는다.

- `size_t cl_vm_symbol_refs(vm, pos, &ranges)`: `pos`의 이름과 같은 것을 가리키는 main 소스의 모든 범위를
  준다(`CLRange{pos, end_pos}`, 정렬 · 중복 없음, VM 소유). 쓰인 곳이 들어가고, main 소스에 선언돼 있으면 선언의 이름도
  들어간다. 지역 변수는 선언 위치가 같으면 같은 것으로 보므로 가려진 이름과 구별된다. 심볼은 포인터가 같으면 같다.
  템플릿 본문의 이름은 인스턴스마다 기록되지만 한 번만 나온다.
- `CLSymbolInfo.kind`: `CL_SYMBOL_EXPR` · `CL_SYMBOL_LOCAL` · `CL_SYMBOL_DECL`. 호스트는 이것으로 "이것을 한 파일 안에서
  다 볼 수 있는가"를 안다.
- 서버: `textDocument/references`(`includeDeclaration`을 따른다) · `textDocument/documentHighlight` ·
  `textDocument/prepareRename` · `textDocument/rename`.
- 한계: 이 문서 안의 것만 찾는다. 컴파일러는 main 소스만 기록하므로 다른 문서에서 이 함수를 쓰는 곳은 모른다. 그래서
  rename은 지역 변수와 매개변수만 받는다. 그 쓰임은 모두 선언한 함수 안에 있다. 함수 · 타입 · 필드의 rename은
  `Only a local variable or a parameter can be renamed.`로 거절한다. 한 문서만 고치면 그것을 쓰는 모듈이 깨지기
  때문이다. 워크스페이스 전체의 references는 P4의 workspace 심볼과 같이 한다(문서마다 main으로 컴파일해 모으면 된다).
- rename은 새 이름이 식별자인지만 본다. 같은 범위의 다른 이름과 겹치는지는 보지 않는다. 겹치면 다음 검사의 진단으로
  나온다. (2026-12-22 고침: 겹침이 늘 진단이 되지는 않았다. 안쪽 블록의 `b`를 바깥의 `t`로 바꾸면 `t := 10`이 바깥 `t`를
  가리고, `return t + b`가 진단 없이 `return t + t`가 됐다. 이제 바꾼 소스를 다시 컴파일해 쓰임이 같은지 본다. 20절.)

확인: lib 테스트 `cl_vm_symbol_refs finds the places that name the same thing.`, 서버 테스트
`References, highlights and the rename of a local.` 저장소 `.cy` 231개에 references · prepareRename 요청 108,928개를
보냈고 죽는 것이 없었다.

### completion · signatureHelp (2026-11-13)

3절의 "A에서 감수하는 것" 첫째(파서가 미완성 식 `a.`을 노드로 남긴다)는 하지 않았다. 파서를 건드리는 대신 서버가 커서
둘레의 본문을 파싱되도록 고친 사본을 컴파일하고, 그 사본에 대해 컴파일러에게 묻는다. 파서 복구를 하게 되면 이 보정은
줄어든다.

컴파일러:

- `size_t cl_vm_members_at(vm, pos, &items)`: `pos`에서 끝나는 식의 멤버를 준다. 식이 값이면 그 타입의 필드와
  메서드(`&T` · `^T`는 벗겨서), 모듈이나 타입 이름이면 그것이 선언한 것이다(`math.` · `Color.` · `Vec2.`). `pos`에서
  끝나는 식이 여럿이면 가장 작은 것이 받는 쪽이다(`x + v.`는 `v`).
- `size_t cl_vm_names_at(vm, pos, &items)`: `pos`에서 쓸 수 있는 이름을 준다. 이름은 세 곳에서 온다.
  - `pos`를 둘러싼 함수가 그 앞에서 선언한 지역 변수와 매개변수
  - main 소스가 선언하거나 `use`한 것
  - 폴백 모듈(`core`)의 것

  같은 이름은 안쪽 선언 하나만 준다. 블록은 가리지 않아서 끝난 블록의 지역 변수도 나온다. main 블록에서는 함수 안의 지역
  변수가 빠진다.
- `CLItem{ name, detail, kind }`(2026-12-24에 `origin`을 더했다). `detail`은 hover와 같은 한 줄이다. 다른 모듈의
  private 심볼, `@init` · `$get` 같은 훅과 연산자는 뺀다. 목록은 이름순이고 VM 소유다.

서버(`src/lsp/complete.zig`의 보정은 순수 함수이고 단위 테스트가 있다):

- `textDocument/completion`: 커서 앞이 `.`이면 멤버를, 아니면 범위의 이름을 준다. 보정은 덜 고치는 것부터 세 번까지
  시도한다.
  0. 커서의 단어만: `v.le|n`은 `v`로, 빈 자리에는 자리표시 이름을 넣는다.
  1. 커서 뒤 줄의 나머지를 버리고 그 줄에서 연 괄호를 닫는다(`print(add(v.|, 2 +`).
  2. 줄을 받는 쪽 식(또는 자리표시 이름) 하나로 바꾼다(`if v.|`처럼 블록 머리라 본문 없이는 파싱되지 않는 줄).

  구문 오류로 끝난 시도는 버린다. 목록은 걸러 내지 않고 다 보낸다. 클라이언트가 친 글자로 거른다. 트리거 문자는 `.`이다.
- `textDocument/signatureHelp`: 커서를 감싼 호출의 `(`를 뒤로 훑어 찾고, 그 앞 이름을 `cl_vm_symbol_at`으로 물어 선언의
  첫 줄을 라벨로 준다. 매개변수는 라벨에서 최상위 쉼표로 나누고, 메서드의 수신자 `(&Vec2)`는 뺀다. 활성 매개변수는 커서
  앞의 최상위 쉼표 수로 정한다. 먼저 그대로 컴파일해 보고, 안 되면 커서에서 자르고 괄호를 닫은 사본으로 한 번 더 한다.
  트리거 문자는 `(` · `,`이다.
- 보정한 사본을 컴파일한 뒤에는 VM이 문서의 컴파일을 들고 있지 않다고 표시한다. 진단은 언제나 문서 본문 그대로의 것이다.

한계:

- 글자 수준의 보정이다. 여러 줄에 걸친 호출의 바깥 괄호는 닫지 못한다. 문자열과 주석 안의 커서는 2026-12-24부터
  `placeOf`가 토큰으로 가려낸다.
- 본문당 오류 하나(7절)의 영향을 받는다. 같은 본문에서 커서보다 앞에 오류가 있으면 그 뒤의 지역 변수는 기록되지 않아
  목록에 없다. 멤버 completion은 sema가 받는 쪽 식까지 가야 답한다.
- 오버로드는 첫 선언의 시그니처 하나만 보인다.

확인: lib 테스트 `cl_vm_members_at and cl_vm_names_at list what can be written at a place.`, 서버 테스트
`Completion lists members and names for source that is being typed.` ·
`Signature help shows the function that is being called.`, `complete.zig`의 단위 테스트 둘. 저장소 `.cy` 154개에
completion · signatureHelp 요청 40,476개를 보냈고(ReleaseSafe 서버) 죽는 것이 없었다. 이 테스트를 쓰다가 private 필드가
있는 struct의 `print`가 컴파일되지 않는 것을 찾았다(F-116, 2026-11-13 수정).

### 완성의 순서 (2026-12-24)

항목마다 `sortText`를 보낸다. `complete.placeOf`가 커서 앞의 토큰으로 자리(`type` · `value` · `stmt` · `member` ·
`type_member` · `use_` · `none`)를 정하고(`type_member`는 `d time.Du`처럼 타입 자리에 쓴 모듈의 멤버), `rank.zig`가 자리 · 종류 · 출처 · 사용 횟수로 순위를 만든다. 횟수 표 `rank_uses.zig`는
`src/tools/lsp_rank.py gen`이 만들고, `lsp_rank.py measure`가 결과를 잰다. 근거와 수치는
`docs/decisions/project_flix_seven_questions.md` 2.3과 3절에 있다. 자리 판정이 틀려도 순서만 나빠지도록, 목록을 거르는
것은 `none`과 `use_`뿐이다.

### VS Code에서의 확인 (2026-11-13)

그때까지의 확인은 모두 테스트와 스크립트로 쓴 클라이언트였다. `exts/vscode/test`가 확장을 실제 VS Code에서 돌린다.

- `test/runTest.js`가 `@vscode/test-electron`으로 VS Code를 받아(처음 한 번) 임시 워크스페이스로 띄우고,
  `test/suite.js`가 그 안에서 에디터의 명령(`vscode.executeHoverProvider` 등)으로 묻는다. 확장이 서버를 띄우고
  `vscode-languageclient`를 거쳐 답이 오는 길 전체가 검사된다.
- 실행: `task test:vscode`, 또는 `exts/vscode`에서 `npm install` 뒤 `npm test -- ../../zig-out/bin/cyber-lsp`.
  디스플레이가 없는 Linux에서는 `xvfb-run -a`로 감싼다. CI에는 넣지 않았다. VS Code 다운로드와 node가 필요하기 때문이다.
- 항목은 아홉이다: 활성화와 진단(편집으로 오류 둘을 넣고 지운다), hover, 문서 안과 모듈로의 definition, references와
  강조, 지역 변수 rename과 함수 rename 거절, 개요와 접기, 입력 중의 completion과 signatureHelp, 문서 포맷, 서버 재시작
  명령.
- 결과: VS Code 1.146.0(Linux x64), ReleaseSafe 서버에서 아홉 모두 통과했다. 서버 쪽은 고칠 것이 없었다.
- 에디터가 프로토콜 위에서 하는 일 둘을 알게 됐다. 하나는 rename이다. 에디터는 `prepareRename`을 먼저 묻고 `null`이면
  자기 문구(`The element can't be renamed.`)로 거절한다. 다른 하나는 포맷이다. 서버가 문서 전체를 바꾸는 편집 하나를
  보내도 에디터가 달라진 부분만 남긴 편집들로 줄인다. 그래서 6절의 "편집 하나"는 그대로 둔다.
- VS Code의 사용자 데이터 디렉터리는 짧은 경로여야 한다. 그 안의 소켓 경로가 100자쯤에서 잘리기 때문이다. 러너가 임시
  디렉터리를 준다.

## 9. P4 구현: 워크스페이스 (2026-11-13)

서버는 색인을 두지 않는다. 워크스페이스 전체가 필요한 요청은 그때 폴더를 다시 훑는다. 그래서 파일이 바뀐 것을 따라갈
장치가 필요 없다. 이 저장소(`.cy` 약 470개)에서 심볼 요청이 25 ~ 106ms, references가 19ms다.

- 워크스페이스: `initialize`의 `workspaceFolders`(없으면 `rootUri`)를 경로로 둔다. `src/lsp/workspace.zig`가 `.cy`
  파일을 이름순으로 2000개까지 모은다. 숨은 디렉터리 · `node_modules` · `zig-out` · `zig-cache` · `zig-pkg`는 제외하고,
  심링크는 따라가지 않는다. 열린 문서는 편집기의 본문으로, 나머지는 디스크에서 읽는다. 디스크에 없는 열린 문서도
  워크스페이스의 소스다.
- `workspace/symbol`: 소스마다 파서만 돌려(개요와 같은 함수) 선언을 모으고 질의로 거른다. 질의는 글자가 순서대로 들어
  있으면 맞는다(`vsc`가 `Vec2.scale`). 필드와 case는 `containerName`에 타입 이름이 들어간다. main 블록의 지역 변수는
  뺀다. 1000개까지 준다.
- 워크스페이스 전체 `references`: 지역 변수가 아닌 이름이면, 이름이 단어로 들어 있는 소스만 골라 하나씩 main으로
  컴파일한다. 그리고 `cl_vm_symbol_refs_to(vm, def_uri, def_pos, &ranges)`로 "그 자리에 선언된 것을 가리키는 범위"를
  묻는다. 같은 이름의 다른 함수는 선언 위치가 달라 섞이지 않는다. 선언만 하고 쓰지 않는 소스에서도 선언의 이름은 나온다.
  요청 하나에 300개까지 컴파일한다. 표준 모듈에 선언된 것(`print`)은 문서 안에서만 찾는다.
- 선언의 이름에서 묻기: 선언의 이름은 쓰임이 아니라서 기록이 없었다. 이제 `cl_vm_symbol_at` · `cl_vm_symbol_refs`가 main
  소스의 선언(함수 · 타입 · 필드 등)의 이름 자리에서도 답한다. "쓰인 곳 찾기"를 가장 많이 묻는 자리다. hover도 같이
  된다.
- 필드 초기화의 이름(`Vec2{x = 1.0}`의 `x`)을 참조로 기록한다(8절의 "하지 않은 것"에서 뺀다).
- `textDocument/semanticTokens/full`: `cl_vm_symbol_tokens(vm, &tokens)`가 컴파일러가 해석한 이름과 종류를 위치순으로
  준다. 범례는 `namespace` · `type` · `enumMember` · `function` · `method` · `property` · `variable`, 수식자는
  `readonly`(상수)다. 키워드 · 리터럴 · 해석되지 않은 이름은 토큰이 없고 문법 색을 그대로 쓴다. 본문의 첫 오류 뒤는
  해석되지 않으므로 토큰이 없다. 매개변수와 지역 변수는 구별하지 않는다(둘 다 `variable`).
- `CLItemKind`에 `CL_ITEM_METHOD`를 더했다(수신자가 있는 함수). completion의 종류도 이것을 쓴다.
- rename은 그대로 지역 변수 · 매개변수만 받는다. 이제 워크스페이스의 쓰임을 찾을 수 있지만, 컴파일되지 않는 소스와
  워크스페이스 밖의 소스가 쓰는 곳은 여전히 모른다. 함수 rename은 그 한계를 정한 뒤에 한다.

확인:

- lib 테스트 `cl_vm_symbol_refs_to and cl_vm_symbol_tokens.`, 서버 테스트
  `Workspace symbols and references across the sources of the workspace.` ·
  `Semantic tokens name what the compiler resolved.`, `workspace.zig`의 단위 테스트. VS Code 테스트에는 두 항목(파일을
  넘는 references와 workspace 심볼, semantic tokens)을 추가했고, 열한 항목이 통과했다.
- 저장소 `.cy` 463개에 hover · 강조 · semantic tokens 요청 118,183개를 보냈고(Debug 서버) 죽는 것이 없었다. 그 과정에서
  셋을 찾았다.
  1. 실패한 컴파일 뒤 함수가 하나도 없는 함수 심볼(`FuncSym.first`가 없음)의 선언을 읽다 죽었다. `refs.declOf`가 가린다.
  2. 선언만 있고 쓰임이 없는 소스에서 `cl_vm_symbol_refs_to`가 선언을 못 찾았다(VS Code 테스트가 잡았다).
  3. F-114 수정(reset의 sweep)이 타입 템플릿 인스턴스의 객체 param을 먼저 지워, 심볼이 지워질 때 한 번 더 해제했다.
     `Tag['x']`처럼 문자열 param을 가진 인스턴스를 컴파일하면 다음 컴파일에서 `Double free`가 났고, 겉으로는 다음 파일을
     열 때 서버가 죽는 것으로 보였다. 이제 인스턴스의 값은 다른 컴파일 타임 값과 같이 sweep 전에
     놓는다(`Instance.releaseValues`). param 배열은 sweep이 객체의 타입 인자를 읽을 수 있게 심볼이 지워질 때까지 둔다.
     F-114의 회귀 테스트에 그런 템플릿을 넣었다.

## 10. 최종 리뷰 (2026-11-13)

독립된 리뷰어 셋에게 영역을 나눠(컴파일러 변경 · 서버 · 공개 API와 릴리스) 코드만 주고 읽게 했다. 발견마다 실패
시나리오와 실행으로 확인했는지를 적게 했다. 확인된 것은 모두 고쳤고 회귀 테스트를 붙였다.

컴파일러:

- 조회 API(`cl_vm_symbol_at` 등 여섯)가 컴파일 전, reset 뒤, main 소스에 이르기 전에 실패한 컴파일 뒤에 불리면 죽었다.
  그때는 `main_chunk`가 미정이거나 해제된 상태다. 두 리뷰어가 따로 찾았다. 이제 `Compiler.refs_main`이 "기록이 있는 main
  청크"를 가리키고, 없으면 조회는 false · 0이다. 기록을 끄고 한 컴파일에도 답하지 않는다. 선언의 이름만 답하는 부분
  결과를 내지 않기 위해서다.
- 템플릿 인스턴스의 메서드는 시그니처를 해석하기 전에 인스턴스의 모듈에 예약된다. 해석이 실패하면 다음 조회가 시그니처
  없는 함수를 받았다. 복구 모드에서는 다음 본문이, 복구 없이도 `persist_main` 세션에서는 다음 eval이 그랬다. 이제
  실패하면 이름을 모듈에서 뺀다.
- 복구가 할당 실패 뒤에도 계속했다. 메모리 부족은 `CompileError`로도 도착하므로 `compile`처럼 allocator의 실패 수를
  본다.
- `declaredAt`이 다른 청크의 오프셋으로 main 소스를 잘랐다. 제네릭 컴파일 타임 호출의 인자는 본문이 있는 함수일 때만
  피호출 쪽 것이다(호스트가 평가하는 함수는 인자를 묶지 않는다).

서버:

- 치다 만 소스가 파서를 죽였다(`fn f(a`, `return ,`). 서버는 그런 소스를 키 입력마다 본다. 그래서 리뷰어의 제안대로
  소스의 모든 접두사를 넣어 봤다. 파서에는 저장소 `.cy` 463개의 접두사 293,814개를, 컴파일러에는 300개의 접두사
  63,954개를 넣었다. 다음이 더 나왔다. 모두 컴파일 오류가 됐고, 지금은 파서와 컴파일러 둘 다 0건이다.
  - 값 없는 `const a` · 필드 없는 `cstruct`의 `Node.end()`
  - `type X = #[`의 속성
  - `const z = h`(함수 이름을 값으로, 시그니처 해석 전)
  - 반환 타입을 추론 중인 람다의 borrow 반환(`fn() => borrow`)
- 문서의 경로를 정규 경로로 둔다(`documentPath`). 심링크를 거쳐 연 문서는 컴파일러가 해석한 모듈 경로와 달라서 편집기의
  본문이 쓰이지 않았다. 같은 경로의 uri 둘은 문서 하나로 보고, 나중 것이 자리를 차지한다. 스킴이 없는 이름(`core`)은
  `untitled:`를 붙여 표준 모듈로 오인되지 않게 한다.
- 문서를 닫으면 남은 문서를 다시 검사한다. 남은 문서는 닫힌 모듈의 편집기 본문 대신 디스크를 읽게 된다.
- 워크스페이스 목록은 디렉터리 5000개 · 깊이 24까지 훑고, 문서를 열거나 저장하거나 닫을 때까지 둔다. 루트가 `/`일 때
  요청 하나가 12.8초였고 지금은 0.1초다. 9절의 "요청 때마다 훑는다"는 이렇게 바뀐다. 다른 프로그램이 만든 파일은 다음에
  문서를 열거나 저장하거나 닫은 뒤에 보인다.
- 요청의 `id`는 수나 문자열만 받는다. 깊이 256 이상의 배열을 그대로 되돌려 쓰다 죽었기 때문이다. `id` 없는 요청에는
  답하지 않는다. `Content-Length`는 숫자만 받는다.
- VS Code 클라이언트: 시작과 중지를 한 줄로 세운다. 시작 중의 재시작이나 연속된 설정 변경이 서버를 고아로 남길 수
  있었다.

릴리스:

- `install.sh`가 받기 전에 이전 `cyber-lsp`를 지워, 다운로드가 실패하면 서버만 사라졌다. 이제 임시 파일로 먼저 받는다.
  낡은 심링크는 경로 문자열 비교가 아니라 "가리키는 곳이 없는 링크"로 가린다.

고치지 않은 것:

- `CYBER_HOME`에 작은따옴표가 든 경우(master에도 있던 인용 방식)
- Windows의 드라이브 문자 대소문자
- `StackMark`가 되돌리지 않는 작은 목록 둘(누수만, reset에서 풀림)

## 11. 다음

- 파서 복구(P2의 나머지): 2026-11-18에 했다(13절).
- 검사마다 메모리가 느는 것(F-114)과 private 필드 struct의 `print`(F-116)는 2026-11-13에 고쳤다. F-114는 서버가 아니라
  컴파일러의 reset이 컴파일 타임 힙을 비우지 않던 것이다. 이제 300번 검사에 RSS가 변하지 않는다.
- P5의 나머지: 함수 · 타입의 rename은 2026-11-19에 했다(14절). code action · inlay hint는 12절에 있다.
- Windows 실행 확인은 2026-12-30에 했다. `lsp-test`와 stdio 요청이 통과했고 릴리스 zip과 설치 프로그램에 넣었다. 실제
  편집기 세션은 확인하지 않았다.

## 12. P5: 코드 지원과 린트 (2026-11-18)

사용자 요청은 LSP가 기본으로 갖출 코드 지원 · 린트를 목록으로 만들고 구현하는 것이다. 출발점은 `scope` 블록 안의
`return` · `break` · `continue`가 바로 나가지 않는다는 것을 알리는 도구다(`project_coroutines.md`의 "우리 쪽 안").

### 기능 목록

| 기능 | LSP 메서드 | 상태 |
| --- | --- | --- |
| 컴파일 오류 진단 | `publishDiagnostics` | P1 |
| 포맷 | `formatting` | P1 |
| 개요 · 접기 | `documentSymbol` · `foldingRange` | P1 |
| hover · 정의로 가기 | `hover` · `definition` | P3. hover에 문서 주석을 더함(이번) |
| 참조 · 강조 · 지역 rename | `references` · `documentHighlight` · `rename` | P3 · P4 |
| completion · signatureHelp | `completion` · `signatureHelp` | P3 |
| workspace 심볼 · semantic tokens | `workspace/symbol` · `semanticTokens/full` | P4 |
| `scope` 출구 알림 | 진단(Information) · inlay hint | 이번 |
| 쓰지 않는 지역 · `use` | 진단(Warning, `Unnecessary` 태그) | 이번 |
| quick fix | `codeAction` | 이번 |
| 추론된 타입 | `inlayHint` | 이번 |
| 호출 자리의 매개변수 이름 | `inlayHint` | 2026-11-19(아래 "매개변수 이름") |
| 함수 · 타입 · 필드 rename | `rename` | 2026-11-19(14절) |
| 범위 포맷 · call hierarchy | `rangeFormatting` · `prepareCallHierarchy` 등 | 2026-11-19(15절) |

### 컴파일러: `cl_vm_symbol_hints`

해석 기록(8절)에 두 표를 더하고, 질의 하나로 편집기에 줄 "메모"를 낸다. 메모는 `CLHint{pos, end_pos, kind, detail}`이고
위치순이다.

- `CL_HINT_LOCAL_TYPE`: `x := expr`의 추론된 타입. `sema.localDecl`이 타입이 정해진 뒤 `refs.recordDeclaredLocal`로
  적는다(`Compiler.ref_locals`). 위치는 이름 slice의 주소에서 얻는다(`recordLocalDecl`과 같다). 처음에는 반복문 본문을
  다시 분석할 때 이름 노드의 `pos()`가 어긋난다고 봤으나, 원인은 다른 소스의 노드였다(아래 "다른 소스의 노드",
  2026-11-19).
- `CL_HINT_SCOPE_EXIT`: 합류를 넣는 출구 문장. `semaScopeExitJoin`이 첫 블록을 합류할 때 적는다(`ref_scope_exits`). 블록
  안의 반복문 안에 있는 `break`는 블록을 떠나지 않으므로 없다.
- `CL_HINT_UNUSED_LOCAL`: 선언(`x := ...`, `var x T = ...`)은 있고 쓰임이 없는 지역 변수. 쓰임은 기존 해석 기록의 지역
  변수 참조로 안다. 람다가 capture한 지역 변수의 쓰임은 기록되지 않았는데(8절 "하지 않은 것"), 이번에 `lookupIdent`의
  capture 분기도 원래 지역 변수의 쓰임으로 적는다. 매개변수 · `for` 캡처 · `_`로 시작하는 이름은 대상이 아니다.
- `CL_HINT_UNUSED_USE`: 이름이 한 번도 해석되지 않은 `use x`. `use * '...'`과 속성이 붙은 `use`는 대상이 아니다.

"쓰지 않음"을 알리는 뒤의 두 힌트는 오류 없는 컴파일에서만 낸다. 본문의 첫 오류 뒤는 해석되지 않기 때문이다. 그래도
sema가 보지 않는 곳이 있다. 택하지 않은 `#if` 분기, 인스턴스가 없는 템플릿 본문, 문자열이다. 이름이 그런 자리(해석
기록이 없는 자리)에 단어로 쓰여 있으면 쓰지 않음으로 보지 않는다(`refs.mentionedUnresolved`). `std/test.cy`의
`use meta`가 이것으로 빠진다. 대가로 `mk('a')` 같은 문자열에 같은 글자가 있는 짧은 이름은 놓친다.

### 서버

- 진단: 컴파일 오류(Error) 뒤에 힌트에서 만든 진단을 붙인다. 진단은 `code`로 구별한다(`unused-local` · `unused-use` ·
  `scope-exit`).
  - `scope-exit`(Information, 키워드 범위): '`return` waits for the fibers of the `scope` block before it leaves, and
    its value is computed after them. An error of a fiber leaves in its place.', `break` · `continue`는 '... before it
    leaves the block. ...'.
  - `unused-local` · `unused-use`(Warning, 태그 `Unnecessary`라 에디터가 흐리게 그린다).
- `textDocument/codeAction`(quickfix): 클라이언트가 돌려준 진단마다 고칠 편집을 만든다.
  - 컴파일 오류의 fix는 컴파일러가 만든다(2026-11-18 고침). 서버는 `CLReport`의 `has_fix` · `fix_pos` · `fix_end_pos` ·
    `fix_text`를 진단의 `data.fix`(`range`, `newText`)로 내보내고, `codeAction` 요청에 실려 돌아온 것을 그대로 편집으로
    쓴다. 컴파일러 쪽은 `Chunk.reportErrorFix`와 `sema.suggestedFix`다.
  - 처음에는 서버가 오류 문구의 영어 문자열('Did you mean `', '. Use `',
    '` as a statement.')에서 fix를 읽었다. 이 방식은 문구가 바뀌면 fix가 조용히 사라진다. 또 문구가 같은 두 경우(`xs =
    xs.append(2)`와 `ys = xs.append(2)`)를 구별하지 못해 뒤의 것에서 `ys`의 갱신을 지웠다.
  - 컴파일러가 fix를 싣는 오류는 다음과 같다.
    - 'Did you mean `x`?' · 'Did you mean the method `len()`?'(이미 `(`가 붙어 있으면 `()`를 뺀다)
    - 같은 모듈에서 이름이 바뀐 함수(`os.read_file_str` → `read_file`)
    - `xs = xs.append(v)`(대입문 전체를 호출로)
  - 다른 모듈로 옮겨야 하는 것(`os.dirname` → `path.dir`)은 `use`도 고쳐야 해서 fix를 싣지 않는다.
  - 서버가 만든 진단의 fix는 `assist.quickFix`가 코드로 고른다. `unused-local`은 이름 앞에 `_`를 붙이고, `unused-use`는
    그 줄을 지운다.
  - 힌트는 컴파일당 한 번 만든다(`Compiler.ref_hints_done`). 진단과 inlay hint 요청이 같은 목록을 쓴다.
- `textDocument/inlayHint`: `x := expr` 이름 뒤에 타입(kind Type)을, `scope` 출구 문장 끝에 `waits for fibers`를 보인다.
  초기식이 타입을 이미 말하면 뺀다(`Vec2{...}`, `Vec2.zero()`, 문자열 · 수 · `true` 리터럴, 람다.
  `assist.typeIsWritten`).
- hover: 선언이 서버가 읽을 수 있는 소스(열린 문서나 파일)에 있으면 바로 위의 `--|` 줄을 코드 블록 뒤에 붙인다. 표준
  모듈은 서버에 소스가 없어 붙지 않는다.

### 확인

- lib 테스트 `cl_vm_symbol_hints lists inferred types, scope exits and unused names.`, 서버 테스트
  `Hints of the compiler: unused names, scope exits, inlay hints, quick fixes and doc comments.`,
  `The fix of a compile error is the edit that the compiler sends with it.`, `assist.zig`의 단위 테스트 셋.
- 저장소 `.cy` 306개(오류 테스트 제외)를 서버로 열어 힌트 진단을 모았다. 처음에는 쓰지 않은 지역 변수 210건 중 상당수가
  엉뚱한 자리를 가리켰다(위의 노드 위치 문제). 고친 뒤에는 지역 변수 84건 · `use` 9건 · `scope` 출구 9건이다. 지역
  변수는 테스트가 `@deinit`을 보려고 만든 값처럼 실제로 쓰지 않는 것이다. `use`는 모두 실제로 쓰지 않거나(주석에만 있는
  이름 포함) 문서화된 예외다.

### 매개변수 이름 (2026-11-19)

`add(‹first:›1, ‹second:›2)`처럼 인자 앞에 매개변수 이름을 보인다. 이를 위해 8절에서 하지 않은 "오버로드 중 고른 함수"를
호출마다 기록한다.

- 기록: 런타임 호출 IR을 만드는 두 곳(`sema.sema_call_ir`, `sema_func.matchFuncSym2`)이 `refs.recordCall`로 노드와 고른
  `*cy.Func`를 적는다(`Compiler.ref_calls`). 노드가 main 소스의 `callExpr`일 때만이다. 다음은 빠진다.
  - 연산자 · 리터럴처럼 sema가 다른 노드를 위해 만드는 호출. `callExpr`가 아니다.
  - 컴파일 타임 호출과 `host_builtin`. IR 호출이 없다.
  - sema가 만드는 `callExpr` 가운데 `@` 내장을 부르는 것(`fiber worker(1, 2)`는 `@new_fiber(worker, {1, 2})`).
    매개변수가 소스에 쓴 인자와 맞지 않는다.
- 힌트: `CL_HINT_PARAM_NAME`. 범위는 인자이고 `detail`은 매개변수 이름이다. 이름은 함수 선언(`funcDecl`)의 매개변수에서
  읽는다. 템플릿 매개변수와 `self`는 뺀다.
  - 인자 수가 매개변수 수와 같으면 차례로 맞춘다. 하나 많으면 첫 인자를 수신자로 보고(`Box.grow(&b, 6, 8)`) 건너뛴다. 그
    밖의 수는 힌트를 내지 않는다.
  - 같은 호출 노드는 한 번만 낸다(반복문 · 템플릿 본문). 템플릿 본문의 호출이 인스턴스마다 다른 선언(다른 오버로드)을
    고르면 그 호출에는 내지 않는다.
  - 이름 없는 매개변수가 있거나 매개변수가 32개를 넘어도 내지 않는다.
- 잡음을 줄이는 규칙:
  - 매개변수가 하나인 함수에는 내지 않는다. 차례를 헷갈릴 일이 없다(`print(x)`, `one(3)`).
  - 인자가 이미 이름을 말하면 뺀다. 이름이나 이름 경로가 매개변수 이름으로 끝나고, 그 앞이 `.` · `_` · 시작인
    경우다(`width`, `self.width`, `&width`, `old_width`. `bandwidth`는 아니다). `refs.argNamesParam`이 판정하고 단위
    테스트가 있다.
  - `_`로 시작하는 매개변수는 뺀다.
- 서버: inlay hint의 kind는 Parameter(2), 라벨은 `이름:`이고, 인자 앞에 놓으며 `paddingRight`를 준다.
- 오류가 있는 컴파일에서도 오류 전까지 해석된 호출의 것은 낸다(추론 타입과 같다).

확인: lib 테스트 `cl_vm_symbol_hints names the parameters of the function that a call picked.`(오버로드마다 다른 이름,
메서드 두 꼴, 매개변수 하나, 템플릿 함수, 반복문), 서버 테스트
`Inlay hints name the parameters at the arguments of a call.`, VS Code 테스트. 저장소 `.cy` 284개를 서버 하나로 열어
inlay hint를 받았다. 죽는 것은 없었고 매개변수 이름은 10,803개였다(대부분 `t.eq(‹exp:›…, ‹act:›…)`).

### 다른 소스의 노드 (2026-11-19)

main 소스의 식이 core의 템플릿을 쓰면(`[]int{1, 2}`, `s.len()`) 컴파일 타임 평가(`cte`)가 그 템플릿 선언의 노드를 main
청크에서 해석한다. 해석 기록은 청크만 보고 노드의 소스는 보지 않아서, core의 위치가 main 소스의 위치로 적혔다.

main 소스보다 뒤인 위치는 `end > c.src.len`으로 걸러졌다. 하지만 core의 위치가 문서 안에 들어올 만큼 긴 문서에서는 주석
위에서 hover가 `void` · `int` · `str`을 보였다. 3,000줄 문서에서 225곳이었다. 12절의 "이름 노드의 `pos()`가 어긋남"도
같은 것이다. `localDecl`도 템플릿을 펼칠 때 main 청크에서 불리기 때문이다.

- 고친 것: `refs.rangeOf`가 `node.src() != c.id`인 노드를 버린다.
- 확인: lib 테스트 `cl_vm_symbol_at finds nothing in the comments of a long source.`(고치기 전에는 6651에서 `void`).
  저장소 `.cy` 284개의 진단과 semantic tokens는 고치기 전과 같다.

### 하지 않은 것

- 쓰지 않는 매개변수 알림: 콜백처럼 시그니처를 맞추느라 받는 매개변수가 많아 잡음이 크다.
- 컴파일러 경고: 이 메모는 LSP · 호스트 질의로만 나온다. CLI의 컴파일 결과는 그대로다.

## 13. P2의 나머지: 파서 복구 (2026-11-18)

사용자 보고: 진단이 첫 오류에서 멈춰, 오류가 여러 개면 하나씩 고쳐야 다음 것이 보인다. 재현해 보니 한계는 셋이었다. 본문
안의 둘째 오류(7절의 규칙), 구문 오류, 선언의 오류다. 이 중 위험이 가장 낮고 이득이 큰 구문 오류부터 한다. 본문 안의
둘째 오류는 2026-11-19에 했다(16절).

규칙:

- `ParseOptions.recover`로 켠다(컴파일러는 `Compiler.recover`를 그대로 넘긴다). 꺼지면 파서 동작은 바뀌지 않는다.
- 동기화 단위는 문장이다. `parseBodyStatements`에서 문장 하나가 `error.ParseError`로 실패하면 리포트는 남기고 문장은
  트리에서 뺀다. 그 문장이 연 block을 내리고(`popBlock`은 오류 경로에서 불리지 않는다), 다음 위치에서 잇는다.
- 다시 읽을 곳(`resumePos`)은 실패한 문장 뒤의 줄 가운데 다음 둘 중 하나에 드는 첫 줄이다. 더 들여쓴 줄은 실패한 문장의
  것이라 지나친다(블록 머리가 틀린 `if`의 본문).
  - 본문보다 덜 들여쓴 줄: 본문이 끝난 것이다. 루프를 빠져나가 바깥 본문이 잇는다.
  - 본문만큼 들여쓰고 오류 위치보다 뒤(같아도 됨)인 줄: 실패한 문장이 이미 읽은 줄을 다시 읽지 않는다. 닫히지 않은 `(`가
    다음 `fn` 줄에서 오류를 내면 그 `fn` 줄부터 다시 읽는다.
- 문장이 모두 실패한 본문에는 `pass` 하나를 넣는다. AST는 본문이 비지 않았다고 가정한다(`Node.end`).
- 최상위의 끝 검사(줄 끝, 예상 밖 들여쓰기)도 같은 방식으로 이어 간다. 안쪽 본문의 문장이 줄을 끝내지 못하면 오류는
  최상위의 줄 끝 검사에서 난다. `return a +`가 다음 줄의 `x`를 읽고 `:=`에서 멈추는 경우다. 들여쓰기 안의 같은 경우는
  바깥 문법(한 줄 람다 본문 뒤에 이어지는 식 등)과 겹칠 수 있어 최상위에서만 받는다.
- 다시 읽은 문장이 같은 위치에서 또 실패하면 리포트를 하나 더 만들지 않는다. 상한은 100개다.
- 구문 오류가 하나라도 있으면 sema는 돌지 않는다. 부분 트리로 검사하면 빠진 선언 때문에 `Undeclared` 같은 가짜 오류가
  난다.
- 토큰 오류(닫히지 않은 문자열 등)는 토크나이저가 멈추므로 여전히 하나다.
- 문서 outline도 복구해서 파싱한다. 오류가 난 선언만 빠진다.

한계: 식이 줄을 넘어 이어지는 문법 때문에 `a +`나 닫히지 않은 괄호는 다음 줄을 삼킨다. 그 줄의 오류는 가려지고, 위치는
삼킨 줄에 찍힌다(복구 전과 같다).

확인:

- lib 테스트 `With error recovery every body reports its first error.`에 구문 오류 다섯 개(같은 본문 · 다른 본문 · 블록
  머리 · 예상 밖 들여쓰기)와 복구를 끈 경우를 더했다. 서버 테스트 `Every syntax error gets a diagnostic.`과 outline
  테스트도 있다.
- `zig build test` 통과. 서버 테스트 `Half-typed source never crashes the server.`가 소스의 모든 앞부분을 outline으로
  파싱한다.
- 저장소의 `.cy` 584개(`src/test` · `examples` · `src/tools`)와 파일마다 줄 세 곳에 `)` · `:` · `fn` · 들여쓰기 같은
  조각을 심은 변형 둘씩, 모두 1,736개를 Debug 서버 하나에 넣어 진단과 outline을 받았다. 죽거나 멈춘 것은 없고, 변형
  525개가 진단을 둘 이상 냈다.

## 14. 선언의 rename (2026-11-19)

8절(P3)과 9절(P4)이 미룬 함수 · 타입 rename이다. 9절의 워크스페이스 references 위에 올린다. 미룬 까닭이던 한계는 이렇게
정한다: 쓰임을 다 안다고 말할 수 없으면 고치지 않고 그 까닭을 말한다.

대상은 `cl_vm_symbol_at`이 `CL_SYMBOL_DECL`로 답하는 이름 가운데 선언이 워크스페이스나 열린 문서에 있는 것이다. 함수 ·
메서드 · 타입 · 필드 · 상수 · 전역 변수가 여기에 든다. 지역 변수 · 매개변수는 전처럼 문서 안에서만 고친다. enum case는
선언 위치를 기록하지 않아(`has_def`가 거짓) 대상이 아니다. 새 이름은 식별자여야 하고 키워드(`return`, `fn`, `type`)가
아니어야 한다: '`return` is a keyword.'.

순서(`Server.renameEverywhere`):

1. 워크스페이스 파일을 다시 훑는다. 편집기 밖에서 만든 파일도 이름을 쓸 수 있기 때문이다. 열린 문서는 편집기의 본문을
   쓴다.
2. 소스마다 토크나이저로 이름과 같은 식별자를 찾는다(`assist.identsNamed`). 주석과 문자열 속 글자는 식별자가 아니다.
   보간 식 속 이름은 식별자다. 없으면 건너뛴다.
3. 있으면 그 소스를 main으로 컴파일한다. 실패하면 거절한다. 첫 오류 뒤는 해석되지 않아 쓰임을 모르기 때문이다.
4. `cl_vm_symbol_refs_to(def_uri, def_pos)`의 범위가 고칠 곳이다.
5. 식별자 가운데 범위에도 없고 컴파일러가 다른 것으로 해석하지도 않은(`cl_vm_symbol_at`이 같은 범위로 답하지 않는) 것이
   있으면 거절한다. 택하지 않은 `#if` 분기나 인스턴스가 없는 템플릿 본문에 있는 것이다. 같은 이름의 다른 함수 · 지역
   변수는 다른 것으로 해석되므로 고치지 않고 남긴다. 선언의 이름도 해석된 자리다. `refs.declAt`이 함수 · 타입 · 필드 ·
   enum · choice · union case의 이름을 찾는다. 같은 대상(같은 `def_uri` · `def_pos`)으로 답하는 자리는 다른 오버로드의
   선언 이름이라 범위에 넣는다.
6. 선언하는 소스에서 선언 범위 안의 첫 식별자(선언의 이름)가 범위에 들었는지 본다. 아니면 거절한다(선언이 워크스페이스
   밖).

거절 문구:

- 표준 모듈: '`print` is declared in the standard module `core`, which can not be changed.' prepareRename에서도 이
  오류로 답하므로 편집기가 이름을 묻기 전에 보인다.
- 모듈 이름(`use lib`의 `lib`): '`lib` names a module. Rename it in its `use` and where it is used by hand.' 모듈 이름은
  소스마다 붙이는 별칭이다.
- 컴파일 오류: '`broken.cy` has a compile error, so not every use of `twice` in it is known. Fix it first.'
- 해석되지 않은 자리: '`twice` is written at gen.cy:3 where the compiler did not resolve it (...). Rename it by hand.'
- 300개 넘는 소스, 토큰으로 나뉘지 않는 소스도 거절한다.

한계:

- 워크스페이스 밖의 소스(다른 프로젝트가 이 모듈을 쓰는 곳)는 모른다. 다른 언어 서버와 같다.
- 새 이름이 같은 범위의 다른 이름과 겹치는지 보지 않는다(지역 변수와 같다). 겹치면 다음 검사의 진단으로 나온다.
  (2026-12-22 고침: 바꾼 소스를 다시 컴파일해 쓰임이 같은지 본다. 선언은 그것이 있는 소스에서만 검사한다. 20절.)
- 오버로드는 모두 함께 고친다. 참조가 함수 심볼(`FuncSym`) 단위로 기록되고 선언 위치도 첫 오버로드의 것이라, 하나만
  고르면 다른 오버로드의 호출까지 바뀌었다.
- 트레이트를 구현하는 메서드를 고치면 구현이 끊어지고, 진단으로 나온다.
- 주석 속 이름은 고치지 않는다.

같이 고친 것: `refs.findAllTo`가 모듈 심볼을 맞추지 않는다. 모듈의 선언 위치는 그 소스의 처음(0)이라, 첫 줄에 선언된
함수와 위치가 같았다. 그래서 `lib.cy`가 `fn twice`로 시작하면 `twice`의 파일을 넘는 references에 `lib.twice`의 `lib`가
섞였다. 모듈 이름은 소스마다의 별칭이라 다른 소스의 쓰임이 없다. 문서 안 references(`cl_vm_symbol_refs`)는 포인터로
비교해 영향이 없다.

확인:

- 서버 테스트 `Rename of a declaration across the sources of the workspace.`(첫 줄의 선언, 같은 이름의 다른 함수, 주석 ·
  문자열, 모듈 이름, 컴파일 오류, 인스턴스 없는 템플릿)
- `References, highlights and the rename of a local.`(문서 안의 함수, 표준 모듈)
- `assist.identsNamed` 단위 테스트
- VS Code 테스트(열지 않은 `lib.cy`까지 고침, `print` 거절)

`src/test`를 워크스페이스로 두고 파일 40개의 첫 `fn` · `type` 선언 26개에 rename을 보냈다(Debug 서버). 죽는 것은 없었다.
8개가 고쳐졌고, 15개는 이름이 든 소스의 컴파일 오류로 거절됐다(`*_error.cy` 테스트가 많은 폴더다). 한 요청에 최대 13초가
걸렸다(Debug, 이름이 흔해 컴파일이 많은 것).

처음 훑기에서는 서버가 메모리를 다 쓰고 죽었다. `identsNamed`가 토크나이저에 `ignoreErrors`를 켰는데, 이 모드는 닫히지
않은 문자열에서 앞으로 가지 못하고 토큰을 끝없이 쌓는다. 이제 이 모드를 끄고, 오류면 null을 돌려준다. `ignoreErrors`는
다른 곳에서 쓰지 않는다.

토크나이저의 이 결함은 2026-11-20에 고쳤다. 원인은 한 줄 문자열의 줄바꿈 · 소스 끝의 `\`에서 위치를 여는 따옴표로 되돌려
같은 문자열을 다시 읽은 것이다(소스 끝에서는 따옴표 뒤로 되돌려 문자열 내용을 코드로 다시 읽었다). 이제 닫히지 않은
문자열은 `err` 토큰 하나가 되고, 그 뒤에서 이어 간다. 토큰은 여는 따옴표부터 그 줄 끝(한 줄 문자열 · 한 줄 raw
문자열)이나 소스 끝(여러 줄 문자열, 소스가 끝난 경우)까지다. 줄바꿈은 다음 토큰으로 남긴다. 닫히지 않은 raw
문자열(`` ` ``)도 오류 보고 대신 `err` 토큰이 된다.

쓰지 않던 `tokenizeSingleLineRawString` · `tokenizeMultiLineRawString`(같은 결함, `return` 없이 돈다)은 지웠다.
`tokenizer.cy` 미러도 같이 고쳤다. `identsNamed`는 계속 `ignoreErrors`를 쓰지 않는다. 토큰 오류가 있는 소스의 rename은
거절이 맞기 때문이다. 확인: 단위 테스트 `Unterminated strings with ignoreErrors end in one error token.`,
`tokenizer.cy`의 같은 검사.

## 15. 범위 포맷과 call hierarchy (2026-11-19)

### 범위 포맷

`textDocument/rangeFormatting`은 문서 전체를 포맷하고(`cl_vm_format`) 범위 안의 줄만 바꾼다. 포맷터는 줄을 합치거나
나누지 않고, 빈 줄만 줄인다(여럿은 하나로, 맨 앞 · 끝은 없앤다). 그래서 출력의 줄은 입력의 줄과 차례가 같고 빈 줄 몇이
빠진 것이다(`assist.lineEdits`).

- 줄마다 편집 하나를 만든다. 내용이 바뀐 줄은 그 줄의 내용을 바꾸고(줄바꿈과 그 앞 `\r`는 그대로), 빠진 빈 줄은
  줄바꿈까지 지운다.
- 범위의 끝이 줄의 처음(`character` 0)이면 그 줄은 넣지 않는다(줄 단위 선택). 범위의 첫 줄은 시작 열과 관계없이 줄
  전체다.
- 구문 오류가 있으면 `formatting`처럼 `null`이다. 출력이 위의 꼴이 아니면(포맷터의 결함) `null`이다.
- 처음에는 줄이 1:1로 맞는다고 봤다. 저장소 파일에 `,` · `+` · `=` 둘레의 공백을 지운 변형으로 시험하니 연속된 빈 줄이
  있는 파일(`control_flow/try_block.cy`)에서 `null`이 나와 고쳤다.

### call hierarchy

`textDocument/prepareCallHierarchy`, `callHierarchy/incomingCalls`, `callHierarchy/outgoingCalls`를 받는다. 컴파일러
API를 더하지 않고 해석 기록(8절)과 outline(`symbols.zig`)으로 만든다.

- 항목: 함수 · 메서드는 outline의 기호다. 이름은 outline처럼 `Vec2.len`이고, `range`는 선언 전체, `selectionRange`는
  이름, `detail`은 파일 이름이다. 소스의 최상위 코드는 파일 이름의 항목(`SymbolKind` File)이다. 이 항목은 다른 것을
  부르지만 불리지는 않는다. `data`에 경로와 이름 위치를 실어, 뒤의 요청에서 소스의 outline으로 다시 찾는다.
- 표준 모듈의 함수는 `null`이다. 그 밖에는 다음을 모두 만족할 때 항목을 준다.
  - `cl_vm_symbol_at`이 선언으로 답한다.
  - 선언하는 소스를 서버가 읽을 수 있다(열린 문서나 파일).
  - 그 선언 범위 안에 이름이 있는 outline 함수가 있다.
- incoming: 항목의 소스를 컴파일해 이름 자리에서 선언(`def_uri`, `def_pos`)을 얻는다. 그리고 references(9절)처럼 이름이
  든 워크스페이스 소스마다 `cl_vm_symbol_refs_to`로 쓰임을 얻는다. 쓰임은 그것을 품는 outline 함수(없으면 최상위)로
  묶는다. 선언 이름은 뺀다. 컴파일 오류가 있는 소스는 오류 전까지의 쓰임을 낸다(rename과 달리 거절하지 않는다).
- outgoing: 항목의 소스를 컴파일해 `cl_vm_symbol_tokens`에서 함수 · 메서드 이름 가운데 항목의 범위에 있는 것을 모은다.
  최상위의 범위는 어느 함수에도 들지 않는 곳이다. 모은 것은 `cl_vm_symbol_at`의 선언으로 묶는다. 선언이 표준 모듈에
  있으면 뺀다(갈 문서가 없다).

한계:

- 부르지 않고 이름만 쓴 것(`map(twice)`)도 호출로 친다. 해석 기록은 이름을 기록하고 호출인지는 기록하지 않는다.
- 오버로드는 하나의 항목이다(참조가 함수 심볼 단위, 14절). 항목은 첫 오버로드의 선언을 가리킨다.
- 람다는 자기를 둘러싼 함수에 속한다. 람다의 호출은 그 함수의 outgoing에 나온다.
- 해석되지 않은 자리(택하지 않은 `#if` 분기, 인스턴스 없는 템플릿 본문, 본문의 첫 오류 뒤)의 호출은 나오지 않는다.
- 워크스페이스 밖의 소스는 모른다.

## 16. 본문 안 문장 단위 복구 (2026-11-19)

7절의 "본문 하나에 오류 하나"를 넘어, 한 본문의 서로 관계없는 오류를 함께 보인다. 13절이 적은 한계 셋 가운데 첫째(본문
안의 둘째 오류)다. 선언의 오류는 그대로 컴파일을 끝낸다(2026-11-20에 17절).

방식(`compiler.BodyRecover`): 본문이 실패하면 실패한 문장을 기록하고, 본문을 처음부터 다시 검사하며 그 문장을 건너뛴다.
본문이 통과하거나, 기록된 문장 없이 실패하거나, 같은 문장에서 다시 실패할 때까지 되풀이한다. 상한은 본문당 10번이다.

- 문장마다 되돌리는 방식(실패한 문장 앞의 `StackMark`로 복원하고 다음 문장으로)은 택하지 않았다. 스택이 아닌 상태가
  많고, 하나라도 놓치면 서버 프로세스가 죽는다. 그런 상태는 다음과 같다.
  - `Proc.var_cache_entries`(이름 → `varStack` 인덱스. 자르면 죽은 인덱스가 남는다)
  - `varShadowStack`의 복원(`popBlock2`)
  - `proc.block_depth`
  - 앞선 지역 변수의 borrow 카운터(`active_borrows`. 어긋나면 u8이 넘친다)와 move 상태
  - 반쯤 이어진 IR 블록

  다시 검사하는 방식은 매 패스가 CLI와 같은 경로를 처음부터 돈다. 이 판단은 상위 에이전트(fable)의 코드 검토를 거쳤다.
- 실패한 문장(`sema.semaStmt`): 가장 안쪽에서 실패한 문장 가운데 본문의 것을 고른다. 본문의 청크이고, 노드의 소스가 그
  청크이고, resolve context 깊이가 본문 문장의 깊이(패스의 첫 `semaStmts`에서 정한다)와 같아야 한다. 본문이 펼친
  템플릿이나 컴파일 타임 호출의 문장은 더 깊어서 고르지 않고, 그것을 품은 본문 문장을 고른다. 실패를 안에서 처리하고
  문장이 끝나면 기록을 지운다.
- 건너뛴 문장: 블록의 `endReachable`을 끈다. 그래서 건너뛴 `return` 때문에 'A path through this function ends without a
  `return`. Return a value on every path.'가 나지 않고, `else` 블록 끝 검사도 나지 않는다. 이 값은 오류를 줄이기만 한다.
  리포트가 있으면 codegen 전에 끝나 코드를 만들지 않으므로 상관없다.
- 연쇄 막기: 건너뛴 문장이 지역 변수를 선언하면(`x := ...`, `var x T = ...`, `#x := ...`) 그 블록의 나머지도 건너뛴다.
  그래서 뒤의 `x`가 'Undeclared variable'로 줄줄이 나오지 않는다. `if` · `for` 같은 블록 문장은 자기 블록을 가지므로
  통째로 건너뛰면 된다.
- 해석 기록: 패스마다 다시 적는다. 다시 검사하기 전에, 지난 패스가 실패한 문장 앞에서 적은 것은 지운다. 다음 패스가 다시
  적기 때문이다. 실패한 문장이 오류 전에 적은 것은 남긴다. 그래서 건너뛴 문장 안의 해석된 이름도 hover가
  된다(`print(n + nope)`의 `n`).
- 템플릿 인스턴스: 본문이 끝까지 가면서 함수 템플릿의 인스턴스가 전보다 많이 생긴다. 인스턴스마다 본문을 검사하므로 같은
  자리 · 같은 문구의 오류가 인스턴스 수만큼 났다. 이제 컴파일 끝에 겹치는 리포트를
  지운다(`Compiler.dropRepeatedReports`, 첫 것을 남긴다). 시그니처가 해석되지 않는 템플릿 메서드의 오류는 그 메서드를
  부르는 본문마다 났는데(7절 이후의 lib 테스트에서 4개), 이것도 시그니처마다 하나가 된다.
- 패스마다 람다가 `c.funcs`에 다시 더해진다. 본문 루프는 람다를 따로 검사하지 않고, 오류가 있는 컴파일은 코드를 만들지
  않는다.
- 패스 수만큼 시간이 든다. 오류가 열 개인 본문은 그 본문을 열 번 검사한다.

확인:

- lib 테스트 `With error recovery every body reports its errors.`(이름을 바꿈): 본문마다 둘째 오류, 실패한 선언 뒤의
  쓰임, `if` · `else` 블록의 오류, 건너뛴 `return`, 함수 템플릿 인스턴스 둘의 같은 오류.
- 저장소 `.cy` 792개를 Debug 서버에 넣어 진단을 받았다. `src/test` · `examples` · `src/tools` 원본과, 오류 테스트가 아닌
  파일의 문장 세 줄을 `print(nope_N)`으로 바꾼 변형이다. 죽거나 멈춘 것은 없다. 원본의 진단 수는 바꾸기 전과 모두 같다.
  진단이 둘 이상인 문서가 78개에서 192개로, 오류 진단이 607개에서 1,078개로 늘었다. 줄어든 문서는 없다. 처음에는 한
  문서에서 같은 진단이 두 번 나왔다(위의 템플릿 인스턴스).

## 17. 선언의 오류 복구 (2026-11-20)

13절의 남은 한계 셋 가운데 셋째다. 전에는 선언(시그니처, 타입의 필드, 전역 변수 · 상수의 타입, 타입 별칭)의 오류가 첫
하나에서 컴파일을 끝냈다. 이제 서로 관계없는 선언의 오류를 모두 보고하게 한다. 설계는 상위 에이전트(fable)의 코드 검토로
정했다.

규칙:

- 선언에 오류가 있으면 본문은 검사하지 않는다(안 A). 모든 청크의 선언을 해석한 뒤 리포트가 있으면 끝낸다(`compileInner`,
  `main` 검사 앞).
- 본문까지 검사하는 안(B)은 버렸다. 함수 시그니처는 타입을 해석하지 않고 handle만 받으므로(`resolve_new_types = false`)
  `fn f(a A)`는 `A`가 실패해도 통과하고, 그 본문이 반쯤 해석된 `A`를 만난다. 필드가 없는 struct의 `fields()`는 길이
  `NullId`로 자르고, 배치 계산은 정렬 0으로 나눈다. 둘 다 서버를 죽인다.
- 실패한 선언은 표시해 둔다(`Compiler.failed_decls`, `*Sym` · `*Func` · `*Type`). 해석기 입구에서 `sema.declFailed`면
  리포트 없이 `error.CompileError`를 내고, 해석이 실패하면 `errdefer sema.markDeclFailed`로 표시한다. 템플릿 인스턴스의
  `Instance.failed`와 같은 방식이다. 넣은 곳은 `ensure_resolved_func`, `resolveConst`, `resolveUserVar`,
  `resolve_type_alias`, `ensure_resolved_type`(struct · enum · choice · trait 등의 입구 하나)이다.
- choice가 실패하면 그 `Tag` enum도 표시한다(`resolve_choice_type`). 전에는 같은 case를 가진 `Tag`를 루프가 따로 해석해
  같은 중복을 'already been declared as a `enum_case`'로 또 보고했다(아래 확인에서 찾음).
- 표시는 루프가 아니라 해석기에서 한다. 그래야 `A`의 필드를 해석하다 그 안에서 `B`가 실패할 때 둘 다 표시된다. 그렇지
  않으면 루프가 나중에 `B`에 와서 `resolving_struct`가 남은 `B`를 보고 'A struct cannot contain itself, directly or
  through its fields.'를 거짓으로 낸다. 진짜 순환은 한 번 보고된다.
- 실패한 선언을 쓰는 선언은 따로 보고하지 않고 함께 표시된다. 그 선언의 다른 오류는 앞의 것을 고친 뒤에 보인다. 이름은
  예약되어 있으므로 'Undeclared' 연쇄는 없다.
- 루프(`resolveChunkSyms`)는 청크마다 `RecoverMarks`를 뜬다. 심볼 · 함수 하나가 실패하면 `recoverBody`로 리포트를
  확인하고 스택을 되돌린 뒤 다음으로 간다. 메모리 · 호스트 오류 · 상한 100개 규칙은 본문과 같다. 실패가 있었던 청크는
  `on_load`를 부르지 않는다.
- 복구하는 선언(`recoverableDecl`)은 전역 변수, 상수, 함수 · 메서드, 타입, 타입 별칭이다. 다음은 그대로 컴파일을 끝낸다.
  - 최상위 컴파일 타임 문장(`semaChunkTopCtStmts`, 조건부 선언)
  - `use`(모듈을 반쯤 읽은 채 남길 수 있다)
  - 타입 상수(타입을 만드는 컴파일 타임 코드)
  - 템플릿 머리
  - 호스트 · extern 변수
  - 사용자 정의 타입 별칭(호스트 콜백)
  - builtins 청크
- 복구가 꺼져 있으면(CLI) 표시하지 않고 동작이 그대로다.

한계: 복구하는 선언이 해석 중에 끝내야 할 종류(타입 상수 등)를 거쳐 실패해도 그 선언 단위로 복구한다. 스택은 되돌리지만
그 종류의 반쯤 만든 상태는 남는다. 본문을 검사하지 않으므로 그 상태를 읽는 것은 다른 선언뿐이다.

확인:

- lib 테스트 `With error recovery every declaration reports its error.`: 시그니처 · 필드 · 전역 변수 · 상수 · 별칭 여섯,
  복구 꺼짐, 실패한 타입을 쓰는 타입과 함수(선언 순서 둘), case가 겹치는 choice, 진짜 순환, trait 메서드, 최상위 `#if`,
  상한 100개. 7절 테스트의 "선언 오류는 컴파일을 끝낸다" 확인은 이 테스트로 옮겼다.
- 저장소 `.cy` 591개(`src/test` · `examples` · `src/tools` 원본)와 변형 107개를 바꾸기 전과 뒤의 Debug 서버에 넣었다.
  변형은 오류 테스트가 아닌 파일의 선언 세 곳(반환 타입 · 첫 매개변수 타입 · `int` 같은 필드 타입)을 `Nope_N`으로 바꾼
  것이다. 죽거나 멈춘 것은 없다.
  - 원본의 진단 수는 모두 같다. 처음에는 `choice_dup_case_error.cy`가 하나 늘었다(위의 `Tag`).
  - 진단이 둘 이상인 변형이 2개에서 101개로 늘었다. 줄어든 하나는 전에 같은 진단이 두 번 나던 것이다.
  - 16절의 본문 변형 탐침도 다시 돌렸다. 진단 수가 다른 문서는 16절에서 고친 겹친 진단 하나뿐이다.

둘째 단계 검토(2026-11-20): 하지 않는다.

- 템플릿 머리: sema가 내는 오류('Expected a type for the parameter.', 'Expected a name for the template parameter, found
  ...')는 파서가 먼저 막는다(`fn id[T](x T)`는 'Expected a type.' 구문 오류). 소스로 닿는 경우를 찾지 못해 복구할 이득이
  없다.
- `use`: 흔한 오류는 없는 모듈('Import path does not exist')이고, 선언을 예약하는 단계(`loadChunk` →
  `declareUseImport`)에서 난다. 건너뛰면 별칭이 없어 그 모듈을 쓰는 선언마다 'Could not find the symbol'이 연쇄로 난다.
  막으려면 실패로 표시한 가짜 별칭을 예약해야 하는데, `alias.sym`을 해석 없이 읽는 경로가 있으면 서버가 죽는다. 이득은
  모듈 경로를 고치는 동안 다른 선언의 오류를 미리 보는 것이고, 그에 비해 위험이 크다.
- 이 검토에서 `use os.read_file`(점이 있는 이름)이 'TODO'라는 문구만 내는 것을 찾아 고쳤다. 이제 'Expected a module
  name. A symbol of a module is used through an alias: `use read_file = os.read_file`.'가
  나온다(`modules/use_dotted_name_error.cy`).


## 18. 모호한 오버로드 호출 경고 (2026-11-25, 지움)

같은 날 Warning 힌트(`CL_HINT_AMBIGUOUS_CALL`)로 넣었다가, 사용자 결정으로 컴파일 오류가 되면서 릴리스 전에 지웠다.
오류는 보통의 컴파일 진단으로 보인다. 판정은 `docs/decisions/project_overload_exact_match.md` "모호한 호출은 컴파일
오류"에 있다. 19절의 `CL_HINT_PATTERN_LITERAL`은 그래서 5다.

## 19. 패턴 리터럴 미리 컴파일 (2026-11-25)

Julia 검토 3.4 F(컴파일 타임에 검증되는 리터럴)는 컴파일 타임 평가기가 `regex.cy`의 파서를 돌릴 수 있을 때까지
미룬다(사용자 결정 2026-11-25). 그 전의 싼 대안으로 편집기에서만 미리 컴파일한다.

- 힌트 `CL_HINT_PATTERN_LITERAL`: main 소스가 `regex.compile` · `peg.compile`(두 오버로드 모두)의 첫 인자로 넘긴 문자열
  리터럴이다. 보간이 있는 문자열은 상수가 아니라서 넣지 않는다. 범위는 따옴표까지이고 `detail`은 모듈 이름이다.
- 서버(`Server.checkPattern`)는 리터럴의 소스를 그대로 넣은 스크립트를 자기 VM(`pattern_vm`, 라이브러리 기본 loader)에서
  돌려 `Diag`의 `pos` · `msg`를 받는다. VM은 패턴마다 `cl_vm_reset`한다. 결과는 모듈과 리터럴 소스로 캐시하고, 256개를
  넘으면 비운다.
- 진단은 Error(code `pattern-literal`)이고 문구는 "`regex.compile` will fail: <msg>"다. 이스케이프가 없는 리터럴은
  `pos`가 가리키는 글자를, 있으면 리터럴 전체를 가리킨다. 이스케이프가 있으면 값의 오프셋이 소스의 오프셋과 다르기
  때문이다.
- 실행 시간: 정규식 · PEG 컴파일은 패턴 크기에 비례하고 한 문서의 리터럴 수는 적다. 캐시가 같은 리터럴의 재컴파일을
  막는다.

## 20. rename의 겹침 검사 (2026-12-22)

rename은 새 이름이 다른 이름과 겹치는지 보지 않았다("references · documentHighlight · rename" 절). 겹침이 컴파일 오류가
되는 경우(`a := a + b`, 같은 시그니처의 함수 두 개)는 다음 검사의 진단으로 드러난다. 하지만 안쪽 블록에서 바깥 이름을
가리는 경우는 컴파일이 되고 뜻만 바뀌었다.

- 검사: 편집을 적용한 소스를 컴파일한다(`renameChangesMeaning`). 컴파일러가 찾는 그 심볼의 쓰임이, 바꾸기 전의 쓰임을
  편집만큼 옮긴 것과 같아야 한다. 거절 문구는 첫 차이의 줄을 준다. 다음 가운데 하나면 다르다고 본다.
  - 쓰임이 다른 선언으로 간다(가려짐).
  - 다른 이름이 바뀐 선언을 가리키게 된다(삼킴).
  - 컴파일 리포트가 바꾸기 전보다 늘었다.
- 지역 변수 · 매개변수: 그 문서에서 검사한다. 바꾸기 전 리포트 수는 문서의 마지막 컴파일에서 읽는다. 오류가 있는 문서도
  rename할 수 있게 하려는 것이다.
- 선언: 선언이 있는 소스에서만 검사하고, 그 소스는 오류가 없어야 한다(`renameEverywhere`가 이미 요구). 쓰기만 하는
  소스는 모듈의 옛 이름을 그대로 읽으므로 이 방식으로는 검사하지 못한다. 그 소스에서 `use * './lib.cy'` 같은 이름
  가져오기가 새 이름과 겹치면 놓친다.
- 비용: 지역 변수 rename은 컴파일 한 번, 선언 rename은 선언 소스에서 한 번 더 든다.

확인: `A rename that would change what a name refers to is refused.`,
`Rename of a declaration across the sources of the workspace.`

## 21. Windows 편집기 확인과 기능 보강 (2026-12-30)

11절에 남은 "실제 편집기 세션"을 Windows에서 확인하고, 빠진 메서드와 프로토콜 품질을 채웠다.

### Windows에서 본 것

- `exts/vscode/test`(VS Code 1.151.1, Windows 11 x64)는 서버를 고치기 전에 18개 모두 통과했다.
- stdio로 직접 물은 것: `\r\n` 문서, 공백과 한글이 든 폴더, VS Code 꼴의 uri(`file:///c%3A/...`), 저장하지 않은 모듈의
  편집기 본문. 진단 · hover · definition · references · workspace symbol이 맞았다.
- 고친 것 셋:
  - 대기가 없었다. `transport.waitReadable`이 Windows에서 늘 false여서, 바뀐 문서가 있으면 `.idle`이 바로 왔고 키
    입력마다 검사했다. 편집기는 서버를 파이프로 띄우므로 `PeekNamedPipe`로 5 ms마다 묻는다. 파이프가 아닌 stdin(콘솔,
    파일)은 전처럼 기다리지 않는다. 20 ms 간격의 변경 20개 뒤에 검사가 한 번 돈다.
  - 포맷이 `\r\n` 문서를 `\n`으로 바꿨다. 이제 문서의 첫 줄 끝을 따라 포맷 결과를 `\r\n`으로 바꾼다.
  - `pathToUri`가 드라이브의 `:`를 `%3A`로 썼다. 맞는 uri지만 문자열로 비교하는 클라이언트가 있어 그대로 쓴다.
- 고치지 않은 것: 열지 않은 uri 철자(`C:` 와 `c%3A`)로 같은 문서를 물으면 'Invalid parameters.'다. 클라이언트는 연
  uri로 묻는다.

### 더한 메서드

| 메서드 | 어디서 답하는가 |
| --- | --- |
| `typeDefinition` | 컴파일러 `refs.findTypeDef`(`cl_vm_type_def_at`). 기록된 참조의 타입에서 `&T` · `^T` · `?T` · `!T`를 벗기고 타입 심볼의 선언을 준다 |
| `implementation` | 컴파일러 `refs.findImpls`(`cl_vm_implementations_at`). sema의 타입 표에서 그 trait를 구현한 타입을 찾는다. 메서드면 `get_trait_method_impl`의 선언 |
| `selectionRange` | `select.selectionRanges`. 텍스트만 본다: 단어, 문자열, 괄호 쌍, 줄의 코드, 문장과 블록, 바깥 블록, 문서 |
| `documentLink` | `select.useLinks`. 들여쓰기 없는 `use` 줄의 따옴표 안. 경로는 문서 폴더 기준으로 푼다 |
| `semanticTokens/range` | `full`과 같은 토큰에서 범위에 닿는 것만 |

- `implementation`은 문서를 main으로 한 컴파일만 본다. 문서가 쓰지 않는 워크스페이스 파일의 구현 타입은 나오지 않는다.
  references처럼 파일마다 컴파일하는 방식은 하지 않았다.
- 제네릭 인스턴스(`[]Vec2`, `Option`이 아닌 템플릿)의 타입 정의는 표준 모듈의 템플릿 선언이라 답이 없다.
- `selectionRange`는 AST를 쓰지 않는다. 복구 중인 문서에서도 답해야 하고, 들여쓰기가 블록을 정하는 언어라 줄과 괄호로
  충분했다. 여러 줄에 걸친 식은 괄호 쌍으로만 잡힌다.

### 프로토콜

- 증분 동기화: `onDidChange`가 변경을 순서대로 적용한다. 범위 없는 변경은 전체 텍스트다. 범위는 앞 변경을 적용한 텍스트의
  위치다. 열지 않은 문서의 범위 변경과 뒤집힌 범위는 'Invalid parameters.'다(알림이라 답은 없다).
- 취소: 서버는 스레드가 하나라 돌고 있는 요청을 멈추지 못한다. 대신 `Reader.next`가 메시지를 돌려주기 전에 이미 온
  입력을 읽어 두고(최대 1 MiB), `Reader.cancelled`가 뒤에 선 `$/cancelRequest`의 id를 모은다. 그 id의 요청은
  `Server.cancel`이 `RequestCancelled`로 답한다. 알림과 `initialize` · `shutdown`은 건너뛰지 않는다.
- 파일 감시: `initialized` 뒤에 `client/registerCapability`로 `**/*.cy`를 등록한다. 알림이 오면 모든 문서를 다시 검사하고
  워크스페이스 목록을 버린다. 10절의 "다른 프로그램이 만든 파일은 다음 열기 · 저장 · 닫기 뒤에 보인다"는 등록을 지원하는
  클라이언트에서는 풀린다.

### VS Code 확장 0.2.0

- 서버 찾기: 설정 → PATH → 설치 폴더(`Program Files\cyberscript`, `/usr/local/bin`, Homebrew). 설치 직후 PATH가 아직 안
  바뀐 편집기와 데스크톱에서 띄운 macOS 편집기에서도 찾는다.
- "Cyber: Run File": 파일을 저장하고 `cyber <파일>`을 task로 돌린다. 셸을 거치지 않아 공백 경로에 따옴표가 필요 없다.
- 언어 상태 항목(서버 이름과 버전, 누르면 재시작), 출력 채널 열기, `cyber.trace.server`, `:` 뒤 줄바꿈의 들여쓰기.

### 리뷰가 찾은 것

독립 리뷰어에게 diff만 주고 읽고 찔러 보게 했다. 확인된 것은 고치고 시험을 붙였다.

- `implementation`이 시그니처에 모르는 타입이 있는 함수에서 죽었다(`fn (&Square) area(x Missing)`, trait 쪽도 같다).
  해석이 실패한 `Func`은 `sig`가 없는데 `Type.get_trait_method_impl`은 모든 후보의 시그니처를 읽는다. 복구 모드의 서버는
  실패한 컴파일 뒤에도 묻는다. `refs.traitMethodImpl`이 후보가 모두 해석됐을 때만 그 함수를 부르고, 아니면 이름이 같은
  첫 함수를 준다.
- `\r\n` 문서의 포맷이 여러 줄 문자열 안의 `\r\n`을 `\r\r\n`으로 만들었다. 포맷터는 문자열 안의 줄 끝을 그대로 두므로,
  앞에 `\r`이 없는 `\n`에만 `\r`을 넣는다.
- `didChange`가 변경마다 텍스트 전체를 새로 만들었다. 변경 5,000개(모두 바꾸기, 다중 커서)에 12초와 1.66 GB가 들었다. 이제
  버퍼 하나에 적용한다.
- 그 밖에: `SelectionRange`의 가장 바깥 범위에 `parent: null`을 쓰지 않는다. POSIX에서 미리 읽기의 `poll`이 실패하면 읽지
  않는다. Run File은 폴더 없는 창에서 `TaskScope.Global`을 쓴다. 상태 항목은 서버가 멈추면 'not running'이 된다.
- 고치지 않은 것: 혼자 있는 `\r`을 줄 끝으로 세지 않는다(`position.toOffset`, 컴파일러가 줄을 세는 방식과 같다). VS Code는
  줄 끝을 정규화해서 보낸다. 밀린 메시지가 많을 때 `Reader.cancelled`와 버퍼 당기기가 밀린 양에 비례해 든다.

### destructure import (`use { a, b } from 'mod'`)

문법이 들어온 날(2026-12-30, `43c1ce07`) Windows에서 stdio로 물어 확인했다. 그 커밋이 한 것(항목별 unused 힌트, quick fix
제외, `recordSym`) 덕에 항목의 hover · 정의 · 참조 · `prepareRename` · semantic tokens는 손대지 않고 맞았다. 고친 것은 둘이다.

- 링크: `select.useLinks`가 줄 하나만 보아 여러 줄 목록의 경로를 놓쳤다. `{`부터 `}`까지 줄을 넘어 읽고, 닫히지 않은
  목록은 다음 문장(들여쓰기 없는 줄)에서 끝낸다. `-use`도 받는다. 표준 모듈 이름(`cli.std_mod_names`)은 `'math'`처럼
  따옴표 안에 있어도 링크가 아니다. 전에는 `use os 'os'`가 문서 폴더의 `os` 파일을 가리켰다.
- 완성: 중괄호 안은 `placeOf`가 `value`로 보아 scope의 이름 170여 개를 냈다. `complete.useItems`가 커서가 `use`의
  중괄호 안인지 텍스트로 판단하고, 문장을 `use cy_lsp_use_items_ 'mod'` + 그 이름만 있는 줄 + 이미 적은 이름의
  `use { ... } from 'mod'`로 바꾼 사본을 컴파일해 `cl_vm_members_at`으로 모듈의 이름을 받는다. 커서의 단어는 사본에서
  빠지므로 치는 중인 이름이 오류가 되지 않는다. 적은 이름은 목록에서 뺀다. `from 'mod'`가 없으면 빈 목록이다.

한계: 선언 하나라도 해석에 실패하면 컴파일러가 본문을 검사하지 않는다(`compiler.zig`의 'With recovery the declarations that
failed were skipped'). 그래서 다른 `use` 문장에 없는 이름이 있으면(`use { co } from 'math'`, `use q = os.nope`) 중괄호 완성과
`os.` 같은 멤버 완성이 모두 비고, scope 완성만 남는다. destructure import 전에도 같았지만 항목을 치는 동안 자주 만난다.

고침(같은 날): 이름을 찾는 `use` 별칭(`use q = os.nope`, 중괄호의 항목)을 복구하는 선언에 넣었다(`recoverableDecl`의
`useAliasNamesSym`). 실패한 별칭은 `failed_decls`에 들어가 그 이름을 쓰는 곳이 보고 없이 실패하고, 실패한 선언이 별칭뿐이면
(`blocking_decl_failed`가 꺼져 있으면) 본문을 검사한다. 별칭은 반쯤 해석된 상태가 없어서다(`createUseAlias`의 `.sym`도
`undefined` 대신 부모를 둔다). 모듈을 여는 `use x 'file.cy'`의 실패는 전처럼 컴파일을 끝낸다. 실패한 별칭을 시그니처나
전역의 타입에 쓰면 그 선언이 따라 실패하므로 본문은 여전히 검사하지 않는다. 시험은 위 `lsp-test`의 같은 시험에 있다.

리뷰가 찾은 것: 항목의 모듈이 열리지 않을 때(같은 타입을 두 번 선언한 `m.cy`를 `use { A } from './m.cy'`로 가져옴)도
복구해서 `loadChunk`가 그 chunk를 다시 파싱했고, 첫 파싱의 노드를 가리키는 보고를 만들다 서버가 segfault로 죽었다. 구문
오류가 있는 모듈은 진단이 항목 수 + 1번 나왔다. 복구 중 실패한 load는 다시 하지 않는다(`Chunk.load_failed`): 다음 항목은
보고 없이 실패하고, chunk 자체의 load가 실패해 전처럼 컴파일이 끝난다.

해 보고 버린 것(2026-12-30): 본문을 막는 선언을 타입 · 타입 별칭으로 좁혀, 실패한 시그니처 · 전역 · 상수 뒤에도 본문을
검사하게 했다. 오버로드가 있는 이름을 부르면 서버가 죽었다(`fn f(a q.T)`와 `fn f(a int)`, `print(f(1))`:
`sema_func.matchFuncSig`가 해석되지 않은 함수의 `sig`를 읽어 segfault). 호출 경로는 이름의 모든 함수의 시그니처를
`ensure_resolved_func` 없이 읽는 곳이 여럿이라(`sema_func.zig`의 `func.next` 루프 여덟 곳) 하나씩 막는 것으로는 안전을
보일 수 없다. 전역은 초기화 함수를 거쳐 같은 경로다. 그래서 실패한 선언이 `use` 별칭뿐일 때만 본문을 검사하는 규칙을
그대로 둔다. 실패한 별칭을 시그니처에 쓴 문서는 그 `use`를 고칠 때까지 본문 진단과 멤버 완성이 없다.

### 실패한 함수와 상수를 빼고 본문 검사 (2026-12-30)

읽는 곳을 하나씩 막는 대신 읽을 것을 없앤다. 세어 보니 모듈 맵을 직접 찾는 곳이 75군데, `.sig`를 읽는 곳이 수백 군데라
입구마다 검사를 넣는 방식은 빠진 곳이 없다는 것을 보일 수 없었다. 세션이 실패한 입력의 선언을 걷어 내는 코드
(`module.dropSymDeclsFrom`)가 이미 함수를 오버로드 사슬에서 떼어 낸다. 같은 코드를 실패한 선언에 쓴다.

- 표시: `sema_resolve.markFuncFailed` · `markConstFailed`가 `Compiler.failed_funcs` · `failed_consts`에 모은다.
  `markTypeFailed`(타입 · 타입 별칭)는 `blocking_decl_failed`를 켠다. 전역 변수(모듈의 초기화 함수가 읽는다)와 `on_load`가
  있는 chunk의 실패도 켠다.
- 떼어 내기: 모든 chunk의 선언을 해석한 뒤 본문 앞에서 `Compiler.dropFailedDecls`가 돈다. 실패한 함수를 `FuncSym`
  사슬과 오버로드 맵에서 떼고(`module.dropFailedFuncs`), 남은 함수가 없으면 이름을 모듈 맵에서 지운다. 상수도 지운다.
  사라진 심볼을 가리키던 `use`(`use { f } from 'm'`, `use g = m.f`, `use * 'm'`)는 실패한 별칭으로 바꾼다.
- 떼어 낼 수 없는 함수면 막는다: 템플릿 인스턴스, trait 메서드, 기본 메서드, 이름이 `@`로 시작하는 hook(컴파일러가
  이름으로 찾아 바로 쓴다), 모듈 맵에 그 이름으로 없는 것. 이때는 전처럼 본문을 검사하지 않는다.
- 근거: 본문이 보는 상태는 그 선언을 쓰지 않은 프로그램과 같다. 컴파일러가 아는 상태라서 해석 안 된 시그니처를 읽을
  길이 없다.
- 연쇄 오류: 이름이 없어졌으므로 그 이름을 쓰는 문장은 'Undeclared variable `f`.'나 'Cannot find the symbol `+` for `V`.'로
  실패한다. 컴파일이 끝날 때 `Compiler.dropReportsOfDropped`가 떼어 낸 뒤에 나온 보고 가운데 메시지에 빠진 이름이
  backquote 안에 있는 것(`` `f` ``, `` `f(``)만 버린다. 문장은 그 오류에서 건너뛰었으므로 그 문장의 다른 오류는 선언을 고친
  뒤에 보인다.
- 전역 변수의 초기화식과 필드 기본값은 다시 검사하는 본문이 아니다. 빠진 이름을 쓰면 거기서 컴파일이 끝나고(전과 같다)
  그 보고는 위 규칙으로 버려진다.

리뷰가 찾은 것(서버를 죽이려는 리뷰, 약 50개 프로그램): 죽거나 멈추는 것은 없었다. 연쇄 오류를 가리는 첫 구현은 실패한
문장의 텍스트에 빠진 이름이 있으면 그 문장의 보고를 모두 버렸는데, 진짜 오류를 가렸다. `+` 메서드가 실패하면 `+`가 든
모든 문장이, 같은 이름의 필드나 문자열이 든 문장이, 오버로드가 남은 이름의 호출이 조용해졌고, 문장 안에서 한 번만
보고되는 템플릿 인스턴스의 오류가 영영 사라졌다. 메시지를 보는 지금 방식으로 바꿨다.

템플릿 인스턴스(2026-12-31): 선언 단계에서 시그니처가 실패한 함수 템플릿 인스턴스가 'error.Unexpected' 진단을 하나 더 냈다
(`fn mk[X Any](a X) -> X.Nope`와 `const K = mk[int](1)`). 인스턴스는 `Chunk.funcs`에 먼저 들어가므로 선언 루프가 다시 만난다.
`resolveFuncVariant`가 실패한 인스턴스를 `markFuncFailed`로 표시해, 두 번째는 보고 없이 실패한다. 이때 본문을 검사하지 않는
것은 그대로다(떼어 낼 수 없는 함수).

확인: 실패한 시그니처 · 상수 40가지(오버로드, 유일한 함수, 메서드, 연산자, `main`, 제너레이터, 템플릿 메서드, 함수 값,
모듈의 함수를 이름 · 별칭 · `use *`로 가져온 것 등)에 대해 식별자마다 hover · 정의 · 타입 정의 · 구현 · 참조 · highlight ·
prepareRename을, 줄 끝마다 완성 · signatureHelp를 물었다(Windows Debug 빌드, 약 7천 요청). 죽은 것이 없고, 선언의 오류와
본문의 오류가 함께 나오며 연쇄 오류는 없다. 시험은 `lsp-test`의 'A function or a const that fails to resolve does not
stop the bodies from being checked.'다.

리뷰가 찾아 고친 것: 닫히지 않은 목록의 마지막 줄에 주석이 있으면 다음 `use`의 링크가 빠졌다. 적은 이름 하나가 모듈에
없으면(`use { twice, Lim, | }`) 사본의 컴파일이 본문 전에 끝나 목록이 비었다(적은 이름 없이 다시 묻는다). `}` 줄의 맨
앞에서는 중괄호 안으로 보지 않았다. `use{`는 완성만 되고 링크가 없었다. `#[cond]`가 거짓인 `use`의 중괄호는 목록이
비었다: 사본에서 모듈을 묻는 `use`를 속성 줄 앞에 두고, 속성은 적은 이름의 `use`에만 남긴다.

시험: `lsp-test`의 'The braces of a `use` complete what the module declares, and the path after them is a link.', `complete.zig`의
'A completion in the braces of a `use` asks for the members of the module.', `select.zig`의 링크 시험, `exts/vscode/test`의
'The names in the braces of a use: hover, definition, the link of the path and completion'(`braces.cy`).

### `?.` 뒤의 완성 (2026-12-31)

`p?.|`에서 `.`만 떼면 `p?`가 남아 어느 시도도 파싱되지 않았고 목록이 늘 비었다(hover와 정의는 맞았다).
`complete.receiverOf`가 `?.`를 알아보고 받는 쪽을 `p.?`로 바꿔 payload의 멤버를 묻는다. `.?.`의 `?`는 받는 쪽의 것이라 그대로
둔다. `.?`는 옵션의 빌림(`&?T`)을 받지 않지만 `?.`는 받으므로, 원문을 고치는 형태 셋마다 `p.?` 다음에 `p.*.?`로도 묻는다. 줄에
받는 쪽만 남기는 시도(`receiverStart`)는 `a?.b`와 `a.?`의 `?`를 넘어간다. 시험은 `lsp-test`의 'A completion after `?.` lists the
members of the payload.'다.

### 확인

- `lsp-test` 93개(새 시험 다섯과 `select.zig`의 셋), lib 시험 'cl_vm_type_def_at finds the declaration of a type and
  cl_vm_implementations_at what implements a trait.'
- `exts/vscode/test` 22개(Windows): 타입 정의와 구현, 선택 넓히기와 링크, 편집기 밖에서 쓴 모듈, 확장의 명령과 Run File.

## 옛 MEMORY.md 요약 (2026-11-29 옮김)

`MEMORY.md`를 줄이면서 이 문서 본문에 없던 세부가 있어 그 항목을 그대로 옮겼다.

`libcyber` 위 별도 프로그램 `cyber-lsp`(Zig, `src/lsp/`, `cy` 모듈 직접 import), 컴파일러 재사용 · 파일 전체 재검사 ·
증분 없음, 위치는 바이트(`utf-8` 협상, 아니면 서버가 UTF-16 변환), 단계 P0~P5, P0(2026-11-12 구현): `CLReport`(범위
`pos` · `end_pos` · 끝 줄 · 열) · `cl_vm_compile_report_count` · `cl_vm_compile_report` ·
`cl_vm_compile_report_note`(`CL_REPORT_NOTE`, 템플릿 호출 지점은 `msg` 빔), `cl_vm_compile_error`는 그대로,
P1(2026-11-12 구현): `zig build lsp` → `cyber-lsp`, 진입점 `src/lsp_main.zig`(루트가 `src/`여야 `cli.zig` import 가능) ·
나머지 `src/lsp/`, 컴파일은 C API(`cl_vm_compile` + `skip_codegen`)로만 · 개요는 서버 쪽 `cy.Parser`, 진단 · 포맷 ·
documentSymbol · foldingRange(들여쓰기), 스레드 없이 `poll` 150ms 디바운스, 열린 문서 overlay(loader · resolver 래핑),
변경 시 열린 문서 전부 재검사, 검사 1회 ReleaseFast 약 5ms, `zig build lsp-test`(`test`에 포함), CLI 쪽 build_config에
`is32Bit` 추가(테스트에서 `debug.zig`가 읽음), `exts/vscode` 클라이언트(2026-11-13 실제 VS Code 1.146.0에서 확인:
`exts/vscode/test` · `task test:vscode`, `@vscode/test-electron` + `xvfb-run`, 아홉 항목 통과, user-data-dir은 짧은
경로여야 함, 이 컨테이너에서도 VS Code 다운로드와 실행이 된다), 발견 F-112(`#print('x')` 컴파일러 panic + 제네릭 컴파일
타임 호출의 문자열 인자 이중 해제, 2026-11-12 수정: 호출이 시작되면 인자는 피호출 쪽 것) · F-113(http `use` resolver
버퍼, 수정), 표준 모듈(`core`) 안의 오류는 문서의 호출 지점에 `In `core`: …`로, P2 sema 복구(2026-11-12 구현):
`cl_vm_set_error_recovery`(기본 꺼짐 · CLI는 안 켬 · 서버는 켬, `Compiler.recover`), 규칙은 본문(main · 함수 · 메서드 ·
템플릿 인스턴스)당 오류 하나 · 본문 안 문장 단위 복구는 연쇄 오류 때문에 안 함 · 구문/선언 오류는 그대로 중단,
`sema.StackMark`로 모든 청크의 스택 깊이를 되돌림, 실패한 템플릿 인스턴스는 `Instance.failed`(다시 물으면 새 리포트 없이
그 본문을 버림) · 시그니처 미해석 인스턴스는 건너뜀, 확인은 저장소 `.cy` 469개 + 오류 심은 변형 202개를 서버에 넣어
무충돌, F-114(검사마다 약 0.9kB 증가, 복구와 무관, 2026-11-13 수정), P3 hover · definition(2026-11-13 구현):
`cl_vm_set_symbol_info` + `cl_vm_symbol_at(vm, pos, &CLSymbolInfo)`(`detail` 한 줄 = 선언 첫 줄 또는 `이름 타입` 또는
식의 타입, 선언 위치), `src/refs.zig`가 기록 · 조회(main 청크만, 노드 원문이 이름과 같을 때만, 가장 작은 범위 · 심볼이
식보다 우선 · 나중 기록 우선), 훅은 `semaExpr` · `lookupIdent` · `lookupStaticIdent` · `getResolvedSym` ·
`semaAccessFieldName` · `pushLocalVar`, 지역 선언 위치는 이름 슬라이스 주소에서, 서버는 요청 때 그 문서를 다시
컴파일(`Server.compiled`), 저장소 `.cy` 462개에 hover · definition 21만 요청 무충돌, F-115(함수 없는 트레이트의
`Node.end()` 넘침, 수정), references · documentHighlight · rename(2026-11-13 구현): `cl_vm_symbol_refs`(`CLRange`,
지역은 선언 위치 · 심볼은 포인터로 같은 대상 판단, 선언의 이름 포함) · `CLSymbolInfo.kind`, 문서 안에서만 찾음(main만
기록) → rename은 지역 · 매개변수만 받고 함수 · 타입은 거절, completion · signatureHelp(2026-11-13 구현): 파서를 고치지
않고 서버가 커서 둘레를 보정한 사본을 컴파일(`src/lsp/complete.zig`, 3단계: 단어만 → 줄 나머지 버리고 괄호 닫기 → 줄을
받는 쪽 식으로), 컴파일러는 `cl_vm_members_at`(끝나는 식의 멤버) · `cl_vm_names_at`(범위의 이름) · `CLItem`,
signatureHelp는 `cl_vm_symbol_at`의 선언 첫 줄을 라벨로, 한계는 글자 수준 보정 · 같은 본문의 앞선 오류 뒤로는 지역이 안
나옴, F-116(private 필드 struct의 `print` · 보간 · `==` 컴파일 오류, 2026-11-13 수정: `meta.access`는 값의 필드를 가시성
검사 없이 읽음, `project_symbol_visibility.md` 보충) · F-114(2026-11-13 수정: 원인은 컴파일 타임 힙에 컴파일마다 남는
주인 없는 객체 약 14개 + reset이 그 힙을 안 비움 → reset에서 `heap.sweep()` · `releaseFreePages()`), 릴리스
번들(2026-11-13): Linux · macOS 번들에 `cyber-lsp` 포함(`latest-build.yml`의 cli 작업이 `zig build lsp`도 돌림) ·
`install.sh`가 심링크하고 서버 없는 번들 설치 때는 이전 서버를 지움 · Windows는 교차 컴파일만 확인이라 번들과
`zig build test`의 `lsp-test`에서 제외, 실제 릴리스 확인은 다음 태그에서, P4(2026-11-13 구현): 색인 없이 요청 때 폴더를
훑음(`src/lsp/workspace.zig`, 2000개까지) · `workspace/symbol`(파서만) · 워크스페이스 references(이름이 단어로 든 소스만
main으로 컴파일 + `cl_vm_symbol_refs_to(def_uri, def_pos)`, 300개까지) · `semanticTokens/full`(`cl_vm_symbol_tokens`) ·
선언의 이름 자리에서도 `cl_vm_symbol_at`이 답함(`refs.declAt`) · 필드 초기화 이름 기록 · `CL_ITEM_METHOD`, 주의: reset의
`heap.sweep()` 전에 심볼이 가진 값이 모두 놓여야 한다(타입 템플릿 인스턴스의 객체 param을 놓치면 Double free.
`Instance.releaseValues`, param 배열은 sweep이 읽으므로 남김), 실패한 컴파일 뒤 `FuncSym.first`가 없을 수
있다(`refs.declOf`), 최종 리뷰(2026-11-13, 서브 에이전트 셋: 컴파일러 · 서버 · API/릴리스): 조회 API는
`Compiler.refs_main`이 없으면 답하지 않음(컴파일 전 · reset 뒤 · 기록 끈 컴파일) · 실패한 인스턴스 메서드 예약은
모듈에서 뺌(F-118) · 복구는 할당 실패 뒤 멈춤 · 문서 경로는 정규 경로(`documentPath`, 심링크 · 같은 경로의 uri 둘 ·
`core` 같은 이름) · 닫을 때 재검사 · 워크스페이스 목록은 디렉터리 5000개 · 깊이 24 + 문서 사건까지 캐시 · 요청 id는
수/문자열만 · `install.sh`는 임시 파일로 먼저 받음, 접두사 퍼징(`.cy` 전체의 모든 접두사를 파서 · 컴파일러에)이 치다 만
소스의 충돌 여섯 종을 찾음(F-117, 수정) — 서버 작업 뒤에는 접두사 퍼징과 요청 sweep을 다시 돌릴 것, 다음은 파서 복구
또는 P5(함수 rename · code action · inlay hint) · Windows 확인
