---
aliases: [Cyber 언어 투어, language-tour, 0.5.13 투어]
tags:
  - study
  - cyber
  - language-design
  - type-system
  - ownership
  - concurrency
---

# 00. Cyber 0.5.13 언어 투어: 설계자를 위한 지도

> 기준: 커밋 `adade453`(Release 0.5.13, 2026-12-22). 줄 번호는 모두 이 커밋 기준이다. 이 장의 앞선 판은
> 0.5.10(`c2e4dbd0`) 기준이었다. "예제로 보기" 절의 예제(`x00_*.cy`)는 배포된 0.5.13 Linux x86_64 바이너리로 돌렸다.
> 근거 문서: `docs/docs.md`(언어 매뉴얼), `docs/agent-guide.md`(`cyber doc --for-agents`로 바이너리에 들어가는 안내),
> `docs/releases/0.5.0.md` ~ `0.5.13.md`, `docs/decisions/*.md`.
> 실행: `adade453`에서 ReleaseSafe로 빌드한 macOS aarch64 바이너리(`--version`은 `Cyber 0.5.13-DEV build-0-local`). 이
> 장의 코드 블록 가운데 "실행 확인"이라 적은 것은 그 바이너리로 돌린 출력을 그대로 실었다. 경로 접두만 지웠다. 4절의
> 예제는 같은 커밋의 Debug 빌드로도 돌려 누수 보고가 없음을 확인했다. 같은 커밋의 Linux aarch64(musl 정적) 바이너리로도
> 모든 예제 파일을 돌렸고, 차이는 6절에 적었다. "코드 판독"은 실행하지 않고 소스만 읽은 것이다.
> 다음 장: [01-pipeline-front-end.md](01-pipeline-front-end.md)

## 1. 한줄 요약

Cyber 0.5.13은 바이트코드 VM에서 도는 스크립트 언어다. off-side rule 문법 위에 다음을 얹었다.

- 정적 타입과 값 의미론
- affine move, 그리고 lifetime 파라미터가 없는 두 종류의 borrow(`&T`, `&&T`)
- ARC 공유 참조(`^T`)
- 정적 정보만 있는 typed error set과 할당 없는 newtype
- 색 없는(colorless) fiber와 structured concurrency

검사는 거의 전부 sema의 한 번 전진 통과에서 끝나고, 정적으로 닫지 못한 자리는 런타임 검사로 메운다. 전역 변수나 `^T`
뒤의 별칭, 버퍼를 나눠 가진 slice 사본, 참조 순환이 그런 자리다. 0.5.11 ~ 0.5.13은 표면을 조금 넓히고(`[&const]T`,
`for xs |&&x|`, `s.spawn`) 그 런타임 검사의 범위를 지역 변수에 담은 borrow까지 늘린 구간이다.

## 2. 이 장이 다루는 설계 문제

투어가 답하려는 질문은 둘이다.

첫째, 정적 타입 스크립트 언어는 어디까지 "적지 않아도 되게" 할 수 있는가. Python, Perl, Shell을 대신하는 스크립트와
LLM이 쓰는 스크립트(tars-agent의 CodeAct 실행 언어, `docs/decisions/project_direction.md` "용도")가 같은 언어를 쓴다.
표기가 늘면 토큰과 실수 지점이 늘고, 표기가 줄면 검사가 약해진다. Cyber가 표기를 줄이는 도구는 넷이다.

- 지역 타입 추론과 infer 파라미터 `%T`
- `NoCopy` 값의 암시적 move
- 이름이 마지막으로 나오는 문장에서 끝나는 borrow
- 함수 시그니처에 나타나지 않는 `await`

둘째, 한 언어 안에 값 타입(struct, `[]T`), 유일 소유(`NoCopy`), 공유 소유(`^T`), borrow(`&T`, `&&T`)가 함께 있을 때
사용자가 기본으로 만나는 것은 무엇이어야 하는가. 다른 언어의 답은 이렇게 갈린다.

| 언어 | 기본으로 만나는 것 | ownership · lifetime을 다루는 장치 |
|---|---|---|
| Rust | 유일 소유 + borrow | lifetime 파라미터, MIR 위의 NLL borrow checker, `Rc`/`Arc` 선택 |
| Swift | 값 타입과 참조 타입(class)의 이원 구조 | ARC, law of exclusivity(정적 + 동적), 최근의 `~Copyable`/`borrowing`/`consuming` |
| Nim 2 | 값 의미론 + ARC/ORC | 컴파일러가 마지막 읽기를 move로 바꾸는 최적화, `sink`/`lent` |
| Go | 값 struct + 포인터 + tracing GC | 없음(escape analysis가 힙 배치를 정한다) |
| Python | 모든 것이 참조 | GC + 참조 계수 |
| Cyber | 값(struct 복사, `[]T`의 버퍼 공유) | `NoCopy` 암시적 move, `&T`/`&&T` 계수 검사, `^T` ARC, `scope` 수식어 |

프로젝트는 스스로를 "자연어 → 의사 코드 → 타입 있는 자동 메모리 언어 → 저수준 시스템 언어"의 세 번째 단계 언어로
규정한다. `move`, `&&`, `NoCopy`는 성능을 다듬을 때 꺼내는 네 번째 단계의 도구로
둔다(`docs/decisions/project_direction.md` "정체성"). 이 위치를 사용자 쪽에서 적은 것이 `docs/agent-guide.md`
"Principles"의 두 번째 줄 "Use heap references `^T`, borrows `&T`, `move`, traits, templates, generators, fibers and
`spawn` only when you must."다.

이 장은 그 결정이 표면 문법에서 어떻게 보이는지를 기능별로 훑고, 각 기능을 다른 언어의 메커니즘과 비교한다. 내부는 01 ~
08장으로 넘긴다.

## 3. 이론적 배경과 계보

투어는 이론 장이 아니다. 아래 표는 뒤 장의 계보를 한 줄씩 예고하는 색인이다. 각 용어의 정의와 계보는 "장" 칸에 적은
장에서 처음 밝히며, 정의는 [00-glossary.md](00-glossary.md)와 같은 것을 쓴다. 이 장 본문은 용어를 원어로만 쓴다.

