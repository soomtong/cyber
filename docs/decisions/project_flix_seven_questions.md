# Flix의 "컴파일러에 대해 모르는 일곱 가지"를 Cyber에 대 보기

작성일 2026-12-24. 상태: [구현] 네 단계를 모두 구현했다. 2c(기대 타입)는 재 보고 하지 않기로 했다.

원문: Magnus Madsen, "Seven Things I Don't Know About Compilers"(2026-12-20),
<https://blog.flix.dev/blog/seven-things-i-dont-know-about-compilers/>. 답을 주는 글이 아니라 Flix를 만들며 남은 질문 일곱을 적은
짧은 글이다. 그래서 "무엇을 가져올까"가 아니라 "Cyber는 같은 질문에 이미 답했나, 답이 맞나"로 읽었다.

## 1. 개요

확인은 0.5.15 릴리스 바이너리(linux x64)와 HEAD `3f6075cb` 소스로 했다. Zig가 없는 환경이라 소스를 고쳐 본 것은 없다.

| # | Flix의 질문 | Cyber의 지금 | 판정 |
| --- | --- | --- | --- |
| 1 | 블록 주석은 실수인가 | 없다. `--` 줄 주석뿐 | 유지. `//` · `/*` 힌트만 더했다 |
| 2 | 상태를 가진 REPL | 재선언은 가리기, 옛 코드는 옛 선언을 계속 쓴다 | 모델은 맞다. 오류 문구를 고쳤다 |
| 3 | 자동 완성의 순서 | 순위가 없었다. 이름순 | 적용했다. 원하는 이름이 1위인 비율 18% → 83% |
| 4 | AST를 디스크에 캐시, 믿어도 되나 | AST 캐시 없음. URL 소스 캐시는 검증 없이 믿었다 | AST 캐시는 하지 않는다. URL 캐시를 먼저 고쳤다 |
| 5 | 결정적인 컴파일러 출력 | 주소를 빼면 결정적(예제 74개) | 성질을 시험으로 고정했다 |
| 6 | 꼬리 재귀 검사가 `\|>`를 꿰뚫기 | TCO · `\|>` · 종료 검사 모두 없음 | 적용하지 않는다 |
| 7 | 참조 동일성 비교 | `^T`의 `==`가 동일성, 값은 구조 비교 | 이미 풀렸다. 매뉴얼에 관용구 한 줄 |

순서: URL 캐시 → 완성 순위 → 결정성 시험 → 문구 둘(REPL, 주석).

## 2. 핵심 디자인: 질문별 검토

### 2.1 블록 주석

Futhark의 글(Troels Henriksen, 2017)이 드는 논거는 어휘에 있다. C식 `/* */`은 겹치지 않아 이미 주석이 든 코드를 감싸면 깨지고,
Haskell식 중첩 주석은 문자열 안의 `-}`를 닫는 표시로 읽는다. 주석 안을 렉서로 읽으면 자연어 주석이 어휘 규칙을 지켜야 한다. 대안은
줄 주석과 편집기의 주석 토글이다.

Cyber에는 이유가 하나 더 있다. 줄 주석만 있으면 한 줄의 상태가 여러 줄 문자열 말고는 앞 줄에 기대지 않는다. LSP의 본문 보정
(`src/lsp/complete.zig`의 `codeEnd` · `appendClosers`)과 포매터가 이 성질에 기대고 있다. 넣지 않는 쪽이 맞다.

틈은 문구다. `#`에는 'A comment starts with `--`, not `#`.'가 있는데(`src/parser.zig` `checkPoundComment`) `//`와 `/*`에는 없다.

| 입력 | 지금 |
| --- | --- |
| `// line`, `/* block */`(줄 머리) | 'Unknown token: slash' |
| `x := 1 // c` | 'Expected right operand.' |
| `fn f(): // c` | 'Unknown token: slash' |

### 2.2 상태를 가진 REPL

Flix의 충돌은 (A) 람다를 포함한 값을 붙들고 (B) 선언을 바꿀 수 있어야 한다는 것이다. 선언이 바뀌면 값과 이미 생성한 코드가 틀려진다.
답은 언어마다 갈렸다.

