# error set 타입 (2026-11-30, 결정 · 구현 중)

## 계기

effect 시스템 논의(effect.ts의 `Effect<A, E, R>`)에서 나왔다. E 채널(타입 있는 오류)은 error set이 그 자체이고, R 채널을 언어로
들일 때(암시적 context 파라미터) 풀어야 할 질문(합집합, 추론, 다형성, 시그니처에 싣기)이 error set과 같다. 작은 쪽에서 먼저 정하고
R은 그 규칙을 다시 쓰기로 했다. 사용자가 KotlinConf에서 본 Kotlin rich errors(`error class`) 강연을 참고로 들었다.

매뉴얼의 `error` set 타입은 2026-11-24 Planned 정리(`project_planned_features.md`)에서 남기기로 한 항목이다.

## 지금 (0.5.4, 실측)

- `error`는 심볼 하나다(`core.cy`의 `#[bind] type error`, `error :: @init(val symbol)`). `error.X` 리터럴은 sema가 이름을 전역
  심볼 표에 넣고 그 id를 상수로 만든다(`sema_expr.zig`의 `.error_lit`). Zig의 전역 error set과 같은 모양이다.
- `!T`는 choice다. 필드는 `i64` 태그와 payload, case는 `error`(payload `error_t`)와 `result`(`sema_type.zig` `resolveResultType`).
  어떤 함수가 어떤 오류를 낼지는 타입에 없다.
- payload는 없고, 두지 않기로 했다(2026-11-24). 실패의 내용은 struct · choice를 돌려주거나 호출자가 넘긴 `Diag`를 채운다
  (`json.parse(s, &&diag)`).
- OS 오류 이름은 고정 어휘로 정리됐다(`project_os_error_names.md`, 0.4.16).
- 표준 모듈 `.cy`가 쓰는 이름은 41개다. 많은 순으로 `Range` 61, `Syntax` 54, `InvalidArgument` 26, `TooBig` 21, `Format` 21,
  `NotFound` 17, `Overflow` 14, `TimedOut` 10, `Unknown` 9, `Unicode` 9, `Type` 8, `ExitStatus` 7.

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

- 오타 난 이름, 그 함수가 내지 않는 이름과의 비교가 컴파일된다. 분기는 조용히 죽은 코드가 된다.
- `switch err:`는 언제나 `else`가 필요하다. 함수가 새 오류를 내기 시작해도 호출자는 알 수 없다.
- 문서(`docs/api.json`)는 오류를 설명문으로만 적는다('Gives `error.InvalidCharacter` or `error.Overflow`.').
- tars-agent에서는 모델이 쓴 스크립트가 오류 이름으로 분기하므로 위 두 구멍이 곧 품질 문제다.

## 다른 언어

| 언어 | 오류 값 | 집합 표기 | 추론 | 합치기 · 좁히기 | 고차 함수 · 제네릭 | 데이터 |
| --- | --- | --- | --- | --- | --- | --- |
| Zig | 전역 정수 태그 | `error{A, B}`, `E!T`, 열린 `anyerror` | `!T` 반환이면 본문에서 추론 | `E1 \|\| E2`, 부분집합이면 암시 변환 | 함수 포인터 · 재귀에서 추론이 안 되어 명시하거나 `anyerror` | 없음. `Diagnostics` 인자 관용구 |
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

- 오류 타입은 상위 타입 · 인터페이스 · 제네릭 파라미터를 가질 수 없다. 그래서 오류끼리는 언제나 서로소이고 union이 평평하게
  유지된다. 모두 숨은 추상 클래스 `Error`를 상속하고 `equals` · `hashCode` · `toString`이 생성된다.
- union에는 오류가 아닌 타입이 많아야 하나이고 맨 왼쪽에 둔다. `String? | E`는 되고 `String | E?`는 안 된다. 반환 타입뿐 아니라
  파라미터 · 지역에도 쓴다.
- 기존 `?.` · `?:` · `!!`은 오류로 넓히지 않았다. `Any?`로 흘러 들어온 오류에서 기존 코드의 동작이 조용히 바뀌기 때문이다.
  대신 `|.`(오류면 그대로 두고 아니면 호출)와 라이브러리 함수 `ifError { return it }`, `throwIfError()`를 둔다.
- Rust `?` 같은 자동 전파 연산자는 아직 없다(탐색 중).
- 제네릭은 union 하나에 `Error`로 묶인 타입 파라미터 하나만 허용한다(`fun <E : Error> foo(arg: String | E)`). 추론을 다항
  시간으로 묶기 위해서다.