| 기능 | 계보(한 줄) | Cyber가 고른 것 | 장 |
|---|---|---|---|
| 들여쓰기 블록 | off-side rule, Landin 1966 "The Next 700 Programming Languages"(ISWIM) | `:` 뒤에서만 블록이 열린다. 줄 잇기는 여는 괄호 · 쉼표 · 연산자 뒤, 그리고 더 깊게 들여 쓴 `.name` 줄(0.5.10) | 01 |
| 값 의미론 | C++/Swift 전통, mutable value semantics(Racordon 외 2022) | struct는 필드별 복사, `[]T`는 버퍼 공유 + 길이 분리(Go slice와 같은 모양) | 06 |
| affine move | linear logic(Girard 1987)에서 affine type, Rust의 move | `NoCopy` 값은 복사가 일어날 자리에서 암시적으로 move. 런타임 drop flag 없음 | 06 |
| borrow | Cyclone의 region에서 Rust borrow checker로 | lifetime 파라미터 없음. 지역 변수 단위의 공유 · 배타 계수와 블록 깊이, `scope` 수식어 | 06 |
| borrow의 끝 | Rust NLL(RFC 2094, 2017): MIR CFG 위의 liveness | 블록 안에서 그 이름이 텍스트로 나오는 마지막 문장 | 03, 06 |
| 공유 참조 | 참조 계수(Collins 1960), ARC | `^T`는 ARC, 순환은 프로그램 끝에서 탐지해 panic. weak 참조 없음 | 06 |
| 별칭 배타성 | Swift SE-0176(law of exclusivity, Swift 4.0): 지역 변수 · `inout` · struct property는 정적, class property · global은 동적 검사 | 전역 변수 · `^T` 뒤의 자리를 런타임 표로 검사(0.5.8). 지역 변수에 담은 borrow(0.5.11)와 버퍼를 나눈 slice 사본의 원소(0.5.13)까지 넓어졌다 | 06 |
| sum type | Hoare 1972, Hope, ML | `enum`에 payload가 있으면 choice. `?T`, `!T`도 choice | 02 |
| typed error set | Zig error set. CLU signals나 Java checked exception과는 다른 계열 | 이름의 평평한 집합. payload 없음. `!T`와 같은 레이아웃 | 02 |
| newtype | Haskell `newtype`(Haskell 1.3에서 도입. 1.4 Report 서문의 'Highlights of Haskell 1.3'과 from12to13 문서로 확인, 1.3의 발표 연도는 원문에서 확인하지 못함), Modula-3 `BRANDED`(`REF` · `OBJECT` 앞의 표지) | 필드 하나짜리 tuple struct. 값 타입이라 할당 없음 | 02 |
| trait | type class(Wadler & Blott 1989), Rust trait | 수신자는 항상 shared borrow(`&T`). 동적 dispatch는 `^Dyn[T]`/`&Dyn[T]` | 02 |
| 제네릭 | C++ template의 monomorphization | 인스턴스화마다 본문을 다시 검사하고 memoize. trait 제약은 사용 쪽에서만 검사 | 02, 03 |
| 지역 타입 추론 | local type inference(Pierce & Turner, TOPLAS 2000; POPL 1998 발표본의 확장) | `%T`는 인자를 왼쪽에서 오른쪽으로 맞추며 묶는다. 전역 unification 없음 | 02, 03 |
| 정수 넘침 | Rust RFC 560(2014: debug assertion이 켜지면 panic, 꺼지면 two's complement wrap), Zig, Swift의 trap | 부호 있는 정수는 빌드 모드와 무관하게 panic | 05 |
| closure | Landin 1964 | 기본은 생성 시점 값 복사(C++ `[=]`, Rust `move`, Swift 캡처 목록과 같은 쪽) | 06 |
| generator | CLU iterator(1977), Python PEP 255 | stackless, 프레임 하나를 힙에 | 07 |
| fiber | coroutine(Conway 1963), stackful/stackless 분류(de Moura & Ierusalimschy 2009) | stackful, 512바이트에서 자라는 스택 | 07 |
| `await` | async/await와 function coloring(Nystrom 2015 "What Color is Your Function?") | 색 없음: 시그니처에 async가 없다. Lua · Go · Java Loom 쪽 | 07 |
| structured concurrency | Sústrik 2016(libdill), Smith 2018(Trio nursery), Swift SE-0304(task group, Swift 5.5) | `scope |s|:` 블록. fiber는 `s.start`, 스레드는 `s.spawn`(0.5.13). 취소는 예외가 아니라 강제 unwind | 07 |

이 장에 "Rust를 닮은 스크립트 언어"라는 요약을 씌우지 말아야 한다. Cyber에는 lifetime 파라미터가 없고, trait bound로
본문을 검사하는 제네릭도 없다(4.9절의 실험). borrow checking의 단위도 region이 아니라 지역 변수와 문장이다. Cyber의
borrow checker는 독립 pass가 아니라 sema 안의 검사다.

## 4. Cyber의 메커니즘: 기능별 투어

절의 순서는 2절의 두 질문을 따른다.

- 4.3 ~ 4.4절은 둘째 질문에 대한 답이다. 값, 유일 소유, 공유 소유, borrow 가운데 무엇이 기본인가를 다룬다.
- 4.5 ~ 4.11절은 0.5.x가 한 방향으로 넓힌 타입 시스템이다. 그 방향은 "검사는 컴파일 타임에, 런타임 표현은
  그대로"다(`project_direction.md` "0.5부터의 설계 원칙" 2).
- 4.12 ~ 4.14절은 colorless `await`로 이어지는 제어 추상화다.

각 절은 같은 틀로 읽는다. 주류 언어가 고른 메커니즘을 보고, Cyber가 고른 더 작은 메커니즘을 본 뒤, 그것이 버린 대안과
새는 자리를 본다. Cyber의 메커니즘은 대개 sema 한 번의 전진 통과에서 끝나는 근사다. 새는 자리는 8절에 모았다.

### 4.1 실행 모델

`cyber file.cy`는 파일 하나를 컴파일한 뒤 바이트코드 VM에서 돌린다. 백엔드는 VM 하나다. C 백엔드, JIT, wasm
freestanding은 지웠다(`project_direction.md` "백엔드").

0.5.12부터 바이트코드는 sema가 만든 트리 IR에서 바로 나오지 않고 중간 IR(MIR)을 거친다. 0.5.13에서는 옛 경로를 지워 모든
함수가 MIR을 거친다(`docs/decisions/project_mid_ir.md`, 04장). 언어의 의미, 진단, 스택 트레이스는 그대로이고
`cyber compile`의 덤프 모양만 바뀌었다.

타입 오류는 첫 문장이 실행되기 전에 `CompileError`로 나온다. 최상위 문장이 곧 프로그램이다. `fn main()`을 선언하면
그것이 진입점이고, 둘을 섞으면 오류다.

```text
cyber                    REPL
cyber file.cy            컴파일 + 실행
cyber compile file.cy    바이트코드 덤프
cyber fmt [--check] ...  포매터(src/format.zig)
cyber doc [topic]        매뉴얼 절 출력. --for-agents는 agent-guide.md, --api <module>은 모듈 시그니처
cyber version            버전(--version도 같다)
```

0.5.10에서 시작 비용 모델이 바뀌었다. core와 표준 모듈의 함수 본문은 프로그램이 닿을 때만 검사하고 생성한다. 호출, 함수
값, trait 구현이 닿는 경우다. 이름이 `@`로 시작하는 hook(`@init`, `@deinit` 등)과 템플릿 인스턴스의 본문은 닿는지 묻지
않고 검사한다(`src/compiler.zig:1485` `semaReachedFuncs`, `:1462` 이하의 판정, `src/chunk.zig:58` `lazy_bodies`).
`use os` + `print(1)`이 컴파일하던 함수가 696개에서 168개로 줄었고, M1 Max에서 17.8 ms가 9.8 ms가
됐다(`docs/releases/0.5.10.md` "성능").

그 뒤의 기록은 둘이다. 0.5.11은 extern 바인딩을 늦춰 9.6 ms → 8.6 ms가 됐고(`docs/releases/0.5.11.md`), 0.5.12는 MIR
때문에 약 9%(0.8 ms) 늘었다(`docs/releases/0.5.12.md`). 위의 0.5.10 수치까지 셋 다 기록 인용이고 이 판에서 다시 재지
않았다.

사용자 스크립트와 사용자 모듈은 여전히 전부 검사한다. 이 방식은 Zig의 lazy 선언 분석이나 rustc의 query 기반
demand-driven 컴파일과 같은 방향이지만, 범위는 "표준 라이브러리 함수 본문"으로 좁다. 대가는 닿지 않은 표준 함수 본문의
컴파일 오류가 보고되지 않는다는 것이다. 테스트 "Every body of the standard modules compiles."(`src/cli.zig:745`)가 그
구멍을 따로 막는다. 자세한 것은 03장에서 다룬다.

#### 예제로 보기: 부르지 않는 함수의 타입 오류와 첫 문장

최상위 문장이 곧 프로그램이라도 실행은 파일 전체의 sema가 끝난 뒤에 시작한다. 부르지 않는 함수에 타입 오류를 두면 첫
`print`도 돌지 않는다.

```cy
-- x00_check_first.cy
print('first')
fn never_called() -> int:
    return 'xy' + 1
```

```
CompileError: Cannot apply `+` to `str` and `int`. To join them, write `'xy%{1}'`.

x00_check_first.cy:4:19:
    return 'xy' + 1
                  ^
exit=1
```

`first`가 찍히지 않았다. 같은 모양의 Python 프로그램은 `first`를 찍고, `never_called`를 부르지 않으므로 끝까지 정상
종료한다. Perl과 셸도 이런 타입 오류를 실행 전에 말하지 않는다. Cyber에서 사용자 청크는 위에서 본 lazy body의 대상이
아니다. 그래서 함수에 닿는지와 무관하게 `performChunkSema`가 본문을 본다.

스크립트에서 이 차이가 큰 곳은 부작용의 원자성이다. 파일을 지우는 첫 문장 뒤에 오타가 있어도 "반쯤 실행된 스크립트"가
생기지 않는다. 다만 막는 것은 컴파일 오류뿐이다. panic과 처리하지 않은 `error`는 앞 문장의 부작용이 남은 뒤에 난다.

`fn main()`과 최상위 문장을 섞는 것도 같은 단계에서 거부된다. `fn main(): ...` 아래에 `print('top')`을 두면 'A program
with a `main` function cannot have statements or local variables at the top level. Move this into `main`.' 오류가
난다(`src/sema.zig:909`, 실행 확인). 두 진입점의 실행 순서를 규칙으로 정하는 대신 하나만 허용한 것이다.

### 4.2 문법 표면

- 블록은 `:` 뒤의 줄바꿈과 들여쓰기다. 한 문장이면 같은 줄에 쓴다(`if ok: print(1)`). 빈 블록은 `pass`.
- 주석은 `--`, 문서 주석은 `--|`. `;`는 문법이 아니다.
- 선언은 `x := e`, 재대입은 `x = e`, 타입을 쓰면 `var x T = e`다. 전역 변수는 `global g T = e`, 컴파일 타임 상수는
  `const`다.
- 타입 수식어는 모두 전치다: `?T`(Option), `!T`(열린 Result), `E!T`(닫힌 Result), `^T`(공유 참조), `&T`, `&&T`(borrow),
  `[]T`(slice), `[N]T`(vector), `[&]T`(span), `[&const]T`(읽기 전용 span, 0.5.11).
- 다중 대입(0.5.0): `a, b = b, a + b`. 오른쪽을 모두 평가한 뒤 왼쪽에 쓴다.
- 점 리터럴: 목표 타입이 알려지면 `.point`, `.line(20)`, `.NotFound`처럼 타입 이름을 뺀다.
- 체인 잇기(0.5.10): 문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!` · `?.name`으로 시작하면 앞 줄의 식을
  잇는다(`src/parser.zig:4289` `chainContinuation`, `:4315` `chainTokenAt`,
  `docs/decisions/project_chain_continuation.md`).
- `[N]T{...}`의 원소 수는 `N`과 같아야 한다(0.5.11). `[2]int{1, 2, 3}`은 '`[2]int` takes 2 elements, found 3. Write
  `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.' 오류다(실행 확인). 0.5.10은 조용히 `[3]int`로
  만들었다(10장 O-16).

Python과 표면이 비슷하지만 의미 규칙은 다르다. truthiness가 없어서 `if xs:`는 오류다. 논리 연산자는
`and`/`or`/`not`이고, `&&`/`||`/`~`는 비트 연산자다. `||`는 error set의 합에도 쓰인다(4.6절). 문법 세부와 토크나이저의
indent 처리는 01장에서 다룬다.

#### 예제로 보기: Python과 갈라지는 표면 규칙

위 목록에서 문장으로만 적은 규칙(점 리터럴, 다중 대입, 논리와 비트 연산자의 이름)을 한 파일에 모았다.

```cy
-- x00_surface.cy
type Color enum:
    case red
    case green

fn name(c Color) -> str:
    switch c:
        case .red: return 'red'
        case .green: return 'green'

fn yes(tag str) -> bool:
    print('eval %{tag}')
    return true

xs := []int{0}
if xs.len() > 0 and xs[0] == 0:         -- 빈 목록 · 0을 비교로 적는다
    print('has zero')
if yes('a') or yes('b'):                -- or는 short-circuit
    print(6 && 3)                       -- 비트 AND
    print(6 || 3)                       -- 비트 OR
print(name(.green))                     -- 목표 타입 Color가 .green을 정한다
a, b := 1, 2
a, b = b, a + b
print('%{a} %{b}')
var o ?int = 3
print(if (o == none) 'none' else 'some')
```

```
has zero
eval a
2
7
green
2 3
some
exit=0
```

`eval b`가 없으므로 `or`는 short-circuit이다. `&&`와 `||`는 정수를 받는 비트 연산이라 `6 && 3`이 `2`, `6 || 3`이
`7`이다. C 계열에서 온 독자가 `if a && b`라고 써도 조용히 다른 뜻이 되지는 않는다. 피연산자가 `bool`이라 'Cannot find
the symbol `&&` for `bool`.'로 걸린다(실행 확인). `a, b = b, a + b`의 결과 `2 3`은 오른쪽을 모두 읽은 뒤 쓴다는 규칙의
확인이다. 차례로 대입했다면 `2 4`다.

truthiness가 없다는 규칙의 거부 쪽은 이렇다.

```cy
-- x00_truthy.cy
xs := []int{1}
if xs:
    print('non-empty')
```

```
CompileError: Expected type `bool`, found `[]int`.

x00_truthy.cy:3:4:
if xs:
   ^~
exit=1
```

고친 꼴은 `if xs.len() > 0:`이다. Python의 `if xs:`는 빈 목록 · `None` · `0`을 같은 분기로 보내므로 "값이 없다"와 "값이
비었다"가 섞인다. Cyber에서는 앞의 것을 `?[]T`의 `if x |v|:`로, 뒤의 것을 `len()` 비교로 가른다. 조건 자리의 목표 타입이
`bool` 하나라서 sema는 변환 규칙을 둘 필요가 없다.

### 4.3 값 의미론과 affine move

struct 대입은 필드별 복사다. `[]T`의 복사는 원소 버퍼를 공유하고 길이를 따로 갖는다. `Array[T]`, `Map` 같은 `NoCopy`
타입은 복사가 일어날 자리에서 `move`를 적지 않아도 move된다. 인자, 초기화, 대입, 리터럴의 필드와 원소가 그런 자리다.
복사 가능한 값도 `move`를 붙이면 move되고, 그러면 원본이 끝난다. Rust에서 `Copy` 타입에 move가 없는 것과
다르다(`docs/docs.md` "Moving.").

실행 확인:

```cy
type P:
    name str
    age int

a := P{name: 'kim', age: 3}
b := a              -- 필드 단위 복사
b.age = 9
print('%{a.age} %{b.age}')

xs := []int{1, 2, 3}
ys := xs            -- []T 복사는 버퍼를 공유한다
ys[0] = 100
ys.append(4)        -- 길이는 각자
print('%{xs} %{ys}')

arr := Array[int]{1, 2}
fn total(a Array[int]) -> int:
    s := 0
    for a |x|:
        s += x
    return s
print(total(arr))   -- NoCopy: 암시적 move
arr = Array[int]{7} -- 같은 블록에서 다시 살린다
print(arr.len())

n := 5
m := move n         -- 복사 가능한 값도 move하면 원본이 끝난다
print(m)
```

```text
3 9
{100, 2, 3} {100, 2, 3, 4}
3
1
5
```

move한 뒤에 쓰면 오류가 난다(실행 확인):

```text
CompileError: `arr` was moved at 4:13. Borrow it with `&arr` or clone it to use it here.

01_values_err.cy:5:7:
print(arr.len())
      ^~~
```

Rust는 조건부 move 뒤에 값을 소멸시켜야 하는지를 drop flag로 런타임에 기록한다. RFC 320(non-zeroing dynamic drop,
2014)이 값 안에 숨겨 두던 flag와 drop 뒤의 zeroing을 없애고, 정적으로 정해지지 않는 경로에만 함수 프레임의 stack-local
boolean flag를 두게 했다.

Cyber는 drop flag를 두지 않는다. 대신 move를 "선언한 블록 또는 그 블록 안의 분기"로 제한하고, move하지 않은 분기의
끝에서 소멸자를 부른다. 암시적 `else`도 그런 분기에 든다. 그래서 `@deinit`이 블록 끝보다 일찍 돌 수 있다. 반복 본문이
바깥 변수를 move하려면 `break`/`return`으로 나가거나 다음 반복 전에 다시 대입해야 한다(`docs/docs.md` "Moving.",
`docs/decisions/project_last_use.md`). move 뒤 사용 오류는 `src/sema_expr.zig:431`, 바깥 블록 재대입 오류는
`src/sema_assign.zig:1317`이 낸다.

이 규칙 덕에 "블록 끝의 상태가 런타임 flag 없이 정해진다". 대가는 표현력이다. 변수를 선언한 블록도, 그 변수를 move한
분기도 아닌 다른 블록에서 다시 대입하는 코드는 'Cannot assign to `acc` here: it was moved at 5:6 and it is declared in
an outer block. ...'로 거부된다(실행 확인). 부분 move(`move f.b`)는 허용하지만, 그 값을 통째로 쓰는 것은 다시 채울
때까지 금지된다. 06장이 이 분석을 IR 수준에서 따라간다.

#### 예제로 보기: 갈래 끝의 소멸 시점

drop flag가 없다는 결정이 관찰되는 곳은 `@deinit`이 도는 시점이다. 한 분기에서만 move되는 `g`와 move되지 않는 `keep`을
비교한다.

```cy
-- x00_branch_move.cy
type Guard:
    with NoCopy
    name str

fn (&Guard) @deinit():
    print('deinit %{self.name}')

fn eat(g Guard):
    print('eat %{g.name}')

fn run(give bool):
    g := Guard{name: 'g'}
    keep := Guard{name: 'keep'}
    if give:
        eat(g)
    print('after if')
    print(keep.name)

run(true)
print('--')
run(false)
```

```
eat g
deinit g
after if
keep
deinit keep
--
deinit g
after if
keep
deinit keep
exit=0
```

`run(false)`에서 `g`는 아무도 가져가지 않았는데도 `after if`보다 먼저 소멸했다. `if` 문이 끝나는 점에서 두 경로의 상태를
맞추려고, sema가 move하지 않은 암시적 `else`에 소멸 문장을 넣기 때문이다(`src/sema_stmt.zig:2766` `joinBranchMoves`).
어느 분기에서도 move되지 않은 `keep`은 함수 끝까지 산다.

같은 프로그램을 Rust로 옮겨 돌리면 `run(false)` 쪽이 다르다(rustc로 실행).

```text
          Cyber             Rust
          deinit g          after if
          after if          keep
          keep              drop keep
          deinit keep       drop g
```

Rust는 `g`의 stack-local flag를 함수 끝에서 읽어 소멸 여부를 정하므로 소멸 시점이 렉시컬 범위의 끝으로 고정된다.
Cyber에서는 `g`가 lock guard나 임시 파일이라면, `if` 안에 `eat(g)` 한 줄을 넣는 것만으로 move하지 않는 경로의 해제
시점까지 앞당겨진다. 뒤 문장이 값의 이름을 쓰지 않고 그 자원에 암묵적으로 기대면 컴파일러도 말해 주지 않는다.

가드의 범위를 유지하는 길은 둘이다. 조건부 move를 가드가 아닌 다른 값에 하거나, `if` 뒤에 가드의 이름을 쓰는 문장을 두어
'was moved' 오류로 드러나게 한다.

#### 예제로 보기: `[]T` 사본이 갈라지는 순간

앞의 예제는 `ys`만 늘렸다. Go slice와 갈라지는 지점은 공유 버퍼를 양쪽에서 늘리거나 범위로 잘라 늘릴 때 나타난다.

```cy
-- x00_slice_share.cy
xs := []int{1, 2, 3}
ys := xs
xs.append(10)
ys.append(20)
print('%{xs} %{ys}')
xs[0] = 7
print('%{xs[0]} %{ys[0]}')
zs := xs[0..2]
zs[1] = 99
print('%{xs} %{ys} %{zs}')
zs.append(5)
print('%{xs} %{zs}')
```

```
{1, 2, 3, 10} {1, 2, 3, 20}
7 1
{7, 99, 3, 10} {1, 2, 3, 20} {7, 99}
{7, 99, 3, 10} {7, 99, 5}
exit=0
```

| 문장 | 버퍼 | 이유 |
|---|---|---|
| `ys := xs` | 하나를 공유 | 헤더 복사 |
| `xs.append(10)` | `xs`가 새 버퍼로 | 공유 중이라 `reserve_own`이 복사한다(`src/builtins/core.cy:1909`) |
| `ys.append(20)` | `ys`가 옛 버퍼의 유일한 소유자 | `xs`가 떠난 뒤라 서로 덮어쓰지 않는다 |
| `zs := xs[0..2]`, `zs[1] = 99` | `xs`와 `zs`가 공유 | 범위는 뷰다. 원소 쓰기는 양쪽에 보인다 |
| `zs.append(5)` | `zs`가 새 버퍼로 | 크기를 바꾸는 연산만 분리한다 |

Go에서 `xs := []int{1, 2, 3}`, `zs := xs[0:2]`, `zs[1] = 99`, `zs = append(zs, 5)`는 `[1 99 5] [1 99 5]`를 찍는다(go로
실행). `zs`의 용량이 3이라 append가 `xs[2]`를 덮어쓴 것이다. Cyber는 "길이를 바꾸는 연산은 버퍼를 혼자 가진 뒤에 한다"는
규칙으로 이 별칭을 끊었다.

대신 원소 쓰기는 copy-on-write가 아니다. 그래서 `[]T`는 완전한 값 의미론이 아니고, 두 이름이 서로를 보는지는 그 사이에
크기 변경이 있었는지에 달려 있다. 독립 사본이 필요한 자리에서는 `clone()`을 적거나 `NoCopy`인 `Array[T]`를 쓴다.

### 4.4 `&T`, `&&T`, `^T`

세 가지 간접 참조가 있다.

- `&T`: shared borrow다. 여럿이 함께 살 수 있다. Rust의 `&T`와 달리, 관리되지 않는 필드(`int`, `float`, `bool`, 그것만
  가진 struct)에는 `&T`로도 쓸 수 있다. 관리되는 값(`str`, `[]T`, `Map`, 그것을 가진 struct)을 바꾸거나 교체하려면
  `&&T`가 필요하다(`docs/docs.md` "`self` borrow.", "Exclusive borrows."). 즉 `&T`는 "읽기 전용"이 아니라 "버퍼를
  무효화하지 않는 접근"이다. 버퍼를 무효화할 수 없는 쓰기는 별칭이 있어도 메모리 안전을 깨지 않는다는 판단이다. C의
  비-`restrict` 포인터처럼 `&T`끼리는 no-alias 가정을 할 수 없다.
- `&&T`: exclusive borrow다. 살아 있는 동안 같은 owner의 다른 borrow가 없다. 크기를 바꾸는 연산(`append`, `clear`,
  관리되는 값의 대입)이 이것을 요구한다.
- `^T`: 힙 객체의 ARC 참조다. owner가 여럿이고, `^T` 뒤에서는 배타 규칙이 정적으로 걸리지 않는다.

lifetime 관계는 lifetime 파라미터 대신 `scope` 수식어 하나로 적는다. 함수는 `scope` 매개변수에서 온 borrow만 돌려줄 수
있다(`fn (scope &Acc) first() -> scope &str`). lambda와 함수 타입은 borrow를 돌려줄 수 없다(0.5.6, 건전성 수정).
borrow는 `[]T`, `Map` 같은 버퍼형 컨테이너의 원소가 될 수 없다.

Rust의 lifetime은 "여러 입력 중 어느 것에 묶이는가"를 이름으로 구별하지만, Cyber는 "묶인다/아니다"만 적는다. 이것은
second-class reference의 방향에 가깝다. Osvald 외(OOPSLA 2016)의 2nd-class 값은 저장하거나 반환할 수 없어서, 만들어진
호출의 범위를 벗어나지 못한다. 그러나 Cyber의 borrow는 엄밀한 2nd-class가 아니다. `scope` 매개변수에 묶이면 반환되고,
borrow container(`?&T`, `OpaqueFunc[F]`, `docs/docs.md` "Borrows.")에 담기기도 한다. 반환 경로를 `scope` 한 비트로만 연
중간 지점이다.

`scope` 매개변수는 함수마다 하나뿐이라 결과는 언제나 입력 하나에만 묶인다. Rust의 이름 붙은 lifetime 대신 이 한 비트를
써서 잃는 것은, 입력 둘 가운데 어느 쪽에서도 올 수 있는 반환(`longest`)을 적는 능력이다(아래 예제, 06장).

실행 확인:

```cy
type Acc:
    hits int
    log []str

fn (&Acc) bump():
    self.hits += 1          -- 관리되지 않는 필드는 공유 빌림으로도 쓴다

fn (&&Acc) note(s str):
    self.log.append(s)      -- 관리되는 필드는 배타 빌림

fn (scope &Acc) first() -> scope &str:
    return &self.log[0]

a := Acc{hits: 0, log: {}}
a.bump()
a.note('x')
r := &a                     -- 공유 빌림 둘이 함께 산다
q := &a
r.bump()
print('%{q.hits} %{a.first().*}')
a.note('y')                 -- 앞의 두 빌림은 이미 끝났다
print(a.log)

h := ^Acc{hits: 0, log: {}}   -- 힙, ARC
h2 := h
h2.hits = 7
print(h.hits)
```

```text
2 x
{'x', 'y'}
7
```

`&Acc` 수신자에서 `self.log.append(s)`를 쓰면 'Cannot borrow exclusively through a shared borrow. Declare the borrow as
`&&T`.' 오류가 난다(실행 확인).

#### 예제로 보기: `scope` 한 비트가 말하는 것

`scope`를 붙인 매개변수에만 결과가 묶이므로, 호출자는 다른 인자의 owner를 바로 바꿀 수 있다.

```cy
-- x00_scope_ok.cy
fn first(scope a &[]str, b &[]str) -> scope &str:
    print(b.len())                  -- b는 읽기만 하고 반환에 쓰지 않는다
    return &a[0]

a := []str{'one'}
b := []str{'three'}
r := first(&a, &b)
b.append('four')                    -- 결과 r은 a에만 묶인다
print(r.*)
a.append('two')                     -- r의 마지막 사용 뒤
print('%{a.len()} %{b.len()}')
```

```
1
one
2 2
exit=0
```

`r`이 살아 있는 동안 `b.append('four')`는 통과했다. 같은 자리에서 `a`를 바꾸면 거부된다.

```cy
-- x00_scope_hold.cy
fn first(scope a &[]str, b &[]str) -> scope &str:
    return &a[0]

a := []str{'one'}
b := []str{'three'}
r := first(&a, &b)
a.append('two')
print(r.*)
```

```
CompileError: This needs exclusive access to `a`, but another borrow of it is alive.

x00_scope_hold.cy:8:1:
a.append('two')
^
exit=1
```

호출자가 보는 것은 시그니처뿐이다. `first`의 본문을 다시 분석하지 않고도 "결과는 첫 인자의 owner에 대한 borrow"로 보고
계수를 올린다. 정의 쪽은 본문이 그 약속을 지키는지만 검사한다. 본문이 `return &b[0]`이면 'The returned borrow must point
to what the `scope` parameter `a` borrows.' 오류가 난다(`src/sema_borrow.zig:178`, 실행 확인).

둘 가운데 긴 쪽을 돌려주는 함수, 곧 Rust lifetime 설명의 표준 예제인 `longest<'a>(x: &'a str, y: &'a str) -> &'a str`는
쓸 수 없다.

```cy
-- x00_scope_two.cy
fn longer(scope a &[]str, scope b &[]str) -> scope &str:
    if a[0].len() > b[0].len(): return &a[0]
    return &b[0]
```

```
CompileError: Only one parameter can have the `scope` modifier.

x00_scope_two.cy:2:33:
fn longer(scope a &[]str, scope b &[]str) -> scope &str:
                                ^
exit=1
```

`scope` 매개변수는 함수마다 하나다(`src/sema_resolve.zig:1492`). 결과가 묶일 수 있는 owner가 언제나 하나이므로 호출자의
장부도 "borrow 하나, owner 하나"로 끝난다. 이름 붙은 lifetime이 필요 없는 이유가 여기 있다. 대가는 owner의 합집합에 묶인
결과를 표현하지 못한다는 것이다. 우회로는 둘이다. 값을 복사해 돌려주거나(`-> str`), 어느 쪽인지를 `bool`이나 인덱스로
돌려주고 호출자가 직접 빌린다.

borrow가 끝나는 지점이 이 언어의 특징이다. 지역 변수에 담긴 borrow는 "그 블록에서 이름이 텍스트로 나오는 마지막
문장"까지 산다. 구현은 `src/sema_stmt.zig:169` `lastNamingStmt`이고, 문장의 소스 텍스트에서 이름을 단어로 찾는다.
텍스트는 다음 문장이 시작하는 곳까지다(`:222` `stmtText`). 앞이 `.` 하나인 이름은 멤버라 세지 않는다(`:204`
`countNames`).

0.5.10은 주석과 문자열 리터럴 속 이름까지 세었다. `xs.append(4)    -- e is dead here`에서는 주석 하나가 borrow `e`를
늘려 그 줄이 거부됐다(10장 S-5). 0.5.11이 이것을 고쳤다(`332715c5`). 이름이 걸린 문장은 주석과 문자열의 리터럴 부분을
지운 사본(`sema_borrow.codeText`)으로 한 번 더 본다. 매뉴얼의 지금 문구는 "also in a nested block, a lambda or an
interpolation (`'%{r}'`), but not in a comment, in the literal part of a string or after a
`.`"(`docs/docs.md:5169`)이다. 아래 프로그램은 0.5.10에서 컴파일 오류였고 0.5.13에서는 통과한다(실행 확인, 0.5.10
바이너리로도 다시 돌려 오류를 확인).