| 방식 | 언어 | 값의 안전 | 고친 정의가 옛 호출자에 보이나 |
| --- | --- | --- | --- |
| 가리기(새 세대) | OCaml, GHCi, Swift | 지켜짐 | 아니오 |
| 제자리 교체 | Common Lisp, Ruby, Smalltalk | 실행 시간에 확인 | 예 |
| 교체 + 세대 번호 | Julia(world age) | 지켜짐 | 다음 최상위 호출부터 |
| 전부 다시 실행 | 노트북의 "Run all" | 지켜짐 | 예(부작용도 반복) |

Cyber는 가리기다(`project_session_methods.md`). 실행으로 확인했다.

~~~text
> fn f() -> int:
    | return 1
    |
> fn g() -> int:
    | return f()
    |
> fn f() -> int:
    | return 2
    |
> f()
`int` 2
> g()
`int` 1
~~~

정적 바인딩 · 인라인 · 이동 의미론을 가진 언어에서는 이 쪽이 맞고(`g`에는 옛 `f`가 이미 인라인돼 있다), Flix가 걱정한 "순수하던 람다가 효과를 얻는" 일은 생기지 않는다.
람다는 만들 때의 `f`를 계속 부르고, 옛 enum 값은 옛 타입의 값으로 남아 옛 함수에 그대로 들어간다.

틈은 그 사실이 보이지 않는다는 것이다. 타입을 다시 선언하면 문구가 서로 같은 이름을 댄다.

~~~text
CompileError: Expected argument `P`, found `P`, when calling `fn sum(P) -> int`.
CompileError: Expected type `P`, got `P`.
~~~

### 2.3 자동 완성의 순서

Flix의 사정(`def foo(s: S)`에서 `SemiGroup`이 먼저)과 같다. `src/lsp/server.zig`의 `onCompletion`은 `label` · `kind` · `detail`만 보내고
`sortText`를 보내지 않는다. LSP에서 `sortText`가 없으면 클라이언트가 `label`로 정렬한다. 목록도 `refs.zig`의 `Items.finish`가 이름순으로
만든다. `fn foo(s s`에서 앞에 오는 것은 `Scope` · `ScopeState` · `Set` · `Slice` · `Slice_elem`이고 `str`은 `s`로 시작하는 17개 중 열여섯 번째다.

"빈도 휴리스틱까지 가야 하나"를 재 보았다. `examples/*.cy` 74개에서 이름 1,511개를 골라 첫 글자만 남기고 완성을 요청한 뒤, 원래 이름의
순위를 다섯 정렬로 계산했다. 빈도는 그 파일을 뺀 나머지 73개에서 셌다. 186개는 목록에 없어 뺐다(n=1,325).

| 1위에 온 비율 | 타입 자리(382) | 값 자리(402) | 문장 머리(156) | 멤버(385) | 전체 |
| --- | --- | --- | --- | --- | --- |
| A 이름순(서버가 지금 주는 순서) | 4% | 14% | 3% | 49% | 20% |
| B 친 글자의 대소문자 → 이름순 | 9% | 45% | 38% | 50% | 35% |
| C 문맥 단계(종류 · 지역 · core 여부) | 42% | 77% | 46% | 50% | 55% |
| D 빈도만 | 84% | 49% | 78% | 81% | 72% |
| E 문맥 단계 + 빈도 | 84% | 80% | 63% | 81% | 80% |

- 값 자리는 문맥만으로 거의 끝난다(77% → 80%). 지역 변수가 먼저라는 규칙이 대부분을 맞힌다.
- 타입 자리와 멤버는 문맥으로 갈리지 않는다. 후보가 모두 타입이거나 모두 메서드라서다. 여기서는 빈도가 1위 비율을 42% → 84%, 50% → 81%로 올린다.
- 문장 머리는 단계가 빈도를 해친다(78% → 63%). 이 자리는 단계를 약하게 둔다.

Flix의 질문에 대한 답: 타입과 멤버에는 빈도가 필요하다. 다만 사용자를 기록하지 않아도 되고, 저장소 말뭉치로 만든 정적 표면 된다.

