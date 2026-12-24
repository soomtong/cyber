# error set 타입 (2026-11-30, 결정 · 핵심 구현)

## 계기

effect 시스템 논의(effect.ts의 `Effect<A, E, R>`)에서 나왔다. E 채널(타입 있는 오류)은 error set 그 자체다. R 채널을
언어로 들일 때 (암시적 context 파라미터) 풀어야 할 질문도 error set과 같다. 합집합, 추론, 다형성, 시그니처에 싣기가
그것이다. 그래서 작은 쪽에서 먼저 정하고 R은 그 규칙을 다시 쓰기로 했다. 사용자가 KotlinConf에서 본 Kotlin rich
errors(`error class`) 강연을 참고로 들었다.

매뉴얼의 `error` set 타입은 2026-11-24 Planned 정리(`project_planned_features.md`)에서 남기기로 한 항목이다.

## 지금 (0.5.4, 실측)

- `error`는 심볼 하나다(`core.cy`의 `#[bind] type error`, `error :: @init(val symbol)`). `error.X` 리터럴은 sema가
  이름을 전역 심볼 표에 넣고 그 id를 상수로 만든다(`sema_expr.zig`의 `.error_lit`). Zig의 전역 error set과 같은
  모양이다.
- `!T`는 choice다. 필드는 `i64` 태그와 payload이고, case는 `error`(payload `error_t`)와 `result`다(`sema_type.zig`
  `resolveResultType`). 어떤 함수가 어떤 오류를 낼지는 타입에 없다.
- 오류에 payload는 없고, 두지 않기로 했다(2026-11-24). 실패의 내용은 struct · choice로 돌려주거나 호출자가 넘긴 `Diag`에
  채운다 (`json.parse(s, &&diag)`).
- OS 오류 이름은 고정 어휘로 정리됐다(`project_os_error_names.md`, 0.4.16).
- 표준 모듈 `.cy`가 쓰는 이름은 41개다. 많은 순으로 `Range` 61, `Syntax` 54, `InvalidArgument` 26, `TooBig` 21, `Format`
  21, `NotFound` 17, `Overflow` 14, `TimedOut` 10, `Unknown` 9, `Unicode` 9, `Type` 8, `ExitStatus` 7.

이름이 타입에 없어서 생기는 구멍(실측):

```cy
use os
_ = os.read_file('/nonexistent') !else |err|:
    if err == error.NotFoud:          -- 오타. 컴파일된다
        print('typo branch')
    else:
        print('fell through: %{err}')  -- fell through: error.NotFound
    panic('x')
```

- 오타 난 이름이나 그 함수가 내지 않는 이름과 비교해도 컴파일된다. 그 분기는 조용히 죽은 코드가 된다.
- `switch err:`는 언제나 `else`가 필요하다. 함수가 새 오류를 내기 시작해도 호출자는 알 수 없다.
- 문서(`docs/api.json`)는 오류를 설명문으로만 적는다('Gives `error.InvalidCharacter` or `error.Overflow`.').
- tars-agent에서는 모델이 쓴 스크립트가 오류 이름으로 분기하므로 위 두 구멍이 곧 품질 문제다.

## 다른 언어

| 언어 | 오류 값 | 집합 표기 | 추론 | 합치기 · 좁히기 | 고차 함수 · 제네릭 | 데이터 |
| --- | --- | --- | --- | --- | --- | --- |
| Zig | 전역 정수 태그 | `error{A, B}`, `E!T`, 열린 `anyerror` | `!T` 반환이면 본문에서 추론 | `E1 \|\| E2`, 부분집합이면 암시 변환 | 추론된 집합은 함수를 generic처럼 만들어 함수 포인터와 재귀에 쓸 수 없다. 그 자리는 컴파일 오류이고, 명시 집합을 적는다(실제로는 `anyerror`를 적는 일이 많다) | 없음. `Diagnostics` 인자 관용구 |
| Rust | 아무 타입 | `Result<T, E>`, `E`는 보통 모듈마다 enum | 없음 | `?`가 `From`으로 변환. 익명 합 타입은 없음 | `E`가 보통 제네릭 파라미터 | enum의 payload. `thiserror` · `anyhow`가 보일러플레이트를 줄임 |
| Swift 6 (SE-0413) | `Error` 준수 타입 | `throws(E)` 타입 하나, 기본은 `any Error` | 클로저는 적지 않으면 `any Error`. `do` 안에서 타입이 섞이면 `any Error` | 합 타입 없음 | 제네릭 `E`로 `rethrows`를 대신 | 있음. 제안서 스스로 대부분은 untyped를 쓰라고 권함 |
| Kotlin rich errors (KEEP-0441 · 0462) | `error class` · `error object` | `T \| E1 \| E2`, `typealias`로 묶음 | 일반 타입 추론 | 합은 정규화, `when` 완전성, 스마트 캐스트 | union 하나에 `Error`로 묶인 타입 파라미터 하나만 | 있음. 상위 타입 · 제네릭은 금지 |
| effect.ts | `Data.TaggedError` | `Effect<A, E, R>`의 `E`가 TS union | TS가 합집합을 추론 | `catchTag`가 처리한 태그를 `E`에서 뺀다 | TS 제네릭 | 있음 |
| Roc | 태그 | 열린 태그 union `[A, B]*` | 호출한 함수의 태그를 모아 추론 | 열린 union끼리 합쳐짐. 닫힌 union은 자라지 못해 맞지 않는 일이 잦음 | 행 다형성 | 태그 payload |

### Kotlin rich errors 자세히

출처: KEEP-0441(동기), KEEP-0462(설계), YouTrack KT-68296. 상태는 각각 "Design review"와 "Public discussion"이다.
Kotlin 2.4.20(2026-09) · 2.5.0-RC2(2026-11-25)의 what's new에는 없다. 2.4에 들어갔다는 블로그 글은 근거가 없다.

```kotlin
error class NetworkError(val code: Int)
error object NotFound
typealias UserFetchError = NotFound | PermissionDenied

fun loadUser(id: String): User | NotFound | PermissionDenied
```

- 오류 타입은 상위 타입 · 인터페이스 · 제네릭 파라미터를 가질 수 없다. 그래서 오류끼리는 언제나 서로소이고 union이
  평평하게 유지된다. 모두 숨은 추상 클래스 `Error`를 상속하고 `equals` · `hashCode` · `toString`이 생성된다.
- union에는 오류가 아닌 타입이 많아야 하나이고 맨 왼쪽에 둔다. `String? | E`는 되고 `String | E?`는 안 된다. 반환 타입뿐
  아니라 파라미터 · 지역 변수에도 쓴다.
- 기존 `?.` · `?:` · `!!`은 오류로 넓히지 않았다. `Any?`로 흘러 들어온 오류에서 기존 코드의 동작이 조용히 바뀌기
  때문이다. 대신 `|.`(오류면 그대로 두고 아니면 호출)와 라이브러리 함수 `ifError { return it }`, `throwIfError()`를
  둔다.
- Rust `?` 같은 자동 전파 연산자는 아직 없다(탐색 중).
- 제네릭은 union 하나에 `Error`로 묶인 타입 파라미터 하나만 허용한다(`fun <E : Error> foo(arg: String | E)`). 추론을
  다항 시간으로 묶기 위해서다.