```cy
xs := []int{1, 2, 3}
e := &xs[0]
print(e.*)
xs.append(4)    -- e is dead here
print(xs.len())
```

```text
1
4
```

판정이 텍스트 기반이라는 점은 그대로다. 주석과 리터럴만 빠졌을 뿐 식별자의 결속(binding)은 보지 않는다. 그래서 같은
철자의 다른 변수가 borrow를 늘린다. 실행 확인:

```cy
xs := []int{1, 2, 3}
e := &xs[0]
print(e.*)
xs.append(4)
f := fn(e int) -> int => e + 1    -- 다른 e
print(f(xs.len()))
```

```text
CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.

03_lastuse_shadow.cy:4:1:
xs.append(4)
^~
```

lambda의 매개변수 이름을 `k`로 바꾸면 통과한다(실행 확인, `03_lastuse_shadow_ok.cy`). 단위가 문장이라는 점도 남아 있다.
`if e.* == 1:` 아래의 `xs.append(4)`는 거부된다. `e`의 마지막 사용은 조건식이지만 `if` 문 전체가 한 문장이기
때문이다(실행 확인, `03_lastuse_if.cy`).

Rust NLL은 MIR CFG 위의 liveness로 region을 줄이므로 철자도 문장 경계도 영향이 없다. Cyber의 근사는 CFG도 dataflow도
없이 sema 한 번의 전진 통과에서 끝난다. 대신 항상 보수적인 쪽, 곧 borrow가 더 오래 사는 쪽으로 틀린다. 건전성은 해치지
않지만, 거부되는 프로그램의 경계가 의미가 아니라 철자와 문장 모양에 달려 있다. 06장과 8절의 연구 과제로 다룬다.

정적으로 닫지 못하는 자리는 런타임으로 넘긴다. 전역 변수나 `^T` 뒤의 자리는 다른 이름으로도 닿는다. 그래서 호출이나
`for`가 그 자리를 빌리는 동안 다른 이름으로 바꾸면 panic이다(0.5.8, `docs/decisions/project_alias_exclusivity.md`).
`borrow_push`가 빌린 자리를 표에 적고(`src/builtins/core.zig:1450`), `borrow_check`가 쓰기 앞에서 그 표를 본다(`:1500`).

이 검사는 Swift의 동적 exclusivity enforcement와 같은 계열이다. SE-0176도 지역 변수, `inout` 매개변수, struct property는
정적으로, class property와 global은 동적으로 검사한다고 나눈다. Cyber의 정적 쪽은 borrow 계수 검사이고 동적 쪽이 이
표다. 지역 변수만 거치는 코드는 런타임 검사를 하지 않는다. 실행 확인:

```cy
type H:
    xs []str

global g ^H = ^H{xs: {'a', 'b'}}

fn reset():
    g.xs = {}

h := g
for h.xs |x|:
    reset()
    print(x)
```

```text
panic: Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.

15_exclusivity.cy:7:5 reset:
    g.xs = {}
    ^
15_exclusivity.cy:11:5 main:
    reset()
    ^
```

0.5.10의 이 표는 호출과 반복이 진행 중일 때만 걸렸다. 그래서 borrow를 지역 변수에 담아 두고 다른 `^T` 핸들로 버퍼를
키우면 해제된 메모리를 읽었다(10장 O-3 = N-1). 0.5.11부터는 지역 변수에 담은 borrow도 그 변수의 마지막 사용까지 표에
남는다. 실행 확인(0.5.10 바이너리는 같은 프로그램에서 쓰레기 값을 찍고 종료 코드 0으로 끝났다):

```cy
a := ^Array[int]{1, 2, 3}
b := a
r := &a.*[0]
for 0..100 |i|:
    b.* << i
print(r.*)
```

```text
panic: Cannot change `b.*` while a local borrows `a.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.

18_local_borrow.cy:5:5 main:
    b.* << i
    ^
```

0.5.13은 `^T` 없이 생기는 별칭 하나에도 같은 표를 쓴다. `[]T`의 사본, 범위, 인자는 원소 버퍼를 나눠 가진다(4.3절).
그래서 관리형 원소의 borrow를 지역 변수에 담은 채 다른 이름으로 그 원소를 바꾸면 panic이다(N-56 · N-61).
`xs := [][]str{{'a', 'b'}, {'c'}}`, `t := &xs[0][0]`, `v := xs[0..1]` 뒤에 `v[0] = {'z'}`를 쓰면 'Cannot change `v[0]`
while a local borrows `xs[0][0]`, which shares its memory, because ...'가 난다(실행 확인, `18_slice_alias.cy`). 검사
단위는 원소 하나가 아니라 slice가 보는 원소 전체다. 남은 구멍은 `docs/docs.md` Slices 절 끝과 10장 N-56 행에 있다.

대입의 평가 순서도 이 계열의 수정으로 정해졌다. 0.5.13의 대입은 인덱스와 키, 우변, 받는 자리 순서로 계산한다(N-79).
`xs[i()].s = f()`는 `i`를 `f`보다 먼저 부른다. 실행하면 `18_assign_order.cy`가 `index`, `value` 순으로 찍는다(실행
확인). 0.5.10 바이너리는 `value`, `index`, `index`를 찍어 `i`를 두 번 불렀다. 0.5.13에서는 우변이 받는 쪽 객체를 바꿔도
새 객체의 자리에 쓴다.

이항 연산의 왼쪽 피연산자인 변수나 필드는 뒤 호출보다 먼저 읽는다(0.5.11, N-38). `n`이 10일 때 `n + bump(&&n)`은
`21`이다(4.16절의 `17_inplace.cy`).

`^T` 순환은 수거하지 않는다. 대신 프로그램 끝에 힙에 남은 객체를 세어 panic한다(0.5.9, F-43, `src/vm.zig:709`
`checkCycles`, 문구는 `src/thread.zig:1726`). 세는 시점은 main의 지역 변수와 전역 변수를 정리한 뒤다. 실행 중 비용은
없고, 어디서 순환이 생겼는지는 말하지 않는다. weak 참조는 두지 않기로 결정했다(`docs/docs.md` "Back references."). 실행
확인:

```cy
type Node:
    next ?^Node

a := ^Node{next: none}
b := ^Node{next: a}
a.next = b
print('end of main')
```

```text
end of main
panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. A cycle of `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.
```

Python의 cycle collector, Bacon & Rajan(ECOOP 2001)의 trial deletion 기반 cycle collection, Swift의 `weak`/`unowned`와
비교하면 Cyber는 "순환은 버그"라는 입장에서 탐지만 한다. 06장에서 다룬다.

### 4.5 struct, choice, Option, Result

`type X:` 아래에 필드를 적으면 struct, `type X(a, b float)`는 tuple struct다. `type X enum:`에 payload 있는 `case`가
하나라도 있으면 choice(tagged union)다. `?T`는 `Option[T]`, `!T`는 `Result`이고 둘 다 choice다. 풀어 쓰는 도구는 다음과
같다.

| 식 | 의미 |
|---|---|
| `x.?` | 풀거나 panic |
| `x ?else d`, `x ?else return none` | 기본값, 또는 한 줄 탈출(0.5.0) |
| `if x |v|:` ... `else y |w|:` | unwrap 분기. `else`에도 capture(0.5.8) |
| `x?.a?.b()` | optional chaining(0.5.3). 결과는 한 겹의 `?T` |
| `while it.next() |v|:` | `none`에서 끝나는 반복 |
| `switch s:` `case .rect |r|:` | choice 매칭과 payload capture |

실행 확인:

```cy
type Node:
    name str
    next ?^Node

type Shape enum:
    case circle float
    case rect Rect
    case point

type Rect(w, h float)

fn area(s Shape) -> float:
    switch s:
        case .circle |r|: return 3.0 * r * r
        case .rect |r|: return r.w * r.h
        case .point: return 0

fn lookup(k str) -> ?int:
    if k == 'a': return 1
    return none

fn fallback(k str) -> ?int:
    if k == 'b': return 2
    return none

fn where(k str) -> str:
    if lookup(k) |v|:
        return 'primary %{v}'
    else fallback(k) |v|:
        return 'secondary %{v}'
    else:
        return 'none'

root := ^Node{name: 'a', next: ^Node{name: 'b', next: none}}
var opt ?^Node = root
print(opt?.next?.name)              -- ?str
print(opt?.next?.next?.name)
print(int.max.checked_mul(2)?.checked_add(1) ?else -1)
print(area(.circle(2)) + area(.rect({2, 3})) + area(.point))
print(where('a'))
print(where('b'))
print(where('c'))

fn first_even(xs []int) -> ?int:
    for xs |x|:
        if x % 2 == 0: return x
    return none

fn double_first(xs []int) -> ?int:
    v := first_even(xs) ?else return none
    return v * 2
print(double_first({1, 3, 4}))
print(double_first({1, 3}))
```

```text
b
none
-1
18.0
primary 1
secondary 2
none
8
none
```

`?.`의 규칙은 Swift, Kotlin, TypeScript의 optional chaining과 같은 단락(short-circuit) 의미다. 왼쪽이 `none`이면 체인의
나머지 인자를 평가하지 않고, 이미 `?T`인 멤버는 다시 감싸지 않는다(Swift의 flattening과 같다). 다른 점은 ownership과
얽힌 부분이다. 체인의 나머지는 조건부로 평가되므로 바깥 변수를 move할 수 없다. 또 `?.`는 place가 아니라서 `b?.v = 2`는
parse 오류다(`docs/docs.md` "Optional chaining."). Option과 Result가 choice라는 사실은 4.8절의 trait, 02장의 타입 표현과
이어진다.

#### 예제로 보기: `none`에서 평가되지 않는 것

`?.` 체인의 인자와 `?else`의 오른쪽이 각각 어느 경우에 평가되는지를 출력으로 본다.

```cy
-- x00_optchain.cy
type User:
    name str
    boss ?^User

fn (&User) greet(n int) -> str:
    return '%{self.name} x%{n}'

fn arg() -> int:
    print('arg')
    return 2

fn dflt() -> str:
    print('dflt')
    return '?'

top := ^User{name: 'kim', boss: none}
sub := ^User{name: 'lee', boss: top}
print(sub.boss?.greet(arg()) ?else dflt())
print(top.boss?.greet(arg()) ?else dflt())
```

```
arg
kim x2
dflt
?
exit=0
```

첫 줄은 `boss`가 있어 `arg`가 돌고 `dflt`는 돌지 않았다. 둘째 줄은 반대다. `none`을 만나면 `greet` 호출뿐 아니라 그 인자
목록 전체를 건너뛰고, 결과의 `none`이 `?else`를 깨운다. `a?.b(f())`는 `if a |x|: x.b(f())`로 읽어야 한다. 인자를 먼저
계산하는 보통의 호출로 읽으면 안 된다.

체인의 나머지에서 바깥 변수를 move할 수 없다는 규칙도 여기서 나온다. move를 허용하면 move가 일어났는지가 `boss`의 런타임
값에 달리게 되는데, 4.3절의 분석에는 그것을 기록할 flag가 없다. 체인을 분기로 내리는 곳은 `src/sema_expr.zig:2306`
`semaOptChain`이다.

### 4.6 typed error set과 `%E!%T`

예외가 없다. 실패는 `!T` 값이고 `panic`은 잡을 수 없다. 전파는 후위 `!`(Rust `?`, Zig `try`에 해당)로, 처리는 `!else`로
한다. 여러 문장을 묶는 것은 `try:` ... `else |err|:` 블록이다(0.4.4, F-32). `try` 블록은 런타임 catch가 아니라 각 `!`를
분기로 낮춘 것이다.

0.5.5에서 error set이 들어왔다. `type FsError error:`로 이름 집합을 선언하고 `FsError!str`로 결과에 붙인다. 합은 `||`로
적는다. 집합은 정적 정보뿐이라 `E!T`는 `!T`와 레이아웃이 같다(`docs/releases/0.5.5.md`,
`docs/decisions/project_error_sets.md`). 컴파일러가 잡는 것은 넷이다.

- 집합에 없는 이름의 반환과 비교
- 집합을 넘는 `!` 전파
- `switch`의 빠진 이름
- 닫힌 자리에서의 점 리터럴 오타

0.5.7에서 함수 타입과 trait 메서드의 반환 집합이 covariant가 됐다. 0.5.10부터는 고차 함수가 `%E!%T`로 인자 함수의 집합을
그대로 돌려준다.

실행 확인:

```cy
type FsError error:
    case NotFound
    case Denied

type ParseError error:
    case Syntax

type LoadError = FsError || ParseError

fn read(path str) -> FsError!str:
    if path.len() == 0: return .NotFound
    if path.starts_with('/root'): return .Denied
    return '42'

fn parse(s str) -> ParseError!int:
    return int.parse(s) !else return .Syntax

fn load(path str) -> LoadError!int:
    return parse(read(path)!)!        -- 두 집합 모두 LoadError 안에 있다

fn describe(e LoadError) -> str:
    switch e:                         -- 모든 이름을 다뤄 else가 없다
        case .NotFound: return 'missing'
        case .Denied: return 'denied'
        case .Syntax: return 'syntax'

for {'a.txt', '', '/root/x'} |p|:
    n := load(p) !else |err|:
        print('%{p}: %{describe(err)} (%{err})')
        continue
    print('%{p}: %{n}')

var f fn(str) -> !str = read          -- 반환 집합은 covariant
print(f('x')!)

fn attempt(op fn() -> %E!%T, on_err fn(E) -> T) -> T:
    return op() !else |err|:
        return on_err(err)

print(attempt(|_| read(''), |e| if (e == .NotFound) 'default' else 'other'))

try:
    a := load('ok')!
    b := load('')!
    print(a + b)
else |err|:
    print('try: %{err}')
```

```text
a.txt: 42
: missing (error.NotFound)
/root/x: denied (error.Denied)
42
default
try: error.NotFound
```

거부되는 경우(모두 실행 확인):

| 코드 | 오류 |
|---|---|
| `err == error.NotFoud` (err는 `FsError`) | '`error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you mean `error.NotFound`? Its names are `Denied` and `NotFound`.' |
| `switch e:`에 `.NotFound`만 | 'The `switch` on the error set `FsError` does not handle `error.Denied`. Add a `case` for each, or an `else`.' |
| `FsError!str` 함수에서 열린 `!str`을 `!`로 전파 | '`!` would return any `error` from a function that returns `FsError!str`, but only the names of `FsError` can leave it. ...' |
| `attempt(read, |e| e == .Missing ...)` | '`.Missing` is not in the error set `FsError`. Its name is `NotFound`.' |

마지막 줄이 `%E`의 요점이다. `attempt`가 `!T`로 넓혔다면 `on_err`의 `e`는 열린 `error`이고, 오타는 항상 거짓인 비교가
되어 조용히 통과한다. 이름 검사는 `src/sema_err.zig:64` `reportNotInSet`이 한다.

다른 언어의 설계와 비교한다. Zig의 error set도 이름의 평평한 집합이고 payload가 없지만, Zig는 함수 본문에서 집합을
추론한다(`!T` 반환 타입의 inferred error set). Cyber는 "선언된 반환 타입만 함수에 집합을 준다"(`docs/docs.md`
"Results.")는 규칙으로 추론을 막았다. 그래서 시그니처가 API 계약이 되고, 집합 추론의 비용(재귀 함수, 상호 재귀의
고정점)을 피한다. Swift typed throws(SE-0413)는 오류 타입 하나를 적고 payload를 허용한다.

