# branded type(newtype) 지원 검토 (2026-11-30, 결정 · A와 B 구현, 0.5.4)

## 요약

왜 필요한가: 같은 표현(`int`, `str`, `float`)의 값을 섞어 쓰는 실수를 컴파일 타임에 막는다. 인자
순서(`transfer(to, from)`)나 단위 (m와 ft)를 틀리는 것, 검사하지 않은 입력이 들어오는 것이 그런 실수다. 또 검사를 거친
값을 타입으로 남기므로(parse, don't validate) 함수가 다시 검사하지 않아도 된다.

무엇을 쓰나(0.5.4):

```cy
type UserId(int)                 -- 이름 없는 필드 하나 = newtype. 필드 이름은 `0`
type Email(-str)                 -- private 필드: 다른 모듈은 그 모듈의 함수로만 만들고 읽는다
type Title(use str)              -- 감싼 타입의 메서드를 물려받는다
type Meters(float):
    with Ops[`+`, `-`, `<`]      -- 수 newtype이 필드 타입의 연산자를 골라 갖는다
```

- 값은 `UserId{5}`로 만들고 `u.0` 또는 `int(u)` · `float(m)` · `str(n)`으로 읽는다. 출력은 `UserId{5}`이다.
- `==`와 `Map` 키는 선언 없이 된다(필드 비교 · 필드 해시).
- `with Ops[...]`에 적은 연산자만 열린다. 두 피연산자가 같은 newtype이어야 하고, 산술은 newtype을, 비교는 `bool`을
  돌려준다. `-`는 단항 `-a`도 연다. 적지 않은 연산자, 맨 `with Ops`, 다른 타입과 섞기는 컴파일 오류다.
- 다른 피연산자 타입이 필요한 연산(길이 × 수)은 메서드로 선언한다(``fn (Meters) `*`(k float) -> Meters``).

언제 무엇을 쓰나:

| 쓰임 | 예 | 선언 |
| --- | --- | --- |
| 키 · 비교만 하는 id | `UserId`, `OrderId` | `type UserId(int)` |
| 검사를 거친 값 | `Email`, `Slug` | `type Email(-str)` + 그 모듈의 `parse` · 읽기 메서드 |
| 순서만 있는 값 | `Rank`, `Version` | `with Ops[`<`]`, 코드가 `>`를 쓰면 `>`도 |
| 단위가 있는 양 | `Meters`, `Cents` | 단위를 지키는 연산자만 `with Ops`에, 배율은 메서드 |
| `str` 메서드가 필요한 글 | `Title` | `type Title(use str)` |

프로그램 경계(입력, JSON, DB)에서 한 번 newtype으로 만들고 안쪽에서는 newtype으로 넘긴다. 바깥으로 낼 때만 `.0` ·
`int(u)`로 푼다.

어떻게 구현했나(자세한 것은 아래 "구현"):

- parser가 `(` 타입 하나 `)`를 이름 `0`인 필드로 읽고, `.0`을 멤버로 받는다.
- core의 수 · `str` 변환이 newtype의 필드를 돌려준다.
- `with Ops[...]`는 trait 구현이 아니다. 이름이 core의 표지 `Ops`로 풀리면 연산자 목록으로 읽어 타입에 비트로 남기고,
  sema가 `a + b`를 `T{a.0 + b.0}`로 낮춘다.
- `Map` 키는 core `AutoHash`가 struct 필드를 해시한다.

아래는 검토 순서대로의 기록이다.

사용자가 "cyber lang에서 branded type 기법을 사용할 수 있나?"라고 물었고, 이어서 "장단점 조사, 큰 비용 없이 구현
가능하다면 타입 선언을 확장하는 디자인 추천"을 요청했다. branded type은 표현(`int`, `str`)이 같은 값을 서로 섞이지 않는
타입으로 나누는 기법이다(`UserId` · `OrderId`, `Meters` · `Seconds`, 검증을 거친 `Email`).

## 검토 시점에 되던 것 (0.5.3 + 2026-11-30 수정)

필드 하나짜리 tuple이 newtype이다. 타입은 이름으로 구분되므로 `find(OrderId{1})`은 'Expected argument `UserId`, found
`OrderId`' 오류다.

```cy
type Email(-v str)                 -- private 필드: 다른 모듈은 parse로만 만든다

fn Email :: parse(s str) -> ?Email:
    if s.index('@') == none: return none
    return Email{s}

fn (&Email) text() -> str:
    return self.v
```

- 값 타입이라 힙 할당이 없다. `==`(필드 비교) · `print` · `sort_by_key` · `@init`(`UserId(5)`) · 연산자 메서드가 된다.
- `type X = T`는 별칭이라 브랜드가 아니다. `type X int`(distinct) 문법은 없다.
- 이 검토 중에 결함 둘을 고쳤다. 하나는 다른 모듈에서 위치 인자로 private 필드를 채울 수 있던 것(F-237)이고, 다른 하나는
  tuple 필드의 `use` 임베딩이 panic하던 것(F-238)이다.

남은 마찰(실측):

| 항목 | 현재 | 영향 |
| --- | --- | --- |
| `Map` 키 | `Map[UserId, str]`이 'Unsupported: UserId'. `AutoHash`가 struct를 받지 않음 | ID 브랜드의 가장 흔한 쓰임이 막힘 |
| 비교 `<` | 'Can not find the symbol `<` in `UserId`.' 직접 선언해야 함 | 정렬 · `max` 키로 쓰려면 보일러플레이트 |
| 산술 | `+` · `-` 등을 하나씩 선언 | 단위 타입(`Meters`)에서 반복 코드 |
| 같은 모듈의 리터럴 | `f({3})`이 `UserId{3}`로 추론됨 | 모듈 밖은 private 필드로 막을 수 있어 실제 피해는 작음 |

## 다른 언어

| 언어 | 방식 | 표현 비용 | 연산자 | 변환 | 비고 |
| --- | --- | --- | --- | --- | --- |
| Rust | `struct UserId(u64);` newtype | 0(`#[repr(transparent)]`) | `#[derive(PartialEq, Eq, Hash, PartialOrd, Ord)]`, 산술은 `impl Add` | `UserId(5)` · `.0` | derive가 보일러플레이트를 없앰. 산술 forwarding은 여전히 수동(crate `derive_more`) |
| Go | `type UserID int` (defined type) | 0 | 바탕 타입의 연산자를 같은 타입끼리 그대로 | `UserID(5)` · `int(u)`, 타입 없는 상수는 암시 변환 | 메서드는 물려받지 않음. 가장 가볍지만 `UserID * UserID`처럼 뜻 없는 연산도 열림 |
| Nim | `type UserId = distinct int` | 0 | 기본 없음, `proc `+`(a, b: Meters): Meters {.borrow.}`로 골라 빌린다 | `UserId(5)` · `int(u)` | 열 연산을 고르는 opt-in. 단위 타입에 정확 |
| Zig | `enum(u32) { _ }` (non-exhaustive enum) 또는 `struct { v: u32 }` | 0 | 없음 | `@enumFromInt` · `@intFromEnum` | 정수만. 컴파일러 자체(InternPool.Index)가 쓰는 관용구 |
| Python | `typing.NewType('UserId', int)` | 런타임 0(항등 함수) | 바탕 타입 그대로 | `UserId(5)` | 정적 검사기 전용, `UserId`는 `int`의 부분 타입이라 한 방향으로 섞임 |
| TypeScript | `number & { __brand: 'UserId' }` | 0 | 바탕 타입 그대로 | `as UserId` | 구조적 타입계의 우회책. 캐스트가 검증 없이 됨 |

## 장단점

장점:

- 인자 순서 실수(`transfer(to, from)`), 단위 혼동(m vs ft), 검증 전 문자열의 유입을 컴파일 타임에 막는다.
- "검증을 거친 값"을 타입으로 표현한다(parse, don't validate). private 필드와 생성 함수를 함께 쓰면 모듈 밖에서는 우회할
  수 없다.
- 시그니처가 문서가 된다(`fn charge(id CustomerId, amt Cents)`).
- Cyber에서는 값 타입 tuple이라 런타임 비용이 거의 없다.

단점 · 운영 비용:

- 연산자 · 비교 · 해시 · 출력을 바탕 타입으로 넘기는 보일러플레이트가 필요하다. 이것이 실제 채택을 막는 주
  원인이다(Rust가 derive, Nim이 borrow를 둔 이유).
- 경계에서 감싸고 푸는 코드(`UserId{n}`, `.v`)가 늘어난다. JSON · DB · FFI 경계에서 특히 그렇다.
- 과용하면 타입이 폭증하고 제네릭 코드(`sum`, `max`)를 쓰기 어렵다. 바탕 타입의 메서드를 다 물려주면(Go) 브랜드가
  약해지고, 하나도 안 주면(Nim 기본) 불편하다.
- 오류 문구가 바탕 타입 대신 브랜드 이름을 보여야 디버깅이 쉽다(현재 tuple이면 그렇다).

## 디자인 후보와 비용

A. 지금의 tuple newtype을 관용구로 정하고 마찰만 없앤다 (작음)

1. `AutoHash`에 `.struct` 분기를 둔다. 타입이 `hash` 메서드를 선언하면 그것을 쓰고, 아니면 필드 해시를 섞는다(`@eq`가
   이미 필드를 도는 것과 같은 `#for` 패턴, core 15줄 안팎). 브랜드뿐 아니라 모든 레코드 키가 풀린다. 'Unsupported: P'
   문구도 함께 고친다.
2. 매뉴얼에 newtype 절(private 필드 + `parse` + `use` 임베딩)을 둔다.

B. 연산자를 opt-in으로 빌린다 (중간, spike 필요)

필드 하나짜리 tuple에 한해 고른 연산자를 바탕 타입에서 빌린다. Nim `{.borrow.}`와 Rust derive의 중간이다. 처음 제안한
꼴은 다음과 같다. 구현에서는 이름이 `Ops`가 되고, `==`는 이미 되므로 목록에 넣으면 오류가 됐다.

```cy
type Meters(v float):
    with Borrow[`+`, `-`, `<`, `==`]
```

이러면 `Meters + Meters -> Meters`, `Meters < Meters -> bool`이 된다. 빌린 연산자만 열리므로 `Meters * Meters` 같은 뜻
없는 연산은 막힌 채다. 구현에는 새 타입 종류가 필요 없다. sema가 연산자 메서드를 찾을 때 "빌린 목록에 있으면 필드에
적용하고 다시 감싼다"로 내리면 된다. 트레이트 default method(`meta.access`)로 core에서 할 수 있는지, sema에 넣어야
하는지는 spike로 정한다.

C. `distinct` 타입 종류 (큼)

`type Meters distinct float`처럼 바탕 타입과 표현이 같은 새 타입을 만든다. 연산자는 Go처럼 모두 물려받거나 Nim처럼
빌린다. 정수 · 실수 연산자가 `#[reserve]`로 sema에 박혀 있고 `.int` 종류 분기가 src에 34곳 넘게 있다. 그래서 정체성이
새로운 원시 타입을 모든 경로(산술, 비교, 해시, 출력, FFI, `meta`, 코드 생성)에 통과시켜야 한다. 얻는 것은 `.v`가
없어지는 정도인데 비용이 크다.

## 추천

A를 먼저 하고, 예제에서 반복이 보이면 B를 한다. C는 하지 않는다.

- 이유: Cyber에는 이미 이름 기반 tuple, private 필드, 생성 함수, `use` 임베딩, `==` 메서드가 있어 newtype의 뼈대가 다
  있다. 크게 막힌 곳은 해시(Map 키) 하나이고, 나머지는 보일러플레이트다. 새 타입 종류(C)는 비용 대비 이득이 작고 1.0 전
  컴파일러 표면을 넓힌다.
- B의 문법은 `with`(트레이트 구현 선언)를 재사용해 새 키워드 없이 들어간다. 빌릴 연산자를 고르게 해서 Go식 "다 열림"의
  약점을 피한다.

## 결정 (2026-11-30, 사용자)

A부터 하고 B까지 설계 · 구현한다. 처음에는 `with Borrow` 표기를 받았다가 `with Ops`로 바꿨다(아래). 이어진 질문과 결정:

- "`.v`가 붙는 경우 연산자가 `.v`를 추적할 수 있나?" 필드가 정확히 하나인 타입에만 `Ops`를 허용하므로 컴파일러는 이름과
  상관없이 그 필드를 꺼내 바탕 연산자를 적용하고 다시 감싼다. 필드가 둘 이상이면 오류다.
- 이름 없는 필드: `type UserId(int)`를 newtype 문법으로 일반화한다. 필드 하나에 한한다. 둘 이상(`(int, str)`)은 받지
  않는다. 필드 묶음 `(x, y float)`과 겉모양이 같고, `x.0.1`이 실수 토큰과 부딪치기 때문이다(Rust가 겪은 문제).
- 값 꺼내기: `.0`(Rust)과 `int(u)` 변환(Go · Nim) 둘 다 둔다. `unwrap()` 메서드는 두지 않는다. Cyber에서 unwrap은 option
  · result를 푸는 `.?` · `!`(실패하면 panic)의 뜻이라, 실패하지 않는 newtype 꺼내기에 같은 이름을 쓰면 헷갈린다. 또 감싼
  타입의 메서드를 `use`로 물려받을 때 이름이 부딪칠 수 있다.
- private: 기존처럼 `-`로 적는다(`type Email(-str)`). 이름 없는 필드를 기본 private으로 두지 않는다.
- 이름 `Borrow` → `Ops` (사용자 결정): Cyber에서 borrow는 ownership 모델의 말이다(`&T` · `&&T`, borrow 검사, 오류 문구).
  또 core에 `Borrow[T]`(= `&T`)가 이미 있어 `with` 자리만 예외로 읽어야 했다. Nim에는 ownership의 borrow가 없어
  `{.borrow.}`가 겹치지 않았다. `Ops`는 core의 표지 trait이고(`sema.ops_sym`), 스크립트가 선언한 `Ops` trait은 보통
  trait이다. 후보 `Forward` · `Derive` · `Lift`는 길거나 다른 언어에서 뜻이 달라 고르지 않았다.

## 구현 (2026-11-30)

A:

- `AutoHash`에 `.struct` 분기를 넣었다. 타입이 `hash` 메서드를 선언하면 그것을 쓰고, 아니면 필드 해시를 `splitmix64`로
  섞는다.
- `==`만 있는 타입 · slice 키 · 지원 안 되는 키의 오류 문구를 넣었다. core의 `meta.error`는 메시지를 CT 변수로 나눠
  만든다. CT는 문자열 보간 · 재대입을 받지 않고, 긴 소스 줄은 테스트 기대 출력 버퍼 1024바이트를 넘기기 때문이다.

B:

- parser `parseUnnamedTupleField`: `(` 뒤에 `-`? `use`? 타입 하나와 `)`가 오면 이름이 `0`인 필드로 읽는다. 아니면 되돌려
  이름 있는 필드로 읽는다. 멤버 접근은 `.` 뒤의 `0` 토큰 하나를 이름으로 받는다. tuple 선언의 `:` 본문이 `with`
  줄(`parseImplDecls`)을 읽는다.
- 출력(`to_print_string` 계열)은 이름이 `0`인 필드를 `UserId{5}`로 찍는다. `dump`는 `0: 5`로 찍는다.
- 변환: core `Int` · `Raw` · `Float` · `str`의 `@init(x %T)`에 `is_newtype_of(T, Self)` 분기를 넣었다. private 필드는
  core가 호출한 모듈을 모르므로 언제나 오류다(`meta.StructField.private`를 새로 둠). 그 모듈 안에서도 `.0`을 쓴다.
- `with Ops[...]`: 이름이 core의 `Ops`(`sema.ops_sym`)로 풀리면 연산자 목록으로 읽는다(`sema_type.resolveOpsImpl`).
  - 인자는 backquote 연산자(raw string)다. `Struct.field_ops`에 `BinaryExprOp` 비트로 남기고 impls 배열에는 넣지 않는다.
  - 필드 검사(`checkOpsField`: 필드 하나, 수 타입, 같은 연산자 메서드 없음)는 필드가 풀린 뒤, 타입을 resolved로 표시한
    뒤에 한다. 그래야 실패해도 필드 · impls가 타입과 함께 해제된다.
- 낮추기: `sema_expr.semaBinExpr`에서 연산자 메서드를 찾기 전에 `fieldOpOf`를 본다.
  - 오른쪽은 newtype 타입으로 sema한다(시프트는 필드 타입). 필드를 꺼내 기존 `sema_bin_expr2` · `sema_bin_expr3`로
    계산하고, 산술이면 `.init`으로 감싼다. 단항 `-`는 `semaUnExpr`가 맡는다. 복합 대입 `+=`는 이 경로를 탄다.
  - `meta.has_decl(T, '<')`이 `Ops`의 연산자를 참으로 보아 core의 `sort()` · `max_by_key` 검사가 통과한다.
- 수가 아닌 필드(`str`의 `+` · `<`)는 받지 않는다. 받으려면 관리형 값의 ownership(복사 · move)을 낮추기에서 다뤄야 한다.
  필요해지면 연다.

## 연산자 기본 제공 논의 (2026-11-30, 사용자 결정: 지금 설계 유지)

질문은 셋이었다. 맨 `with Ops`를 "기본 연산자 전부"로 쓰면 어떤가? branded type마다 `with Ops[...]`를 적어야 하나? 필드
타입마다 연산자를 종류별로 기본 제공하면 어떤가?

- 모든 newtype이 `with Ops`를 적을 필요는 없다. id와 검사된 값은 `==` · `Map` 키 · 출력 · `.0` · 변환만 쓰고 이것들은
  선언 없이 된다. `with Ops`는 순서나 산술이 필요한 newtype(순위, 단위가 있는 양)에서만 쓴다.
- 검토한 안:

  | 안 | 내용 | 버린 이유 |
  | --- | --- | --- |
  | Go식 기본 제공 | newtype이면 필드 타입의 연산자가 모두 열림 | `UserId + UserId`처럼 쓸 일 없는 연산이 id에도 열려 실수의 통로가 된다 |
  | 맨 `with Ops` = 전부 | 적은 타입만 필드 타입의 연산자가 모두 열림(정수는 비트 · 시프트까지, 실수는 산술 · 비교) | 쓰기는 편하지만 `Meters * Meters -> Meters`처럼 단위를 깨는 연산까지 한 단어로 열린다 |
  | 종류별 묶음 | `with Ops[arith]` · `[ord]`, 또는 필드 타입별 기본 묶음 | 묶음이 막아야 할 연산과 맞지 않는다(길이는 `+ -`만, 돈은 `* /`에 반올림 정책이 따로 필요). 묶음 이름으로는 무엇이 열렸는지 안 보이고 외울 말이 는다 |
  | `<`가 `> <= >=`도 염 | 비교 넷을 한 덩어리로 | 반복은 줄지만 지금은 하지 않았다. 필요해지면 다시 본다 |

- 결정: 연산자는 선언이 이름으로 적은 것만 연다. 맨 `with Ops`는 계속 오류이고 newtype에 기본으로 오는 연산자는 없다.
  어떤 연산이 뜻이 있는지는 값의 의미(길이, 돈, 순위)가 정하므로, 그 판단을 선언에 드러내는 것이 브랜드의 목적에 맞다.
  비교도 쓰는 것만 적는다. `sort()` · `max()` · `min()`은 `<`만 쓰고, 코드가 `a > b`를 쓰면 `>`도 적는다.
- 매뉴얼 "Newtypes." 절에 이 규칙, 쓰임별 선언 표, 배율 메서드 예, 경계에서 만들고 푸는 요령을 적었다.

