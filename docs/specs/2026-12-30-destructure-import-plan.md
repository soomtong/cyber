# Destructure import 구현 계획

상태: 구현됨(2026-12-30). 4절은 권고대로 정했다(사용자, 2026-12-30). 1절은 구현 전의 동작이다.

```cy
use { cos, pi } from 'math'

print(cos(pi))
```

매뉴얼 'Destructure import.' 절은 이 문법을 'Planned Feature'로 적었다(`project_planned_features.md`). 지금은
'ParseError: Expected a name or `*` after `use`.'다. 중괄호 안 공백은 `{ cos, pi }`로 정해져 있다
(`project_fmt_brace_style.md`).

## 1. 지금 동작 (2026-12-30, `3b28b1ce`의 Debug 빌드로 확인)

- `use cos = math.cos`는 'The symbol `cos` is ambiguous. There are several functions with this name.'다.
- `use pi = math.pi`는 'Cannot get a symbol from a compile-time value of the type `float`.'다. 사용자 모듈의 `int`
  상수도 같다.
- 그래서 `use x = m.y`로 풀어 쓰는 구현은 매뉴얼 예제를 돌리지 못한다.
- `use * 'lib.cy'`는 오버로드 함수 · 상수 · 전역 · 템플릿을 모두 가져온다. 모듈의 심볼을 곧바로 별칭에 묶기 때문이다.
- `use *`는 순환에서 실패한다. `y.cy`가 `use * 'x.cy'`, `x.cy`가 `use * 'y.cy'`면 'The declarations use each other
  too deeply.'다. 매뉴얼은 순환 import를 허용한다고 적었다.
- `use *`로 받은 이름은 그 모듈을 거쳐 다시 보인다(`m.K`).

## 2. 설계

한 문장이 항목마다 `use_alias` 하나를 만든다. 별칭은 대상 모듈의 `Sym`을 직접 가리키므로 함수는 오버로드 전체가 따라오고,
상수도 된다.

이름 조회는 예약 단계에서 하지 않는다. `use *`처럼 `loadChunk`를 먼저 부르면 순환에서 같은 실패가 난다.

1. `declareUseImport`: `#[cond]` · URI · `deny_ffi` · `ensureModule` · `c.imports`는 지금 코드를 쓴다. 항목마다
   `reserveUseAlias`를 하고, 별칭은 "대상 모듈 + 멤버 이름" 상태로 둔다. `decl`은 항목 노드라서 중복 오류가 그 이름을
   가리킨다.
2. `resolveUseAlias`: 그 상태면 `loadChunk(대상)` 뒤 모듈 맵에서 이름을 찾는다. 없으면 'Cannot find the symbol `x` in
   `m`.'(비슷한 이름 제안 포함), 비공개면 `check_sym_visible`의 오류다. 찾은 것이 `use_alias` · `module_alias`면 따로
   거절한다. `check_sym_visible`은 별칭을 항상 통과시키므로(`module.zig:838`) 이 검사가 없으면 재수출이 된다. 오류
   문구를 새로 정한다. `pushSymResolveContext`를 거쳐야 한다.
3. 모든 별칭은 `resolveSym`에서 해석되므로 쓰지 않는 항목의 오타도 오류다.

대기 상태는 `resolveUseAlias`의 세 번째 모드다. 지금의 `else` 분기는 `decl`을 `use_alias` 노드로 cast하므로
(`sema_resolve.zig:232`) 플래그가 필요하다. 대기 중 `.sym`에는 대상 모듈의 chunk sym을 둔다. 이름 바꾸기가 없으면 멤버
이름은 별칭의 이름이다. `.sym`을 해석 여부와 관계없이 읽는 자리(`sym.zig`의 `isType` · `getStaticType` · `resolved`,
`getSymValueType`, `reportDeclParent`, `aliasesEvicted`)가 있어 `undefined`로 두면 안 된다.

### 선행 수정: 세션 이월

`compiler.zig:1076-1112`는 실패한 eval의 별칭도 넘기면서 `resolved = true`로 찍는다. 지금도 REPL에서 `use math` →
`use q = math.nope`(오류) → `print(1)` → `q`를 넣으면 'switch on corrupt value' panic이다(2026-12-30 재현). destructure는
항목 하나의 오타가 나머지까지 미해석으로 남기므로 먼저 고친다. 실패하거나 버린 eval에서는 `decl != null`인 별칭을
넘기지 않는다(N-289의 수정안과 같다).