- 버린 안: checked exception(고차 함수와 합성이 안 됨), `kotlin.Result`(파라미터 하나, sealed 아님), sealed 계층(래퍼가
  장황하고 API마다 계층이 반복됨), `Either`(boxing이 부분 타입을 깸), effect 시스템(무겁고 한 가지 스타일을 강요), 완전한 union 타입.
  Zig error union을 가장 가까운 선례로 들고, 다른 점은 데이터를 싣는 것이라고 적었다.

Cyber에서 읽을 점:

- Kotlin이 `error class`를 평평하게 만든 이유(합집합 정규화, 추론 비용)는 Cyber의 이름뿐인 오류가 이미 가진 성질이다. Cyber의
  `error.X`는 처음부터 서로소이고 상위 타입이 없다.
- Kotlin에서 Cyber에 없는 것은 데이터다. Cyber는 이것을 `Diag` 인자로 풀었다. 둘의 차이는 아래 질문 6이다.
- Kotlin이 아직 못 정한 자동 전파(`?`)를 Cyber는 `!` · `!else` · `try`로 이미 가졌다. error set은 이 연산자들에 검사만 더하면 된다.

## 설계 질문

### 1. 표현: 정적 타입으로만 둘 것인가

후보: error set은 컴파일 타임 타입이고 런타임 값은 지금의 심볼 그대로 둔다. `E!T`는 `!T`와 레이아웃이 같다.

- 장점: VM · 바이트코드 · `Future` · `spawn`(오류는 심볼이라 언제나 보낼 수 있음) · FFI에 손대지 않는다. 비용이 sema에 모인다.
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
  비트 AND), 홑 `|`는 연산자가 아니라 캡처 `|err|` · 람다 `|a, b|` · `if opt |v|:` · `scope |s|`의 구분자다. 아래 "합치기 연산자".
- 익명 집합 `error{...}`을 둘지. Kotlin은 `typealias`로만 이름을 붙인다. 두면 작은 함수가 편하고, 안 두면 표면이 작다.
- case 값은 지금의 `error.X`와 같은 심볼이어야 한다. 그래야 `FsError.NotFound == error.NotFound`이고 두 집합이 같은 이름을
  가져도 하나로 합쳐진다(Zig와 같음). 집합은 이름의 묶음이지 새 이름 공간이 아니다.

### 3. 검사 규칙

- `return error.X`: 반환 타입이 닫힌 집합이면 `X`가 집합에 있어야 한다.
- `!` 전파: 피호출자의 집합이 호출자의 집합에 포함돼야 한다. 아니면 빠진 이름을 대는 컴파일 오류.
- 부분집합 변환: `E1!T` → `E2!T`(E1 ⊆ E2), 닫힌 → 열린 `!T`은 암시적. 열린 → 닫힌은 오류.
- `err == error.X`와 `switch err`: `err`의 집합에 없는 이름과 비교하면 오류(위의 오타 구멍을 막음). 닫힌 집합의 `switch`는
  모든 case를 다루면 `else`가 필요 없고, 다루지 않은 case가 있으면 오류.
- `!else |err|`와 `try ... else |err|`의 `err` 타입: 본문의 `!`들이 낸 집합의 합.

### 4. 추론

- 선언된 함수: 적은 대로 쓴다. Zig처럼 `!T` 본문에서 집합을 추론하는 것은 호출 순서 · 재귀 · 함수 값에서 문제가 생긴다(Zig가
  `anyerror`로 물러나는 곳). 후보: 추론하지 않고 `!T`는 지금처럼 열린 집합으로 둔다.
- 식 람다: 지금도 본문의 `!`에서 `!U`를 추론한다. 같은 자리에서 집합까지 추론할지.
- `try` 블록 · `!else`의 `err`: 지역적이라 추론해도 비용이 작다(3의 마지막 줄).

### 5. 고차 함수 · 제네릭 · trait

- `map(items, f fn(T) -> %E!%U)`처럼 infer 파라미터로 집합을 묶을지. Kotlin과 Swift는 모두 "오류 타입 파라미터 하나"로
  제한했다.
- trait 메서드 시그니처에 집합을 실으면 구현과 fake가 같은 오류만 낼 수 있다. effect 논의에서 서비스 trait의 계약이 된다.
- `Future[E!T]`, 함수 타입 `fn(str) -> E!int`의 변성(부분집합이면 대입 가능한지).

### 6. 데이터

Kotlin과 effect.ts는 오류에 데이터를 싣는다. Cyber는 2026-11-24에 payload를 두지 않기로 했다.

