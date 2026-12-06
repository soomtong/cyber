---
aliases: [Cyber 언어 투어, language-tour, 0.5.10 투어]
tags:
  - study
  - cyber
  - language-design
  - type-system
  - ownership
  - concurrency
---

# 00. Cyber 0.5.10 언어 투어: 설계자를 위한 지도

> 기준: 커밋 `c2e4dbd0`(Release 0.5.10). 줄 번호는 모두 이 커밋 기준이다.
> 근거 문서: `docs/docs.md`(언어 매뉴얼), `docs/agent-guide.md`(`cyber doc --for-agents`로 바이너리에 들어가는 안내), `docs/releases/0.5.0.md` ~ `0.5.10.md`, `docs/decisions/*.md`.
> 실행: `c2e4dbd0`에서 ReleaseSafe로 빌드한 macOS aarch64 바이너리와 Linux aarch64(musl 정적) 바이너리(`--version`은 둘 다 `Cyber 0.5.10-DEV build-0-local`). 이 장의 코드 블록 가운데 "실행 확인"이라 적은 것은 두 바이너리로 돌린 출력을 그대로 실었다. 경로 접두만 지웠다. "코드 판독"은 실행하지 않고 소스만 읽은 것이다.
> 다음 장: [01-pipeline-front-end.md](01-pipeline-front-end.md)

## 1. 한줄 요약

Cyber 0.5.10은 off-side rule 문법 위에 정적 타입, 값 의미론, affine move, lifetime 파라미터 없는 두 종류의 borrow(`&T`, `&&T`), ARC 공유 참조(`^T`), 정적 정보만 있는 typed error set, 할당 없는 newtype, 색 없는(colorless) fiber와 structured concurrency를 얹은 바이트코드 VM 스크립트 언어다. 검사는 거의 전부 sema의 한 번 전진 통과에서 끝나고, 정적으로 닫지 못한 자리(전역 · `^T` 뒤의 별칭, 참조 순환)는 런타임 검사로 메운다.

## 2. 이 장이 다루는 설계 문제

투어가 답하려는 질문은 둘이다.

첫째, 정적 타입 스크립트 언어는 어디까지 "적지 않아도 되게" 할 수 있는가. Python · Perl · Shell 대용의 스크립트와 LLM이 쓰는 스크립트(tars-agent의 CodeAct 실행 언어, `docs/decisions/project_direction.md` "용도")가 같은 언어를 쓴다. 표기가 늘면 토큰과 실수 지점이 늘고, 표기가 줄면 검사가 약해진다. Cyber가 표기를 줄이는 도구는 넷이다: 지역 타입 추론과 infer 파라미터 `%T`, `NoCopy` 값의 암시적 move, 이름이 마지막으로 나오는 문장에서 끝나는 borrow, 함수 시그니처에 나타나지 않는 `await`.

둘째, 한 언어 안에 값 타입(struct, `[]T`), 유일 소유(`NoCopy`), 공유 소유(`^T`), borrow(`&T`, `&&T`)가 함께 있을 때 사용자가 기본으로 만나는 것은 무엇이어야 하는가. 다른 언어의 답은 이렇게 갈린다.

| 언어 | 기본으로 만나는 것 | ownership · lifetime을 다루는 장치 |
|---|---|---|
| Rust | 유일 소유 + borrow | lifetime 파라미터, MIR 위의 NLL borrow checker, `Rc`/`Arc` 선택 |
| Swift | 값 타입과 참조 타입(class)의 이원 구조 | ARC, law of exclusivity(정적 + 동적), 최근의 `~Copyable`/`borrowing`/`consuming` |
| Nim 2 | 값 의미론 + ARC/ORC | 컴파일러가 마지막 읽기를 move로 바꾸는 최적화, `sink`/`lent` |
| Go | 값 struct + 포인터 + tracing GC | 없음(escape analysis가 힙 배치를 정한다) |
| Python | 모든 것이 참조 | GC + 참조 계수 |
| Cyber | 값(struct 복사, `[]T`의 버퍼 공유) | `NoCopy` 암시적 move, `&T`/`&&T` 계수 검사, `^T` ARC, `scope` 수식어 |

프로젝트는 스스로를 "자연어 → 의사 코드 → 타입 있는 자동 메모리 언어 → 저수준 시스템 언어"의 세 번째 단계 언어로 규정하고, `move` · `&&` · `NoCopy`를 성능을 다듬을 때 꺼내는 네 번째 단계 도구로 둔다(`docs/decisions/project_direction.md` "정체성"). `docs/agent-guide.md` "Principles"의 두 번째 줄 "Use heap references `^T`, borrows `&T`, `move`, traits, templates, generators, fibers and `spawn` only when you must."가 이 위치를 사용자 쪽에서 적은 것이다.

이 장은 그 결정이 표면 문법에서 어떻게 보이는지를 기능별로 훑고, 각 기능을 다른 언어의 메커니즘과 비교한 뒤 내부는 01 ~ 08장으로 넘긴다.

## 3. 이론적 배경과 계보

투어는 이론 장이 아니다. 아래 표는 뒤 장의 계보를 한 줄씩 예고하는 색인이고, 각 용어의 정의와 계보는 "장" 칸의 장에서 처음 밝힌다([00-glossary.md](00-glossary.md)와 같은 정의를 쓴다). 이 장 본문은 용어를 원어로만 쓴다.