한계: 예제의 필자가 같아 빈도가 실제보다 잘 맞을 수 있다. 자리 구분은 정규식 흉내다. VS Code는 글자 맞춤 점수를 먼저 보므로 지금
사용자가 겪는 순서는 A와 B 사이다.

재다가 찾은 것:

- 값 뒤의 `s.`에 `str.ascii_lower` · `str.from_utf8` 같은 타입 함수가 나온다. 고르면 컴파일 오류다('Expected `1` arguments, found `2`').
- 주석 안과 `use ` 뒤에도 core 이름 170개가 그대로 나온다.
- core 이름 170개 중 76개는 매뉴얼에 없다(`slice_buffer_count`, `TccState`, `funcsym_t` 등). 내부 이름이 후보를 메운다.

선행 사례(소스를 읽어 확인): rust-analyzer는 점수를 더한다(기대 이름 일치 +40, 기대 타입 일치 +35 · 통일 가능 +15, 지역 +2,
import가 필요하면 −12, deprecated −15). 점수를 뒤집어 8자리 16진수 `sortText`로 보내고 최고점에 `preselect`를 켠다. gopls는 곱한다
(기본 1, 높음 10, 낮음 0.01, 타입 변환이 필요하면 ×0.5). 둘 다 빈도 표는 쓰지 않는다.

### 2.4 디스크 캐시와 신뢰

질문 둘이 섞여 있다. 빠른가, 믿을 수 있나.

빠른가: AST만 캐시하면 얻는 것이 작다. `project_startup_compile_cost.md`의 단계별 측정에서 토큰 · 파싱 · `use`는 16.6 ms 중 3.6 ms,
심볼 해석 · sema · 생성이 9.8 ms였다(닿은 본문만 검사하기 전의 값이라, 시작할 때 다시 잰다). AST를 읽어 와도 심볼과 타입으로 다시 이어야 한다. 이미 정한 방향
(`project_precompiled_bytecode.md`: core · std를 빌드 때 굽기 → 사용자 캐시)이 낫고, 첫 후보는 캐시가 실행 파일 안에 있어 신뢰 질문이
사라진다.

믿을 수 있나: 해시 하나로 둘 다 막히지 않는다.

| 위협 | 막는 것 |
| --- | --- |
| 낡음(소스 · 버전 · 플래그가 바뀜) | 키에 소스 해시, 컴파일러 빌드 id, `deny_*` 설정 |
| 손상(쓰다 멈춤, 동시 실행) | 임시 파일 + rename, 내용 해시 |
| 악의(누가 캐시 파일을 바꿈) | 해시로는 못 막는다(함께 바꾸면 된다). 소유자만 쓰는 디렉터리, 또는 읽은 뒤 다시 검증 |

Cyber에서는 셋째가 특히 무겁다. 빌림 검사와 `deny_ffi`는 sema가 강제하므로 sema를 건너뛴 결과를 읽으면 안전 규칙도 건너뛴다.
Python PEP 552의 구분(checked는 소스를 해시해 대조, unchecked는 외부가 책임)에서 Cyber가 고를 수 있는 것은 checked뿐이다.

0.5.15의 URL import 캐시(`src/cache.zig`)는 이 표를 지키지 않았다(실행 확인, 등록부 N-201 ~ N-206). 1단계에서 고쳤다.

- 경로를 URL 문자열로 만들어, `..`이 든 URL이 `~/.cyber` 밖에 파일을 썼다.
- scheme을 키에서 빼서, `http`로 받은 내용을 `https` import가 썼다.
- 제자리에 잘라 쓰고 내용 해시를 두지 않아, 바뀌거나 잘린 파일을 그대로 컴파일했다.

### 2.5 결정적인 출력

Flix의 원인(병렬 람다 리프팅 · 단형화의 GenSym)은 Cyber에 없다. 컴파일은 한 스레드에서 돌고 람다 이름도 고정(`lambda`)이다.