Java checked exception은 `throws` 절로 집합을 적는다. `throws` 절에는 type variable도 올 수 있다(JLS 8.4.6). 그래서
`<X extends Throwable> ... throws X` 꼴의 인터페이스를 직접 정의하면 예외 타입 하나는 고차 함수를 건너 보존된다. 그러나
`java.util.function`의 표준 함수형 인터페이스는 `throws`를 선언하지 않고, type variable 하나가 여러 예외의 합을 나르지도
못한다. 그 결과 `Stream` 계열 API에서는 checked exception을 unchecked로 감싸는 관용구가 굳었다.

`%E!%T`는 그 자리, 곧 "고차 함수가 인자 함수의 집합을 보존한다"를 집합 단위로 좁게 연 것이다. `E`는 이름 하나가 아니라
집합 전체에 묶인다. effect system 계보(Lucassen & Gifford 1988, Koka의 row-polymorphic effect)로 보면 Cyber는 효과 변수
하나(`E`)를 파라미터로 받을 수 있지만, row 다형성(나머지 효과를 변수로 두기)은 없다. 매개변수의 집합은 invariant이고
컨테이너 안의 집합도 invariant다. 02장과 8절에서 다룬다.

#### 예제로 보기: 집합을 넓힌 고차 함수가 놓치는 오타

위 표의 마지막 줄을 두 꼴로 나란히 돌린다. `wide`는 인자 함수의 집합을 열린 `!T`로 받고, `narrow`는 `%E`로 끌고 온다.
`wide`에 넘긴 콜백에는 오타(`NotFoud`)가 있다.

```cy
-- x00_err_set.cy
type FsError error:
    case NotFound
    case Denied

fn read(path str) -> FsError!str:
    if path == '': return .NotFound
    return 'data'

fn wide(op fn() -> !%T, d T, on_missing fn(error) -> bool) -> T:
    return op() !else |err|:
        print('missing: %{on_missing(err)}')
        return d

fn narrow(op fn() -> %E!%T, d T, on_missing fn(E) -> bool) -> T:
    return op() !else |err|:
        print('missing: %{on_missing(err)}')
        return d

print(wide(|_| read(''), 'd', |e| e == error.NotFoud))
print(narrow(|_| read(''), 'd', |e| e == .NotFound))
```

```
missing: false
d
missing: true
d
exit=0
```

`read('')`는 `NotFound`로 실패했는데 `wide`의 판정은 `false`다. 컴파일러가 보기에 `error.NotFoud`는 열린 `error`가 가질
수 있는 이름이라 틀렸다고 말할 근거가 없다. 재시도 여부를 이 콜백이 정한다면 결과는 "재시도하지 않는 프로그램"이고 오류
문구는 어디에도 없다. 같은 오타를 `narrow`에 넣으면 컴파일이 멈춘다.

```cy
-- x00_err_set_typo.cy
type FsError error:
    case NotFound
    case Denied

fn read(path str) -> FsError!str:
    if path == '': return .NotFound
    return 'data'

fn wide(op fn() -> !%T, d T, on_missing fn(error) -> bool) -> T:
    return op() !else |err|:
        print('missing: %{on_missing(err)}')
        return d

fn narrow(op fn() -> %E!%T, d T, on_missing fn(E) -> bool) -> T:
    return op() !else |err|:
        print('missing: %{on_missing(err)}')
        return d

print(narrow(|_| read(''), 'd', |e| e == .NotFoud))
```

```
CompileError: `.NotFoud` is not in the error set `FsError`. Did you mean `.NotFound`? Its names are `Denied` and `NotFound`.

x00_err_set_typo.cy:20:42:
print(narrow(|_| read(''), 'd', |e| e == .NotFoud))
                                         ^~~~~~~~
exit=1
```

`E`는 첫 인자의 반환 타입 `FsError!str`에서 묶이고, 뒤 매개변수 `fn(E) -> bool`이 inferred lambda에 `e`의 타입을 준다.
4.9절의 "왼쪽에서 오른쪽으로 묶는다"는 규칙이 오류 집합에도 그대로 쓰인 것이다. 그래서 콜백 매개변수를 `op`보다 앞으로
옮기면 'Cannot infer the template parameter `E` from the lambda for `on_missing`. ...'으로 거부된다(실행 확인).

#### 예제로 보기: `try` 블록은 분기다

`try:`가 런타임 catch가 아니라 `!`마다의 분기라면, 실패한 `!`에서 `else`로 가는 길목에서 본문의 지역 변수가 소멸해야
한다.

```cy
-- x00_try_lower.cy
type Res:
    with NoCopy
    n int

fn (&Res) @deinit():
    print('close %{self.n}')

fn step(n int) -> !int:
    print('step %{n}')
    if n == 2: return error.Bad
    return n

try:
    a := Res{n: 1}
    print(step(1)!)
    print(step(2)!)
    print(step(3)!)
else |err|:
    print('else %{err}')
print('next')
```

```
step 1
1
step 2
close 1
else error.Bad
next
exit=0
```

`close 1`이 `else error.Bad`보다 먼저 찍혔다. `step(2)!`의 실패 분기가 `a`를 소멸시키고 `else`로 뛴다. 예외가 있는
언어에서는 handler 표를 찾아 프레임을 풀며 정리 코드를 부르지만, 여기서는 sema가 `!`의 자리마다 정리와 점프를
넣는다(`src/sema_stmt.zig:2467` `sema_try_stmt`, `:2635` `semaTryExit`). 그래서 실패할 수 있는 지점은 소스에 `!`로 모두
보이고, `step`이 `panic`하면 `else`는 돌지 않는다. 대가는 코드 크기다. 정리할 지역 변수가 많은 본문에 `!`가 n개면 정리
경로도 n개 생긴다.

### 4.7 newtype: `type UserId(int)`, `with Ops`

필드가 하나인 tuple은 고유한 타입이 되고 런타임 비용이 없다(0.5.4). 필드를 타입만으로 쓰면 이름이 `0`이다. 수 newtype은
`with Ops[...]`로 필드 타입의 연산자 가운데 고른 것만 받는다. 기본으로 받는 연산자는 없다. 예를 들어 길이는 더하지만
곱해서 길이가 되지 않고, id는 더하지 않는다. 그런 판단을 선언에 남기는 것이다(`docs/decisions/project_branded_types.md`,
`project_direction.md` "0.5부터의 설계 원칙" 1).

실행 확인:

```cy
type UserId(int)
type OrderId(int)

type Meters(float):
    with Ops[`+`, `-`, `<`]

fn (Meters) `*`(k float) -> Meters:
    return Meters{self.0 * k}

fn find(id UserId) -> str:
    return 'user %{id.0}'

u := UserId{42}
print(u)
print(find(u))
print(int(u) + 1)
seen := Map[UserId, str]{}
seen[u] = 'kim'
print(seen[UserId{42}])

a := Meters{1.5}
b := Meters{2}
print(a + b)
print(a < b)
print(a * 3)
print(type.size(UserId) == type.size(int))
```

```text
UserId{42}
user 42
43
kim
Meters{3.5}
true
Meters{4.5}
true
```

`find(OrderId{42})`는 'Expected argument `UserId`, found `OrderId`, when calling `fn find(UserId) -> str`.' 오류다.
`Meters`끼리 `*`를 쓰면 'Cannot find the symbol `*` for `Meters`.' 오류가 난다(실행 확인).

Haskell `newtype`도 표현이 같고 검사에서만 구분되지만, `GeneralizedNewtypeDeriving`으로 type class 인스턴스를 통째로
가져올 수 있다. Cyber의 `with Ops`는 연산자를 하나씩 고른다. F#의 units of measure보다는 약하다. 단위 대수가 없어서
`Meters * Meters`가 `Meters²`가 되지 않는다. Rust newtype에 `impl Add`를 손으로 붙이는 것보다는 짧다. Modula-3
`BRANDED`는 참조 타입에만 붙는 표지이고, TypeScript의 branded type은 교차 타입으로 흉내 낸 관용구다. Cyber는 값 타입에
붙인다. private 필드(`type Email(-str)`)와 모듈의 검사 함수로 smart constructor 패턴을 만든다. 02장에서 다룬다.

### 4.8 trait, `Dyn`, 기본 메서드