확인할 것: `#if`나 컴파일 시간 평가가 예약 중에 항목을 쓰는 경우.

## 3. 단계

| 단계 | 내용 | 파일 |
| --- | --- | --- |
| 0. 선행 수정 | 2절의 세션 이월 | `compiler.zig`, `sym.zig` |
| 1. 문법 | `ImportStmt`에 항목 슬라이스, `parseUseStmt`의 `{` 분기(여러 줄 · 끝 쉼표 · 빈 목록 · 중복), Cyber 미러 | `parser.zig`, `ast.zig`, `builtins/cy.cy` |
| 2. 의미 | 2절의 지연 별칭 | `sema_resolve.zig`, `sym.zig`, `module.zig` |
| 3. 도구 | 포매터(`{ a, b }` 공백, 여러 줄), 항목별 unused 힌트와 quick fix, `recordSym`(hover · 정의 · rename), 완성, cbindgen | `format.zig`, `refs.zig`, `lsp/`, `tools/cbindgen.cy` |
| 4. 문서 · 문법 | 매뉴얼의 'Planned' 표시 제거, `unreleased.md`, 안내 문구, tree-sitter와 cyber.nvim, tars-agent | `docs/`, `sema_hint.zig`, `exts/tree-sitter` |

단계 0을 한 커밋, 1 · 2를 한 커밋, 3과 4를 각각 한 커밋으로 둔다. 1 · 2만 있는 동안에는 포매터가 `{cos, pi}`로 바꾸고 unused 힌트가
나오지 않는다(코드로 읽은 것, 실행 전).

`parser.zig`의 "Cyber has no `from ... import`" 힌트(`test/syntax/foreign_from_import_error.cy`)는 새 문법을 안내하도록
바꾼다.

### 시험 (`src/test/modules`, `behavior_test.zig`에 등록)

- 심볼 종류별: 오버로드 함수, 상수, 전역(읽기 · 쓰기), 타입, 템플릿, enum, trait
- builtin 모듈(`math`)과 상대 경로, 여러 줄 목록, `#[cond]`
- 오류: 없는 이름, 비공개 이름, 중복 항목, 로컬 선언과 충돌, 메서드 이름, 빈 목록
- 순환: 서로 가져오기(성공), 같은 이름의 순환('선언한 이름이 아님' 오류)
- 세션: 다시 선언, 실패한 입력 뒤의 입력
- 포매터 · LSP 시험

마지막에 `task verify`와 Fable 리뷰를 받는다.

## 4. 결정할 것

| 항목 | 권고 | 다른 안 |
| --- | --- | --- |
| 문법 | 매뉴얼대로 `use { a, b } from 'm'`. `from`은 `use` 안에서만 키워드(지금 std가 `from`을 이름으로 쓴다) | `use math.{ cos, pi }` |
| 모듈 지정 | 문자열만(`from 'math'`). `use m 'math'`와 같다 | `from math`도 허용 |
| 이름 바꾸기 | 1차에서 뺀다 | `{ cos as c }` |
| 재수출 이름 | 그 모듈이 선언한 이름만 가져온다. 매뉴얼 'Exporting.'과 맞고 나중에 넓힐 수 있다 | `use *`처럼 별칭도 허용 |

재수출을 나중에 허용하면, 최상위 `#if` 안의 `use`는 대상 모듈의 해석 때에야 선언되어(`compiler.zig:2407` · `2527`)
가져오는 쪽에서 보이지 않는 순서 문제를 먼저 풀어야 한다.

`m`이라는 모듈 이름은 묶지 않는다. 필요하면 `use math`를 따로 쓴다.

## 5. 이 작업 밖에서 찾은 것 (등록 전)

- `use x = m.y`가 오버로드 함수와 상수를 받지 못한다(1절). 매뉴얼 'Import a symbol.'은 심볼 일반을 말한다.
- `use *` 순환의 'declarations use each other too deeply'(1절).
- 실패한 `use x = m.y` 뒤의 세션 panic(2절 '선행 수정'). N-289 근처이고 다른 기기의 세션이 맡는지 확인한다.