확인: 예제 74개를 다섯 번씩 `cyber compile`하고 9자리 이상 상수를 지우면 모두 같다. 지우지 않으면 매번 다르다. 살펴본 8개에서 다른
줄은 모두 `const_64`의 주소였다. 덤프가 찍지 않는 주소(호스트 함수, 문자열)도 바이트코드에는 있으므로 "바이트까지 같다"는 말은 아니다.
sema에는 포인터를 해시하는 맵이 있지만(`sema_call.zig:959`, `sema_func.zig:1118`) 찾기에만 쓰고 순회하지 않는다.

즉 성질은 성립하는데 지키는 시험이 없다. 이 성질에 기대는 것이 셋이다: fuel의 재현성(`docs/study/05-vm-runtime.md`), 두 빌드의 덤프 비교
(`src/tools/bc_norm.py`), 앞으로의 캐시 키. 누가 포인터 키 맵을 순회하는 코드를 넣으면 조용히 깨진다.

### 2.6 꼬리 재귀와 `|>`

세 전제가 모두 Cyber에 없다. `|>`는 기각했고(`project_collection_expr.md`: 메서드 연결이 같은 일을 하고 `|`는 캡처가 쓴다), 종료 검사는
없으며, 멈춤은 fuel · interrupt가 맡는다. TCO도 없다.

TCO 없이 버티는가: 꼬리 위치 재귀가 깊이 100만까지 돌고(0.15 s), 1,000만에서 'Stack overflow. The stack limit is 134217728 bytes.'로
위치와 함께 멈춘다. 스크립트에는 넉넉하다. 암묵 TCO는 trace를 지우고, 소멸자가 있는 언어에서는 꼬리 위치로 보이는 호출이 꼬리가 아닌
경우가 많다. Rust의 `become`(RFC 3407)이 새 키워드를 쓰는 까닭이 이것이다: 지역을 호출 뒤가 아니라 앞에서 소멸시킨다. 필요해지면
암묵 최적화가 아니라 그 꼴의 명시 표시로 본다.

### 2.7 참조 동일성

Flix는 구조 비교가 기본이라 동일성이 등식 추론을 깬다. Cyber는 타입이 둘을 가른다.

~~~cy
type Node:
    name str
    n    int

fn (&Node) `==`(o &Node) -> bool:
    return self.name == o.name

a := ^Node{name: 'a', n: 1}
b := ^Node{name: 'a', n: 2}
c := a
print(a == b)        --> false   (`^T`는 같은 객체인가)
print(a == c)        --> true
print(a.* == b.*)    --> true    (값은 `==` 메서드로)
~~~