`type Shape trait:`가 메서드 묶음을 선언하고, 구현 타입은 `with Shape`로 밝힌다. 동적 dispatch 값은 `^Dyn[Shape]`(힙)
또는 `&Dyn[Shape]`(borrow)이다. trait 메서드의 수신자는 항상 shared borrow이고, `&&T` 메서드는 trait 메서드를 구현하지
못한다. `Dyn` 값을 통한 호출이 다른 borrow와 겹칠 수 있기 때문이다. 기본 메서드(default method)의 `self`는
`&Dyn[Shape]`이다. 그 안의 호출은 모두 동적 dispatch이며, 구현 타입의 필드는 보지 못한다(`docs/docs.md` "Default
methods.").

실행 확인:

```cy
type Shape trait:
    fn area() -> float
    fn name() -> str

    fn describe() -> str:                 -- 기본 메서드: self는 &Dyn[Shape]
        return '%{self.name()} %{self.area()}'

type Circle:
    with Shape
    r float

fn (&Circle) area() -> float:
    return 3.0 * self.r * self.r
fn (&Circle) name() -> str:
    return 'circle'

type Sq:
    with Shape
    w float

fn (&Sq) area() -> float:
    return self.w * self.w
fn (&Sq) name() -> str:
    return 'sq'
fn (&Sq) describe() -> str:              -- 재정의
    return 'a square of %{self.w}'

shapes := []^Dyn[Shape]{^Circle{r: 1}, ^Sq{w: 2}}
shapes.sort_by_key(|s| s.area())
for shapes |s|:
    print(s.describe())

fn total[T Any](xs []T) -> float:        -- 제약 없는 템플릿: 인스턴스화에서 검사
    sum := 0.0
    for xs |x|:
        sum += x.area()
    return sum
print(total[Circle]({Circle{r: 1}, Circle{r: 2}}))
```

```text
circle 3.0
a square of 2.0
15.0
```

Rust의 default method 본문도 구현 타입의 필드를 보지 못한다. 본문은 `Self: Shape`라는 generic 문맥에서 한 번 검사되고,
구체 타입으로 부르면 monomorphize되어 `self.name()`이 정적 호출이 된다. Cyber의 기본 메서드도 구현 타입마다 본문을
컴파일한다(`docs/docs.md`: "The body is compiled for each type that gets the default method."). 그러나 `self`의 정적
타입이 `&Dyn[Shape]`라서, 구체 타입 값에서 불러도 안의 `self.name()`은 동적 dispatch다(`docs/docs.md` "Default
methods."). 의미는 Java의 interface default method와 같고, 비용은 호출마다 vtable을 거치는 것이다.

0.5.13부터 크기가 없는 타입을 값 자리에 쓰면 선언에서 컴파일 오류가 난다(N-101 · N-102 · N-132, `src/sema_type.zig:1573`
`requireValueType`, `:1609` `requireHeldTypes`). 전에는 부르지 않는 함수에서 통과하거나, 컴파일러가 'TODO: Dyn'으로
panic했다. 모두 실행 확인:

| 코드 | 오류 |
|---|---|
| `fn f(s Dyn[Shape]) -> float:` | 'The type `Dyn[Shape]` has no size. It cannot be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.' |
| `var xs []Shape = {}` | 'The trait `Shape` is not the type of a value. It cannot be held by `[]Shape`. Use a reference `^Dyn[Shape]`.' |
| `fn f(x Any):` | '`Any` is not the type of a value. It cannot be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.' |

trait 이름을 이름 있는 함수의 파라미터 타입으로 쓰면(`fn less(a Shape, b Shape)`) 전처럼 generic 함수가
된다(`docs/releases/0.5.13.md` "타입", 기록 인용).

#### 예제로 보기: trait 메서드가 상태를 바꾸는 법

수신자가 언제나 `&T`라는 규칙은 상태를 가진 구현에서 처음 걸린다.

```cy
-- x00_trait_ex.cy
type Counter trait:
    fn bump()

type C:
    with Counter
    log []int

fn (&&C) bump():
    self.log.append(1)

c := C{log: {}}
c.bump()
```

```
CompileError: `C` does not implement `fn bump(Counter) -> void` from `Counter`. The method `bump` takes an exclusive borrow `&&C`, but a trait method takes a shared borrow `&C`. Keep what `bump` changes behind a reference `^T`, or call `bump` on `C` without the trait.

x00_trait_ex.cy:6:10:
    with Counter
         ^~~~~~~
x00_trait_ex.cy:5:1:
type C:
^~~~~~~
exit=1
```

이 오류는 구현 목록을 보는 단계(`src/compiler.zig:2709`)에서 난다. `c.bump()`가 정적 호출이라 실제로는 안전하다는 사실은
상관없다. `with Counter`는 "이 타입은 `&Dyn[Counter]`로도 불릴 수 있다"는 선언이고, 그 경로에서는 다른 borrow가 살아
있을 수 있다. 오류 문구가 권하는 대로 관리되는 값을 `^T` 뒤로 옮긴다.

```cy
-- x00_trait_ok.cy
type Counter trait:
    fn bump()

type C:
    with Counter
    hits int
    log  ^[]int

fn (&C) bump():
    self.hits += 1                  -- 관리되지 않는 필드는 &C로 쓴다
    self.log.*.append(self.hits)    -- 관리되는 값은 ^T 뒤에 둔다

c := ^C{hits: 0, log: ^[]int{}}
var d ^Dyn[Counter] = c
d.bump()
d.bump()
print('%{c.hits} %{c.log.*}')
```

```
2 {1, 2}
exit=0
```

`hits`는 관리되지 않는 필드라 `&C`로도 바뀐다(4.4절). `log`는 `^[]int`를 거쳐 닿으므로 정적 배타 검사가 런타임 표로 옮겨
간다.

Rust라면 `trait Counter { fn bump(&mut self); }`로 적고 `&mut dyn Counter`를 넘긴다. 배타성이 trait 시그니처에 남는
대신, 여러 곳이 같은 객체를 들려면 `RefCell`이 필요하다. Cyber는 배타성을 시그니처에 적는 선택지를 없앴다. 그래서
관리되는 값을 바꾸는 구현은 항상 `RefCell` 쪽의 비용(간접 참조 한 번과 런타임 검사)을 낸다.

### 4.9 template과 infer 파라미터 `%T`

제네릭은 두 가지 꼴이다. `fn add[T Any](a T, b T)`는 명시적 인스턴스화(`add[int]`)가 필요하고, `fn add(a %T, b T)`는
인자에서 `T`를 묶는다. 둘 다 인스턴스화마다 본문을 새로 검사하고 생성하며, 같은 인자의 인스턴스는
memoize한다(monomorphization). 인자는 왼쪽에서 오른쪽으로 맞추고, 앞 인자가 묶은 파라미터를 뒤 파라미터 타입이 쓴다.
함수 타입 안의 `%U`는 넘긴 함수의 반환 타입에서 묶고, 넘긴 것이 inferred lambda(`|x| expr`)면 본문의 타입에서
묶는다(`docs/docs.md` "Infer parameter.").

이 추론은 Pierce & Turner의 local type inference 계보다. 프로그램 전체에 걸친 unification 변수 없이 호출 하나의 인접
정보만으로 type argument를 정하기 때문이다. HM식 전역 unification은 없다. 다만 Cyber의 규칙은 인자 순서에 의존하는
greedy 결속이다. 앞 인자가 묶은 것이 뒤 인자의 기대 타입이 된다는 점은 Scala 2와 닮았다. Scala 2는 parameter list 단위로
type parameter를 확정하고, 그래서 `foldLeft(z)(op)`가 curry되어 있다. Cyber는 그 단위가 인자 하나다. 그래서 lambda의
매개변수 타입에 필요한 파라미터를 앞 인자가 정하지 않으면 'Cannot infer the template parameter `T` from the lambda for
`f`. ...' 오류가 난다.

trait 제약(`fn info[T Shape](x T)`)은 있지만 사용 쪽에서만 검사한다. 본문이 제약 밖 메서드를 불러도 인스턴스화한 타입에
그 메서드가 있으면 통과한다. 실행 확인:

```cy
type Shape trait:
    fn area() -> float

type Circle:
    with Shape
    r float

fn (&Circle) area() -> float:
    return 3.0 * self.r * self.r
fn (&Circle) radius() -> float:
    return self.r

fn info[T Shape](x T) -> float:
    return x.area() + x.radius()      -- radius는 Shape에 없다

print(info[Circle](Circle{r: 1}))
```

```text
4.0
```

`info[int](1)`은 '`int` does not implement `Shape`, which the parameter requires.' 오류다(`src/cte.zig:1759`). 제약 없는
`total[int]`은 본문에서 'Cannot find the symbol `area` in `int`.' 오류가 나고, 'While specializing `total[int]` here:'로
호출 자리를 함께 짚는다(둘 다 실행 확인).

C++20 concepts와 같은 모델이다. 제약은 호출 쪽 술어이고 템플릿 정의는 검사하지 않는다. Rust trait bound나 Haskell type
class에는 "본문이 bound만으로 타입 검사된다"는 성질이 있고, 이것이 parametricity의 근거다. Cyber에는 이 성질이 없으므로,
제약은 문서와 오류 문구의 도구이지 추상화 경계가 아니다. 02장과 03장에서 다룬다.

#### 예제로 보기: 매개변수 순서가 추론을 정한다

greedy 결속의 결과는 API 설계에 바로 드러난다. 함수를 앞에, 값을 뒤에 두면 lambda를 검사할 때 `T`가 아직 정해져 있지
않다.

```cy
-- x00_infer_order.cy
fn apply(f fn(%T) -> %U, x T) -> U:
    return f(x)
print(apply(|v| v + 1, 2))
```

```
CompileError: Cannot infer the template parameter `T` from the lambda for `f`. The arguments before the lambda must give the type of the lambda parameter `v`. Declare the types of the lambda (`fn(x T) -> U: ...`), or declare `%T type` as its own parameter and pass the type in the call.

x00_infer_order.cy:4:13:
print(apply(|v| v + 1, 2))
            ^~~~~~~~~
exit=1
```

순서만 바꾸면 통과한다.

```cy
-- x00_infer_order_ok.cy
fn apply(x %T, f fn(T) -> %U) -> U:
    return f(x)
fn twice(a %T, b T) -> T:
    return a + b
print(apply(2, |v| v + 1))
print(apply(2, |v| 'n%{v}'))
print(twice(1.5, 2))
```

```
3
n2
3.5
exit=0
```

`apply(2, |v| 'n%{v}')`에서는 첫 인자가 `T`를 `int`로 묶는다. 그 덕에 `v`의 타입이 정해져 본문을 검사할 수 있고, 본문의
타입 `str`이 `U`를 묶는다. `twice(1.5, 2)`의 `2`는 이미 `float`로 정해진 `T`를 목표 타입으로 받아 `2.0`이 된다. 인자를
뒤집은 `twice(2, 1.5)`는 첫 인자가 `T`를 `int`로 굳히므로 'Expected type `int`, found `float`.' 오류다(실행 확인).

두 인자의 공통 타입을 찾는 언어라면 두 호출이 같은 결과를 낸다. Cyber는 한 번 묶은 변수를 다시 열지 않는다. 그래서
추론이 인자 수에 선형이고 오류 위치가 언제나 인자 하나를 가리키지만, 대칭인 연산이 비대칭이 된다. 고차 함수를 새로
설계한다면 lambda의 매개변수 타입을 정하는 인자를 언제나 lambda보다 앞에 두어야 한다.

### 4.10 lambda: copy capture와 블록 결과 추론

0.5.0부터 lambda는 바깥 지역 변수의 값을 생성 시점에 복사해 캡처한다. 캡처에는 다음 규칙이 있다.

- 값을 공유하려면 지역 변수를 `^T`로 선언한다.
- borrow를 캡처하면 lambda는 `OpaqueFunc[F]`가 된다. 이것은 pinned closure이고 borrow container다.
- 복사한 지역 변수에 lambda 안에서 대입하면 컴파일 오류다(`src/sema_assign.zig:933`).
- 캡처한 `^T`나 borrow 지역 변수도 lambda 안에서 `n = ^5`로 바꿔 달 수 없다. lambda가 그 참조의 사본을 가지기
  때문이다(0.5.12, N-85).
- `Func` 값을 캡처한 lambda는 0.5.13부터 pinned closure가 아니라 `Func`다. 그래서
  `fn compose(f, g F) -> F: return |x| g(f(x))`가 된다(N-110, 기록 인용).

0.5.10부터 `fn(T) -> %U` 자리의 블록 lambda는 `return` 값으로 `U`를 정한다. `U`는 첫 값의 타입이다. `none`이 섞이면
`?U`가 되고, `return error.X`나 밖으로 나가는 `!`가 있으면 `!U`가 된다.

실행 확인:

```cy
fn adder(n int) -> Func[fn(int) -> int]:
    return |x| x + n                    -- n의 복사를 캡처, 함수 밖으로 나간다

fn map(items []%T, f fn(T) -> %U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

limit := 10
over := fn(x int) -> bool => x > limit
limit = 100
print(over(50))                         -- 생성 시점의 복사

add3 := adder(3)
print(add3(4))

count := ^0                             -- 공유하려면 ^T
inc := fn():
    count.* += 1
inc()
inc()
print(count.*)

names := map([]int{1, 2, 3}, |x|):      -- 블록 lambda: return 값이 U를 정한다
    if x == 2:
        return 'two'
    return 'n%{x}'
print(names)

halves := map([]int{1, 2, 3}, |x|):     -- none이 섞이면 ?U
    if x % 2 == 1:
        return none
    return x / 2
print(halves)
```

```text
true
7
2
{'n1', 'two', 'n3'}
{none, 1, none}
```

`count := 0`을 캡처한 lambda에서 `count += 1`을 하면 'Cannot assign to `count` in the lambda. The lambda keeps a copy of
it from when it was created. Declare it with `^T` to share it with the lambda.' 오류가 난다(실행 확인).

다른 언어와는 캡처 방식이 다르다(`docs/decisions/project_closure_copy_capture.md` "비교"). Python과 Go 1.22 이전은 참조
캡처라서, 반복 안의 lambda가 마지막 값을 보는 late binding 문제가 있었다. Go 1.22는 `for` 변수를 반복마다 새로 만들어 이
문제를 고쳤다. Cyber는 값을 복사하므로 문제가 처음부터 없다. 또 C++ `[=]`(`mutable` 없이)처럼 복사본에 대입하는 것을
막아 "바깥이 바뀐다"는 오해를 컴파일 오류로 바꾼다. Rust는 사용 방식에서 `Fn`/`FnMut`/`FnOnce`를 추론하지만, Cyber는
지역 변수의 선언 타입(`^T`, `&T`, 값)이 캡처 방식을 정한다. 클로저는 이제 인자로 보낼 수 있지만(캡처의 복사본이
간다, 미릴리스) `spawn`의 진입 함수는 여전히 될 수 없다. `spawn call(f, x)`처럼 넘긴다.

블록 lambda의 결과 추론은 "첫 `return`이 정한다"는 단순한 규칙이라 join(최소 상위 타입)을 계산하지 않는다. 그래서
`return parse(s)`가 먼저 나오면 뒤에 오는 다른 집합의 `!`가 맞지 않는다. `return 1` 뒤의 `return 1.5`는 'Expected type
`int`, found `float`.' 오류다(실행 확인, `08_lambda_join.cy`).

클로저를 함수 포인터 타입 `fn(int) -> int` 자리에 넘기면 오류가 난다. 이 오류는 0.5.13부터 캡처한 지역 변수의 이름과 쓸
타입(`Func[...]`, `&OpaqueFunc[...]`)을 말한다(`src/sema_hint.zig` `funcValueHint`, 코드 판독). 자세한 내용은 03장과
06장에 있다.

#### 예제로 보기: 반복 안의 캡처 두 가지

값 캡처와 `^T` 캡처를 같은 반복 안에서 비교한다.

```cy
-- x00_loop_capture.cy
fs := []Func[fn() -> int]{}
for 0..3 |i|:
    fs += fn() -> int => i * 10     -- 만들 때의 i를 복사한다
for fs |f|:
    print(f())

total := ^0
gs := []Func[fn() -> int]{}
for 1..4 |i|:
    gs += |_| total.*
    total.* += i                    -- 만든 뒤의 변경도 ^T를 통해 보인다
for gs |g|:
    print(g())
```

```
0
10
20
6
6
6
exit=0
```

첫 묶음은 lambda마다 자기 `i`가 있어 `0 10 20`이다. 같은 꼴의 Python(`[lambda: i*10 for i in range(3)]`)은
`[20, 20, 20]`이다(python3로 실행). 둘째 묶음은 셋 모두 `6`이다. 복사된 것은 `^int` 참조이고 셋이 객체 하나를
가리키므로, 만든 뒤에 더한 값이 모두 보인다.

"캡처는 언제나 복사"라는 규칙 하나가 두 결과를 다 설명한다. 공유 여부는 lambda가 아니라 지역 변수의 선언 타입에 적혀
있다. 두 lambda 목록의 원소 타입이 `fn() -> int`가 아니라 `Func[fn() -> int]`인 것은 캡처가 있는 함수 값이 환경을 따로
들기 때문이다.

### 4.11 정수 넘침: panic과 `wrapping_` · `checked_`

0.5.0부터 부호 있는 정수(`int` = `i64`, `i32`, `i16`, `i8`)의 `+ - * **`, 단항 `-`, `/`가 넘치면 빌드 모드와 상관없이
'Integer overflow.' panic이 난다. 상수 식이면 컴파일 오류다. raw 정수(`byte` = `r8`, `r16`, `r32`, `r64`)는 폭에서
감긴다. `x % -1`은 언제나 0이다. 값을 감거나 넘침을 검사하는 연산은 연산자(`+%`)가 아니라 메서드로
제공한다(`docs/decisions/project_int_overflow.md` "결정").

VM은 `src/vm.c:341`의 매크로 `INT_OVF_BINOP`로 넘침을 검사한다(`:1868`의 `INT_OVF_BINOP(__builtin_add_overflow)` 계열).
상수 평가는 `src/cte.zig:2872` 근처에서 같은 문구를 낸다.

0.5.13에서 `checked_div`와 `checked_rem`이 더해졌다. 0으로 나누면 둘 다 `none`이고, `int.min / -1`에서는 `checked_div`가
`none`이다. 0.5.11부터는 `<<`와 `>>`의 횟수가 타입 폭 이상이면 결과가 `0`이다. 전에는 C의 undefined behavior였다(10장
O-22). 두 변화 모두 4.16절 예제에서 실행으로 확인했다.

실행 확인:

```cy
n := int.max
print(n.wrapping_add(1) == int.min)
print(n.checked_add(1))
print(n.checked_sub(1))
var b byte = 250
b += 10                                -- raw 타입은 폭에서 감긴다
print(int(b))
print(int.min % -1)

fn fib(n int) -> ?int:
    a, b := 1, 0
    for 0..n:
        a, b = b, a.checked_add(b) ?else return none   -- 다중 대입
    return b
print(fib(92))
print(fib(93))
print(n + 1)
```

```text
true
none
9223372036854775806
4
0
7540113804746346429
none
panic: Integer overflow.

09_overflow.cy:17:7 main:
print(n + 1)
      ^
```

`const k = int.max + 1`은 'CompileError: Integer overflow.'이고, `i8(100) + i8(28)`은 실행 중에 같은 panic을 낸다(실행
확인).

Rust는 debug에서 panic하고 release에서 감긴다. Zig는 Debug와 ReleaseSafe에서 panic하고, ReleaseFast에서는 illegal
behavior다. Cyber는 VM 하나라 모드가 없고, Swift의 trap과 같은 자리에 있다. 비용은 연산마다 넘침 분기 하나다. 자세한
내용은 05장에 있다.

#### 예제로 보기: 감김이 필요한 코드는 타입으로 고른다

해시는 넘침이 정상 동작인 대표 사례다. FNV-1a를 `r32`로 쓰면 연산자를 그대로 두고 감김을 얻는다.

```cy
-- x00_hash.cy
fn fnv(s str) -> r32:
    var h r32 = 2166136261
    for s.span() |b|:
        h = (h ~ r32(b)) * 16777619
    return h
print(int(fnv('a')))
print(int(fnv('hello')))
var i i32 = 2147483647
print(i.wrapping_add(1))
print(i.checked_add(1))
print(i + 1)
```

```
3826002220
1335831723
-2147483648
none
panic: Integer overflow.

x00_hash.cy:12:7 main:
print(i + 1)
      ^
exit=1
```

두 해시 값은 Python에서 `& 0xffffffff`를 붙여 계산한 값과 같다(python3로 실행). `r32`의 곱은 넘침 검사 없이 감기고, 부호
있는 `i32`의 `+`는 같은 폭에서도 panic한다. 어느 쪽인지는 연산자가 아니라 피연산자의 타입이 정하므로, 식만 보고는 알 수
없고 선언을 봐야 한다. Zig의 `+%`와 Rust의 `wrapping_add`는 그 정보를 연산 자리에 둔다.

예제가 `print(int(...))`로 감싼 까닭은 32비트 raw 정수를 그대로 `print`하면 code point로 읽어 글자를 찍기
때문이다(`var c r32 = 65`의 `print(c)`가 `A`, 실행 확인).

### 4.12 `for`와 실패할 수 있는 iterator

`for`는 `iterator()`와 `next(cursor)` 두 메서드가 있는 값을 돈다. `next`가 `!?T`를 돌려주면 오류가 반복을 끝내고, 본문
뒤의 `else |err|:` 블록이 돈다. 이때 그 블록은 필수다(0.4.21, `src/sema_stmt.zig:737`).

Rust에서 `Iterator<Item = Result<T, E>>`를 돌면 각 원소의 `Result`를 본문이 처리해야 하고, 오류 뒤에도 반복이 이어질 수
있다. Cyber는 "iterator의 실패는 반복의 끝"으로 정하고, 처리하는 자리를 문법으로 강제한다.

실행 확인:

```cy
type Lines:
    src []str

type ReadError error:
    case Corrupt

fn (&Lines) iterator() -> int:
    return 0

fn (&Lines) next(i &int) -> ReadError!?str:     -- 실패할 수 있는 iterator
    if i.* >= self.src.len(): return none
    s := self.src[i.*]
    i.* += 1
    if s == '??': return .Corrupt
    return s

for Lines{src: {'a', 'b', '??', 'c'}} |line|:
    print(line)
else |err|:
    print('stopped: %{err}')

generator fn fibs() -> int:                    -- stackless generator
    a, b := 0, 1
    while true:
        yield a
        a, b = b, a + b

print(fibs().take(10).collect())

gen := fibs()
while gen.next() |v|:
    if v > 50: break
    print(v)

total := []int{1, 2, 3, 4}
    .len()                                     -- 깊게 들여 쓴 .name이 앞 줄을 잇는다
print(total)
```

```text
a
b
stopped: error.Corrupt
{0, 1, 1, 2, 3, 5, 8, 13, 21, 34}
0
1
1
2
3
5
8
13
21
34
4
```

`else` 블록을 빼면 'The iterator can fail: `next` returns `!?str`. Handle its error with an `else |err|:` block after
the body of `for`.' 오류가 난다(실행 확인).

### 4.13 generator

`generator fn`은 호출하면 `Generator[Fn]`을 돌려주는 stackless coroutine이다(위 예제의 `fibs`). 프레임 하나를 힙에 두고,
`next`가 `?T`로 다음 값을 준다. `take`와 `collect`도 있다.

stackless라서 다음 제약이 있다(`docs/docs.md` "Generator rules.").

- `yield`는 generator 함수 자신의 본문에만 쓸 수 있다.
- 매개변수로 borrow(`&T`, `[&]T`, `?&T`)를 받을 수 없다. 받으면 'A `generator fn` cannot take the borrow type `&int` as
  a parameter. ...' 오류다.
- 지역 변수를 빌린 borrow를 `yield` 너머로 들고 갈 수 없다. 들고 가면 '`x` is borrowed across a `yield`.' 오류다. 문구에
  나오는 이름은 borrow를 든 지역 변수가 아니라 빌린 owner다.

두 오류 문구는 0.5.13에서 다시 실행으로 확인했다(`10_gen_e1.cy`, `10_gen_e2.cy`).

Python generator나 Rust의 (불안정) coroutine과 같은 stackless 모델이다. Rust는 self-referential frame 문제를 `Pin`으로
다루고, Cyber는 `yield`를 넘는 borrow를 금지해 이 문제를 피한다.

0.5.12부터 `return v`로 끝낸 generator는 `v`를 마지막 값으로 주고, 다음 `next`에서 `none`을 준다. 예를 들어 `yield 1` 뒤
`return 2`인 generator의 `collect()`는 `{1, 2}`다(실행 확인). 전에는 'Generator is already done.' panic이 났다. 자세한
내용은 07장에 있다.

### 4.14 fiber, `scope`, `Future`, `spawn`, `time.sleep`

동시성 단위는 셋이다(`docs/docs.md` "Overview.").

| | 실행 | 메모리 | 양보 | 결과 |
|---|---|---|---|---|
| thread(`spawn`, `s.spawn`) | 병렬, worker thread | 자기 힙. 값은 보낸다(`Sendable`) | 없음 | `Future[T]` |
| fiber | 그것을 resume하는 스레드에서 번갈아 | 스레드의 힙 | `suspend`, `await` | 없음. 공유 상태에 쓴다 |
| generator | `next` 호출 안 | 스레드의 힙 | `yield` | yield한 값 |

fiber는 stackful이다. 자기 스택(512바이트에서 시작해 자란다)이 있고, 어느 호출 깊이에서도 `suspend`한다.
`Future.await()`는 루트 문맥과 spawn 스레드에서는 스레드를 막고, fiber 안에서는 그 fiber만 멈춘다. 함수 시그니처에
async가 없으므로 같은 함수가 두 문맥에서 다르게 기다린다. 이것이 colorless의 뜻이다.

`scope |s|:` 블록은 structured concurrency다. 블록을 나갈 때는 모든 fiber가 끝나 있다. 하나가 실패하면 나머지는 취소되고
오류가 블록 밖으로 나간다. borrow 인자는 블록 이름의 `s.start`만 받는다. 이 fiber는 블록보다 오래 살지 않기 때문이다.

0.5.10에서 fiber 안의 `time.sleep`이 그 fiber만 멈추게 됐고, `s.timeout(d)`와 `s.cancel_after(d)`가 들어왔다. 전에는
`time.sleep`이 스레드를 막아서, fiber 다섯이 100 ms씩 자면 약 520 ms가 걸렸다. timer는 스레드가 스스로 완료하는
future다(`src/fiber_wait.zig:13`의 머리말, `:33` `Timer`). 0.5.11은 같은 방식을 소켓과 그 밖의 막히는 호출로 넓혔다.
fiber 안의 `net` 읽기와 쓰기는 그 fiber만 멈추고, 스레드는 `poll`로 소켓을 본다(`docs/releases/0.5.11.md` "fiber 안의
소켓은 fiber만 기다린다", 기록 인용).

실행 확인:

```cy
use time

fn two_steps(name str, log ^ArrayStore[str]):
    log << '%{name}1'
    suspend                                 -- 어떤 호출 깊이에서도 멈춘다(stackful)
    log << '%{name}2'

fn nap(ms int, log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(ms))             -- fiber 안: 그 fiber만 멈춘다
    log << '%{ms}'

fn fib(n int) -> int:
    if n < 2: return n
    return fib(n - 1) + fib(n - 2)

fn compute(n int, out &int) -> !void:
    out.* = spawn fib(n).await()            -- 다른 스레드, fiber는 기다리는 동안 양보

fn main() -> !void:
    log := ^ArrayStore[str]{}
    a := fiber two_steps('a', log)
    b := fiber two_steps('b', log)
    _ = a.resume()
    _ = b.resume()
    _ = a.resume()
    _ = b.resume()
    print(log.len())
    for 0..log.len() |i|:
        print(log[i])

    naps := ^ArrayStore[str]{}
    start := time.monotonic()
    scope |s|:
        for 0..5 |i|:
            s.start(nap, {100 - i * 10, naps})
    el := (time.monotonic() - start).millis()
    print('5 naps under 200ms: %{el < 200}')
    for 0..naps.len() |i|:
        print(naps[i])

    x := 0
    y := 0
    scope |s|:
        s.start(compute, {20, &x})          -- scope 블록의 이름만 빌림을 받는다
        s.start(compute, {25, &y})
    print('%{x} %{y}')

    hits := ^ArrayStore[str]{}
    try:
        scope |s|:
            s.timeout(time.millis(50))
            s.start(nap, {10, hits})
            s.start(nap, {5000, hits})
    else |err|:
        print(err)
    print(hits.len())
```

```text
4
a1
b1
a2
b2
5 naps under 200ms: true
60
70
80
90
100
6765 75025
error.TimedOut
1
```

이 출력은 0.5.10부터의 fiber `sleep` 의미를 두 가지로 보여 준다. `60`부터 `100`까지의 순서는 자는 시간의 순서다. 다섯
fiber가 자는 시간의 합은 400 ms인데 블록은 200 ms 안에 끝났다. 시간 값 자체는 싣지 않고 경계만 출력했다.

Cyber의 fiber는 스레드 하나 위의 협력 스케줄이다. Go의 goroutine은 런타임이 M:N으로 선점 스케줄하고, Java Loom의 virtual
thread도 런타임이 스케줄한다. Cyber에서 병렬성은 별도의 `spawn` 스레드(자기 힙, 값 전송)가 맡는다. Lua coroutine과 같은
stackful + 협력 모델에 Trio식 nursery를 얹은 셈이다.

`scope` 블록의 fiber는 `^T` 없이 블록의 지역 변수를 빌릴 수 있다(`&x`). fiber가 같은 스레드의 값을 보고, 블록이 합류를
보장하기 때문이다. `fiber f(&a)`는 'Cannot borrow a stack value across fibers. The parameter type is `&int`. Use
`^T`.'로 거부된다(실행 확인, `src/sema_call.zig:1276`). 블록 이름이 아닌 `Scope` 값의 `start`는 'Cannot borrow a stack
value across fibers. The parameter type is `&int`. Only `s.start(func, {...})` on the name of a `scope |s|:` block takes
a borrow. Use `^T` otherwise.'로 거부된다(`src/sema_hint.zig:440`, 시험
`src/test/concurrency/scope_start_borrow_error.cy`).

취소는 예외가 아니라 함수마다 생성한 cancel pad로 가는 강제 unwind다. sema가 호출 자리마다 pad를
만든다(`src/sema_call.zig:884` `semaCancelPad`). MIR 단계는 그 pad를 찾아 내리고(`src/mir_lower.zig:1841`
`findCancelPad`), pc로 찾는 `cancel_table`에 적는다(`src/mir_bc.zig:643`). 이 부분은 코드 판독이다. 0.5.10의
`bc_gen.zig` `gen_cancel_pads`는 0.5.13에 없다. 자세한 내용은 07장에 있다.

0.5.13의 `s.spawn(func, {args})`는 `scope` 블록에 스레드를 묶는다(`src/builtins/core.cy:7027`, `docs/docs.md` "Threads
in a scope.", `docs/decisions/project_scope_spawn.md`). `spawn f(x)`의 스레드는 `Future`가 유일한 손잡이라, future를
버리면 누구도 그 스레드를 기다리지 않는다. 반면 `s.spawn`의 스레드는 블록이 떠나는 모든 길에서 합류를 기다린다. 블록이
오류나 시한으로 떠날 때는 스레드가 fiber처럼 기다리는 자리(`await`, `time.sleep`, 중첩 `scope`)에서 취소된다.

실행 확인:

```cy
use time

fn fib(n int) -> int:
    if n < 2: return n
    return fib(n - 1) + fib(n - 2)

type Bad error:
    case Negative

fn checked(n int) -> Bad!int:
    if n < 0: return .Negative
    return fib(n)

fn slow() -> !int:
    time.sleep(time.seconds(5))             -- 기다리는 자리에서 취소된다
    return 1

fn main() -> !void:
    parts := []Future[int]{}
    scope |s|:
        for {20, 22, 24} |n|:
            parts += s.spawn(fib, {n})      -- 블록에 묶인 스레드. 호출 때 시작한다
        _ = s.spawn(fib, {10})              -- 버린 future의 스레드도 블록이 기다린다
    for parts |p|:
        print(p.await())                    -- 합류는 결과를 받지 않는다. 블록 뒤에서도 읽는다

    start := time.monotonic()
    try:
        scope |s|:
            _ = s.spawn(slow, {})
            _ = s.spawn(checked, {-1})      -- 오류가 블록을 실패시키고 slow는 취소된다
    else |err|:
        print(err)
    print('under 1s: %{(time.monotonic() - start).millis() < 1000}')
```

```text
6765
17711
46368
error.Negative
under 1s: true
```

둘째 블록이 5초를 기다리지 않고 끝난 것이 취소를 보여 준다.

fiber의 `s.start`와 다른 점은 둘이다. 첫째, 스레드는 블록이 합류할 때가 아니라 호출할 때 시작해 본문과 병렬로 돈다.
둘째, 힙이 따로라서 블록 이름에서도 borrow 인자를 받지 못한다. `s.spawn(add, {&x})`는 'Cannot borrow a value across
threads. The parameter type is `&int`. Take the value instead.' 오류다(실행 확인).

Swift의 `withTaskGroup`이나 Rust `std::thread::scope`와 같은 자리에 있는 기능이다. Rust의 scoped thread가 borrow를 넘길
수 있는 것은 공유 힙과 `Send`/`Sync` 검사가 있어서다. Cyber는 힙이 스레드별이라 값 전송만 남는다.

힙이 스레드별이라서 생긴 다른 문제도 0.5.11에서 닫혔다. 전역 변수는 VM에 하나인데 힙 값은 스레드의 것이다. 그래서 spawn
스레드가 힙 값을 담은 전역 변수(`str`, `[]T`, `Map` 등)를 쓰면 panic이 난다. 0.5.10에서는 future를 버리면
use-after-free였고, 두 스레드가 함께 쓰면 data race였다(10장 O-1 · O-2).

예를 들어 `global names []str`에 `names << 'w'`를 하는 함수를 `spawn`하고 `await`하면 'Spawned thread panicked: A
spawned thread cannot use the global `names`. A global that holds heap values belongs to the main thread. Pass the value
as an argument of `spawn`, and send the result back through the future.' panic이 난다(실행 확인, `18_spawn_global.cy`,
문구는 `src/vm.zig:1589`). 0.5.10 바이너리는 같은 프로그램에 원인과 무관한 'Reference cycle: 1 heap object is still
alive after the thread ended: `RawBuffer` x1. ...' panic을 냈다(실행 확인).

#### 예제로 보기: 취소가 지나가는 길

취소가 예외가 아니라는 말은 두 가지로 확인된다. 취소된 fiber의 `try` ... `else`는 돌지 않고, 지역 변수의 `@deinit`은
돈다.

```cy
-- x00_cancel.cy
use time

type Lock:
    with NoCopy
    name str

fn (&Lock) @deinit():
    print('unlock %{self.name}')

fn wait_forever(name str) -> !void:
    l := Lock{name: name}
    try:
        time.sleep(time.seconds(60))
        print('woke %{name}')
    else |err|:
        print('caught %{err}')
    print('unreached')

fn fail() -> !void:
    time.sleep(time.millis(10))
    return error.Boom

try:
    scope |s|:
        s.start(wait_forever, {'a'})
        s.start(wait_forever, {'b'})
        s.start(fail, {})
else |err|:
    print('scope: %{err}')
```

```
unlock a
unlock b
scope: error.Boom
exit=0
```

`fail`의 오류가 블록을 실패시키면 60초를 자던 두 fiber가 멈춘 자리에서 끝난다. `caught`도 `unreached`도 출력되지 않는다.
`time.sleep`의 호출 자리에 붙은 cancel pad가 `l`을 소멸시키고 함수를 떠날 뿐, `!`의 실패 분기를 타지 않는다. 형제 둘의
정리가 끝난 뒤에 `Boom`이 바깥 `try`로 나간다.

Python의 `asyncio`는 취소를 `CancelledError` 예외로 던지므로 넓은 `except`가 취소를 삼키는 버그가 생긴다. 지금은 이
예외를 `Exception`이 아니라 `BaseException`의 하위 클래스로 두어 `except Exception`에는 걸리지 않게 한다(python3로 실행
확인). Cyber에서는 사용자 코드가 취소를 볼 방법이 없으니 삼킬 수도 없다.

잃는 것은 취소에만 반응하는 코드다. 정리는 모두 `@deinit`에 넣어야 한다. "취소되면 부분 결과를 돌려준다" 같은 처리는
바깥 `scope`에서 공유 상태(`^T`)를 읽는 식으로 옮겨야 한다.

### 4.15 표준 모듈

`core`는 항상 실린다. 나머지는 `use name`으로 쓴다. adade453의 모듈은 `src/builtins/`(core, meta, cy, c)와 `src/std/`의
`.cy` 파일이다. `src/std/`에는 플랫폼별 파일(`os.macos.cy` 등)을 빼고 25개가 있고, 그 가운데 9개가 0.5.11에 들어왔다.

| 모듈 | 내용 | 들어온 때 |
|---|---|---|
| `core` | `int`/`float`/`str`/`[]T`/`Map`/`Array`/`Set`(0.5.9)/`Heap`(0.5.8), `Option`, `Result`, `Future`, `Fiber`, `Scope`, `TimeoutError`, `Duration`(0.5.11에 `time`에서 옮김) | |
| `os` | 파일 · 디렉터리 · 환경 · 프로세스(`os.cmd`), `os.Error` 집합, 신호(`os.trap`) · 파일 감시(`os.watch`) | 파일 다루기 확장 0.5.9, 신호 · 감시 0.5.11 |
| `cli` | 줄 읽기, REPL | |
| `io` | `Reader`/`Writer` | |
| `json`, `toon`, `toml`, `csv` | 파싱 · 직렬화, 값 트리 | `toml` · `csv` 0.5.11 |
| `encoding`, `hash`, `binary`, `compress` | base64 · hex, SHA-2 · SHA-3 · BLAKE3 · HMAC, 바이트 속의 수, gzip · zlib · zstd · xz | 0.5.11 |
| `url`, `glob`, `term` | RFC 3986 URL, 셸 glob, 터미널 색 · 크기 | 0.5.11 |
| `regex` | backtracking 없는 엔진(선형 시간) | |
| `peg` | parsing expression grammar | |
| `time` | 시계, `Duration`, 날짜, IANA 시간대, `sleep`, `after`(0.5.10) | |
| `path` | 경로 문자열(파일 시스템을 건드리지 않음) | |
| `math`, `random` | 수학, 시드 고정 난수 · 보안 난수 | `random` 0.5.1 |
| `net`, `http` | TCP · Unix 도메인 소켓 · UDP · IP 주소, HTTP 클라이언트(프록시, `download`) | 0.5.9, 확장 0.5.11 |
| `retry` | 재시도 · 반복 정책(Effect-ts `Schedule`을 본뜸) | 0.5.10 |
| `test` | `test.eq` 등 | |
| `meta`, `cy`, `c`, `libc` | 리플렉션, Cyber parser, C FFI | |

아래 프로그램은 위 모듈을 모두 `use`한다(실행 확인). macOS와 Linux의 출력은 첫 줄만 다르다(`SystemKind.macos` /
`SystemKind.linux`).

```cy
use binary
use cli
use compress
use csv
use encoding
use glob
use hash
use http
use io
use json
use libc
use math
use meta
use net
use os
use path
use peg
use random
use regex
use retry
use term
use test
use time
use toml
use toon
use url
use cy
use c

print(meta.system())
print(path.join('a', 'b.cy'))
print(json.parse('{"a": [1, 2]}')!)
re := regex.compile('(\\w+)@(\\w+)')!
print(re.captures('kim@host').?.get(2).?.text)
p := retry.exponential(time.millis(100))
    .cap(time.seconds(5))
    .times(5)
b := p.start()
for 0..6 |i|:
    print(b.next())
print(encoding.hex_encode('hi'))
```

```text
SystemKind.macos
a/b.cy
Value.object(Object{entries: {Entry{key: 'a', value: Value.array({Value.int(1), Value.int(2)})}}})
host
100ms
200ms
400ms
800ms
1.6s
none
6869
```

`retry`의 결과는 `op`의 오류 집합을 지킨다. 예를 들어 `retry.run(p, |_| http.get(url))`은 `http.Error!http.Response`다.
이것이 0.5.10에서 `%E!%T`와 블록 lambda 추론을 만든 동기였다(`docs/releases/0.5.10.md` 머리말).

임베딩 호스트는 모듈 allowlist로 일부를 막을 수 있다. 0.5.11에 늘어난 모듈은 허용 표에 이름을 더해야 스크립트가 쓸 수
있다(`docs/releases/0.5.11.md` "호환성"). 자세한 내용은 08장에 있다.

### 4.16 0.5.11 ~ 0.5.13이 더한 표면

세 릴리스의 무게는 건전성 구멍을 닫는 쪽에 있고(4.4, 4.14절), 표면에 새로 보이는 것은 적다. 그것을 한 예제에 모았다.

실행 확인:

```cy
type Dir:
    path str
    n int

dirs := []Dir{Dir{path: '/root/a', n: 1}, Dir{path: '/root/b', n: 2}}
for dirs |&&d|:                 -- 원소를 exclusive borrow로 받아 제자리에서 고친다
    d.path = d.path[6..]
    d.n *= 10
for dirs |i, &&d|:
    d.n += i
print(dirs)

fn count(bytes [&const]byte) -> int:   -- 읽기 전용 span
    n := 0
    for bytes |b|:
        if b == 'l': n += 1
    return n
print(count('hello'.span()))

n := 10
fn bump(p &&int) -> int:
    p.* += 1
    return p.*
print(n + bump(&&n))            -- 왼쪽 피연산자를 먼저 읽는다

print(int.min.checked_div(-1))
print(7.checked_rem(0))
print(1 << 64)
```

```text
{Dir{path: 'a', n: 10}, Dir{path: 'b', n: 21}}
2
21
none
none
0
```

- `for xs |&&x|`(0.5.13, N-123). `for 0..xs.len() |i|:`에 `x := &&xs[i]`를 붙인 것과 같고, parser가 색인 반복으로 푼다.
  그래서 반복 대상은 변수나 그 필드 경로여야 한다. 원소는 본문 끝까지 빌려 있어 본문이 리스트를 바꿀 수 없다. 이것은
  Rust의 `for x in &mut xs`와 같은 자리에 있다. 함께 들어온 깨지는 변경은 조용한 오답 하나를 닫았다. 복사 캡처의 필드
  대입 `for dirs |d|: d.n += 1`은 전에는 복사본만 바꾸고 지나갔는데, 이제 '`d` is a copy of the element, so this changes
  only the copy. Write `|&&d|` to change the elements in place, or assign the copy to a new variable.' 오류다(실행 확인,
  `src/sema_assign.zig:209`). Go의 `for _, d := range dirs { d.n++ }`가 복사본만 바꾸는 오랜 함정을 오류로 만든 것이다.
- `[&const]T`(0.5.11, N-3, `docs/decisions/project_const_span.md`). `str.span()`은 이제 `[&const]byte`를 준다.
  0.5.10에서는 쓰기 가능한 `[&]byte`를 주었다. 그래서 `fn w(d [&]byte): d[0] = 'J'`에 넘기면 문자열 리터럴이
  바뀌었다(0.5.10 바이너리로 실행 확인: 그 뒤의 `print('hello')`가 `Jello`). 지금은 'Expected argument `[&]byte`, found
  `[&const]byte`, when calling `fn w([&]byte) -> void`.' 오류다(실행 확인). `&T`가 관리되지 않는 필드에 쓸 수 있다는
  4.4절의 규칙에 "불변 데이터를 가리키는 span"이라는 예외 타입이 하나 생긴 셈이다.
- 평가 순서(0.5.11 N-38, 0.5.13 N-79, `docs/decisions/project_eval_order.md`). `n + bump(&&n)`이 `21`인 것은 왼쪽
  `n`(10)을 먼저 읽고 `bump`의 결과(11)를 더하기 때문이다.
- `undef`(0.5.13, N-120). 정리가 필요한 타입을 `var s str = undef`로 선언하면 첫 대입 전까지 값이 없다. 그 전에 읽으면
  '`s` has no value yet: it was declared with `undef` at 1:13. Assign it a value first.' 오류다(실행 확인). 첫 대입은
  선언한 블록에서 해야 한다. 4.3절의 move 상태 추적을 "아직 값이 없음"에 다시 쓴 것이다.

## 5. 소스 읽기 지도

이 장의 기능이 구현된 자리다. 자세한 해설은 각 장에 있다.

| 기능 | 위치(adade453) | 장 |
|---|---|---|
| CLI 명령 해석 | `src/main.zig:32` `main` | 01 |
| 체인 잇기 `.name` | `src/parser.zig:4289` `chainContinuation`, `:4315` `chainTokenAt`(들여쓰기 오류 문구는 `:427`) | 01 |
| 닿은 함수만 컴파일 | `src/compiler.zig:1485` `semaReachedFuncs`, `src/chunk.zig:58` | 03 |
| move 뒤 사용 오류 | `src/sema_expr.zig:431`, 바깥 블록 재대입은 `src/sema_assign.zig:1317` | 06 |
| borrow가 끝나는 문장 | `src/sema_stmt.zig:169` `lastNamingStmt`, `:204` `countNames`, `:222` `stmtText`, 주석 · 리터럴 지우기 `src/sema_borrow.zig:573` `codeText` | 06 |
| 배타 접근 검사 | `src/sema_borrow.zig:1421`, `:1449`, `:1473` | 06 |
| 런타임 별칭 배타성 | `src/builtins/core.zig:1450` `borrow_push`, `:1500` `borrow_check` | 06 |
| 순환 탐지 | `src/vm.zig:709` `checkCycles`, 문구 `src/thread.zig:1726` | 06 |
| lambda 복사 캡처의 대입 금지 | `src/sema_assign.zig:933` | 06 |
| 복사 캡처의 필드 대입 금지(`|&&x|` 안내) | `src/sema_assign.zig:209` | 03, 06 |
| error set 이름 검사 | `src/sema_err.zig:64` `reportNotInSet` | 02 |
| trait 제약 검사(인스턴스화 때) | `src/cte.zig:1759` | 02, 03 |
| 값 자리의 `Dyn` · `Any` · trait 거부 | `src/sema_type.zig:1573` `requireValueType`, `:1609` `requireHeldTypes` | 02 |
| newtype `with Ops` | `src/sema_type.zig:1355` `resolveOpsImpl`, `:1404` `checkOpsField`, `src/types.zig:1168`, `:1199` `field_ops` | 02 |
| `[N]T{...}` 원소 수 검사 | `src/sema_init.zig:404` | 02 |
| 정수 넘침 | `src/vm.c:327` `panicIntOverflow`, `:341` `INT_OVF_BINOP`, `:1868` 이하, 상수는 `src/cte.zig:2872` 이하 | 05 |
| 실패할 수 있는 iterator | `src/sema_stmt.zig:737` | 03 |
| fiber timer | `src/fiber_wait.zig:13` 이하, `:33` `Timer` | 07 |
| cancel pad | `src/sema_call.zig:884` `semaCancelPad`, `src/mir_lower.zig:1841` `findCancelPad`, `src/mir_bc.zig:643` | 04, 07 |
| `s.spawn` | `src/builtins/core.cy:7027`, 스레드 borrow 인자 거부 `src/sema_call.zig:1406` | 07 |
| spawn 스레드의 전역 접근 panic | `src/vm.zig:1589` | 07 |
| core 라이브러리 | `src/builtins/core.cy`, 표준 모듈 `src/std/*.cy` | 08 |

## 6. 실험

4절의 모든 예제와 아래 탐침은 0.5.13 ReleaseSafe 바이너리(macOS aarch64)로 다시 돌렸다. 예제 파일은 작업 중에 저장소
밖인 scratchpad의 `ex/00/`에 두었다. 본문에 코드와 출력을 모두 실었으므로 다시 만들 수 있다.

| 파일 | 내용 | 결과 |
|---|---|---|
| `01_values.cy`, `01_values_err.cy`, `01_move_outer.cy` | 복사, slice 공유, 암시적 move, 바깥 블록 재대입 | 4.3절 |
| `02_borrows.cy`, `02_borrows_err.cy` | `&T`의 쓰기, `&&T`, `scope` 반환, `^T` | 4.4절 |
| `03_lastuse_text.cy`, `03_lastuse_text_ok.cy`, `03_lastuse_str.cy` | 주석 · 문자열 리터럴이 borrow를 늘리는가 | 0.5.13은 늘리지 않는다. 0.5.10은 늘렸다(4.4절) |
| `03_lastuse_shadow.cy`, `03_lastuse_if.cy` | 같은 철자의 다른 변수, `if` 문 단위 | 둘 다 borrow를 늘려 거부(4.4절) |
| `04_option.cy` | choice, `?.`, `else opt |x|`, `?else return` | 4.5절 |
| `05_errsets*.cy`(5개) | error set, covariance, `%E!%T`, 오류 넷 | 4.6절 |
| `06_newtype*.cy`(3개) | newtype, `with Ops` | 4.7절 |
| `07_traits*.cy`, `07_constraint*.cy`(4개) | 기본 메서드, `Dyn`, 사용 쪽 제약 | 4.8, 4.9절 |
| `17_dyn_e1.cy` ~ `17_dyn_e3.cy` | 값 자리의 `Dyn` · trait · `Any` | 4.8절 |
| `08_lambda*.cy`(4개) | 복사 캡처, 블록 lambda 추론, 추론 실패, join 없음 | 4.9, 4.10절 |
| `09_overflow*.cy`(3개) | 넘침 panic, `wrapping_`/`checked_` | 4.11절 |
| `10_iter_gen.cy`, `10_iter_noelse.cy`, `10_gen_e1.cy`, `10_gen_e2.cy`, `19_gen_return.cy` | 실패할 수 있는 iterator, generator와 그 규칙, 체인 잇기 | 4.12, 4.13절 |
| `11_fibers.cy`, `11_fiber_e1.cy` | fiber, `scope`, `spawn`, `sleep`, `timeout` | 4.14절 |
| `19_scope_spawn.cy`, `19_scope_spawn_e.cy`, `18_spawn_global.cy` | `s.spawn`, 스레드 borrow 인자, spawn 스레드의 전역 변수 | 4.14절 |
| `12_modules.cy` | 표준 모듈 전부 `use` | 4.15절 |
| `13_oldfindings.cy`, `14_misc.cy` | 옛 장의 발견 재확인 | 아래 표 |
| `15_cycle.cy`, `15_exclusivity.cy` | 순환 탐지, 런타임 배타성 | 4.4절 |
| `18_local_borrow.cy`, `18_slice_alias.cy`, `18_assign_order.cy` | 지역 변수에 담은 borrow의 런타임 검사, slice 사본, 대입 평가 순서 | 4.4절. 셋 다 0.5.10 바이너리로도 돌려 차이를 확인 |
| `17_inplace.cy`, `17_inplace_e1.cy`, `17_const_span_e.cy`, `17_vec_e.cy`, `19_undef.cy` | `|&&x|`, `[&const]T`, 평가 순서, `checked_div`, 시프트, 원소 수, `undef` | 4.2, 4.16절 |
| `16_open_err.cy`, `16_open_dot.cy` | 열린 `error`에서 오타 비교와 점 리터럴 | 9절 Q3 |

`ex/00/` 파일들의 macOS 출력과 Linux 출력에서 다른 것은 `12_modules.cy`의 `meta.system()` 한 줄뿐이다. 같은 커밋의 Linux
aarch64 musl 정적 바이너리(alpine 컨테이너)로 `ex/00/`의 예제와 탐침 파일을 모두 다시 돌려 stdout, stderr, 종료 코드를
macOS 출력과 비교했다. 진단 문구, panic 문구, 종료 코드(정상 0, 컴파일 오류와 panic 1)는 같았다. 컨테이너 안에서
`2>&1`로 합쳐 받았으므로 출력 순서도 같다. x86_64는 이 판에서 돌리지 않았다.

옛 장(0.4.2, HEAD b40531a1)의 발견을 0.5.13으로 다시 확인했다(실행 확인, `13_oldfindings.cy`, `14_unwrap.cy`).

| 옛 발견 | 지금 | 고친 곳 |
|---|---|---|
| `arr := {1, 2, 3}`가 'TODO: infer tuple type' | `{1, 2, 3}`을 출력. 첫 원소의 타입을 따른다 | (agent-guide의 현재 규칙) |
| `int(fruit)`(enum)가 컴파일 오류 | `int(Fruit.banana)`가 `1` | |
| `add[float](1, 2)`가 `3` | `3.0` | |
| `.?`의 panic이 'Option is empty.'가 아니다 | panic 문구는 그대로 'Expected a value with the choice tag `1`, found `0`.'이고, 매뉴얼을 그 문구로 고쳤다 | 0.5.11(문서 쪽을 맞춤, 8절 3) |
| F-70 `[]T.index`가 끝나지 않음 | `1` | 2026-11-06 `dfaab96a` |
| F-71 `int.parse('-5')`가 오류 | `-5` | 2026-11-06 `dfaab96a` |
| F-72 `Map.keys()`가 컴파일 오류 | `{'a'}` | 2026-11-06 `dfaab96a` |
| F-73 `&&` 수신자의 `Array` 필드 변경이 틀림 | 0.5.10 판에서 `3`을 확인. 이 판에서는 다시 돌리지 않았다(기록 인용) | 고친 커밋은 10장 기록대로 특정하지 못함 |
| F-74 `^Dyn`를 컨테이너에 넣으면 이중 해제 | 4.8절 예제가 정상 | 2026-11-06 `e2a7515d` |
| 정수 넘침이 감긴다 | panic | 0.5.0 |
| 클로저가 `^T`/`&T`만 캡처 | 값 복사 캡처 | 0.5.0 |
| `try` ... `catch` 없음 | `try:` ... `else |err|:` | 0.4.4, F-32 |
| 한 글자 문자열이 정수 자리에서 code point | 그대로(`var n int = 's'`가 `115`) | 의도된 규칙(`docs/agent-guide.md`) |

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

0.4.x는 upstream이 문서로 약속하고 구현하지 않은 것을 메운 구간이고, 0.5.x는 이 fork가 언어의 모양을 정한
구간이다(`project_direction.md` "0.5부터의 설계 원칙"). 여기서는 이 장에 나온 표면 변화만 추린다.

| 릴리스 | 변화 | 왜 |
|---|---|---|
| 0.4.4 | `try:` ... `else |err|:` 블록 | 문서에만 있던 기능(F-32). 런타임 catch 없이 `!`를 분기로 낮춤 |
| 0.4.9 | `scope |s|:` 블록 | structured concurrency. 블록 이름의 `start`만 borrow를 받는다 |
| 0.4.16 ~ 0.4.18 | borrow 모델 정리, 암시적 move, 분기 move, 문장 단위로 끝나는 borrow | lifetime 없는 borrow checking(`project_borrow_model.md`, `project_last_use.md`) |
| 0.4.21 | 실패할 수 있는 iterator와 필수 `else` | `os.cmd(...).start()`의 줄 읽기 |
| 0.5.0 | 넘침 panic, 값 복사 캡처, 다중 대입, `?else return`, `Display`, enum의 `with Trait`, `.case(payload)` | 조용히 틀린 값을 없앰, `^T` 없이 클로저 반환 |
| 0.5.3 | `?.` | 예제의 마찰 |
| 0.5.4 | newtype, `with Ops`, struct `Map` 키 | 섞인 id를 컴파일 오류로(원칙 6) |
| 0.5.5 | error set, `E!T`, `||` 합, std의 닫힌 집합 | effect.ts `Effect<A, E, R>` 논의에서 E 채널 먼저 |
| 0.5.6 | lambda · 함수 타입은 borrow 반환 금지 | 건전성 구멍(해제된 메모리 읽기) |
| 0.5.7 | 점 리터럴 `.NotFound`, 반환 집합 covariance, 비트 연산 우선순위 | error set 다듬기, Python · Rust 순서 |
| 0.5.8 | `m[k]`가 place, `else opt |x|:`, 전역 변수 · `^T` 뒤의 런타임 배타성, `Heap` | 예제의 마찰, 정적으로 못 닫는 별칭 |
| 0.5.9 | `net`, `http`, `Set`, `^T` 순환 탐지 | Files · Networking 예제, F-43 |
| 0.5.10 | 블록 lambda 결과 추론, `%E!%T`, `retry`, fiber `sleep`, scope 시한, `.name` 줄 잇기, lazy bodies | `retry` 모듈이 드러낸 마찰, 시작 비용 회귀 |
| 0.5.11 | `[&const]T`와 `str.span()`의 타입, 지역 변수에 담은 borrow의 런타임 검사, `scope` 반환 borrow의 여러 거부 규칙, spawn 스레드의 전역 변수 접근 panic, `[N]T{...}` 원소 수 검사, 시프트 횟수, 왼쪽 피연산자 먼저 읽기, 주석 속 이름을 세지 않는 borrow 끝, 컴파일러 자원 한도를 오류로, 새 모듈 9개, fiber 안의 소켓 대기 | 이 자료의 0.5.10 판이 찾은 구멍(10장 O-1 ~ O-3, O-14 ~ O-22. N-1은 O-3, N-2는 O-2와 같은 항목)과 그 뒤에 찾은 N-3 ~ N-58의 대부분을 닫음. O-23 · N-43은 일부만 닫았고, N-56(대부분)과 N-57은 0.5.13이 닫음. Text · Data · Networking 예제 |
| 0.5.12 | 표면 변화는 작다: 값을 돌려주는 호출의 필드 대입(`f().x += 1`)은 오류, 관리 타입 대입은 새 값을 쓴 뒤 옛 값을 소멸, `return v`로 끝낸 generator | 바이트코드를 MIR을 거쳐 만들기 시작(04장). 그 과정에서 드러난 기존 결함 N-64 ~ N-100 |
| 0.5.13 | `s.spawn`, `for xs \|&&x\|`과 복사 캡처 필드 대입 오류, 값 자리의 `Dyn` · `Any` · trait 오류, 대입의 평가 순서(키 → 우변 → 자리), slice 사본의 원소 borrow 런타임 검사, `undef` 변수의 "값 없음" 상태, `` `!=` `` 메서드, 범위를 섞은 사용자 타입 인덱스, `checked_div` · `checked_rem`, 클로저 타입 오류의 안내 | `examples/tree_size.cy`(재귀 디렉터리 크기), 배열 모듈 준비, borrow 마감(N-56 · N-57 · N-61 · N-79). 옛 코드 생성 경로 삭제 |

깨지는 변경이 매 릴리스에 있다. 1.0 전까지는 경고 단계 없이 바로 오류로 만든다는 원칙(원칙 7) 때문이고, 릴리스 노트의
"호환성" 절이 그 목록이다. 0.5.11 ~ 0.5.13의 깨지는 변경은 대부분 "전에는 해제된 메모리를 읽거나 조용히 틀리던 꼴"을
컴파일 오류나 panic으로 바꾼 것이다. 그래서 이 구간은 표면이 넓어졌다기보다 받아들이는 프로그램의 집합이 좁아진
구간이다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

연구 과제로 적는다. 앞의 셋은 이 장의 0.5.10 판 실험이 직접 드러낸 것이다. 그 가운데 3과 뒤의 9는 0.5.11에서 닫혔다.
번호는 다른 장의 참조 때문에 그대로 둔다.

1. borrow의 끝이 철자에 달려 있다. 0.5.10의 `lastNamingStmt`는 주석과 문자열 속 이름도 세었고(10장 S-5), 0.5.11이 그
   둘을 뺐다(닫힘, 실행 확인). 남은 것은 결속을 보지 않는 단어 일치다. lambda 매개변수처럼 같은 철자의 다른 변수가
   borrow를 늘린다(4.4절 실험, 실행 확인). 보수적이라 건전성은 지키지만, 같은 의미의 프로그램이 이름 하나로 거부된다.
   물음은 둘이다. 첫째, 문장 텍스트 대신 AST의 식별자 노드와 그 결속만 세는 것으로 충분한가, 아니면 CFG 위의
   liveness(Rust NLL)가 필요한가. MIR이 생겼으므로(04장) liveness를 그 위에서 계산하는 길이 열렸지만, MIR 3단계(데이터
   흐름, move · drop 정리)는 아직 계획이다(`docs/specs/2026-12-14-mid-ir-plan.md` 4절). 둘째, 반복문이나 `if` 전체를 한
   문장으로 보는 단위가 얼마나 많은 프로그램을 거부하는가. 자세한 내용은 06장에 있다.
2. trait 제약은 정의를 검사하지 않는다(4.9절 실험). 제약을 쓴 템플릿 본문이 제약 밖의 메서드를 불러도 통과한다. 그래서
   제약을 늘려도 본문의 오류는 인스턴스화 때에야 나온다. 표준 라이브러리 템플릿의 오류가 `core:196:5` 같은 표준 모듈
   줄을 가리키는 현상(`docs/agent-guide.md` 끝)도 같은 뿌리다. 따져 볼 것은 definition checking을 넣는 비용과 이득이다.
   비용은 trait 메서드만으로 본문을 타입 검사하는 두 번째 경로다.
3. (0.5.11에서 문서 쪽이 닫힘) `.?` panic 문구가 매뉴얼과 달랐다. 0.5.10의 매뉴얼은 'Option is empty.'라 적었고,
   구현(`src/vm.zig:1569`)과 테스트(`src/test/core/optionals_unwrap_panic.cy:5`)는 'Expected active choice tag `1`,
   found `0`.'였다. 0.5.11이 매뉴얼을 구현의 문구로 고쳤다(`docs/docs.md:1419` 아래, `docs/releases/0.5.11.md` "매뉴얼 ·
   에이전트 안내의 불일치 고침"). panic 문구 자체는 그대로다(실행 확인). 이 문구는 choice의 태그 번호를 말할 뿐
   `?else`나 `if x |v|:`로 가는 길을 말하지 않는다. 문구가 고칠 길을 말해야 한다는 원칙 5의 숙제는 남아 있다.
4. `&T`가 관리되지 않는 필드에 쓸 수 있다는 규칙은 "버퍼 무효화만 막으면 안전하다"는 판단이다. 메모리 안전은 지킨다.
   그러나 `&T` 둘이 같은 `int`를 바꾸는 것은 논리적 데이터 경쟁(같은 스레드 안)이고, no-alias 최적화를 막는다. fiber가
   `scope` 블록에서 `&total`을 나눠 받는 4.14절의 패턴이 이 규칙에 기댄다.
5. 순환 탐지는 프로그램 끝에서 개수만 센다. 장기 실행 호스트(`persist_main`)에서는 검사하지 않고(`src/vm.zig:710`),
   순환이 어디서 생겼는지 말하지 않는다. weak 참조 없이 back reference를 인덱스로 쓰라는 처방이 그래프형 자료구조에서
   감당 가능한가.
6. error set에 payload가 없다. 세부 정보는 `&&Diag` 같은 out 매개변수로 넘긴다. 이것은 STORY의 열린 질문과 이어진다. "세
   번째 단계 언어"가 `&&`를 선택 사항으로 두려 해도, std 시그니처(`json.parse(s, &&diag)`)가 이미 네 번째 단계 도구를
   요구한다. Kotlin rich errors 제안처럼 데이터가 있는 오류를 런타임 표현을 바꾸지 않고 넣을 수 있는가(원칙 2와의 충돌).
7. 블록 lambda의 결과는 첫 `return`이 정한다. join이 없으므로 `return 1` 뒤의 `return 1.5`는 오류이고, 오류 집합도 첫
   값의 것으로 고정된다. local type inference의 단순함과 표현력 사이의 선택이다.
8. 정수 넘침 검사는 연산마다 분기를 더한다. 05장의 벤치마크(`bench/for` 등)는 이 비용을 따로 재지 않았다. raw 타입은
   감기므로 해시 코드는 raw 타입이나 `wrapping_*`로 써야 한다.
9. (0.5.11에서 닫힘) `docs/agent-guide.md`(바이너리에 내장되는 안내)가 0.5.0의 두 변경을 반영하지 않았었다. 지금 안내는
   넘침 panic과 값 복사 캡처를 맞게 적는다(`docs/agent-guide.md:85`, `:215`, 9절 Q8).
10. 런타임 배타성 표가 맡는 자리가 릴리스마다 늘었다. 0.5.8에는 호출과 반복, 0.5.11에는 지역 변수에 담은 borrow,
    0.5.13에는 버퍼를 나눈 slice 사본의 원소가 들어왔다. 정적 검사는 이름 단위라 별칭을 모른다. 이 한 원인을 표면 꼴마다
    런타임 검사로 메우는 방식이다. 검사 단위가 거칠어(slice가 보는 원소 전체) 안전한 프로그램도 panic한다. 남은 구멍과
    오탐의 목록은 10장 6절의 열린 N 항목과 `docs/decisions/project_alias_exclusivity.md` 끝 절에 있다. 과제는 표를
    넓히는 길과 별칭 정보를 타입에 싣는 길(Rust의 `&mut` 유일성, Swift의 정적 exclusivity)의 비용을 비교하는 것이다.
11. `s.spawn`의 취소는 기다리는 자리에서만 일어난다. 계산만 하는 스레드는 끝까지 돌고 블록은 그것을
    기다린다(`docs/releases/0.5.13.md` "동시성"). 이것은 협력 취소의 일반적 한계다. 다만 스레드에는 fuel이나 interrupt
    같은 호스트 수단이 따로 있으므로(05장), scope 시한과 그 수단을 잇는 설계가 열려 있다. 자세한 내용은 07장에 있다.

## 9. 이해도 확인 Q&A

### Q1. Cyber는 drop flag 없이 조건부 move를 어떻게 처리하며, 그 대가는 무엇인가?

A: move를 변수를 선언한 블록과 그 안의 분기(`if` 분기, switch case, `begin`, `try` 본문)로 제한하고, move하지 않은
분기의 끝(암시적 `else` 포함)에서 소멸자를 부른다. 그러면 statement가 끝날 때 변수의 상태가 모든 경로에서 "죽음"으로
같아져 런타임 flag가 필요 없다. 반복 본문에서 move하면 같은 반복에서 `break`/`return`하거나 다시 대입해야 한다.

대가는 둘이다. (1) `@deinit`이 블록 끝보다 이른 시점에 돌 수 있다. RAII 가드의 범위가 분기에 따라 달라진다. (2) 바깥
블록에서의 재대입 같은 프로그램이 거부된다. Rust는 drop flag로 이런 프로그램을 받아들이고, 소멸 시점을 렉시컬 범위
끝으로 유지한다.

### Q2. 같은 의미의 두 프로그램 가운데 하나만 컴파일되는 예를 들고, 그 원인을 Rust NLL과 비교하라.

A: 4.4절의 `f := fn(e int) -> int => e + 1`과, 여기서 매개변수 이름만 `k`로 바꾼 것이 그런 예다. `lastNamingStmt`는
문장의 소스 텍스트에서 `e`를 단어로 찾는다. 그래서 lambda 매개변수 `e`가 바깥 borrow `e`를 그 문장까지 늘린다.
0.5.10에서는 주석의 `e`도 같은 일을 했고(`-- e is dead here`), 0.5.11이 주석과 문자열 리터럴만 뺐다.

Rust NLL은 MIR의 CFG에서 각 점의 liveness를 dataflow로 계산한다. 그래서 주석은 의미가 없고, borrow의 끝은 마지막 사용
지점(문장보다 작은 단위)이다. Cyber의 방식은 IR을 만들기 전 sema 한 번의 통과에서 끝나 구현과 컴파일 시간이 싸지만,
판정이 보수적이고 철자에 민감하다.

### Q3. `%E!%T`가 없을 때 `retry.run` 같은 고차 함수에서 무엇이 새는가?

A: 고차 함수가 `fn() -> !%T`를 받으면 인자 함수의 닫힌 집합이 열린 `!T`로 넓어진다. 여기서 두 가지가 샌다. 첫째, 그
결과를 닫힌 집합 함수에서 `!`로 전파할 수 없다(4.6절 표의 셋째 오류). 둘째, 오류 처리 콜백의 `err`가 `error`라서
`err == .Missing` 같은 오타가 컴파일 오류가 아니라 늘 거짓인 비교가 된다. 열린 `error`에서는 점 리터럴도 쓸 수 없어
`error.Missing`으로 써야 하고, 그것은 검사되지 않는다.

`%E`는 그 집합을 타입 변수로 끌고 다녀 결과와 뒤 매개변수(`fn(E) -> bool`)에 같은 집합을 준다. effect system으로 말하면
효과 변수 하나의 다형성이지만, row(나머지 효과)는 없다.

### Q4. error set 반환 타입이 covariant이고 매개변수가 invariant인 이유는? contravariant 매개변수는 왜 하지 않았나?

A: 더 작은 집합을 돌려주는 함수는 더 큰 집합을 기대하는 자리에서 안전하다. 돌려줄 수 있는 모든 이름을 호출자가 다루기
때문이다. 매개변수를 covariant로 두면 함수가 다루지 않는 이름을 호출자가 넘길 수 있어 unsound다.

contravariant 매개변수는 더 큰 집합을 받는 함수가 작은 집합 자리에 서는 것이고, sound하다. 그러나 결과 타입이 매개변수로
오는 일이 드물고, overload 해소를 단순하게 두려고 정확한 일치로 정했다(`docs/docs.md` "Variance of error sets.").
컨테이너 안의 집합이 invariant인 것은 쓰기를 통해 다른 이름이 들어갈 수 있어서다. Java 배열 공변성의
`ArrayStoreException`과 같은 문제다.

### Q5. trait 제약 `[T Shape]`가 있는 템플릿에서 Rust와 달리 무엇이 보장되지 않는가?

A: 본문이 제약만으로 타입 검사된다는 보장이 없다. 4.9절에서 `info[T Shape]`의 본문은 `Shape`에 없는 `radius()`를
불렀는데, `Circle`로 인스턴스화하자 통과했다. 제약은 인스턴스화할 때 인자 타입이 trait를 구현하는지만
본다(`src/cte.zig:1759`). 따라서 제약 있는 템플릿의 저자는 "모든 `Shape`에 대해 본문이 맞다"는 보장을 얻지 못한다.
parametricity에서 나오는 추론(free theorem)도 성립하지 않는다. 이것은 C++20 concepts의 모델이다.

### Q6. `&T`로 `int` 필드를 쓸 수 있게 한 결정이 건전성을 깨지 않는 이유와, 그래도 잃는 것은?

A: borrow checking이 막으려는 메모리 오류는 버퍼 재할당이나 관리되는 값의 교체로 다른 borrow가 해제된 메모리를 가리키는
것이다. `int` 필드에 쓰는 것은 어떤 버퍼도 옮기지 않으므로 다른 `&T`를 무효화하지 않는다.

잃는 것은 둘이다. (1) `&T`의 no-alias 가정에 기댄 최적화를 할 수 없다. (2) "shared borrow를 통해서는 값이 바뀌지
않는다"는 추론을 할 수 없다. Rust의 `&T`는 불변이고, 내부 가변성은 `Cell`로만 명시한다. 같은 스레드 안의 fiber들이
`&int`를 나눠 쓰는 패턴이 이 규칙 위에 있다.

### Q7. fiber 안의 `time.sleep`이 0.5.10 전에는 왜 스레드를 막았고, 바꾼 뒤 호스트 임베딩 계약은 어떻게 달라졌나?

A: 전에는 `time.sleep`이 스레드 수준의 sleep이라 fiber 스케줄러가 끼어들 자리가 없었다. 0.5.10은 fiber 안의 sleep을
`time.after(d).await()`로 바꾸고, timer를 스레드가 스스로 완료하는 future로 두었다(`src/fiber_wait.zig`).

호스트가 지킬 계약은 무엇을 기다리느냐에 따라 다르다. 기다릴 것이 timer뿐이면 VM 안에서 다음 timer까지 잔다. 자는 동안
`cl_vm_interrupt`를 100 ms마다 본다(`src/fiber_wait.zig:80` `max_timer_sleep_ns`). 호스트 future와 timer를 함께 기다리면
`CL_AWAIT`로 나온다. 이때 호스트는 `cl_vm_next_timer(vm)`의 시각까지 `cl_vm_resume`해야 한다(`docs/releases/0.5.10.md`
"호환성").

0.5.11은 소켓 대기를 같은 종류의 future로 넣고, 호스트가 자는 대신 부를 `cl_vm_wait`를 더했다(`src/include/cyber.h:558`
아래). push 방식 스케줄러로 옮겨 가는 과정이고, 07장과 08장이 다룬다.

### Q8. `cyber doc --for-agents`가 내는 안내와 컴파일러가 어긋났던 곳은 어디였고, 그것이 이 프로젝트에서 왜 특히 비싼가?

A: 0.5.10(c2e4dbd0)의 `docs/agent-guide.md`는 "Integer overflow wraps around."와 "A closure can only capture variables
of type `^T` or `&T`."를 적고 있었다. 둘 다 0.5.0에서 바뀐 동작이다(4.10, 4.11절 실험). 이 파일은 `build.zig:733`에서
바이너리에 들어가 모델이 스크립트를 쓰는 기준이 된다. 모델은 "감긴다"를 믿고 해시를 `int`로 계산해 panic을 맞거나, 쓸 수
있는 값 캡처를 피해 `^T`를 남발한다. 안내 자체가 "If the guide and the compiler disagree, the compiler is right."라고
적지만, 원칙 6("모델이 쓰는 스크립트도 기준")에 비추면 안내의 오류는 컴파일러 오류만큼 비싸다.

이 자료의 0.5.10 판이 이것을 보고했고 0.5.11이 고쳤다. adade453의 안내는 "Signed integer overflow (`int`, `i32`, `i16`,
`i8`) panics with 'Integer overflow.' ..."(85행)와 "A closure copies the locals it uses when it is created
..."(215행)다(코드 판독). 일반화하면, 깨지는 변경이 매 릴리스에 있는 언어에서 내장 안내는 릴리스 점검 목록의 항목이어야
한다(`CLAUDE.md` 작업 규칙의 "사용자 영향 변경은 tars-agent 프롬프트 · 스펙 문서에도 반영").