- 지금대로: 집합은 이름만. 데이터는 `Diag` 인자나 결과 choice로. 레이아웃이 바뀌지 않는다.
- 다시 열기: `case NotFound(path str)`처럼 payload를 두면 `!T`가 크기가 다른 payload와 관리형 값을 담아야 한다. `!T`의
  레이아웃, `Sendable`, 비교, 출력이 모두 바뀐다. 이것은 error set과 따로 결정할 일이다.

### 7. 옮기기

- 표준 모듈의 시그니처에 집합을 붙이는 일이 가장 크다. `os`(고정 어휘가 있어 바로 `os.Error`가 됨), `int.parse`
  (`InvalidCharacter` · `Overflow`), `json` · `toon` · `peg` · `regex`(`Syntax` · `Range` 등).
- 열린 `!T`를 그대로 허용하므로 스크립트는 깨지지 않는다. 닫힌 집합을 쓰는 표준 함수를 부르던 코드에서 집합에 없는 이름과
  비교하던 분기만 새로 오류가 된다. 그것은 원래 죽은 코드였다.
- `docs/api.json` · `api.html`이 집합을 보여 주게 한다. tars-agent 프롬프트 · 스펙(`08-cyber-implementation.md`)에 반영한다.

## 추천 (검토자 의견, 결정 아님)

- 1: 정적 타입으로만 둔다. 런타임은 그대로.
- 2: 이름 있는 집합 `type E error:`와 `E!T`, 열린 `!T` 유지. 합치기와 익명 집합은 첫 단계에서 빼고 표준 모듈을 옮기면서 필요를
  잰다.
- 3: 위 규칙 전부. 이 기능의 효용 대부분이 여기에 있다(오타 차단, 완전성, 전파 검사).
- 4: 선언된 함수는 추론하지 않는다. `!else` · `try`의 `err`만 지역적으로 좁힌다.
- 5: 첫 단계는 trait 메서드 · 함수 타입에 닫힌 집합을 그대로 쓰는 것까지. 집합 infer 파라미터(`%E`)는 `map` 같은 예제에서
  필요가 보이면 연다. effect R 채널의 다형성 결정과 함께 본다.
- 6: 데이터는 지금 결정대로 싣지 않는다.

## 결정할 것

1. 위 추천의 1~6을 그대로 받을지.
2. 합치기 연산자를 `||`로 할지 `|`로 할지, 첫 단계에 넣을지.
3. 첫 단계에서 옮길 표준 모듈 범위(`os`와 `int.parse`만, 또는 전부).

## 출처