- 버린 안은 다음과 같다.
  - checked exception: 고차 함수와 합성이 안 된다.
  - `kotlin.Result`: 파라미터가 하나이고 sealed가 아니다.
  - sealed 계층: 래퍼가 장황하고 API마다 계층이 반복된다.
  - `Either`: boxing이 부분 타입을 깬다.
  - effect 시스템: 무겁고 한 가지 스타일을 강요한다.
  - 완전한 union 타입.
- Zig error union을 가장 가까운 선례로 들고, 다른 점은 데이터를 싣는 것이라고 적었다.

Cyber에서 읽을 점:

- Kotlin이 `error class`를 평평하게 만든 이유(합집합 정규화, 추론 비용)는 Cyber의 이름뿐인 오류가 이미 가진 성질이다.
  Cyber의 `error.X`는 처음부터 서로소이고 상위 타입이 없다.
- Kotlin에는 있고 Cyber에는 없는 것은 데이터다. Cyber는 이것을 `Diag` 인자로 풀었다. 둘의 차이는 아래 질문 6에서 다룬다.
- Kotlin이 아직 못 정한 자동 전파(`?`)가 Cyber에는 `!` · `!else` · `try`로 이미 있다. error set은 이 연산자들에 검사만
  더하면 된다.

## 설계 질문

### 1. 표현: 정적 타입으로만 둘 것인가

후보: error set은 컴파일 타임 타입이고 런타임 값은 지금의 심볼 그대로 둔다. `E!T`는 `!T`와 레이아웃이 같다.

- 장점: VM · 바이트코드 · `Future` · `spawn`(오류는 심볼이라 언제나 보낼 수 있음) · FFI에 손대지 않는다. 비용이 sema에
  모인다.
- 이것이 Zig의 선택이고, payload를 두지 않기로 한 결정과 맞는다.

### 2. 선언과 표기

```cy
type FsError error:          -- 이름 있는 집합. 매뉴얼의 Planned 표기
    case NotFound
    case PermissionDenied

fn read(path str) -> FsError!str           -- 닫힌 집합
fn parse(s str) -> error{Syntax, Range}!int  -- 익명 집합 (후보)
fn load(path str) -> !Config               -- 열린 집합 = 지금과 같음
```

- 합치기: `FsError || ParseError`(Zig) 또는 `FsError | ParseError`(Kotlin). Cyber에서 `||`는 비트 OR 연산자이고(`&&`가
  비트 AND), 홑 `|`는 연산자가 아니라 캡처 `|err|` · 람다 `|a, b|` · `if opt |v|:` · `scope |s|`의 구분자다. 아래
  "합치기 연산자".
- 익명 집합 `error{...}`을 둘지. Kotlin은 `typealias`로만 이름을 붙인다. 두면 작은 함수가 편하고, 안 두면 표면이 작다.
- case 값은 지금의 `error.X`와 같은 심볼이어야 한다. 그래야 `FsError.NotFound == error.NotFound`이고 두 집합이 같은
  이름을 가져도 하나로 합쳐진다(Zig와 같음). 집합은 이름의 묶음이지 새 이름 공간이 아니다.

### 3. 검사 규칙

- `return error.X`: 반환 타입이 닫힌 집합이면 `X`가 집합에 있어야 한다.
- `!` 전파: 피호출자의 집합이 호출자의 집합에 포함돼야 한다. 아니면 빠진 이름을 대는 컴파일 오류다.
- 부분집합 변환: `E1!T` → `E2!T`(E1 ⊆ E2)와 닫힌 → 열린 `!T`은 암시적으로 된다. 열린 → 닫힌은 오류다.
- `err == error.X`와 `switch err`: `err`의 집합에 없는 이름과 비교하면 오류다(위의 오타 구멍을 막음). 닫힌 집합의
  `switch`는 모든 case를 다루면 `else`가 필요 없고, 다루지 않은 case가 있으면 오류다.
- `!else |err|`와 `try ... else |err|`의 `err` 타입은 본문의 `!`들이 낸 집합의 합이다.

### 4. 추론

- 선언된 함수: 적은 대로 쓴다. Zig처럼 `!T` 본문에서 집합을 추론하면 호출 순서 · 재귀 · 함수 값에서 문제가 생긴다.
  Zig에서는 그 자리가 컴파일 오류라 명시 집합을 적어야 하고, 흔히 `anyerror`를 적는다. 컴파일러가 스스로 `anyerror`로
  물러나지는 않는다. 후보는 추론하지 않고 `!T`를 지금처럼 열린 집합으로 두는 것이다.
- 식 람다: 지금도 본문의 `!`에서 `!U`를 추론한다. 같은 자리에서 집합까지 추론할지 정해야 한다.
- `try` 블록 · `!else`의 `err`: 추론이 그 식이나 블록 안에 머물러 비용이 작다(3의 마지막 줄).

### 5. 고차 함수 · 제네릭 · trait

- `map(items, f fn(T) -> %E!%U)`처럼 infer 파라미터로 집합을 묶을지 정해야 한다. Kotlin과 Swift는 모두 "오류 타입
  파라미터 하나"로 제한했다.
- trait 메서드 시그니처에 집합을 실으면 구현과 fake가 같은 오류만 낼 수 있다. effect 논의에서 서비스 trait의 계약이
  된다.
- `Future[E!T]`와 함수 타입 `fn(str) -> E!int`의 변성도 정해야 한다. 부분집합이면 대입할 수 있는지의 문제다.

### 6. 데이터

Kotlin과 effect.ts는 오류에 데이터를 싣는다. Cyber는 2026-11-24에 payload를 두지 않기로 했다.

- 지금대로: 집합은 이름만 담는다. 데이터는 `Diag` 인자나 결과 choice로 넘긴다. 레이아웃이 바뀌지 않는다.
- 다시 열기: `case NotFound(path str)`처럼 payload를 두면 `!T`가 크기가 다른 payload와 관리형 값을 담아야 한다. `!T`의
  레이아웃, `Sendable`, 비교, 출력이 모두 바뀐다. 이것은 error set과 따로 결정할 일이다.

### 7. 옮기기

- 표준 모듈의 시그니처에 집합을 붙이는 일이 가장 크다. 대상은 `os`(고정 어휘가 있어 바로 `os.Error`가 됨), `int.parse`
  (`InvalidCharacter` · `Overflow`), `json` · `toon` · `peg` · `regex`(`Syntax` · `Range` 등)다.
- 열린 `!T`를 그대로 허용하므로 스크립트는 깨지지 않는다. 닫힌 집합을 쓰는 표준 함수를 부르던 코드에서 집합에 없는
  이름과 비교하던 분기만 새로 오류가 된다. 그것은 원래 죽은 코드였다.
- `docs/api.json` · `api.html`이 집합을 보여 주게 한다. tars-agent 프롬프트 · 스펙(`08-cyber-implementation.md`)에
  반영한다.

## 추천 (검토자 의견, 결정 아님)

- 1: 정적 타입으로만 둔다. 런타임은 그대로다.
- 2: 이름 있는 집합 `type E error:`와 `E!T`를 넣고 열린 `!T`를 유지한다. 합치기와 익명 집합은 첫 단계에서 빼고 표준
  모듈을 옮기면서 필요를 잰다.