### Q9. `spawn f(x)`와 `s.spawn(f, {x})`는 스레드의 수명에서 무엇이 다르고, `s.start`와는 무엇이 다른가?

A: `spawn f(x)`의 스레드는 `Future`가 유일한 손잡이다. 스크립트가 그 스레드를 멈출 수 없고, future를 버리면 누구도 그
끝을 기다리지 않는다. `s.spawn`의 스레드는 `scope` 블록에 묶인다. 블록은 떠나는 모든 길(본문 끝, `return` · `break`,
실패한 `!`, 시한)에서 스레드의 합류를 기다린다. 블록이 오류나 시한으로 떠날 때는 스레드가 기다리는 자리에서
취소된다(4.14절 실험: 5초 자는 스레드가 형제의 오류로 바로 끝났다).

`s.start`의 fiber와 다른 점은 셋이다.

1. 호출 때 바로 시작해 본문과 병렬로 돈다.
2. 힙이 따로라 블록 이름에서도 borrow 인자를 받지 못하고 값만 보낸다.
3. 기다리지 않고 계산만 하는 스레드는 취소되지 않고 끝까지 돈다.

structured concurrency의 "자식은 부모 블록보다 오래 살지 않는다"는 규칙이 fiber에서는 borrow를 허용하는 근거였다.
스레드에서는 이 규칙이 lifetime만 보장하고, 메모리 공유는 여전히 값 전송으로 막는다.