Flix의 `Eq` 질문에 숨은 짝인 `Hash`도 닫혀 있다. `==`만 있는 타입을 `Map` 키로 쓰면 컴파일 오류다('`CI` declares `==` but not `hash`,
so two equal keys could hash apart.'). `^T` 키는 주소로 해시해 `==`와 맞는다. 언어를 바꿀 것은 없다. 매뉴얼의 "Comparison operators"에
`a.* == b.*`가 없어 한 줄 더한다.

## 3. 구현 계획

단계마다 따로 커밋하고, 서브에이전트 리뷰와 `task verify`를 거친다. 서로 기대는 단계는 없다.

### 1단계. URL 캐시 (P0)

상태: 구현함(2026-12-24). 파일: `src/cache.zig`, `src/cli.zig`, `src/http.zig`, `src/std/os.zig`.

1. 키는 URL 전체(scheme 포함)의 SHA-256이다. `~/.cyber/url/<URL의 해시>.url.json`이 url, 내용의 해시, 크기, 받은 때를
   적는다. 내용은 `<내용의 해시>.<확장자>`에 있다. 확장자는 글자와 숫자 8자까지만 URL에서 가져온다. Windows의 loader가
   `.dll`을 보기 때문이다. `.url.json`은 확장자로 나올 수 없는 이름이라, 서버가 보낸 내용이 다른 URL의 기록을 덮지
   못한다(리뷰에서 찾음).
2. 임시 파일에 쓰고 rename한다. 본문이 먼저, `.json`이 나중이다. 본문의 이름이 내용의 해시이므로 두 프로세스가 같은
   URL에서 다른 내용을 받아도 서로의 본문을 덮지 않는다. 계획은 본문의 이름도 URL의 해시였는데, 그러면 한 쪽의 본문과
   다른 쪽의 `.json`이 짝이 될 수 있어 바꿨다.
3. 읽을 때마다 해시를 대조한다. 다르면 조용히 다시 받지 않고 오류로 멈추고 `-r`을 안내한다. 손상 검사이지 서명이 아니다.
4. URL import, `#c.bind_lib`, `os.cache_url`이 모두 `cli.fetchUrl` 하나를 지난다.
5. loopback이 아닌 `http://` import는 오류다. redirect로 `https`를 벗어나거나 loopback에서 바깥의 `http`로 나가는 것도
   오류다. std의 HTTP client가 redirect를 가리지 않아 `src/http.zig`가 직접 따라간다.
6. 해시는 받은 내용으로 만들므로 받다가 잘린 것은 가려내지 못한다. 그래서 받은 길이를 `Content-Length`와 대조한다.
   구현하다가 찾은 결함이고 계획에는 없었다. 남은 한계: 길이를 알리지 않고 연결을 닫아 끝내는 응답은 잘려도 모른다.

### 2단계. 완성 순위 (P1)

상태: 2a와 2b를 구현함(2026-12-24). 파일: `src/lsp/complete.zig`(`placeOf`), `src/lsp/rank.zig`,
`src/lsp/rank_uses.zig`, `src/refs.zig`, `src/tools/lsp_rank.py`.

| 1위에 온 비율 | 타입 자리 | 값 자리 | 문장 머리 | 멤버 | 전체 |
| --- | --- | --- | --- | --- | --- |
| 전(이름순) | 6% | 6% | 1% | 49% | 18% |
| 후, 표에 든 예제로 잼(n=1,330) | 88% | 84% | 86% | 81% | 85% |
| 후, 표를 만들 때 뺀 예제로 잼(n=1,330) | 89% | 84% | 86% | 75% | 83% |

물은 이름은 1,511개다. 그 가운데 181개는 목록에 없어서 셈에서 뺐다. 매개변수처럼 새로 짓는 이름이거나, 이름을 지운 줄
때문에 그 함수의 분석이 멈춘 자리다. "전"은 서버가 준 이름을 라벨로 견준 것이라, 대소문자를 가리지 않은 2.3의 A와 조금
다르다. 계획과 달라진 것:

- 빈도 표는 예제만 센다. std 소스를 같은 무게로 섞으면 파서 안의 `pos` · `peek`이 앞에 와서 오히려 나빠진다(79% → 77%).
  std의 횟수는 예제에서 같은 이름끼리의 순서에만 쓴다.
- main 소스가 선언한 이름에는 표가 없으므로 바닥값(예제에서 20번 쓰인 이름만큼, 지역은 40번)을 준다. 이것 하나로 타입
  자리가 75%에서 86%로, 문장 머리가 76%에서 86%로 올랐다. 2.3의 계산에는 없던 것이다.
- 값 자리의 단계는 종류가 아니라 출처로 나눈다(지역, main, 내장). 더 단순한데 더 잘 맞는다(81% → 83%).
- 타입 자리에서는 모듈을 타입과 같은 단계에 둔다(`d time.Duration`).
- 2c(기대 타입)는 하지 않는다. 값 자리가 이미 84%이고 앞의 셋 안에는 98%가 든다.

계획은 다음과 같았다.

2a. 걸러 내기와 문맥(서버 안, C API 그대로)

- `complete.zig`에 `Place`를 둔다: `type` · `value` · `stmt` · `member` · `use_` · `none`. `enclosingCall`처럼 커서 앞을 토크나이저로
  읽어 정한다. 주석과 문자열 안은 `none`으로 빈 목록, `use ` 뒤는 모듈 이름만.
- `rank(place, item, typed) u32`를 순수 함수로 두고, 결과를 자릿수를 맞춘 `sortText`로 보낸다(LSP는 문자열로 견준다).
- 값을 받는 쪽이면 타입 함수를 뺀다. 이것은 순위가 아니라 결함이라 `refs.members`에서 고친다.

2b. 출처와 정적 빈도

- `refs.Item`과 `CLItem`에 출처(`local` · `main` · `builtin`)를 더한다. C 구조체가 바뀌므로 릴리스 노트에 적는다.
- `src/tools/`의 생성기가 `examples/` · std 소스에서 core 이름과 메서드의 빈도 표를 만들어 `src/lsp/`에 커밋한다. 사용 기록은 모으지
  않는다. 표에 없는 core 이름은 맨 뒤로 가므로 매뉴얼에 없는 내부 이름 76개의 문제도 함께 풀린다.

2c. 기대 타입(2b 뒤에 재고 정함)

- `enclosingCall`과 매개변수 타입으로 호출 인자 자리의 기대 타입을 얻어, 타입이 같은 지역을 앞에 둔다. rust-analyzer가 가장 크게 치는
  신호 가운데 하나지만, 값 자리는 이미 80%라 남은 이득이 작을 수 있다.

완료 기준: 2.3의 측정을 `src/tools/lsp_rank.py`로 남기고, 전체 1위 비율이 2a 뒤 50%, 2b 뒤 75%를 넘는다. 서버 시험에는 자리마다 하나씩
순서를 못 박는다(`fn foo(s s`에서 `str`이 `ScopeState`보다 앞).

### 3단계. 결정성 시험 (P2)

상태: 구현함(2026-12-24). `task verify`의 17단계이고 약 2초 걸린다.

- `src/tools/check_deterministic.sh`: 예제를 두 번 컴파일해 견준다. 계획은 `bc_norm.py norm`의 결과를 견주는 것이었는데,
  이 정규화는 함수를 이름순으로 늘어놓고 레지스터 번호와 함수 id를 지운다. 순서가 바뀌는 것이 바로 찾으려는 결함이라,
  주소(10 ~ 15자리 수)만 가리고 나머지는 그대로 견준다. 예제 74개가 모두 통과한다.
- `docs/study/05-vm-runtime.md`의 "같은 Cyber 빌드 + 같은 소스까지만 결정적"에 이 시험을 근거로 단다.
- 주소까지 없애는 일(재배치 표)은 하지 않는다. `project_precompiled_bytecode.md` 걸림돌 1의 몫이다.

### 4단계. 문구 (P2)

상태: 구현함(2026-12-24). 파일: `src/tokenizer.zig`(`foreignComment`), `src/parser.zig`(`reportErrorAtSrc`),
`src/sema_hint.zig`(`redeclaredTypeHint`).

- 주석: 파서가 `//`나 `/*`에서 멈추면 어떤 오류였든 이 문구로 바꾼다. 둘 다 맞는 프로그램에는 나오지 않으므로 자리를
  하나씩 짚지 않아도 된다. `x := 7 // 2`와 `x := 7 // two`는 글자만으로 가를 수 없어서, 식 뒤에서는 두 뜻을 모두 말한다:
  'A comment starts with `--`, not `//`. To divide integers, use `/`, which rounds toward zero.' `x /*b`는 전에는
  포인터로 나누는 식으로 읽혔고, 이제 오류다. `// don't`는 작은따옴표 때문에 토크나이저가 먼저 멈추므로 거기서도 같은
  문구를 낸다.
- REPL: 두 타입의 이름 옆이 아니라 끝에 문장을 붙인다. `[]P`나 `Box[int]`처럼 안쪽이 다른 때에도 어느 이름이 갈렸는지
  말할 수 있다. 고치는 법은 'Declare or make again what has the earlier one.' 하나다. 낡은 쪽이 변수의 값인지, 받는
  함수인지, 값을 만드는 함수인지는 오류 자리에서 알 수 없다.

계획은 다음과 같았다.

- REPL: 오류에 나오는 두 타입의 이름이 같고 선언이 다르면 앞 입력의 것을 밝힌다. 초안: 'Expected argument `P`, found `P` of an earlier
  input, when calling ...'. 이름을 만드는 `types.allocTypeName`이 아니라 두 타입을 함께 아는 오류 자리(`sema_hint.zig`의 함수 하나)에서
  붙인다.
- 주석: 피연산자가 올 자리나 문장 머리의 `//` · `/*`에 'A comment starts with `--`, not `//`.'. `a // b`는 Python의 정수 나눗셈일 수도
  있어, 뒤에 식이 오면 '`/` of two integers is already an integer division.' 꼴로 나눈다(문구는 구현 때 정함).
- 매뉴얼에 `a.* == b.*` 한 줄.

## 4. pros vs cons

| 단계 | pros | cons · 위험 |
| --- | --- | --- |
| 1 URL 캐시 | 결함을 부류째 닫는다. Windows에서 못 쓰는 글자(`:` · `?`)도 함께 사라진다 | 캐시를 사람이 열어 보기 어려워진다(`.json`이 보완). 한 번 다시 받는다 |
| 2a 문맥 | C API를 건드리지 않고 이득의 절반 이상 | 자리 판정이 토큰 흉내라 틀릴 수 있다. 틀려도 순서만 나빠지게 거르기는 확실한 자리에만 |
| 2b 빈도 | 타입 · 멤버에서 가장 크다. 기록을 모으지 않는다 | 생성물이 하나 늘고 core가 바뀌면 낡는다. 예제 취향이 굳는다 |
| 3 결정성 | 캐시 · fuel · 회귀 비교의 전제를 지킨다 | verify가 조금 길어진다 |
| 4 문구 | 싸다. 에이전트가 틀리는 자리와 겹친다 | `//`의 두 뜻을 가려야 한다 |

하지 않는 것과 까닭:

- 블록 주석, `|>`, 암묵 TCO, 종료 검사: 2.1 · 2.6.
- REPL의 제자리 교체: 인라인된 호출자를 다시 컴파일하는 의존 그래프가 필요하고, `project_session_methods.md`가 메서드에 대해 같은 안을
  이미 기각했다.
- 사용자 스크립트의 AST · 바이트코드 캐시: 2.4. 순서는 `project_precompiled_bytecode.md`를 따른다.

## 5. 앞으로의 설계에 미치는 영향

- 1단계의 내용 해시는 lockfile(`project_general_purpose.md`)의 재료다. Deno는 `deno.lock`에 무결성 해시를 적고 다음 실행에서 대조한다.
  lockfile을 정할 때 캐시가 적어 둔 해시를 그대로 옮기면 된다.
- 3단계의 성질은 나중에 컴파일을 병렬로 돌릴 때 지켜야 할 조건이 된다. Flix가 겪은 문제는 병렬화 뒤에 이름을 정해서 생겼다. 병렬화를
  한다면 이름 · id는 소스 순서로 먼저 정하고 본문만 나눈다.
- 2.4의 표는 바이트코드 캐시를 시작할 때의 요구 목록이다.

## 6. 사용자가 정할 것

1. 1단계를 0.5.16으로 따로 낼지. 추천: 따로 낸다. 다른 단계를 기다릴 까닭이 없다.
2. `http://` import를 계속 받을지. 추천대로 막아 두었다(loopback은 된다). 되돌리려면 `cli.zig` `zResolve`의 검사 하나를
   지운다.
3. `CLItem`에 출처를 더해 C API를 바꿔도 되는지. 추천대로 `origin`을 더했다. 되돌리려면 서버가 빈 소스의 목록과 견주어
   core 이름을 가린다.

## 7. 출처

- 위 원문. <https://futhark-lang.org/blog/2017-10-10-block-comments-are-a-bad-idea.html>
- rust-analyzer `crates/ide-completion/src/item.rs`(`CompletionRelevance::score`), `crates/rust-analyzer/src/lsp/to_proto.rs`(`set_score`).
- gopls `gopls/internal/golang/completion/completion.go`. LSP 3.17 `CompletionItem`.
- PEP 552 <https://peps.python.org/pep-0552/>. Deno <https://docs.deno.com/runtime/packages/>.
- Rust RFC 3407 <https://github.com/rust-lang/rfcs/pull/3407>(열려 있음).
- 2.2의 표에서 Cyber 밖 언어의 동작은 일반 지식이고 이번에 실행해 보지 않았다.