- 3: 위 규칙을 모두 넣는다. 이 기능의 효용 대부분이 여기에 있다(오타 차단, 완전성, 전파 검사).
- 4: 선언된 함수는 추론하지 않는다. `!else` · `try`의 `err`만 그 식이나 블록 안에서 좁힌다.
- 5: 첫 단계는 trait 메서드 · 함수 타입에 닫힌 집합을 그대로 쓰는 것까지로 한다. 집합 infer 파라미터(`%E`)는 `map` 같은
  예제에서 필요가 보이면 연다. effect R 채널의 다형성 결정과 함께 본다.
- 6: 데이터는 지금 결정대로 싣지 않는다.

## 결정할 것

1. 위 추천의 1~6을 그대로 받을지.
2. 합치기 연산자를 `||`로 할지 `|`로 할지, 첫 단계에 넣을지.
3. 첫 단계에서 옮길 표준 모듈 범위(`os`와 `int.parse`만, 또는 전부).

## 출처

- Kotlin: [KEEP-0441
  motivation](https://github.com/Kotlin/KEEP/blob/main/proposals/KEEP-0441-rich-errors-motivation.md), KEEP-0462(같은
  디렉터리의 `KEEP-0462-rich-errors.md`), [KEEP discussion #447](https://github.com/Kotlin/KEEP/discussions/447).
- Swift: [SE-0413 Typed throws](https://github.com/apple/swift-evolution/blob/main/proposals/0413-typed-throws.md),
  [클로저 추론 제한
  스레드](https://forums.swift.org/t/typed-throws-do-not-infer-type-in-generic-type-throwing-functions/79036).
- Roc: [Zulip, tag union
  합치기](https://roc-lang.github.io/zulip-export/stream/395097-compiler-development/topic/combining.20tags.html).
- Zig · Rust · effect.ts: 일반 지식, 이번에 다시 확인하지 않음.

## 합치기 연산자 (2026-11-30, 검토자 추천: `||`)

사실(매뉴얼 연산자 표, `src/parser.zig`):

- `||`는 비트 OR 중위 연산자, `&&`는 비트 AND다. 논리 연산은 `and` · `or` · `not`이다.
- 홑 `|`는 중위 연산자가 아니다. 캡처와 람다 파라미터를 감싸는 구분자다(`!else |err|`, `if opt |v|:`, `|a, b| a + b`,
  `scope |s|`).
- 타입은 식 파서로 읽는다. `!T`는 전치 `!`(`.lnot`)를 타입 자리에서 결과 타입으로 해석한 것이다(`parseTightTerm`).

`||`를 추천한다. 이유는 다음과 같다.

1. 새 연산자가 아니다. 이미 있는 비트 OR를 타입 피연산자에서 집합 합으로 해석한다. 오류 이름 집합을 비트 집합으로 보면
   뜻이 같고, `!`가 값에서는 not, 타입에서는 결과 타입인 것과 같은 방식이다. Zig도 error set 합에 `||`를 쓴다.
2. `|`를 중위 연산자로 만들면 구분자와 부딪친다. `if opt |v|:`는 `opt | v`로, `f() !else |err|:`의 앞부분도 연산으로
   읽힐 수 있다. 파서가 문맥으로 가를 수는 있어도 사람과 모델이 읽기에 모호하다. Kotlin은 `|x|` 구분자가 없어 `|`를 쓸
   수 있었다.
3. `|`는 일반 union 타입(`str | int`)을 기대하게 한다. Cyber의 집합 합은 오류 이름끼리만 되는 연산이라 다른 기호가 그
   한계를 드러낸다.

비용과 정할 것:

- `E!T` 중위 표기와의 우선순위를 정해야 한다. Zig에서 `A || B!T`는 `A || (B!T)`로 읽혀 흔한 함정이다. 추천은 합에
  별칭으로 이름을 붙이고(`type LoadError = FsError || ParseError`), 반환 타입에서는 괄호를 쓰게 하는
  것이다(`(FsError || ParseError)!Config`). 괄호 없는 `A || B!T`는 괄호를 쓰라는 컴파일 오류로 한다.
- 피연산자가 error set이 아닌 타입이면(`int || FsError`) 컴파일 오류로 한다.

## 결정 (2026-11-30, 사용자)

"`||`로 하고 추천대로 진행". 첫 단계에서 표준 모듈 전체를 옮긴다. 작업은 서브에이전트로 나누고, 코드가 끝나면 Fable 5.2
서브에이전트의 리뷰를 받은 뒤 패치 릴리스(0.5.5)를 낸다.

## 사양 (첫 단계)

선언과 표기:

```cy
type FsError error:
    case NotFound
    case PermissionDenied

type LoadError = FsError || ParseError     -- 합은 별칭으로
fn read(path str) -> FsError!str           -- 닫힌 집합
fn load(path str) -> (FsError || ParseError)!Config
fn run() -> !void                          -- 열린 집합, 지금과 같음
```

1. `type E error:` 본문은 `case Name` 줄들이다. 빈 집합과 같은 이름 두 번은 오류다. case는 지금의 `error.Name`과 같은
   심볼이라 `FsError.NotFound == error.NotFound`이다. 집합은 이름의 묶음이고 새 이름 공간이 아니다.
2. `||`: 피연산자가 둘 다 error set 타입이면 합집합 타입이다. 같은 이름은 하나로 합쳐지고, 원소가 같은 집합은 같은
   타입으로 본다(순서 무관). 피연산자가 error set이 아니면 컴파일 오류다.
3. `E!T`: 결과 타입에 집합을 붙인다. 레이아웃 · 런타임 값은 `!T`와 같다(집합은 정적 정보뿐). 괄호 없는 `A || B!T`는
   괄호를 쓰라는 컴파일 오류다.
4. error set 타입 `E`의 값은 `E.Name`, 그리고 `E` 자리에 오는 `error.Name`(Name ∈ E)이다. `E` → `error`는 암시 변환되고,
   `E1` → `E2`는 E1 ⊆ E2일 때 암시 변환된다. `error` → `E`는 컴파일 오류다.
5. 결과 변환: `E1!T` → `E2!T`(E1 ⊆ E2)와 `E!T` → `!T`는 암시 변환이다. `!T` → `E!T`는 오류다.

검사:

6. `E!T`를 돌려주는 함수에서 `return error.X`는 X ∈ E여야 한다. `return err`는 `err`의 집합이 E에 들어야 한다(열린
   `error`면 오류).
7. `f()!`의 전파: `E!T`를 돌려주는 함수 안에서 부르면 `f`의 집합 ⊆ E여야 한다. `f`가 열린 `!U`면 오류다. 열린 `!T` 함수
   안과 main 블록(panic)은 지금과 같다.
8. `!else |err|`의 `err`는 결과의 집합 타입이다(열린 결과면 `error`). `try ... else |err|`의 `err`는 본문 `!`들의 집합의
   합이고, 하나라도 열린 결과면 `error`다.
9. `err == error.X` · `!=`: `err`가 집합 타입이면 X ∈ 집합이어야 한다(오타와 죽은 분기를 막는다).
10. `switch err`: 집합 타입이면 `case error.X` · `case E.X`의 X가 집합에 있어야 하고, 모든 이름을 다루면 `else`가 필요
    없다. 다루지 않은 이름이 있고 `else`가 없으면 빠진 이름을 대는 오류다.

그대로 두는 것:

11. 선언된 함수의 집합은 추론하지 않는다. 식 람다는 지금처럼 열린 `!U`를 추론한다. (2026-12-01 개정: 식 람다는 본문의
    타입을 그대로 쓴다. 아래 "변성 (2026-12-01)".)
12. 함수 타입 · trait 메서드는 집합까지 같아야 맞는다(지금의 "반환 타입이 같아야 함" 규칙). 부분집합 변성은 열지 않는다.
    (2026-12-01 개정: 반환 타입은 공변. 아래 "변성 (2026-12-01)".)
13. 집합 infer 파라미터(`%E`)는 없다. 제네릭 코드(`%T`가 결과)는 `E!T`를 `!T`와 같이 다룬다(`meta.is_result_error` 등).
    (2026-12-05 개정: `%E!%T`를 연다. 아래 "집합 infer 파라미터 (2026-12-05)".)
14. payload는 없다.

표준 모듈:

15. 공개 `-> !T` 함수는 실패 경로가 정해져 있으면 닫힌 집합을 쓴다. 사용자 콜백 등 밖에서 온 오류를 그대로 넘기는 함수만
    열린 `!T`로 두고 문서 주석에 이유를 적는다.
16. 이름은 모듈이 내보내는 이름 있는 집합으로 묶는다(`<영역>Error`). OS 호출은 `from_errno`가 고정 어휘 전체로 옮기므로
    `os.Error`(고정 어휘 전체)를 쓴다. 집합마다 문서 주석을 단다.

## 구현 (2026-11-30)

사양 1~14를 구현했다. 표준 모듈은 `core.cy` · `meta.cy` · `cy.cy`만 옮겼다. 나머지를 옮길 때는 이 절을 읽고 한다.

### 사양과 다른 점

- `Result` 템플릿의 파라미터가 둘이 됐다(`Result[T, E]`). `!T`는 `Result[T, error]`, `E!T`는 `Result[T, E]`다. 같은
  템플릿이라 `result_tmpl`을 보는 코드(`meta.is_result_error`, `!`, `!else`, 제네릭의 `!%T` 추론)가 그대로 `E!T`를
  받는다. `Result[int]`로 직접 쓰던 테스트 세 곳은 `Result[int, error]`로 고쳤다.
- 식 람다(사양 11): 처음에는 본문이 이미 `E!U`인 람다(`|s| int.parse(s)`)도 열린 `!U`를 돌려주었다. 본문의 타입을 그대로
  쓰면 `fn(T) -> !%U` 파라미터와 맞지 않아 기존 코드(`map(xs, |s| int.parse(s))`)가 깨지기 때문이었다. 반환 공변을 연 뒤
  본문의 타입을 그대로 쓴다("변성 (2026-12-01)").
- 비교(사양 9): `err == error.X`뿐 아니라 `error.X == err`(`err`가 지역 변수일 때)도 검사한다.
- `||`의 피연산자로 `error`는 받지 않는다(열린 집합과의 합은 `!T`를 쓰라는 오류).
- 원소가 같아도 이름이 다른 두 집합(`type A error: case X`, `type B error: case X`)은 다른 타입이다. 서로 암시
  변환되므로 값으로는 차이가 없지만, 함수 타입 · trait 메서드(사양 12)에서는 다른 타입이다. 합(`A || B`)은 원소가 같은
  이름 있는 집합이 있으면 그 타입이 된다.
- `Result.unwrap()` · `unwrap_error()`는 `E!T`에서도 된다. `unwrap_error()`는 `E`의 값을 돌려준다. 집합 값은 `?error` ·
  `?E2`(E ⊆ E2)로도 암시 변환된다.
- `scope |s|:` 블록의 오류 집합은 블록 안에서 추론한다(2026-12-01, 사용자 결정 "블록 안 추론"). 그 이름으로
  `s.start(...)`한 fiber들의 반환 집합의 합이다. `void` fiber는 아무것도 더하지 않고, 열린 `!void` fiber가 있으면 열린
  `error`다. 전에는 집합 검사를 하지 않아 블록 끝의 `s.join()!`가 열린 `!void`였고, `E!void` fiber는 `Scope.start`가
  거부했다.
  - 건전성을 위해 본문이 `s`를 `s.start` · `s.active()`의 수신자 밖에서 쓰면 열린 `error`로 물러난다. 빌려 넘기기,
    `s.join()` 직접 호출, 다른 지역 변수에 담기, 람다 캡처, `Scope.start(&&s, ...)`가 그런 경우다. 닫힌 함수에서는 전용
    오류('The fibers of the `scope` block can return any `error`: ...')를 낸다.
  - 함수의 반환 집합과 검사하는 자리는 집합 밖 fiber면 `s.start`이고, 본문의 `!`면 그 `!`다(`TryCtx.check_ret`).
  - 본문 안에서 조기 탈출할 때의 join은 오류 타입을 블록 끝(mid)에서 fiber 전체 합으로 더한다. 바깥 블록을 안쪽
    `scope`나 `try` 안에서 떠나는 탈출은 열린 `error`라 닫힌 함수에서 오류다.
  - 구현은 `sema_stmt.zig`의 `OpenScopeBlock`(`fiber_err_t` · `uses` · `known_uses`) · `addScopeFiber` ·
    `semaScopeError`에 있고, 사용 횟수는 `sema_local.lookupIdent`가 센다.

### 어디에 있나

- 파서(`src/parser.zig`)
  - `parseErrorSetDecl`이 `type E error:`를 `enumDecl`(`is_error_set = true`, 멤버는 `enumMember`)로 만든다.
  - `E!T`는 `parseTightTermWithLeft`의 `.bang`에서 `startsErrorUnionChild`가 참일 때 `error_union` 노드다. `!` 바로 뒤에
    공백 없이 이름, `void`, `?`, `&`, `^`, `%`, `[]`가 오면 참이다. `f()![0]`은 그대로 언랩 뒤 인덱스다.
  - `A || B!T`는 `parseExprWithLeft`가, 타입 자리의 `A || B`는 `parseOptTypeSpecWith`가 괄호를 쓰라고 거부한다.
- AST(`src/ast.zig`): `NodeType.error_union`(`ErrorUnion{err, child}`), `EnumDecl.is_error_set`. `cy.cy`의 `Node`
  · `EnumDecl`도 같이 늘었다(`cy.parse`가 같은 레이아웃을 읽는다).
- 타입(`src/types.zig`): error set은 `.raw` 타입(64비트)이고 `Raw.err_set: ?*ErrorSet`가 이름(정렬된 심볼 id)을 든다.
  `errSetOf`, `isErrorValueType`, `resultErrSet`이 여기에 있다. `Result.err_t`는 `error` 또는 집합 타입이다.
- 선언 · 합 · 결과(`src/sema_type.zig` `reserve_error_set`, `src/sema.zig` `unionErrorSets` · `getErrorResultType` ·
  `registerErrorSet`): 원소가 같은 집합은 `Sema.err_set_map`으로 같은 타입이 된다. 이름 없는 합은 core 모듈 아래의 타입
  심볼이고 이름은 그것을 이룬 이름 있는 집합을 이름순으로 `||`로 잇는다.
- 검사와 변환(`src/sema_err.zig`)
  - `fitTarget`: 사양 4 · 5. `sema_lit.semaFitTarget` 맨 앞에서 부른다.
  - `semaErrorName`: `error.X` · `E.X`, 사양 4 · 6.
  - `checkPropagate`: 사양 7, `sema_stmt.semaPropagateError`.
  - `checkCompareLit`: 사양 9.
  - `joinErrTypes`: 사양 8, `TryCtx.err_t`.
  - `toOpenError`: 출력 · 제네릭 · panic에 넘길 때 쓴다.
  - `switch` 완전성(사양 10)은 `sema_switch.zig`의 `SwitchInfo.init`과 `reportUnhandledErrors`에 있다.
- 컴파일 타임 평가(`src/cte.zig`)는 `.error_union`, 타입 피연산자의 `||`, 대상이 집합인 `error.X`, `E.X`를 다룬다.
- 런타임: 집합 값은 `error`와 같은 심볼이다. 타입 id가 다르므로 id로 `bt.Error`를 가르던 곳(`heap_value.writeValue` ·
  `unbox2`, `debug.write_value`, `bc_gen`의 비교, `meta.type_info`의 `.error`)은 집합도 `error`로 본다.
- 제네릭: `%T`가 집합 값을 받으면 `error`로 묶는다(`sema_func`의 infer 인자 처리). 문자열 보간도 `error`로 바꿔
  출력한다. 집합의 값에서 `error`의 메서드(`err.sym()`)는 `module.accessResolvedSym`이 찾는다.
- 이름 출력(`src/sym.zig` `errSetModuleName`): 다른 모듈의 이름 있는 집합은 모듈 이름을 붙여 쓴다(`json.ParseError`,
  `os.Error`). core의 집합과 main 청크(REPL 세션의 앞선 eval 포함)의 집합은 맨 이름이다. 이름 없는 합도 같은 이름으로
  이어 붙인다(`(ConfigError || json.Error)!int`). `type.name`도 같다.
- 별칭으로 이름을 붙인 합은 그 별칭으로 출력한다(`os.CmdError`, `LoadError!int`, 다른 모듈이면 모듈 이름을 붙임). 원소가
  같은 합에 별칭이 여럿이면 처음 resolve된 별칭을 쓴다(`sema_type.resolve_type_alias`, `ErrorSet.alias`). 최상위 별칭은
  모듈마다 선언 순서로 resolve되므로 결과는 결정적이다. 같은 원소의 합을 별칭 없이 `(A || B)`로 써도 그 별칭으로 나온다.
- 고칠 수 없는 집합(다른 모듈의 집합, 이름 없는 합)에 이름이 빠지면 '`Add them to ...`'라고 하지 않는다. 대신 합을 쓴
  반환 타입 (`(peg.Error || peg.ParseError)!str`)이나 `!else |err|`로 이름을 바꾸라고
  안내한다(`sema_err.isEditableSet`).
- 실패한 세션 컴파일(REPL · LSP)이 선언하거나 만든 집합은 `Compiler.carryFailedCompile`이 `Sema.err_set_map`에서 지운다.
- 문서 생성(`docs/gen-api-json.cy`): 집합은 `kind: "error"`이고 doc 끝에 이름 목록이 붙는다.

### 표준 모듈을 옮기는 법

선언과 내보내기. 모듈 최상위에 문서 주석과 함께 쓴다. `-`를 붙이지 않으면 공개이고 밖에서는 `모듈.이름`이다.

```cy
--| `json.parse`의 오류. ...
type Error error:
    case Syntax
    case TooBig
```

- 함수는 `-> Error!T`로 쓴다. 모듈 안에서는 맨 이름, 밖에서는 `json.Error!T`다.
- 다른 모듈의 집합과 합칠 때는 별칭(`type LoadError = Error || os.Error`)이나 괄호(`-> (Error || os.Error)!T`)를 쓴다.
  괄호 없는 `Error || os.Error!T`는 오류다.
- 본문이 부르는 함수의 집합이 반환 집합에 들지 않으면 `!`가 오류다. 이름을 집합에 더하거나 `!else |err|`에서 바꿔
  돌려준다. 열린 `!T`를 돌려주는 함수(사용자 콜백, `io.Reader` 구현)의 `!`는 닫힌 함수 안에서 언제나 오류이므로
  `!else`로 이름을 고른다.

```cy
n := int.parse(s) !else |err|:
    return error.Syntax          -- ParseIntError를 json.Error의 이름으로 바꾼다.
```

- 열린 `error`를 집합으로 바꾸는 암시 변환은 없다. `switch err:`로 이름마다 돌려주고 `else`에서 대표
  이름(`error.Unknown` 등)을 고른다.
- 값을 돌려주는 함수(`-> Error`, 결과가 아님)도 된다. `os.from_errno` 같은 변환 함수는 `-> Error`로 선언하면 호출자가 그
  값을 바로 `return`할 수 있다.
- `#[bind]` 네이티브 함수: `.cy` 선언의 반환 타입에 집합을 쓰면 된다(`#[bind] fn f() -> Error!int`, 값이면 `-> Error`).
  레이아웃이 `!T`와 같아 Zig 쪽은 바뀌지 않는다. 직접 호출은 런타임에 이름을 검사한다(2026-12-01, 사용자 결정 "런타임
  검사").
  - `bc_emit.push_chk_err_set`이 `call_host` 뒤에 opcode `chk_err_set`을 넣는다. 결과는 오류 case(tag 0)일 때만
    `vm.zCheckErrSet`이 `ErrorSet.has`로 찾고, 집합 밖이면 panic한다('Native function `os.f` returned `error.Foo`, which
    is not in `os.Error`.').
  - 성공 경로에는 opcode dispatch와 tag 비교 한 번이 남는다. host 호출 명령에는 fn 포인터뿐이라, 모든 host 호출에서
    메타데이터를 찾는 안을 피한 것이다.
  - 결과를 버리는 호출 · `-> ?E` · 컴파일 타임 평가는 검사하지 않으므로, 네이티브가 낼 수 있는 이름은 여전히 모두 집합에
    넣는다.
  - 함수 값 · trait로 부르는 경우는 아래 "함수 값으로 부른 `#[bind]`"에 적었다.
  - `cl_future_complete_error`는 `Future[E!U]`에 집합 밖 이름이면 `false`다.
  - 2026-12-01 점검: std · core에 닫힌 집합을 돌려주는 `#[bind]`는 없다(닫힌 집합 함수는 모두 `.cy` 구현).
- trait 메서드와 함수 타입의 반환 집합은 공변이다("변성 (2026-12-01)"). `io.Reader.read`는 열린 `!int`이고, 그것을
  구현하는 `os.File.read(buf [&]byte)` · `write`는 `os.Error!int`다(전에는 사양 12 때문에 `!int`로 남았다).
- 집합 이름은 `<영역>Error`(사양 16). core의 이름(`ParseIntError`, `ParseFloatError`, `Utf8Error`, `EnumValueError`)은
  전역 이름이므로 모듈 집합은 모듈 이름 아래(`os.Error`, `json.Error`)에 둔다.

옮긴 뒤 확인할 것:

- `docs/api.json`을 다시 만든다(`zig-out/bin/cyber docs/gen-api-json.cy`).
- `core.cy`의 줄이 바뀌면 테스트의 `--core:N:` 기대값이 밀린다. `src/test/core/symbols.cy`는 심볼 id를 보므로, 선언
  시점에 새 오류 이름을 심볼로 만드는 집합이 core에 늘면 값이 바뀐다.
- 기존 테스트 중 집합에 없는 이름과 비교하는 분기가 있으면 이제 컴파일 오류다. 그 분기는 원래 죽은 코드였으니 지운다.

### 이번 단계에서 옮긴 것

- `core.cy`
  - `int.parse` 두 오버로드 → `ParseIntError!Self`(`InvalidCharacter`, `Overflow`)
  - `float.parse` → `ParseFloatError!Self`
  - `str.from_utf8` 세 오버로드 → `Utf8Error!str`
  - `@intToEnumResult` → `EnumValueError!T`
  - `Scope.join`은 fiber의 오류를 그대로 넘기므로 열린 `!void`로 둔다.
- `meta.cy`: `meta.enum_from_int` → `EnumValueError!T`.
- `cy.cy`: `cy.eval` → `cy.EvalError!Object`(`EvalError`).
- `io.cy`: 바꾸지 않았다. `Reader.read` · `Writer.write`는 구현마다 오류가 달라(`os.File`, `StrReader`) 열린 `!int`이고,
  사양 12 때문에 구현도 같은 타입이어야 한다. `Scanner.next`는 사용자 콜백(`ScannerNextFn`), `next_line`은 reader의
  오류를 넘긴다. 모두 사양 15의 "밖에서 온 오류를 넘기는 함수"다.

### 리뷰 반영 (2026-11-30)

- 파서: `E!T`는 왼쪽이 타입 이름(`E`, `mod.E`, `(A || B)`)이고 `!` 바로 뒤가 타입의 시작일 때만이다
  (`parser.startsErrorUnionChild` · `startsTypeAt` · `isTypeNameNode`). 값 뒤의 `!`는 언제나 언랩이다(`h()!%2`,
  `g()!?else 'd'`, `g()!?.len()`, `xs![0]`). `E![N]T`도 읽는다. `type E[T Any] error:`는 파싱 오류다.
- `switch`: 집합 · enum 제어의 case 값은 제어와 같은 타입이어야 한다(`sema_switch.semaCaseCond`). 다른 집합 · 상수는
  이름이 집합에 있어야 하고, 정수 · 심볼 · 다른 enum은 타입 오류다. 전에는 컴파일러 panic이거나(집합) 범위 밖
  인덱스(enum)였다.
- `?E` 대상의 `error.X` 리터럴은 `E`의 이름으로 검사하고 값이 된다.
- 비교와 `if` 식의 분기는 넓은 타입으로 맞춘다(`sema_err.joinTypes`, `sema_expr.semaEq` · `semaElseJoin`). 한쪽 집합이
  다른 쪽에 들면 넓은 쪽으로, 아니면 `error`로 맞춘다(결과면 열린 `!T`). 리터럴이 어느 편에 있어도 이름 검사를 한다.
- 오류 값(`error`, 집합의 값)은 결과의 payload 타입이 집합이어도(`B!A`) 언제나 오류 case다. 한때 payload 타입에 맞는
  값을 payload로 넣는 규칙을 두었다. 그러자 `f()!`와 `return err`로 넘긴 실패가 성공(payload)이 되는 문제가 있어
  되돌렸다(사용자 결정, 2026-11-30). `semaPropagateError`는 `fitTarget`을 거치지 않고 오류 case를 바로 만든다.
  `fn f() -> B!A: return A.X`는 오류다.
- `E!%T`는 시그니처의 타입 자리에서만 읽는다(infer 파라미터, `sema_func.inferCtArgs`의 `.error_union`). 식에서 `r!%n`은
  언랩한 값의 나머지다.
- `else if` 사슬: 안쪽 `if`는 바깥 첫 분기의 타입을 join 힌트(`Cstr.join_hint`)로 받는다. 그 타입이거나 그 타입으로
  변환되는 분기(payload, 리터럴)는 그 타입이 되고, 다른 집합의 결과는 넓은 타입으로 맞춘다(`sema_expr.semaJoinBranch`).
  중간 수정에서는 힌트를 아예 넘기지 않았는데, `if (d) open() else if (c) 3 else open()` 같은 error set 없는 코드를 깨서
  고쳤다.
- `error.X == opt`(옵션)도 된다.
- `E!%T`는 파라미터 타입의 바깥(`res A!%T`), `?` 뒤(`?A!%T`), 괄호 합 뒤(`(A || B)!%T`)와 타입 인자 · 원소 타입 안
  (`Box[A!%T]`, `[]A!%T`, `[2]A!%T`, `Box[Box[A!%T]]`)에서 추론한다(2026-12-01).
  - 파서는 타입 안이라는 문맥(`Parser.in_type_args`)에서만 `!%`를 `E!%T`로 읽는다. 이 문맥은 `type_spec`인 항의 대괄호
    인자와 `[`로 시작하는 타입의 원소에서 켜고, 호출 인자에서 끈다. 그 뒤는 기존 `inferCtArgs`의 `.error_union`이
    맡는다.
  - 값 뒤의 `!`는 계속 언랩이다. `Box[f()!]`처럼 타입 자리의 값 언랩은 `cte`의 `.unwrap_res` 오류다.
  - tree-sitter는 중첩 제네릭 안(`Map[str, Box[A!%T]]`의 안쪽)을 아직 식으로 읽는다(ERROR 노드는 아님).
- 닫힌 함수 타입 파라미터(`f fn(int) -> A!%U`)에 반환 타입 없는 식 람다를 넘기면 람다가 열린 `!U`라 맞지 않았다(사양
  11). 2026-12-01부터 람다가 본문의 집합을 돌려주므로 맞는다.
- `Result[T, E]`의 `E`는 `error`나 집합이어야 한다(`sema_type.resolveResultType`).
- 스크립트가 core 집합과 같은 이름의 타입을 선언하면 core 쪽을 `core.ParseIntError`로 쓴다(`sym.errSetModuleName`).
- 'Did you mean'은 편집 거리가 이름 길이의 절반보다 작을 때만 낸다.
- 실패한 세션 컴파일이 선언한 별칭은 이전 합의 표시 이름에서 지운다(`carryFailedCompile`).
- `type.of(if ...)`가 결과의 관리 값을 새게 하던 것은 2026-12-01에 고쳤다(F-248). `type.of`가 식을 버릴 때 `if` 식의
  숨은 지역 변수가 파괴되지 않았다. 이제 `type.of`의 식은 `if false` 블록 안에서 검사만 한다.
- 괄호로 감싼 안쪽 `if`(`else if (c) (if (d) so() else 'x')`, `else (if ...)`)도 바깥 `if`의 분기와 타입을
  맞춘다(2026-12-01, Fable 최종 리뷰의 비차단 메모). `semaElseJoin` · `semaJoinBranch`가 `.group`을 벗기고
  `.if_expr`인지 본다(`sema_expr.ungroup`).

## 변성 (2026-12-01)

사용자 결정(2026-12-01): 사양 11 · 12를 다시 열어 반환 타입만 공변으로 하고, 식 람다는 본문의 집합을 그대로 쓴다.

- 반환 공변: 함수 `from`이 함수 타입 `to` 자리에 들어가려면 파라미터 · `extern` · `scope` 파라미터가 같아야 한다. 반환
  타입은 같거나 `E1!T` → `E2!T`(E1 ⊆ E2, 닫힌 → 열린 포함), 오류 값 `E1` → `E2`이어야 한다(`sema_err.sigFits` ·
  `retFits`). 레이아웃이 같아 값은 그대로이고 타입만 바뀐다(bitcast). 적용한 곳은 다음과 같다.
  - 함수 심볼을 함수 타입 자리에 둘 때(`sema_call.sema_func_sym`)
  - 함수 포인터 · `Func` · `&OpaqueFunc` 변환(`sema_lit.semaFitTarget`)
  - trait 구현 찾기(`types.Type.get_trait_method_impl`). `Dyn` 호출은 trait의 반환 타입으로 받으므로 구현이 더 작은
    집합을 돌려줘도 맞다. 제네릭 `T Trait` 호출은 구현의 타입을 쓴다.
- 파라미터는 불공변이다. 반공변(`fn(AB!int)`를 `fn(A!int)` 자리에)은 건전하지만 열지 않았다. 결과가 파라미터인 일이
  드물고, 오버로드 맞추기를 단순하게 두기 위해서다.
- 다른 타입 안의 집합(`[]A!T`, `Box[A!T]`, `?` 밖의 컨테이너)은 불공변이다. 컨테이너는 쓰기도 하므로 공변이면 집합 밖
  이름이 들어간다.
- 식 람다(`semaLambdaInferRetBody`): 본문 타입이 닫힌 결과면 그대로 반환 타입이다. 본문의 `!`로 결과가 되는 람다는
  지금처럼 열린 `!U`다(`!`들의 집합 합은 추론하지 않음).
- 같이 고친 것: 지역 변수 `^T`를 `^Dyn[Trait]`로 바꾸는 `semaFitTarget`의 `.ref_trait`가 `semaOwn` 없이 참조를 감싸 이중
  해제였다 (F-249, 변성 테스트를 쓰다 발견).

## 점 리터럴 · 빠진 case · `else` 힌트 (2026-12-02)

사용자 결정(2026-12-02, 모두 권고안): error set이 enum처럼 `switch`에서 편하게 쓰이도록 점 리터럴을 열고,
편집기(Neovim의 `vim.lsp.buf.code_action()`)에서 고칠 수 있는 fix를 붙인다.

- 점 리터럴 `.X`: 대상이 닫힌 집합이면 `error.X`다. 변수 · 인자 · 필드 · `==` 오른쪽 · `case` · `?E` · `E!T`의
  `return`에서 쓸 수 있다 (`sema_expr`의 `.dot_lit`, `case`는 `cte.evalExpr`의 `.dot_lit`). 집합에 없는 이름은
  `error.X`와 같은 오류이고 문구는 쓴 꼴을 따른다('`.NotFoud` is not in ... Did you mean `.NotFound`?').
- 열린 `error` · `!T`에서는 추론하지 않는다. 어떤 이름이든 받으므로 오타를 잡지 못하기 때문이다. 오류는 'Can not infer
  `.X` from an open `error` ...'이다.
- `E!T`: `E`의 이름이면 오류 값이고, `T`(enum · choice · struct의 멤버)의 이름이면 payload다. 둘 다면 모호함 오류로
  `error.X`나 `T.X`를 쓰게 한다. `?T`처럼 payload를 먼저 보는 안, 오류를 먼저 보는 안은 고르지 않았다. 열린 `!T`의
  payload 추론(`return .point` in `!Shape`)도 이때 같이 열렸다(전에는 'Can not infer symbol').
- 빠진 case: enum · choice도 error set처럼 빠진 이름을 나열한다(전에는 'Unhandled cases in `switch`.'). 보고에는 마지막
  case 뒤에 `case .X:` + `panic('TODO')`를 넣는 fix를 싣는다(`sema_switch.missingCasesFix`). 들여쓰기는 마지막 case와 그
  본문을 따르고, 식 case면 `case .X => panic('TODO')`를 넣는다. rust-analyzer의 "Fill match arms"와 같은 자리다.
- fix 제목: `ReportFix.title` · C API `CLReport.fix_title`을 더했다. 비면 LSP가 전처럼 "Change to `...`"라 부른다.
- 닫힌 집합의 `else` 힌트: 이름 일부를 받는 `else`는 허용한다(오류 아님). 다만 집합에 나중에 이름이 늘면 조용히 그리로
  간다.
  - 컴파일러가 `CL_HINT_SWITCH_ELSE`(범위는 `else` 키워드, detail은 받는 이름들)를 남긴다. LSP는 hint(severity 4)와
    `else` → `case .A, .B`로 바꾸는 fix를 낸다. 본문은 그대로 남는다.
  - clippy `wildcard_enum_match_arm`과 비슷하지만 기본으로 켜고 수준을 hint로 낮췄다.
  - `else`가 받는 이름이 셋 이하일 때만 낸다(사용자 결정, 2026-12-02, `sema_switch.max_else_hint_names`). 큰
    집합(`os.Error`)의 몇 이름만 다루고 나머지를 `else`로 넘기는 꼴이 흔하고, 그때 fix가 이름 십수 개를 늘어놓기
    때문이다.
- enum · choice의 `else`에는 내지 않는다(사용자 결정, 2026-12-02): enum은 대개 자기 코드 안의 상태라 바깥에서 case가
  늘지 않고, case가 많은 enum(토큰 종류 등)의 `else`는 정상적인 쓰임이다. clippy도 기본으로 끈다. 필요해지면 같은 개수
  제한으로 연다.
- choice의 빠진 case fix는 캡처를 넣지 않는다(사용자 결정, 2026-12-02): 캡처는 선택이고, 본문이 `panic('TODO')`라 넣으면
  바로 안 쓰는 이름 경고가 붙는다.

## 리뷰 (2026-11-30 ~ 12-01)

코드가 끝난 뒤 Fable 5.2 서브에이전트가 읽기 전용으로 네 번 리뷰했다(사용자 요청). 구현자에게 결론을 주지 않고 사양 ·
코드만 주었다.

- 1차: 닫힌 집합에 밖의 이름이 들어가는 soundness 구멍은 찾지 못했다(캐스트, 제네릭, 클로저, `try`, `spawn`, 참조 · 옵션
  넓히기). 다음 7건을 확정했다.
  - `switch` case의 타입을 검사하지 않아 나는 panic
  - 값 뒤 `!%` · `!?`의 파서 회귀(0.5.4에서 되던 식)
  - `?E` 리터럴 거부
  - 방향에 따라 다른 비교
  - `E![N]T`
  - `B!A` payload
  - 문서 · 이름 제안 nit
- 2차: 6건의 수정을 확인했다. 1차 수정의 `B!A` payload 규칙이 `!` 전파의 실패를 성공으로 바꾸는 버그를 찾아 규칙을
  되돌렸다.
- 3차: `else if` 수정이 error set 없는 `if` 식을 깨는 회귀를 찾았다(`if (d) open() else if (c) 3 else open()`).
- 4차: 차단할 문제는 없었다. error set 없는 `if` 식 50여 개의 출력이 0.5.4와 같았다.
- LSP 경로와 Windows 분기는 실행으로 확인하지 못했다(읽기만 함). Windows는 릴리스 CI 빌드가 확인한다.

## 집합 infer 파라미터 `%E!%T` (2026-12-05)

사용자 결정(2026-12-05, "오류 집합이 무너지면 안 된다"): 사양 13을 다시 연다. 계기는 `retry` 모듈(전 `schedule`,
`project_schedule.md`)이다. `retry(policy, op fn() -> !%T) -> !T`가 `http.Error!Response`를 열린 `!Response`로 넓혔다.
그래서 `retry_if`의 `err == error.TimedOt` 오타를 잡지 못했고, 닫힌 함수가 결과를 `!`로 넘기지 못했다. "추천" 절
5번("`map` 같은 예제에서 필요가 보이면 연다")이 말한 그 예제다.

- 표기: 타입 자리에 `%E!%T`로 쓴다. `E`는 결과 인자의 집합이고, 열린 `!T`면 `error`다. 묶인 뒤로는 다른 타입처럼
  쓴다(`-> E!T`, `when fn(E) -> bool`). Kotlin · Swift처럼 "오류 타입 파라미터 하나"이고, 합집합 추론(`E1 || E2`)은
  없다.
- 파서: `parser.isTypeNameNode`가 `infer_param`을 받아 `%E!`가 `error_union`이 된다(`startsErrorUnionChild`는 원래대로
  타입 자리에서만).
- 추론: `sema_func.inferCtArgs`의 `.error_union`이 `err`가 `infer_param`이면 `Result`의 둘째 파라미터로 묶는다.
  `firstInferParam` · `sema_type.findInferParams`도 `err`를 본다.
- lambda: `E`를 묶는 인자보다 뒤에 오는 매개변수의 lambda에서는 `|err|`의 타입이 `E`로 정해진다. 앞에 오는 매개변수의
  lambda는 지금 규칙대로 타입을 알 수 없다(lambda 매개변수 타입은 앞 인자로 정한다). 그래서 `retry.run_if`는
  `(policy, op, when)` 순서다. `evalParamTypeHint`는 아직 묶이지 않은 `%E`를 `Infer` 자리표시자로 둔다. 그래서
  `sema_err.resultType` · `sema_type.resolveResultType`이 `Infer`를 오류 타입으로 받는다. 그 자리표시자가 lambda
  매개변수에 남으면 기존 `usesInferPlaceholder` 오류가 난다.
- 값만 돌려주는 lambda(`|_| 3`)는 `!%U` 자리와 같이 열린 `!U`로 감싼다(`sema_func.inferRetForm`의 `.error_union`). 빈
  집합 타입이 없어서이고, 실패하지 않는 함수이니 값에는 차이가 없다. 블록 lambda의 `return error.X` · `!`도 지금처럼
  열린 `!U`다.
- 별칭: `type Op[E Any, T Any] = fn() -> E!T`의 `f Op[%E, %T]`도 묶는다(`.error_union`의 `err`가 별칭 파라미터면
  따라감). 값만 돌려주는 lambda를 별칭 자리에 넘기는 것은 `!%U`처럼 안 된다(`inferRetForm`은 별칭 안을 보지 않음,
  예전부터의 한계).
- 함수 타입의 매개변수 자리: `fn(%E!int)` · `fn(A!%T)`를 타입으로 읽는다(`parser.parseFuncParam`의 `errorUnionAfter`).
  전에는 `fn(%E!int)`가 이름 `%E`와 타입 `!int`인 매개변수로, `fn(A!%T)`는 `A!`(언랩)과 `%T`로 읽혀 틀린 오류가 났다.
- `Infer` 자리표시자는 힌트 평가 중에만 오류 타입으로 받는다(`Chunk.infer_hint`). 사용자가 `Infer!int`를 쓰면 전처럼
  'must be an error set' 오류다. 첫 구현은 언제나 받아서 `reportErrTypeMismatch`의 null panic을 냈다(Fable 리뷰).
- `when`처럼 `E`를 쓰는 매개변수에 이름 있는 함수를 넘기면 그 집합이 정확히 맞아야 한다(매개변수 불공변, 사양 12의
  개정). `fn(e error) -> bool`은 `fn(Fail) -> bool` 자리에 맞지 않는다. 문서에 적었다.
- 시험: `types/error_set_infer_param.cy`, `types/error_set_infer_placeholder_error.cy`,
  `modules/retry_error_set_error.cy`.

## 함수 값으로 부른 `#[bind]` (2026-12-11, findings O-15)

`#[bind]` 함수를 함수 값으로 부르면 집합 검사가 없었다. `f := host.check; f('gone')`은 집합 밖 이름을 `host.Err` 값으로
흘렸고, `else` 없는 `switch`가 호스트를 abort시켰다. 호출 자리가 피호출자를 모르기 때문이다(higher-order cast, Findler ·
Felleisen 2002).

- `call_ptr` · `call_union` · `call_trait` 뒤에, 시그니처의 반환이 닫힌 집합(`E`, `E!T`)이면 `chk_err_set`을 붙인다
  (`bc_emit.push_chk_err_set_dyn`). mode 비트 2가 서면 피연산자는 `*cy.Func`가 아니라 반환 타입이다. 결과를 버리는
  호출은 뺀다.
- panic 문구는 'A native function called through a function value or a trait returned `error.Foo`, which is not in
  `mod.Error`.'이다. 피호출자 이름은 모른다.
- 스크립트 함수는 컴파일러가 집합을 지키게 하므로 검사는 늘 통과한다. 비용은 `E!T`의 성공 경로면 dispatch와 tag 비교
  하나, `-> E`와 오류 case면 `zCheckErrSet`의 집합 찾기까지다. std · core에서 붙는 곳은 `retry`의 콜백 호출뿐이다.
- 공변(`fn() -> Sub`를 `fn() -> Wide`로 받음)이면 넓은 집합으로 검사하는데, `switch`도 그 정적 타입으로 하므로 충분하다.
- 검사하는 반환은 집합 자체나 그것의 result(`E`, `E!T`)뿐이다. 다른 타입 안의 집합(`?E`, 필드, `[]E`, `P!E`의 payload)은
  직접 호출과 같이 검사하지 않는다.
- 버린 안은 둘이다. 함수 값을 만들 때 검사 thunk로 감싸는 안(08장 Q4 (b))은 VM 함수를 합성해야 하고 값의 동일성(`==`)이
  바뀐다. host 호출마다 fn 포인터로 메타데이터를 찾는 안은 모든 host 호출에 비용이 든다.