## 10. 참고

저장소 문서:
- `docs/docs.md`: "Moving.", "Borrows.", "Exclusive borrows.", "`scope` parameter.", "Changing a borrowed place through
  another name.", "Cycle detection.", "Optional chaining.", "`if` unwrap.", "Newtypes.", "Traits.", "Default methods.",
  "Infer parameter.", "Closures.", "`error` set type.", "Results.", "Variance of error sets.", "Integer overflow.",
  "`for` each.", "Concurrency.", "Threads in a scope.", "Spans."
- `docs/agent-guide.md`
- `docs/releases/0.4.4.md`, `0.4.9.md`, `0.4.21.md`, `0.5.0.md` ~ `0.5.13.md`
- `docs/decisions/project_direction.md`, `project_last_use.md`, `project_borrow_model.md`,
  `project_alias_exclusivity.md`, `project_closure_copy_capture.md`, `project_int_overflow.md`, `project_error_sets.md`,
  `project_branded_types.md`, `project_chain_continuation.md`, `project_startup_compile_cost.md`, `project_schedule.md`,
  `project_const_span.md`, `project_eval_order.md`, `project_mid_ir.md`, `project_scope_spawn.md`
- [10-findings-register.md](10-findings-register.md): F-32, F-43, F-70 ~ F-74, O-1 ~ O-3, O-16, O-22, S-5, N-1, N-3,
  N-38, N-56, N-57, N-61, N-79, N-101, N-102, N-110, N-120, N-123, N-132