| 기능 | 계보(한 줄) | Cyber가 고른 것 | 장 |
|---|---|---|---|
| 들여쓰기 블록 | off-side rule, Landin 1966 "The Next 700 Programming Languages"(ISWIM) | `:` 뒤에서만 블록이 열린다. 줄 잇기는 여는 괄호 · 쉼표 · 연산자 뒤, 그리고 더 깊게 들여 쓴 `.name` 줄(0.5.10) | 01 |
| 값 의미론 | C++/Swift 전통, mutable value semantics(Racordon 외 2022) | struct는 필드별 복사, `[]T`는 버퍼 공유 + 길이 분리(Go slice와 같은 모양) | 06 |
| affine move | linear logic(Girard 1987)에서 affine type, Rust의 move | `NoCopy` 값은 복사가 일어날 자리에서 암시적으로 move. 런타임 drop flag 없음 | 06 |
| borrow | Cyclone의 region에서 Rust borrow checker로 | lifetime 파라미터 없음. 지역 단위 공유 · 배타 계수와 블록 깊이, `scope` 수식어 | 06 |
| borrow의 끝 | Rust NLL(RFC 2094, 2017): MIR CFG 위의 liveness | 블록 안에서 그 이름이 텍스트로 나오는 마지막 문장 | 03, 06 |
| 공유 참조 | 참조 계수(Collins 1960), ARC | `^T`는 ARC, 순환은 프로그램 끝에서 탐지해 panic. weak 참조 없음 | 06 |
| 별칭 배타성 | Swift SE-0176(law of exclusivity, Swift 4.0): 지역 · `inout` · struct property는 정적, class property · global은 동적 검사 | 전역 · `^T` 뒤의 자리만 런타임 표로 검사(0.5.8) | 06 |
| sum type | Hoare 1972, Hope, ML | `enum`에 payload가 있으면 choice. `?T`, `!T`도 choice | 02 |
| typed error set | Zig error set, CLU signals와 Java checked exception의 다른 갈래 | 이름의 평평한 집합. payload 없음. `!T`와 같은 레이아웃 | 02 |
| newtype | Haskell `newtype`(Haskell 1.3에서 도입. 1.4 Report 서문의 'Highlights of Haskell 1.3'과 from12to13 문서로 확인, 1.3의 발표 연도는 원문에서 확인하지 못함), Modula-3 `BRANDED`(`REF` · `OBJECT` 앞의 표지) | 필드 하나짜리 tuple struct. 값 타입이라 할당 없음 | 02 |
| trait | type class(Wadler & Blott 1989), Rust trait | 수신자는 항상 shared borrow(`&T`). 동적 dispatch는 `^Dyn[T]`/`&Dyn[T]` | 02 |
| 제네릭 | C++ template의 monomorphization | 인스턴스화마다 본문을 다시 검사하고 memoize. trait 제약은 사용 쪽에서만 검사 | 02, 03 |
| 지역 타입 추론 | local type inference(Pierce & Turner, TOPLAS 2000; POPL 1998 발표본의 확장) | `%T`는 인자를 왼쪽에서 오른쪽으로 맞추며 묶는다. 전역 unification 없음 | 02, 03 |
| 정수 넘침 | Rust RFC 560(2014: debug assertion이 켜지면 panic, 꺼지면 two's complement wrap), Zig, Swift의 trap | 부호 있는 정수는 빌드 모드와 무관하게 panic | 05 |
| closure | Landin 1964 | 기본은 생성 시점 값 복사(C++ `[=]`, Rust `move`, Swift 캡처 목록과 같은 쪽) | 06 |
| generator | CLU iterator(1977), Python PEP 255 | stackless, 프레임 하나를 힙에 | 07 |
| fiber | coroutine(Conway 1963), stackful/stackless 분류(de Moura & Ierusalimschy 2009) | stackful, 512바이트에서 자라는 스택 | 07 |
| `await` | async/await와 function coloring(Nystrom 2015 "What Color is Your Function?") | 색 없음: 시그니처에 async가 없다. Lua · Go · Java Loom 쪽 | 07 |
| structured concurrency | Sústrik 2016(libdill), Smith 2018(Trio nursery), Swift SE-0304(task group, Swift 5.5) | `scope |s|:` 블록. 취소는 예외가 아니라 강제 unwind | 07 |

이 장에 씌우지 말 것: "Rust를 닮은 스크립트 언어"라는 요약. Cyber에는 lifetime 파라미터가 없고, trait bound로 본문을 검사하는 제네릭도 없다(4.9절의 실험). borrow checking의 단위도 region이 아니라 지역 변수와 문장이다. Cyber의 borrow checker는 독립 pass가 아니라 sema 안의 검사다.

## 4. Cyber의 메커니즘: 기능별 투어

절의 순서는 2절의 두 질문을 따른다. 4.3 ~ 4.4절은 둘째 질문(값 · 유일 소유 · 공유 소유 · borrow 가운데 무엇이 기본인가)에 대한 답이고, 4.5 ~ 4.11절은 0.5.x가 "검사는 컴파일 타임에, 런타임 표현은 그대로"(`project_direction.md` "0.5부터의 설계 원칙" 2)라는 한 방향으로 넓힌 타입 시스템, 4.12 ~ 4.14절은 colorless `await`로 이어지는 제어 추상화다. 각 절은 같은 틀로 읽는다: 주류 언어가 고른 메커니즘, Cyber가 고른 더 작은 메커니즘(대개 sema 한 번의 전진 통과에서 끝나는 근사), 그 근사가 버린 대안과 새는 자리. 새는 자리는 8절에 모았다.

### 4.1 실행 모델

`cyber file.cy`는 파일 하나를 컴파일한 뒤 바이트코드 VM에서 돌린다. 백엔드는 VM 하나다(C 백엔드 · JIT · wasm freestanding은 지웠다, `project_direction.md` "백엔드"). 타입 오류는 첫 문장이 실행되기 전에 `CompileError`로 나온다. 최상위 문장이 곧 프로그램이고, `fn main()`을 선언하면 그것이 진입점이다(둘을 섞으면 오류).

```text
cyber file.cy            컴파일 + 실행
cyber compile file.cy    바이트코드 덤프
cyber fmt [--check] ...  포매터(src/format.zig)
cyber doc [topic]        매뉴얼 절 출력. --for-agents는 agent-guide.md, --api <module>은 모듈 시그니처
cyber version            버전(--version도 같다)
```

0.5.10에서 시작 비용 모델이 바뀌었다. core와 표준 모듈의 함수 본문은 프로그램이 닿을 때만(호출, 함수 값, trait 구현, 소멸자) 검사 · 생성한다(`src/compiler.zig:1406` `semaReachedFuncs`, `src/chunk.zig:58` `lazy_bodies`). `use os` + `print(1)`이 컴파일하던 함수가 696개에서 168개로 줄었고, M1 Max에서 17.8 ms가 9.8 ms가 됐다(`docs/releases/0.5.10.md` "성능"). 사용자 스크립트와 사용자 모듈은 여전히 전부 검사한다. 이것은 Zig의 lazy 선언 분석이나 rustc의 query 기반 demand-driven 컴파일과 같은 방향이지만, 범위는 "표준 라이브러리 함수 본문"으로 좁다. 대가는 닿지 않은 표준 함수 본문의 컴파일 오류가 보고되지 않는다는 것이고, 테스트 "Every body of the standard modules compiles."가 그 구멍을 따로 막는다. 자세한 것은 03장.

### 4.2 문법 표면

- 블록은 `:` 뒤의 줄바꿈과 들여쓰기다. 한 문장이면 같은 줄에 쓴다(`if ok: print(1)`). 빈 블록은 `pass`.
- 주석은 `--`, 문서 주석은 `--|`. `;`는 문법이 아니다.
- 선언은 `x := e`, 재대입은 `x = e`, 타입을 쓰면 `var x T = e`. 전역은 `global g T = e`, 컴파일 타임 상수는 `const`.
- 타입 수식어는 모두 전치다: `?T`(Option), `!T`(열린 Result), `E!T`(닫힌 Result), `^T`(공유 참조), `&T`, `&&T`(borrow), `[]T`(slice), `[N]T`(vector), `[&]T`(span).
- 다중 대입(0.5.0): `a, b = b, a + b`. 오른쪽을 모두 평가한 뒤 왼쪽에 쓴다.
- 점 리터럴: 목표 타입이 알려지면 `.point`, `.line(20)`, `.NotFound`처럼 타입 이름을 뺀다.
- 체인 잇기(0.5.10): 문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!` · `?.name`으로 시작하면 앞 줄의 식을 잇는다(`src/parser.zig:4176` `chainContinuation`, `:4202` `chainTokenAt`, `docs/decisions/project_chain_continuation.md`).

Python과 표면이 비슷하지만 의미 규칙은 다르다. truthiness가 없고(`if xs:`는 오류), `and`/`or`/`not`이 논리, `&&`/`||`/`~`가 비트 연산이다. `||`는 error set의 합에도 쓰인다(4.6절). 문법 세부와 토크나이저의 indent 처리는 01장.

### 4.3 값 의미론과 affine move

struct 대입은 필드별 복사다. `[]T`의 복사는 원소 버퍼를 공유하고 길이를 따로 갖는다. `Array[T]`, `Map` 같은 `NoCopy` 타입은 복사가 일어날 자리(인자, 초기화, 대입, 리터럴의 필드 · 원소)에서 `move` 없이 move된다. 복사 가능한 값도 `move`를 붙이면 move되고, 그러면 원본이 끝난다. Rust에서 `Copy` 타입은 move가 없는 것과 다르다(`docs/docs.md` "Moving.").

실행 확인(macOS · Linux 같은 출력):

```cy
type P:
    name str
    age int

a := P{name='kim', age=3}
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

move한 뒤 쓰면(실행 확인):

```text
CompileError: `arr` was moved at 4:13. Borrow it with `&arr` or clone it to use it here.

01_values_err.cy:5:7:
print(arr.len())
      ^~~
```

메커니즘 비교. Rust는 조건부 move 뒤의 소멸 여부를 drop flag로 런타임에 기록한다. RFC 320(non-zeroing dynamic drop, 2014)이 값 안에 숨겨 두던 flag와 drop 뒤의 zeroing을 없애고, 정적으로 정해지지 않는 경로에만 함수 프레임의 stack-local boolean flag를 두게 했다. Cyber는 drop flag를 두지 않는다. 대신 move를 "선언한 블록 또는 그 블록 안의 갈래"로 제한하고, move하지 않은 갈래(암시적 `else` 포함)의 끝에서 소멸자를 부른다. 그래서 `@deinit`이 블록 끝보다 일찍 돌 수 있다. 반복 본문이 바깥 변수를 move하려면 `break`/`return`으로 나가거나 다음 반복 전에 다시 대입해야 한다(`docs/docs.md` "Moving.", `docs/decisions/project_last_use.md`). 이 규칙 덕에 "블록 끝의 상태가 런타임 flag 없이 정해진다". 대가는 표현력이다: 갈래 바깥의 다른 블록에서 다시 대입하는 코드는 'Cannot assign to `acc` here: it was moved at 5:6 and it is declared in an outer block. ...'로 거부된다. 부분 move(`move f.b`)는 허용하지만 그 값을 통째로 쓰는 것은 다시 채울 때까지 금지다. 06장이 이 분석을 IR 수준에서 따라간다.

### 4.4 `&T`, `&&T`, `^T`

세 가지 간접 참조가 있다.

- `&T`: shared borrow. 여럿이 함께 살 수 있다. Rust의 `&T`와 달리 관리되지 않는 필드(`int`, `float`, `bool`, 그것만 가진 struct)는 `&T`로도 쓴다. 관리되는 값(`str`, `[]T`, `Map`, 그것을 가진 struct)을 바꾸거나 교체하려면 `&&T`가 필요하다(`docs/docs.md` "`self` borrow.", "Exclusive borrows."). 즉 `&T`는 "읽기 전용"이 아니라 "버퍼를 무효화하지 않는 접근"이다. 무효화할 수 없는 쓰기는 별칭이 있어도 메모리 안전을 깨지 않는다는 판단이고, C의 비-`restrict` 포인터처럼 `&T`끼리는 no-alias 가정을 할 수 없다.
- `&&T`: exclusive borrow. 살아 있는 동안 같은 owner의 다른 borrow가 없다. 크기를 바꾸는 연산(`append`, `clear`, 관리되는 값의 대입)이 요구한다.
- `^T`: 힙 객체의 ARC 참조. 여러 owner가 있고, 배타 규칙이 `^T` 뒤에서는 정적으로 걸리지 않는다.

lifetime 관계는 lifetime 파라미터 대신 `scope` 수식어 하나로 적는다. 함수는 `scope` 매개변수에서 온 borrow만 돌려줄 수 있고(`fn (scope &Acc) first() -> scope &str`), lambda와 함수 타입은 borrow를 돌려줄 수 없다(0.5.6, 건전성 수정). borrow는 `[]T`, `Map` 같은 버퍼형 컨테이너의 원소가 될 수 없다. Rust의 lifetime이 "여러 입력 중 어느 것에 묶이는가"를 이름으로 구별하는 것과 달리, Cyber는 "묶인다/아니다"만 적는다. 이것은 second-class reference(Osvald 외, OOPSLA 2016: 2nd-class 값은 저장하거나 반환할 수 없어 만들어진 호출의 범위를 벗어나지 못한다)의 방향에 가깝지만 그대로는 아니다. Cyber의 borrow는 `scope` 매개변수에 묶이면 반환되고 borrow container(`?&T`, `OpaqueFunc[F]`, `docs/docs.md` "Borrows.")에 담기므로 엄밀한 2nd-class가 아니고, 반환 경로를 `scope` 한 비트로만 연 중간 지점이다. 이 한 비트가 Rust의 이름 붙은 lifetime 대신 잃는 것은 입력 둘 가운데 하나에만 묶인 반환을 구별하는 능력이다(06장).

실행 확인(macOS · Linux 같은 출력):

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

a := Acc{hits=0, log={}}
a.bump()
a.note('x')
r := &a                     -- 공유 빌림 둘이 함께 산다
q := &a
r.bump()
print('%{q.hits} %{a.first().*}')
a.note('y')                 -- 앞의 두 빌림은 이미 끝났다
print(a.log)

h := ^Acc{hits=0, log={}}   -- 힙, ARC
h2 := h
h2.hits = 7
print(h.hits)
```

```text
2 x
{'x', 'y'}
7
```

`&Acc` 수신자에서 `self.log.append(s)`를 쓰면 'Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.'다(실행 확인).

borrow가 끝나는 지점이 이 언어의 특징이다. 지역에 담긴 borrow는 "그 블록에서 이름이 텍스트로 나오는 마지막 문장"까지 산다. 구현은 `src/sema_stmt.zig:167` `lastNamingStmt`이고, 문장의 소스 텍스트(다음 문장 시작까지, 주석 포함)에서 이름을 단어로 찾는다(`countNames`, 앞이 `.` 하나면 멤버라 세지 않는다). 매뉴얼도 "also in a nested block, a lambda, a string or a comment"라고 적는다. 그래서 주석이 borrow를 늘린다. 실행 확인(macOS · Linux 같은 출력):

```cy
xs := []int{1, 2, 3}
e := &xs[0]
print(e.*)
xs.append(4)    -- e is dead here
print(xs.len())
```

```text
CompileError: Expected exclusive access. There is another active borrow to `xs`.

03_lastuse_text.cy:4:1:
xs.append(4)    -- e is dead here
^~
```

주석을 `-- the borrow is dead here`로 바꾸면 `1`, `4`를 내고 끝난다. Rust NLL은 MIR CFG 위의 liveness로 region을 줄이므로 주석이나 문자열은 영향이 없다. Cyber의 근사는 CFG도 dataflow도 없이 sema 한 번의 전진 통과에서 끝나는 대신, 항상 보수적인(더 오래 사는) 쪽으로 틀린다. 건전성은 해치지 않지만 거부되는 프로그램의 경계가 의미가 아니라 철자에 달려 있다. 06장과 8절의 연구 과제로 다룬다.

정적으로 닫지 못하는 자리는 런타임으로 넘긴다. 전역이나 `^T` 뒤의 자리는 다른 이름으로도 닿으므로, 호출이나 `for`가 그 자리를 borrow하는 동안 다른 이름으로 바꾸면 panic이다(0.5.8, `src/builtins/core.zig:1407`, `docs/decisions/project_alias_exclusivity.md`). Swift의 동적 exclusivity enforcement와 같은 계열이다. SE-0176도 지역 변수 · `inout` 매개변수 · struct property는 정적으로, class property와 global은 동적으로 검사한다고 나눈다. Cyber의 정적 쪽은 borrow 계수 검사이고 동적 쪽이 이 표이며, 지역만 거치는 코드는 런타임 검사를 하지 않는다. 실행 확인(macOS · Linux 같은 출력):

```cy
type H:
    xs []str

global g ^H = ^H{xs={'a', 'b'}}

fn reset():
    g.xs = {}

h := g
for h.xs |x|:
    reset()
    print(x)
```

```text
panic: Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.

15_exclusivity.cy:7:5 reset:
    g.xs = {}
    ^
15_exclusivity.cy:11:5 main:
    reset()
    ^
```

`^T` 순환은 수거하지 않는다. 프로그램 끝(main 지역과 전역을 정리한 뒤)에 힙에 남은 객체를 세어 panic한다(0.5.9, F-43, `src/thread.zig:1671`). 실행 중 비용은 없고, 어디서 순환이 생겼는지는 말하지 않는다. weak 참조는 두지 않는다는 결정이다(`docs/docs.md` "Back references."). 실행 확인(macOS · Linux 같은 출력):

```cy
type Node:
    next ?^Node

a := ^Node{next=none}
b := ^Node{next=a}
a.next = b
print('end of main')
```

```text
end of main
panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. A cycle of `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.
```

Python의 cycle collector, Bacon & Rajan(ECOOP 2001)의 trial deletion 기반 cycle collection, Swift의 `weak`/`unowned`와 비교하면 Cyber는 "순환은 버그"라는 입장에서 탐지만 한다. 06장.

### 4.5 struct, choice, Option, Result

`type X:` 아래에 필드를 적으면 struct, `type X(a, b float)`는 tuple struct, `type X enum:`에 payload 있는 `case`가 하나라도 있으면 choice(tagged union)다. `?T`는 `Option[T]`, `!T`는 `Result`이고 둘 다 choice다. 풀어 쓰는 도구는 다음과 같다.

| 식 | 의미 |
|---|---|
| `x.?` | 풀거나 panic |
| `x ?else d`, `x ?else return none` | 기본값, 또는 한 줄 탈출(0.5.0) |
| `if x |v|:` ... `else y |w|:` | unwrap 갈래. `else`에도 capture(0.5.8) |
| `x?.a?.b()` | optional chaining(0.5.3). 결과는 한 겹의 `?T` |
| `while it.next() |v|:` | `none`에서 끝나는 반복 |
| `switch s:` `case .rect |r|:` | choice 매칭과 payload capture |

실행 확인(macOS · Linux 같은 출력):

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

root := ^Node{name='a', next=^Node{name='b', next=none}}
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

`?.`의 규칙은 Swift · Kotlin · TypeScript의 optional chaining과 같은 단락(short-circuit) 의미다: 왼쪽이 `none`이면 체인의 나머지 인자를 평가하지 않고, 이미 `?T`인 멤버는 다시 감싸지 않는다(Swift의 flattening과 같다). 다른 점은 ownership과 얽힌 부분이다. 체인의 나머지는 조건부로 평가되므로 바깥 변수를 move할 수 없고, `?.`는 place가 아니라서 `b?.v = 2`는 parse 오류다(`docs/docs.md` "Optional chaining."). Option과 Result가 choice라는 사실은 4.8절의 trait, 02장의 타입 표현과 이어진다.

### 4.6 typed error set과 `%E!%T`

예외가 없다. 실패는 `!T` 값이고 `panic`은 잡을 수 없다. 전파는 후위 `!`(Rust `?`, Zig `try`에 해당), 처리는 `!else`, 여러 문장을 묶는 것은 `try:` ... `else |err|:` 블록이다(0.4.4, F-32). `try` 블록은 런타임 catch가 아니라 각 `!`를 분기로 낮춘 것이다.

0.5.5에서 error set이 들어왔다. `type FsError error:`로 이름 집합을 선언하고 `FsError!str`로 결과에 붙인다. 합은 `||`. 집합은 정적 정보뿐이라 `E!T`는 `!T`와 레이아웃이 같다(`docs/releases/0.5.5.md`, `docs/decisions/project_error_sets.md`). 컴파일러가 잡는 것은 넷이다: 집합에 없는 이름의 반환 · 비교, 집합을 넘는 `!` 전파, `switch`의 빠진 이름, 닫힌 자리에서의 점 리터럴 오타. 0.5.7에서 함수 타입 · trait 메서드의 반환 집합이 covariant가 됐고, 0.5.10에서 고차 함수가 `%E!%T`로 인자 함수의 집합을 그대로 돌려준다.

실행 확인(macOS · Linux 같은 출력):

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

거부되는 경우(모두 실행 확인, macOS · Linux 같은 문구):

| 코드 | 오류 |
|---|---|
| `err == error.NotFoud` (err는 `FsError`) | '`error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you mean `error.NotFound`? Its names are `Denied` and `NotFound`.' |
| `switch e:`에 `.NotFound`만 | 'The `switch` on the error set `FsError` does not handle `error.Denied`. Add a `case` for each, or an `else`.' |
| `FsError!str` 함수에서 열린 `!str`을 `!`로 전파 | '`!` would return any `error` from a function that returns `FsError!str`, and only the names of `FsError` can leave it. ...' |
| `attempt(read, |e| e == .Missing ...)` | '`.Missing` is not in the error set `FsError`. Its name is `NotFound`.' |

마지막 줄이 `%E`의 요점이다. `attempt`가 `!T`로 넓혔다면 `on_err`의 `e`는 열린 `error`이고 오타는 항상 거짓인 비교로 조용히 통과한다. 이름 검사는 `src/sema_err.zig:62`.

설계 비교. Zig의 error set도 이름의 평평한 집합이고 payload가 없지만, Zig는 함수 본문에서 집합을 추론한다(`!T` 반환 타입의 inferred error set). Cyber는 "선언된 반환 타입만 함수에 집합을 준다"(`docs/docs.md` "Results.")로 추론을 막았다. 시그니처가 API 계약이 되고, 집합 추론의 비용(재귀 함수, 상호 재귀의 고정점)을 피한다. Swift typed throws(SE-0413)는 오류 타입 하나를 적고 payload를 허용한다. Java checked exception은 `throws` 절로 집합을 적는다. `throws` 절에는 type variable도 올 수 있어(JLS 8.4.6) `<X extends Throwable> ... throws X` 꼴의 인터페이스를 직접 정의하면 예외 타입 하나는 고차 함수를 건너 보존된다. 그러나 `java.util.function`의 표준 함수형 인터페이스는 `throws`를 선언하지 않고, type variable 하나가 여러 예외의 합을 나르지도 못해서 `Stream` 계열 API에서는 checked exception을 unchecked로 감싸는 관용구가 굳었다. `%E!%T`는 그 자리, 곧 "고차 함수가 인자 함수의 집합을 보존한다"를 집합 단위로 좁게 연 것이다(`E`는 이름 하나가 아니라 집합 전체에 묶인다). effect system 계보(Lucassen & Gifford 1988, Koka의 row-polymorphic effect)로 보면 Cyber는 효과 변수 하나(`E`)를 파라미터로 받을 수 있지만, row 다형성(나머지 효과를 변수로 두기)은 없다. 매개변수의 집합은 invariant이고 컨테이너 안의 집합도 invariant다. 02장과 8절.

### 4.7 newtype: `type UserId(int)`, `with Ops`

필드 하나인 tuple은 고유한 타입이 되고 런타임 비용이 없다(0.5.4). 필드를 타입만으로 쓰면 이름이 `0`이다. 수 newtype은 `with Ops[...]`로 필드 타입의 연산자 가운데 고른 것만 받는다. 기본으로 받는 연산자는 없다. 길이는 더하지만 곱해서 길이가 되지 않고, id는 더하지 않는다는 판단을 선언에 남기는 것이다(`docs/decisions/project_branded_types.md`, `project_direction.md` "0.5부터의 설계 원칙" 1).

실행 확인(macOS · Linux 같은 출력):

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

`find(OrderId{42})`는 'Expected argument `UserId`, found `OrderId`, when calling `fn find(UserId) -> str`.', `Meters`끼리의 `*`는 'Can not find the symbol `*` for `Meters`.'다(실행 확인).

비교. Haskell `newtype`도 표현이 같고 검사에서만 구분되지만, `GeneralizedNewtypeDeriving`으로 type class 인스턴스를 통째로 가져올 수 있다. Cyber의 `with Ops`는 연산자 단위로 고른다는 점에서 F#의 units of measure보다 약하고(단위 대수가 없다: `Meters * Meters`가 `Meters²`가 되지 않는다) Rust newtype + 수동 `impl Add`보다 짧다. Modula-3 `BRANDED`는 참조 타입에만 붙는 표지이고, TypeScript의 branded type은 교차 타입으로 흉내 낸 관용구다. Cyber는 값 타입에 붙인다. private 필드(`type Email(-str)`)와 모듈의 검사 함수로 smart constructor 패턴을 만든다. 02장.

### 4.8 trait, `Dyn`, 기본 메서드

`type Shape trait:`가 메서드 묶음을 선언하고, 구현 타입은 `with Shape`로 밝힌다. 동적 dispatch 값은 `^Dyn[Shape]`(힙) 또는 `&Dyn[Shape]`(borrow)이다. trait 메서드의 수신자는 항상 shared borrow이고, `&&T` 메서드는 trait 메서드를 구현하지 못한다. `Dyn` 값을 통한 호출이 다른 borrow와 겹칠 수 있기 때문이다. 기본 메서드(default method)의 `self`는 `&Dyn[Shape]`이고, 그 안의 호출은 모두 동적 dispatch이며 구현 타입의 필드는 보지 못한다(`docs/docs.md` "Default methods.").

실행 확인(macOS · Linux 같은 출력):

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

shapes := []^Dyn[Shape]{^Circle{r=1}, ^Sq{w=2}}
shapes.sort_by_key(|s| s.area())
for shapes |s|:
    print(s.describe())

fn total[T Any](xs []T) -> float:        -- 제약 없는 템플릿: 인스턴스화에서 검사
    sum := 0.0
    for xs |x|:
        sum += x.area()
    return sum
print(total[Circle]({Circle{r=1}, Circle{r=2}}))
```

```text
circle 3.0
a square of 2.0
15.0
```

Rust의 default method 본문도 구현 타입의 필드를 보지 못한다. 본문은 `Self: Shape`라는 generic 문맥에서 한 번 검사되고, 구체 타입으로 부르면 monomorphize되어 `self.name()`이 정적 호출이 된다. Cyber의 기본 메서드도 구현 타입마다 본문을 컴파일하지만(`docs/docs.md`: "The body is compiled for each type that gets the default method.") `self`의 정적 타입이 `&Dyn[Shape]`라서, 구체 타입 값에서 불러도 안의 `self.name()`은 동적 dispatch다(`docs/docs.md` "Default methods."). 의미는 Java의 interface default method와 같고, 비용은 호출마다 vtable 경유다.

### 4.9 template과 infer 파라미터 `%T`

제네릭은 두 가지 꼴이다. `fn add[T Any](a T, b T)`는 명시적 인스턴스화(`add[int]`)가 필요하고, `fn add(a %T, b T)`는 인자에서 `T`를 묶는다. 둘 다 인스턴스화마다 본문을 새로 검사 · 생성하고 같은 인자의 인스턴스는 memoize한다(monomorphization). 인자는 왼쪽에서 오른쪽으로 맞추며, 앞 인자가 묶은 파라미터를 뒤 파라미터 타입이 쓴다. 함수 타입 안의 `%U`는 넘긴 함수의 반환 타입에서, inferred lambda(`|x| expr`)면 본문의 타입에서 묶는다(`docs/docs.md` "Infer parameter."). 프로그램 전체에 걸친 unification 변수 없이 호출 하나의 인접 정보만으로 type argument를 정한다는 점에서 Pierce & Turner의 local type inference 계보이고, HM식 전역 unification은 없다. 다만 Cyber의 규칙은 인자 순서에 의존하는 greedy 결속이다. 앞 인자가 묶은 것이 뒤 인자의 기대 타입이 된다는 점은 Scala 2가 parameter list 단위로 type parameter를 확정하는 방식(그래서 `foldLeft(z)(op)`가 curry되어 있다)과 닮았고, Cyber는 그 단위가 인자 하나다. 그래서 lambda가 묶어야 할 파라미터를 앞 인자가 정하지 않으면 'Can not infer the template parameter `T` from the lambda for `f`. ...'다.

trait 제약(`fn info[T Shape](x T)`)은 있지만 사용 쪽에서만 검사한다. 본문이 제약 밖 메서드를 불러도 인스턴스화한 타입에 그 메서드가 있으면 통과한다. 실행 확인(macOS · Linux 같은 출력):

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

print(info[Circle](Circle{r=1}))
```

```text
4.0
```

`info[int](1)`은 '`int` does not implement `Shape`, which the parameter requires.'(`src/cte.zig:1307`), 제약 없는 `total[int]`은 본문에서 'Can not find the symbol `area` in `int`.'와 함께 'While specializing `total[int]` here:'로 호출 자리를 짚는다(둘 다 실행 확인). C++20 concepts와 같은 모델이다: 제약은 호출 쪽 술어이고 템플릿 정의는 검사하지 않는다. Rust trait bound나 Haskell type class처럼 "본문이 bound만으로 타입 검사된다"(parametricity의 근거)는 성질이 없으므로, 제약은 문서와 오류 문구의 도구이지 추상화 경계가 아니다. 02장, 03장.

### 4.10 lambda: copy capture와 블록 결과 추론

0.5.0부터 lambda는 바깥 지역의 값을 생성 시점에 복사해 캡처한다. 공유하려면 지역을 `^T`로 선언하고, borrow를 캡처하면 `OpaqueFunc[F]`(pinned closure, borrow container)가 된다. 복사한 지역에 lambda 안에서 대입하면 컴파일 오류다(`src/sema_assign.zig:587`). 0.5.10부터 `fn(T) -> %U` 자리의 블록 lambda는 `return` 값으로 `U`를 정한다: 첫 값의 타입, `none`이 섞이면 `?U`, `return error.X`나 밖으로 나가는 `!`면 `!U`.

실행 확인(macOS · Linux 같은 출력):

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

`count := 0`을 캡처한 lambda에서 `count += 1`은 'Cannot assign to `count` in the lambda. The lambda keeps a copy of it from when it was created; declare it with `^T` to share it with the lambda.'다(실행 확인).

비교(`docs/decisions/project_closure_copy_capture.md` "비교"). Python과 Go 1.22 이전은 참조 캡처라 반복 안의 lambda가 마지막 값을 보는 late binding 문제가 있었고, Go 1.22는 `for` 변수를 반복마다 새로 만들어 고쳤다. Cyber는 값 복사라 문제가 처음부터 없다. C++ `[=]`(`mutable` 없이)처럼 복사에 대한 대입을 막아 "바깥이 바뀐다"는 오해를 컴파일 오류로 바꾼다. Rust는 사용 방식에서 `Fn`/`FnMut`/`FnOnce`를 추론하지만 Cyber는 캡처 방식을 지역의 선언 타입(`^T`, `&T`, 값)이 정한다. 클로저는 `Sendable`이 아니므로 `spawn`의 진입이 될 수 없다. 블록 lambda의 결과 추론은 "첫 `return`이 정한다"는 단순한 규칙이라 join(최소 상위 타입) 계산이 없고, 그래서 `return parse(s)`가 먼저 나오면 뒤의 다른 집합의 `!`가 맞지 않는다. 03장, 06장.

### 4.11 정수 넘침: panic과 `wrapping_` · `checked_`

0.5.0부터 부호 있는 정수(`int` = `i64`, `i32`, `i16`, `i8`)의 `+ - * **`, 단항 `-`, `/`가 넘치면 빌드 모드와 상관없이 'Integer overflow.' panic이다. 상수 식이면 컴파일 오류다. raw 정수(`byte` = `r8`, `r16`, `r32`, `r64`)는 폭에서 감긴다. `x % -1`은 언제나 0이다. 감김과 검사는 연산자(`+%`) 대신 메서드다(`docs/decisions/project_int_overflow.md` "결정"). VM은 `src/vm.c:1859`의 `INT_OVF_BINOP(__builtin_add_overflow)` 계열로 검사하고, 상수 평가는 `src/cte.zig:2326` 근처에서 같은 문구를 낸다.

실행 확인(macOS · Linux 같은 출력):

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

`const k = int.max + 1`은 'CompileError: Integer overflow.', `i8(100) + i8(28)`은 실행 중 같은 panic이다(실행 확인). Rust는 debug에서 panic, release에서 감김이고, Zig는 Debug · ReleaseSafe에서 panic, ReleaseFast에서 illegal behavior다. Cyber는 VM 하나라 모드가 없고 Swift의 trap과 같은 자리다. 비용은 연산마다 넘침 분기 하나다. 05장.

### 4.12 `for`와 실패할 수 있는 iterator

`for`는 `iterator()`와 `next(cursor)` 두 메서드를 가진 값을 돈다. `next`가 `!?T`를 돌려주면 오류가 반복을 끝내고 본문 뒤의 `else |err|:` 블록이 돈다. 그 블록은 필수다(0.4.21, `src/sema_stmt.zig:625`). Rust에서 `Iterator<Item = Result<T, E>>`를 돌면 각 원소의 `Result`를 본문이 처리해야 하고 오류 뒤에도 반복이 이어질 수 있다. Cyber는 "iterator의 실패는 반복의 끝"으로 정하고, 처리 자리를 문법으로 강제한다.

실행 확인(macOS · Linux 같은 출력):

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

for Lines{src={'a', 'b', '??', 'c'}} |line|:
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

`else` 블록을 빼면 'The iterator can fail: `next` returns `!?str`. Handle its error with an `else |err|:` block after the body of `for`.'다(실행 확인).

### 4.13 generator

`generator fn`은 호출하면 `Generator[Fn]`을 돌려주는 stackless coroutine이다(위 예제의 `fibs`). 프레임 하나를 힙에 두고 `next`가 `?T`로 다음 값을 준다. `take`, `collect`가 있다. stackless라서 `yield`는 generator 함수 자신의 본문에만 쓸 수 있고, 매개변수로 borrow를 받을 수 없으며(`&T`, `[&]T`, `?&T`) 지역의 borrow를 `yield` 너머로 들고 갈 수 없다: 'A `generator fn` can not take the borrow type `&int` as a parameter.', '`x` is borrowed across a `yield`.'(`docs/docs.md` "Generator rules."). Python generator나 Rust의 (불안정) coroutine과 같은 stackless 모델이고, Rust가 self-referential frame을 `Pin`으로 다루는 문제를 Cyber는 "`yield`를 넘는 borrow 금지"로 피한다. 07장.

### 4.14 fiber, `scope`, `Future`, `spawn`, `time.sleep`

동시성 단위는 셋이다(`docs/docs.md` "Overview.").

| | 실행 | 메모리 | 양보 | 결과 |
|---|---|---|---|---|
| thread(`spawn`) | 병렬, worker thread | 자기 힙. 값은 보낸다(`Sendable`) | 없음 | `Future[T]` |
| fiber | 그것을 resume하는 스레드에서 번갈아 | 스레드의 힙 | `suspend`, `await` | 없음. 공유 상태에 쓴다 |
| generator | `next` 호출 안 | 스레드의 힙 | `yield` | yield한 값 |

fiber는 stackful이다. 자기 스택(512바이트에서 시작해 자란다)을 갖고 어느 호출 깊이에서도 `suspend`한다. `Future.await()`는 루트 문맥과 spawn 스레드에서는 막고, fiber 안에서는 그 fiber만 멈춘다. 함수 시그니처에 async가 없으므로 같은 함수가 두 문맥에서 다르게 기다린다. 이것이 colorless의 뜻이다. `scope |s|:` 블록은 structured concurrency다: 블록을 나갈 때 모든 fiber가 끝나 있고, 하나가 실패하면 나머지는 취소되고 오류가 블록 밖으로 나간다. 블록 이름의 `s.start`만 borrow 인자를 받는다(fiber가 블록보다 오래 살지 않으므로). 0.5.10에서 fiber 안의 `time.sleep`이 그 fiber만 멈추게 됐고(전에는 스레드를 막아 fiber 다섯이 100 ms씩 자면 약 520 ms), `s.timeout(d)` · `s.cancel_after(d)`가 들어왔다. timer는 스레드가 스스로 완료하는 future다(`src/fiber_wait.zig:13`).

실행 확인(macOS · Linux 같은 출력):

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

`60`부터 `100`까지의 순서가 자는 시간 순서라는 것, 다섯 fiber의 합이 400 ms인데 블록이 200 ms 안에 끝났다는 것이 0.5.10의 fiber `sleep` 의미를 보여 준다. 시간 값 자체는 싣지 않고 경계만 출력했다.

비교. Go의 goroutine은 런타임이 M:N으로 선점 스케줄하고 Java Loom의 virtual thread도 런타임 스케줄이다. Cyber의 fiber는 스레드 하나 위의 협력 스케줄이고, 병렬성은 별도의 `spawn` 스레드(자기 힙, 값 전송)가 맡는다. Lua coroutine과 같은 stackful + 협력 모델에 Trio식 nursery를 얹은 셈이다. `scope` 블록의 fiber가 `^T` 없이 블록의 지역을 빌릴 수 있는 것(`&x`)은 fiber가 같은 스레드의 값을 보고 블록이 합류를 보장하기 때문이다. 블록 이름이 아닌 `Scope` 값의 `start`나 `fiber f(&a)`는 'Cannot borrow a stack value across fibers.'로 거부된다. 취소는 예외가 아니라 함수마다 생성한 cancel pad로 가는 강제 unwind다(`src/bc_gen.zig:726` `gen_cancel_pads`, 코드 판독). 07장.

### 4.15 표준 모듈

`core`는 항상 실린다. 나머지는 `use name`이다. `src/builtins/`(core, meta, cy, c)와 `src/std/`의 `.cy` 파일이 c2e4dbd0의 모듈이다.

| 모듈 | 내용 | 들어온 때 |
|---|---|---|
| `core` | `int`/`float`/`str`/`[]T`/`Map`/`Array`/`Set`(0.5.9)/`Heap`(0.5.8), `Option`, `Result`, `Future`, `Fiber`, `Scope`, `TimeoutError` | |
| `os` | 파일 · 디렉터리 · 환경 · 프로세스(`os.cmd`), `os.Error` 집합 | 파일 다루기 확장 0.5.9 |
| `cli` | 줄 읽기, REPL | |
| `io` | `Reader`/`Writer` | |
| `json`, `toon` | 파싱 · 직렬화, 값 트리 | |
| `regex` | backtracking 없는 엔진(선형 시간) | |
| `peg` | parsing expression grammar | |
| `time` | 시계, `Duration`, 날짜, IANA 시간대, `sleep`, `after`(0.5.10) | |
| `path` | 경로 문자열(파일 시스템을 건드리지 않음) | |
| `math`, `random` | 수학, 시드 고정 난수 · 보안 난수 | `random` 0.5.1 |
| `net`, `http` | TCP, HTTP 클라이언트 | 0.5.9 |
| `retry` | 재시도 · 반복 정책(Effect-ts `Schedule`을 본뜸) | 0.5.10 |
| `test` | `test.eq` 등 | |
| `meta`, `cy`, `c`, `libc` | 리플렉션, Cyber parser, C FFI | |

실행 확인. 아래 프로그램은 위 모듈을 모두 `use`한다. macOS와 Linux 출력은 첫 줄만 다르다(`SystemKind.macos` / `SystemKind.linux`).

```cy
use cli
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
use test
use time
use toon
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
```

```text
SystemKind.macos
a/b.cy
Value.object(Object{entries={Entry{key='a', value=Value.array({Value.int(1), Value.int(2)})}}})
host
100ms
200ms
400ms
800ms
1.6s
none
```

`retry`의 결과는 `op`의 오류 집합을 지킨다(`retry.run(p, |_| http.get(url))`은 `http.Error!http.Response`). 이것이 0.5.10에서 `%E!%T`와 블록 lambda 추론을 만든 동기였다(`docs/releases/0.5.10.md` 머리말). 임베딩 호스트는 모듈 allowlist로 일부를 막을 수 있다. 08장.

## 5. 소스 읽기 지도

이 장의 기능이 구현된 자리다. 자세한 해설은 각 장에 있다.

| 기능 | 위치(c2e4dbd0) | 장 |
|---|---|---|
| CLI 명령 해석 | `src/main.zig:32` `main` | 01 |
| 체인 잇기 `.name` | `src/parser.zig:4176` `chainContinuation`, `:4202` `chainTokenAt`(들여쓰기 오류 문구는 `:441`) | 01 |
| 닿은 함수만 컴파일 | `src/compiler.zig:1406` `semaReachedFuncs`, `src/chunk.zig:58` | 03 |
| move 뒤 사용 오류 | `src/sema_expr.zig:346` | 06 |
| borrow가 끝나는 문장 | `src/sema_stmt.zig:167` `lastNamingStmt`, 같은 파일 `countNames`, `stmtText` | 06 |
| 배타 접근 검사 | `src/sema_borrow.zig:943`, `:971`, `:995` | 06 |
| 런타임 별칭 배타성 | `src/builtins/core.zig:1368`, `:1407` | 06 |
| 순환 탐지 | `src/thread.zig:1671` | 06 |
| lambda 복사 캡처의 대입 금지 | `src/sema_assign.zig:587` | 06 |
| error set 이름 검사 | `src/sema_err.zig:62` | 02 |
| trait 제약 검사(인스턴스화 때) | `src/cte.zig:1307` | 02, 03 |
| newtype `with Ops` | `src/types.zig:1123`, `:1154`, `src/sema.zig:1104` | 02 |
| 정수 넘침 | `src/vm.c:327` `panicIntOverflow`, `:1859` 이하 `INT_OVF_BINOP`, 상수는 `src/cte.zig:2326` 이하 | 05 |
| 실패할 수 있는 iterator | `src/sema_stmt.zig:625` | 03 |
| fiber timer | `src/fiber_wait.zig:13` 이하 | 07 |
| core 라이브러리 | `src/builtins/core.cy`, 표준 모듈 `src/std/*.cy` | 08 |

## 6. 실험

4절의 모든 예제와 아래 탐침은 두 바이너리로 돌렸다. 예제 파일은 작업 중 scratchpad의 `ex/00/`에 두었다(저장소 밖). 본문에 코드와 출력을 모두 실었으므로 다시 만들 수 있다.

| 파일 | 내용 | 결과 |
|---|---|---|
| `01_values.cy`, `01_values_err.cy` | 복사, slice 공유, 암시적 move | 4.3절 |
| `02_borrows.cy`, `02_borrows_err.cy`, `02_borrows_err2.cy` | `&T`의 쓰기, `&&T`, `scope` 반환, `^T` | 4.4절 |
| `03_lastuse_text.cy`, `03_lastuse_text_ok.cy` | 주석이 borrow를 늘리는가 | 늘린다(4.4절) |
| `04_option.cy` | choice, `?.`, `else opt |x|`, `?else return` | 4.5절 |
| `05_errsets*.cy`(5개) | error set, covariance, `%E!%T`, 오류 넷 | 4.6절 |
| `06_newtype*.cy`(3개) | newtype, `with Ops` | 4.7절 |
| `07_traits*.cy`, `07_constraint*.cy`(4개) | 기본 메서드, `Dyn`, 사용 쪽 제약 | 4.8, 4.9절 |
| `08_lambda*.cy`(2개) | 복사 캡처, 블록 lambda 추론 | 4.10절 |
| `09_overflow*.cy`(3개) | 넘침 panic, `wrapping_`/`checked_` | 4.11절 |
| `10_iter_gen.cy`, `10_iter_noelse.cy` | 실패할 수 있는 iterator, generator, 체인 잇기 | 4.12, 4.13절 |
| `11_fibers.cy` | fiber, `scope`, `spawn`, `sleep`, `timeout` | 4.14절 |
| `12_modules.cy` | 표준 모듈 전부 `use` | 4.15절 |
| `13_oldfindings.cy`, `14_misc.cy` | 옛 장의 발견 재확인 | 아래 표 |
| `15_cycle.cy`, `15_exclusivity.cy` | 순환 탐지, 런타임 배타성 | 4.4절 |
| `16_open_err.cy`, `16_open_dot.cy` | 열린 `error`에서 오타 비교와 점 리터럴 | 9절 Q3 |

macOS와 Linux 차이: 36개 파일 가운데 출력이 다른 것은 `12_modules.cy`의 `meta.system()` 한 줄뿐이다. 진단 문구, panic 문구, 종료 코드(정상 0, 컴파일 오류와 panic 1)는 같았다. 처음에는 `09_overflow.cy`에서 Linux 쪽 panic 메시지가 stdout보다 먼저 나왔는데, docker가 stdout과 stderr를 따로 받아 붙인 탓이었다. 컨테이너 안에서 `sh -c 'cyber f.cy 2>&1'`로 합치면 macOS와 같은 순서다.

옛 장(0.4.2, HEAD b40531a1)의 발견을 다시 확인했다(실행 확인, 두 바이너리 같음).

| 옛 발견 | 지금 | 고친 곳 |
|---|---|---|
| `arr := {1, 2, 3}`가 'TODO: infer tuple type' | `{1, 2, 3}`을 출력. 첫 원소의 타입을 따른다 | (agent-guide의 현재 규칙) |
| `int(fruit)`(enum)가 컴파일 오류 | `int(Fruit.banana)`가 `1` | |
| `add[float](1, 2)`가 `3` | `3.0` | |
| `.?`의 panic이 'Option is empty.'가 아니다 | 아직 'Expected active choice tag `1`, found `0`.' | 고쳐지지 않음(8절, 아래 보고) |
| F-70 `[]T.index`가 끝나지 않음 | `1` | 2026-11-06 `dfaab96a` |
| F-71 `int.parse('-5')`가 오류 | `-5` | 2026-11-06 `dfaab96a` |
| F-72 `Map.keys()`가 컴파일 오류 | `{'a'}` | 2026-11-06 `dfaab96a` |
| F-73 `&&` 수신자의 `Array` 필드 변경이 틀림 | `3` | 고친 커밋은 10장 기록대로 특정하지 못함 |
| F-74 `^Dyn`를 컨테이너에 넣으면 이중 해제 | 4.8절 예제가 정상 | 2026-11-06 `e2a7515d` |
| 정수 넘침이 감긴다 | panic | 0.5.0 |
| 클로저가 `^T`/`&T`만 캡처 | 값 복사 캡처 | 0.5.0 |
| `try` ... `catch` 없음 | `try:` ... `else |err|:` | 0.4.4, F-32 |
| 한 글자 문자열이 정수 자리에서 code point | 그대로(`var n int = 's'`가 `115`) | 의도된 규칙(`docs/agent-guide.md`) |

## 7. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

0.4.x는 upstream이 문서로 약속하고 구현하지 않은 것을 메운 구간이고, 0.5.x는 이 fork가 언어의 모양을 정한 구간이다(`project_direction.md` "0.5부터의 설계 원칙"). 이 장에 나온 표면 변화만 추린다.

| 릴리스 | 변화 | 왜 |
|---|---|---|
| 0.4.4 | `try:` ... `else |err|:` 블록 | 문서에만 있던 기능(F-32). 런타임 catch 없이 `!`를 분기로 낮춤 |
| 0.4.9 | `scope |s|:` 블록 | structured concurrency. 블록 이름의 `start`만 borrow를 받는다 |
| 0.4.16 ~ 0.4.18 | borrow 모델 정리, 암시적 move, 갈래 move, 문장 단위 borrow 끝 | lifetime 없는 borrow checking(`project_borrow_model.md`, `project_last_use.md`) |
| 0.4.21 | 실패할 수 있는 iterator와 필수 `else` | `os.cmd(...).start()`의 줄 읽기 |
| 0.5.0 | 넘침 panic, 값 복사 캡처, 다중 대입, `?else return`, `Display`, enum의 `with Trait`, `.case(payload)` | 조용히 틀린 값을 없앰, `^T` 없이 클로저 반환 |
| 0.5.3 | `?.` | 예제의 마찰 |
| 0.5.4 | newtype, `with Ops`, struct `Map` 키 | 섞인 id를 컴파일 오류로(원칙 6) |
| 0.5.5 | error set, `E!T`, `||` 합, std의 닫힌 집합 | effect.ts `Effect<A, E, R>` 논의에서 E 채널 먼저 |
| 0.5.6 | lambda · 함수 타입은 borrow 반환 금지 | 건전성 구멍(해제된 메모리 읽기) |
| 0.5.7 | 점 리터럴 `.NotFound`, 반환 집합 covariance, 비트 연산 우선순위 | error set 다듬기, Python · Rust 순서 |
| 0.5.8 | `m[k]`가 place, `else opt |x|:`, 전역 · `^T` 뒤의 런타임 배타성, `Heap` | 예제의 마찰, 정적으로 못 닫는 별칭 |
| 0.5.9 | `net`, `http`, `Set`, `^T` 순환 탐지 | Files · Networking 예제, F-43 |
| 0.5.10 | 블록 lambda 결과 추론, `%E!%T`, `retry`, fiber `sleep`, scope 시한, `.name` 줄 잇기, lazy bodies | `retry` 모듈이 드러낸 마찰, 시작 비용 회귀 |

깨지는 변경이 매 릴리스에 있다. 1.0 전까지는 경고 단계 없이 바로 오류로 만든다는 원칙(원칙 7)이고, 릴리스 노트의 "호환성" 절이 그 목록이다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

연구 과제로 적는다. 앞의 셋은 이 장의 실험이 직접 드러낸 것이다.

1. borrow의 끝이 철자에 달려 있다. `lastNamingStmt`는 주석과 문자열 속 이름도 센다(4.4절 실험). 보수적이라 건전성은 지키지만, 같은 의미의 프로그램이 주석 하나로 거부된다. 문장 텍스트 대신 AST의 식별자 노드만 세는 것으로 충분한가, 아니면 CFG 위의 liveness(Rust NLL)가 필요한가. 반복문 · `if` 전체를 한 문장으로 보는 단위가 얼마나 많은 프로그램을 거부하는가. 06장.
2. trait 제약은 정의를 검사하지 않는다(4.9절 실험). 제약을 쓴 템플릿 본문이 제약 밖 메서드를 불러도 통과하므로, 제약을 늘려도 본문의 오류는 인스턴스화 때에야 나온다. 표준 라이브러리 템플릿의 오류가 `core:196:5` 같은 표준 모듈 줄을 가리키는 현상(`docs/agent-guide.md` 끝)도 같은 뿌리다. definition checking을 넣는 비용(trait 메서드만으로 본문을 타입 검사하는 두 번째 경로)과 이득.
3. `.?` panic 문구가 매뉴얼과 다르다. `docs/docs.md:1355`는 'Option is empty.'라 적지만 구현(`src/vm.zig:1498`)과 테스트(`src/test/core/optionals_unwrap_panic.cy:5`)는 'Expected active choice tag `1`, found `0`.'다. 문구가 고칠 길을 말해야 한다는 원칙 5에도 맞지 않는다.
4. `&T`가 관리되지 않는 필드에 쓸 수 있다는 규칙은 "버퍼 무효화만 막으면 안전하다"는 판단이다. 메모리 안전은 지키지만, `&T` 둘이 같은 `int`를 바꾸는 것은 논리적 데이터 경쟁(같은 스레드 안)이고 no-alias 최적화를 막는다. fiber가 `scope` 블록에서 `&total`을 나눠 받는 4.14절의 패턴이 이 규칙에 기댄다.
5. 순환 탐지는 프로그램 끝에서 개수만 센다. 장기 실행 호스트(`persist_main`)에서는 검사하지 않고, 어디서 생겼는지 말하지 않는다. weak 참조 없이 back reference를 인덱스로 쓰라는 처방이 그래프형 자료구조에서 감당 가능한가.
6. error set에 payload가 없다. 세부 정보는 `&&Diag` 같은 out 매개변수로 넘긴다. 이것은 STORY의 열린 질문과 이어진다: "세 번째 단계 언어"가 `&&`를 선택 사항으로 두려 해도 std 시그니처(`json.parse(s, &&diag)`)가 이미 네 번째 단계 도구를 요구한다. Kotlin rich errors 제안 같은 데이터 있는 오류를 런타임 표현 변경 없이 넣을 수 있는가(원칙 2와의 충돌).
7. 블록 lambda의 결과는 첫 `return`이 정한다. join이 없으므로 `return 1` 뒤 `return 1.5`는 오류이고, 오류 집합도 첫 값의 것으로 고정된다. local type inference의 단순함과 표현력 사이의 선택이다.
8. 정수 넘침 검사는 연산마다 분기를 더한다. 05장의 벤치마크(`bench/for` 등)가 이 비용을 따로 재지는 않았다. raw 타입은 감기므로 해시 코드는 raw 타입이나 `wrapping_*`로 써야 한다.
9. `docs/agent-guide.md`(바이너리에 내장되는 안내)가 0.5.0의 두 변경을 반영하지 않았다(아래 9절 Q8과 보고 참조).

## 9. 이해도 확인 Q&A

### Q1. Cyber는 drop flag 없이 조건부 move를 어떻게 처리하며, 그 대가는 무엇인가?

A: move를 변수를 선언한 블록과 그 안의 갈래(if 갈래, switch case, `begin`, `try` 본문)로 제한하고, move하지 않은 갈래의 끝(암시적 `else` 포함)에서 소멸자를 부른다. 그러면 statement가 끝날 때 변수의 상태가 모든 경로에서 "죽음"으로 같아져 런타임 flag가 필요 없다. 반복 본문의 move는 같은 반복에서 `break`/`return`하거나 다시 대입해야 한다. 대가는 (1) `@deinit`이 블록 끝보다 이른 시점에 돌 수 있다는 것(RAII 가드의 범위가 갈래에 따라 달라진다), (2) 바깥 블록에서의 재대입 같은 프로그램이 거부된다는 것이다. Rust는 drop flag로 이런 프로그램을 받아들이고, 소멸 시점을 렉시컬 범위 끝으로 유지한다.

### Q2. 같은 의미의 두 프로그램 가운데 하나만 컴파일되는 예를 들고, 그 원인을 Rust NLL과 비교하라.

A: 4.4절의 `xs.append(4)    -- e is dead here`와 `-- the borrow is dead here`. `lastNamingStmt`가 문장의 소스 텍스트에서 `e`를 단어로 찾으므로 주석의 `e`가 borrow를 그 문장까지 늘린다. Rust NLL은 MIR의 CFG에서 각 점의 liveness를 dataflow로 계산하므로 주석은 의미가 없고, borrow의 끝은 마지막 사용 지점(문장보다 작은 단위)이다. Cyber의 방식은 IR을 만들기 전 sema 한 번의 통과에서 끝나 구현과 컴파일 시간이 싸지만, 판정이 보수적이고 철자에 민감하다.

### Q3. `%E!%T`가 없을 때 `retry.run` 같은 고차 함수에서 무엇이 새는가?

A: 고차 함수가 `fn() -> !%T`를 받으면 인자 함수의 닫힌 집합이 열린 `!T`로 넓어진다. 그 결과를 닫힌 집합 함수에서 `!`로 전파할 수 없고(4.6절 표의 셋째 오류), 오류 처리 콜백의 `err`가 `error`라서 `err == .Missing` 같은 오타가 컴파일 오류가 아니라 늘 거짓인 비교가 된다(열린 `error`에서는 점 리터럴도 쓸 수 없어 `error.Missing`으로 써야 하고, 그것은 검사되지 않는다). `%E`는 그 집합을 타입 변수로 끌고 다녀 결과와 뒤 매개변수(`fn(E) -> bool`)에 같은 집합을 준다. effect system으로 말하면 효과 변수 하나의 다형성이지만 row(나머지 효과)는 없다.

### Q4. error set 반환 타입이 covariant이고 매개변수가 invariant인 이유는? contravariant 매개변수는 왜 하지 않았나?

A: 더 작은 집합을 돌려주는 함수는 더 큰 집합을 기대하는 자리에서 안전하다(돌려줄 수 있는 모든 이름을 호출자가 다룬다). 매개변수를 covariant로 두면 함수가 다루지 않는 이름을 호출자가 넘길 수 있어 unsound다. contravariant(더 큰 집합을 받는 함수가 작은 집합 자리에 선다)는 sound하지만, 결과 타입이 매개변수로 오는 일이 드물고 overload 해소를 단순하게 두려고 정확한 일치로 정했다(`docs/docs.md` "Variance of error sets."). 컨테이너 안의 집합이 invariant인 것은 쓰기를 통해 다른 이름이 들어갈 수 있어서다(Java 배열 공변성의 `ArrayStoreException`과 같은 문제).

### Q5. trait 제약 `[T Shape]`가 있는 템플릿에서 Rust와 달리 무엇이 보장되지 않는가?

A: 본문이 제약만으로 타입 검사된다는 것. 4.9절에서 `info[T Shape]`의 본문이 `Shape`에 없는 `radius()`를 불렀는데 `Circle`로 인스턴스화하자 통과했다. 제약은 인스턴스화할 때 인자 타입이 trait를 구현하는지만 본다(`src/cte.zig:1307`). 따라서 제약 있는 템플릿의 저자는 "모든 `Shape`에 대해 본문이 맞다"는 보장을 얻지 못하고, parametricity에서 나오는 추론(free theorem)도 성립하지 않는다. C++20 concepts의 모델이다.

### Q6. `&T`로 `int` 필드를 쓸 수 있게 한 결정이 건전성을 깨지 않는 이유와, 그래도 잃는 것은?

A: borrow checking이 막으려는 메모리 오류는 버퍼 재할당이나 관리되는 값의 교체로 다른 borrow가 해제된 메모리를 가리키는 것이다. `int` 필드에 쓰는 것은 어떤 버퍼도 옮기지 않으므로 다른 `&T`를 무효화하지 않는다. 잃는 것은 (1) `&T`의 no-alias 가정에 기댄 최적화, (2) "shared borrow를 통해서는 값이 바뀌지 않는다"는 추론(Rust의 `&T` 불변성, 내부 가변성은 `Cell`로만 명시). 같은 스레드 안의 fiber들이 `&int`를 나눠 쓰는 패턴이 이 규칙 위에 있다.

### Q7. fiber 안의 `time.sleep`이 0.5.10 전에는 왜 스레드를 막았고, 바꾼 뒤 호스트 임베딩 계약은 어떻게 달라졌나?

A: 전에는 `time.sleep`이 스레드 수준의 sleep이라 fiber 스케줄러가 끼어들 자리가 없었다. 0.5.10은 fiber 안의 sleep을 `time.after(d).await()`로 바꾸고, timer를 스레드가 스스로 완료하는 future로 두었다(`src/fiber_wait.zig`). 기다릴 것이 timer뿐이면 VM 안에서 다음 timer까지 자고(`cl_vm_interrupt`를 100 ms마다 본다), 호스트 future와 timer를 함께 기다리면 `CL_AWAIT`로 나온다. 호스트는 `cl_vm_next_timer(vm)`의 시각까지 `cl_vm_resume`해야 한다(`docs/releases/0.5.10.md` "호환성"). push 방식 스케줄러로 옮겨 가는 과정이고 07, 08장이 다룬다.

### Q8. `cyber doc --for-agents`가 내는 안내와 컴파일러가 어긋나는 곳을 찾고, 그것이 이 프로젝트에서 왜 특히 비싼지 설명하라.

A: c2e4dbd0의 `docs/agent-guide.md`는 "Integer overflow wraps around."(83행, "Semantics")와 "A closure can only capture variables of type `^T` or `&T`."(195행, "Values, references, borrows")를 아직 적고 있다. 둘 다 0.5.0에서 바뀌었다(4.10, 4.11절 실험). 이 파일은 `build.zig:698`에서 바이너리에 들어가 모델이 스크립트를 쓰는 기준이 된다. 모델은 "감긴다"를 믿고 해시를 `int`로 계산해 panic을 맞거나, 쓸 수 있는 값 캡처를 피해 `^T`를 남발한다. 안내 자체가 "If the guide and the compiler disagree, the compiler is right."라고 적지만, 원칙 6("모델이 쓰는 스크립트도 기준")에 비추면 안내의 오류는 컴파일러 오류만큼 비싸다.

## 10. 참고

저장소 문서:
- `docs/docs.md`: "Moving.", "Borrows.", "Exclusive borrows.", "`scope` parameter.", "Changing a borrowed place through another name.", "Cycle detection.", "Optional chaining.", "`if` unwrap.", "Newtypes.", "Traits.", "Default methods.", "Infer parameter.", "Closures.", "`error` set type.", "Results.", "Variance of error sets.", "Integer overflow.", "`for` each.", "Concurrency."
- `docs/agent-guide.md`
- `docs/releases/0.4.4.md`, `0.4.9.md`, `0.4.21.md`, `0.5.0.md` ~ `0.5.10.md`
- `docs/decisions/project_direction.md`, `project_last_use.md`, `project_borrow_model.md`, `project_alias_exclusivity.md`, `project_closure_copy_capture.md`, `project_int_overflow.md`, `project_error_sets.md`, `project_branded_types.md`, `project_chain_continuation.md`, `project_startup_compile_cost.md`, `project_schedule.md`
- [10-findings-register.md](10-findings-register.md): F-32, F-43, F-70 ~ F-74

외부(이 장에서 이름만 든 것. 정의와 상세 서지는 각 장):
- P. J. Landin, "The Next 700 Programming Languages", CACM 9(3), 1966, pp. 157-166.
- Rust RFC 2094 (non-lexical lifetimes, 2017), RFC 560 (integer overflow, 2014), RFC 320 (non-zeroing dynamic drop, 2014): https://rust-lang.github.io/rfcs/
- Swift SE-0176 (Enforce Exclusive Access to Memory, Swift 4.0), SE-0304 (Structured concurrency, Swift 5.5), SE-0413 (Typed throws, Swift 6.0).
- B. C. Pierce, D. N. Turner, "Local Type Inference", TOPLAS 22(1), 2000, pp. 1-44.
- P. Wadler, S. Blott, "How to make ad-hoc polymorphism less ad hoc", POPL 1989, pp. 60-76.
- A. L. de Moura, R. Ierusalimschy, "Revisiting Coroutines", TOPLAS 31(2), 2009.
- B. Nystrom, "What Color is Your Function?", 2015-02-01(블로그).
- M. Sústrik, "Structured Concurrency", 2016(블로그. 지금의 사본 https://250bpm.com/p/structured-concurrency 은 이전한 날짜 2024-06-29를 보이고, 원 게시 연도 2016은 그 페이지에서 직접 확인하지 못함); N. J. Smith, "Notes on structured concurrency, or: Go statement considered harmful", 2018-04-25(블로그).
- L. Osvald, G. Essertel, X. Wu, L. I. González Alayón, T. Rompf, "Gentrification Gone too Far? Affordable 2nd-Class Values for Fun and (Co-)Effect", OOPSLA 2016, pp. 234-251.
- D. Racordon, D. Shabalin, D. Zheng, D. Abrahams, B. Saeta, "Implementation Strategies for Mutable Value Semantics", Journal of Object Technology 21(2), 2022.
- D. F. Bacon, V. T. Rajan, "Concurrent Cycle Collection in Reference Counted Systems", ECOOP 2001.
- Java Language Specification, 8.4.6 "Method Throws"(`throws` 절의 type variable).
- "Changes from Haskell 1.2 to Haskell 1.3"("A newtype mechanism"): https://www.haskell.org/definition/from12to13.html ; The Haskell 1.4 Report, Preface "Highlights of Haskell 1.3". 1.3 보고서 원문과 발표 연도는 확인하지 못함.
- Modula-3 reference, "Reference types" · "Object types"(`BRANDED`): https://modula3.github.io/cm3/reference/refs.html
- Zig 언어 문서 "Error Set Type"; C++20 concepts(P0734).