- Kotlin: [KEEP-0441 motivation](https://github.com/Kotlin/KEEP/blob/main/proposals/KEEP-0441-rich-errors-motivation.md),
  KEEP-0462(같은 디렉터리의 `KEEP-0462-rich-errors.md`), [KEEP discussion #447](https://github.com/Kotlin/KEEP/discussions/447).
- Swift: [SE-0413 Typed throws](https://github.com/apple/swift-evolution/blob/main/proposals/0413-typed-throws.md),
  [클로저 추론 제한 스레드](https://forums.swift.org/t/typed-throws-do-not-infer-type-in-generic-type-throwing-functions/79036).
- Roc: [Zulip, tag union 합치기](https://roc-lang.github.io/zulip-export/stream/395097-compiler-development/topic/combining.20tags.html).
- Zig · Rust · effect.ts: 일반 지식, 이번에 다시 확인하지 않음.

## 합치기 연산자 (2026-11-30, 검토자 추천: `||`)

사실(매뉴얼 연산자 표, `src/parser.zig`):

- `||`는 비트 OR 중위 연산자, `&&`는 비트 AND다. 논리 연산은 `and` · `or` · `not`이다.
- 홑 `|`는 중위 연산자가 아니다. 캡처와 람다 파라미터를 감싸는 구분자다(`!else |err|`, `if opt |v|:`, `|a, b| a + b`,
  `scope |s|`).
- 타입은 식 파서로 읽는다. `!T`는 전치 `!`(`.lnot`)를 타입 자리에서 결과 타입으로 해석한 것이다(`parseTightTerm`).

추천 `||`, 이유:

1. 새 연산자가 아니다. 이미 있는 비트 OR를 타입 피연산자에서 집합 합으로 해석한다. 오류 이름 집합을 비트 집합으로 보면 뜻이
   같고, `!`가 값에서는 not, 타입에서는 결과 타입인 것과 같은 방식이다. Zig도 error set 합에 `||`를 쓴다.
2. `|`를 중위 연산자로 만들면 구분자와 부딪친다. `if opt |v|:`는 `opt | v`로, `f() !else |err|:`의 앞부분도 연산으로 읽힐 수
   있다. 파서가 문맥으로 가를 수는 있어도 사람과 모델이 읽기에 모호하다. Kotlin은 `|x|` 구분자가 없어 `|`를 쓸 수 있었다.
3. `|`는 일반 union 타입(`str | int`)을 기대하게 한다. Cyber의 집합 합은 오류 이름끼리만 되는 연산이라 다른 기호가 그 한계를
   드러낸다.

비용과 정할 것:

- `E!T` 중위 표기와의 우선순위. Zig에서 `A || B!T`는 `A || (B!T)`로 읽혀 흔한 함정이다. 추천: 합은 별칭으로 이름을 붙이고
  (`type LoadError = FsError || ParseError`), 반환 타입에서는 괄호를 쓰게 한다(`(FsError || ParseError)!Config`). 괄호 없는
  `A || B!T`는 괄호를 쓰라는 컴파일 오류.
- 피연산자가 error set이 아닌 타입이면(`int || FsError`) 컴파일 오류.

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

1. `type E error:` 본문은 `case Name` 줄들이다. 빈 집합과 같은 이름 두 번은 오류. case는 지금의 `error.Name`과 같은 심볼이라
   `FsError.NotFound == error.NotFound`이다. 집합은 이름의 묶음이고 새 이름 공간이 아니다.
2. `||`: 피연산자가 둘 다 error set 타입이면 합집합 타입이다. 같은 이름은 하나로 합쳐지고, 원소가 같은 집합은 같은 타입으로
   본다(순서 무관). 피연산자가 error set이 아니면 컴파일 오류.
3. `E!T`: 결과 타입에 집합을 붙인다. 레이아웃 · 런타임 값은 `!T`와 같다(집합은 정적 정보뿐). 괄호 없는 `A || B!T`는 괄호를
   쓰라는 컴파일 오류.
4. error set 타입 `E`의 값: `E.Name`, 그리고 `E` 자리에 오는 `error.Name`(Name ∈ E). `E` → `error`는 암시 변환, `E1` → `E2`는
   E1 ⊆ E2일 때 암시 변환. `error` → `E`는 컴파일 오류.
5. 결과 변환: `E1!T` → `E2!T`(E1 ⊆ E2), `E!T` → `!T`는 암시. `!T` → `E!T`는 오류.

검사:

6. `E!T`를 돌려주는 함수에서 `return error.X`는 X ∈ E여야 한다. `return err`는 `err`의 집합이 E에 들어야 한다(열린 `error`면 오류).
7. `f()!`의 전파: 호출한 함수가 `E!T`를 돌려주는 함수 안이면, `f`의 집합 ⊆ E. `f`가 열린 `!U`면 오류. 열린 `!T` 함수 안,
   main 블록(panic)은 지금과 같다.
8. `!else |err|`의 `err`는 결과의 집합 타입(열린 결과면 `error`). `try ... else |err|`의 `err`는 본문 `!`들의 집합의 합이고,
   하나라도 열린 결과면 `error`.
9. `err == error.X` · `!=`: `err`가 집합 타입이면 X ∈ 집합이어야 한다(오타와 죽은 분기를 막는다).
10. `switch err`: 집합 타입이면 `case error.X` · `case E.X`의 X가 집합에 있어야 하고, 모든 이름을 다루면 `else`가 필요 없다.
    다루지 않은 이름이 있고 `else`가 없으면 빠진 이름을 대는 오류.

그대로 두는 것:

11. 선언된 함수의 집합은 추론하지 않는다. 식 람다는 지금처럼 열린 `!U`를 추론한다.
12. 함수 타입 · trait 메서드는 집합까지 같아야 맞는다(지금의 "반환 타입이 같아야 함" 규칙). 부분집합 변성은 열지 않는다.
13. 집합 infer 파라미터(`%E`)는 없다. 제네릭 코드(`%T`가 결과)는 `E!T`를 `!T`와 같이 다룬다(`meta.is_result_error` 등).
14. payload는 없다.

표준 모듈:

15. 공개 `-> !T` 함수는 실패 경로가 정해져 있으면 닫힌 집합을 쓴다. 사용자 콜백 등 밖에서 온 오류를 그대로 넘기는 함수만 열린
    `!T`로 두고 문서 주석에 이유를 적는다.
16. 이름은 모듈이 내보내는 이름 있는 집합으로 묶는다(`<영역>Error`). OS 호출은 `from_errno`가 고정 어휘 전체로 옮기므로
    `os.Error`(고정 어휘 전체)를 쓴다. 집합마다 문서 주석을 단다.