외부(이 장에서 이름만 든 것이다. 정의와 상세 서지는 각 장에 있다):
- P. J. Landin, "The Next 700 Programming Languages", CACM 9(3), 1966, pp. 157-166.
- Rust RFC 2094 (non-lexical lifetimes, 2017), RFC 560 (integer overflow, 2014), RFC 320 (non-zeroing dynamic drop,
  2014): https://rust-lang.github.io/rfcs/
- Swift SE-0176 (Enforce Exclusive Access to Memory, Swift 4.0), SE-0304 (Structured concurrency, Swift 5.5), SE-0413
  (Typed throws, Swift 6.0).
- B. C. Pierce, D. N. Turner, "Local Type Inference", TOPLAS 22(1), 2000, pp. 1-44.
- P. Wadler, S. Blott, "How to make ad-hoc polymorphism less ad hoc", POPL 1989, pp. 60-76.
- A. L. de Moura, R. Ierusalimschy, "Revisiting Coroutines", TOPLAS 31(2), 2009.
- B. Nystrom, "What Color is Your Function?", 2015-02-01(블로그).
- M. Sústrik, "Structured Concurrency", 2016(블로그. 지금의 사본 https://250bpm.com/p/structured-concurrency 은 이전한
  날짜 2024-06-29를 보이고, 원 게시 연도 2016은 그 페이지에서 직접 확인하지 못했다); N. J. Smith, "Notes on structured
  concurrency, or: Go statement considered harmful", 2018-04-25(블로그).
- L. Osvald, G. Essertel, X. Wu, L. I. González Alayón, T. Rompf, "Gentrification Gone too Far? Affordable 2nd-Class
  Values for Fun and (Co-)Effect", OOPSLA 2016, pp. 234-251.
- D. Racordon, D. Shabalin, D. Zheng, D. Abrahams, B. Saeta, "Implementation Strategies for Mutable Value Semantics",
  Journal of Object Technology 21(2), 2022.
- D. F. Bacon, V. T. Rajan, "Concurrent Cycle Collection in Reference Counted Systems", ECOOP 2001.
- Java Language Specification, 8.4.6 "Method Throws"(`throws` 절의 type variable).
- "Changes from Haskell 1.2 to Haskell 1.3"("A newtype mechanism"): https://www.haskell.org/definition/from12to13.html ;
  The Haskell 1.4 Report, Preface "Highlights of Haskell 1.3". 1.3 보고서 원문과 발표 연도는 확인하지 못했다.
- Modula-3 reference, "Reference types" · "Object types"(`BRANDED`): https://modula3.github.io/cm3/reference/refs.html
- Zig 언어 문서 "Error Set Type"; C++20 concepts(P0734).
