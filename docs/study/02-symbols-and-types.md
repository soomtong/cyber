---
aliases: [02 심볼과 타입, symbols and types]
tags:
  - study
  - cyber
  - compiler
  - type-system
  - error-set
  - newtype
  - trait
  - template
---

# 02. 심볼 · 모듈 · 타입 시스템

> 기준: Cyber 0.5.13, 커밋 `adade453`("Release 0.5.13", 2026-12-22). 소스 위치는 모두 이 커밋 기준이다. 앞 판은
> 0.5.10(`c2e4dbd0`) 기준이었다.
> 대상 소스: `src/sym.zig`, `src/module.zig`, `src/chunk.zig`, `src/compiler.zig`(선언 처리 부분), `src/types.zig`,
> `src/sema_type.zig`, `src/template.zig`, `src/sema_resolve.zig`, `src/sema_err.zig`, `src/builtins/core.cy` ·
> `core.zig`(타입 선언과 생성 함수), `src/mir_bc.zig` · `src/bc_emit.zig`(error set 검사 명령과 패딩 0 채우기를 내는
> 자리).
> 설계 근거: `docs/decisions/project_error_sets.md`, `project_branded_types.md`, `project_display_trait.md`,
> `project_enum_traits.md`, `project_symbol_visibility.md`, `project_template_const_params.md`,
> `project_type_const_members.md`, `project_number_operands.md`, `project_startup_compile_cost.md`,
> `project_const_span.md`.
> 선행: [00 언어 투어](00-language-tour.md), [01 파이프라인과 프런트엔드](01-pipeline-front-end.md). 후행: [03 의미
> 분석과 IR](03-sema-and-ir.md).
> 실험: "예제로 보기"의 예제는 배포된 0.5.13 Linux x86_64(glibc) 바이너리로 실행했다. 출력 마지막 줄의 `exit=`는 종료
> 코드다. 6절의 예제는 모두 `adade453`에서 ReleaseSafe로 빌드한 macOS aarch64 바이너리로 다시 실행했다(`--version`은
> `Cyber 0.5.13-DEV build-0-local`). Linux aarch64(musl 정적) 바이너리로는 6.1 · 6.2 · 6.3 · 6.11 · 6.13의 여섯 예제와
> 6.6의 덤프만 다시 돌렸다(6절 머리). "0.5.10에서는 이랬다"는 비교는 `c2e4dbd0`의 ReleaseSafe 바이너리로 확인한 것만
> 적었다. 출력 속 경로는 파일 이름만 남겼다. 회귀 시험을 근거로 든 곳은 `adade453`의 behavior 시험 1739개와 lib 시험
> 214개가 모두 통과한 것을 확인하고 적었다.

## 1. 한줄 요약

컴파일러는 파일 하나를 Chunk로 읽는다. 그 모듈에 이름을 먼저 모두 예약하고(reserve), 그 뒤에 타입 레이아웃과 시그니처를
확정한다(resolve). 타입 시스템은 nominal이다. 모든 값의 크기, 정렬, copy/managed 성질을 컴파일 타임에 정하므로 VM에는
태그 없는 8바이트 슬롯만 남는다. 0.5에서 들어온 typed error set, newtype, 반환 covariance는 모두 "검사는 sema에, 런타임
표현은 그대로"라는 한 원칙의 사례다. 다형성은 instantiation 기반 template(monomorphization)과 vtable 기반 `Dyn[T]` 두
가지다. template 본문은 정의 시점이 아니라 인스턴스를 만들 때 검사한다.

## 2. 이 장이 다루는 설계 문제

이 장은 네 가지 설계 질문을 다룬다. 질문마다 주류 언어의 답이 갈린다.

1. 실패를 타입에 얼마나 싣는가. 열린 `!T`(어떤 이름이든), 닫힌 `E!T`, 합 `E1 || E2`, 추론, 다형성, payload가 이 질문에
   든다. Java checked exception은 실패를 시그니처에 싣지만 고차 함수와 합성되지 않았다. Rust `Result<T, E>`는 `E`를 임의
   타입으로 열어 두고 `?`가 `From`으로 변환한다. 익명 합이 없어 `thiserror`, `anyhow` 같은 라이브러리가 생겼다. Zig는
   전역 정수 태그로 된 error set과 그 합, 추론을 언어에 넣었다. Swift SE-0413은 `throws(E)` 타입 하나만 허용했다. Koka와
   OCaml polymorphic variant는 row 변수를 써서 집합을 열린 채로 합성한다.
2. nominal 구분을 표현 비용 없이 어떻게 얻는가. Haskell `newtype`, Rust tuple struct + `#[repr(transparent)]`, Go
   defined type, Nim `distinct`, TypeScript의 phantom 필드 관용구가 있다. 질문의 실체는 "기반 타입의 연산을 얼마나
   물려받는가"다. Go는 연산자를 전부 물려받고 메서드는 물려받지 않는다. Nim은 `{.borrow.}`로 고른 것만 물려받고, Rust는
   derive와 수동 `impl`을 쓴다.
3. 다형성을 어디에 두는가. monomorphization(C++, Rust), 균일 표현(OCaml, Java erasure), 공유 + reification(.NET) 가운데
   고른다. 제네릭 본문을 언제 검사하는지도 갈린다. Rust, Swift, Haskell은 정의 시점에 검사하며 그러려면 bound가
   필요하다. C++ templates와 Zig `anytype`은 인스턴스 시점에 검사한다. C++20 concepts는 그 사이에 있다. 인자를 거르는
   제약은 있지만 본문을 제약에 비춰 검사하지는 않는다.
4. 타입 인자를 어디서 추론하는가. Hindley-Milner의 전역 unification인가, 호출 지점의 인자에서 한 방향으로 묶는 local
   type inference인가.

Cyber의 답은 대체로 "sema 한 번의 전진 통과로 끝나는 더 작은 메커니즘"이다. 오류 집합은 이름만 담고, newtype은 필드
하나짜리 struct이고, 제네릭 본문은 인스턴스 시점에 검사하고, `%T`는 왼쪽에서 오른쪽으로 묶는다. 그 대가(표현력, 숨는
오류, 비용)가 이 장의 연구 대상이다.

## 3. 이론적 배경과 계보

### 3.1 sum type, Option, Result

sum type / tagged union은 Hoare가 "Notes on Data Structuring"(Structured Programming, 1972)에서 discriminated union으로
정리했다. Hope(Burstall · MacQueen · Sannella, 1980)와 ML은 이를 product와 sum으로 조립하는 algebraic data type과
pattern matching으로 발전시켰다. Option은 ML의 `option`, Haskell의 `Maybe`다. null 참조의 대안이라는 동기는 Hoare의
2009년 QCon 강연 "Null References: The Billion Dollar Mistake"가 대중화했다. Result / error union은 ML · Haskell의
`Either`, Rust의 `Result<T, E>`와 `?`(RFC 243), Zig의 `E!T`로 이어진다.

Cyber는 `choice`(payload 있는 enum)를 일반 sum type으로 둔다. `?T`와 `!T`는 core 템플릿 `Option[T]`, `Result[T, E]`의
인스턴스다(`src/builtins/core.cy:6454`, `:6434`). 별도의 pattern matching 언어는 없고 `switch`와 case 캡처가 그 자리를
맡는다.

### 3.2 오류 타입의 세 계보

1. checked exception. CLU의 signals(Liskov & Snyder, "Exception Handling in CLU", IEEE TSE 1979)가 원류이고 Java의
   `throws`(1996)가 산업에 퍼뜨렸다. CLU에서는 처리되지 않은 signal이 `failure`로 바뀌어 올라가므로, Java처럼 전파 경로
   전체에 선언을 강제하지는 않았다. 고차 함수와 합성되지 않는다는 비판은 Kotlin KEEP-0441이 rich errors의 동기로 다시
   정리했다("poor composability with higher order functions").
2. 값으로서의 오류. `Either`, Rust `Result`, Zig error set(`error{A, B}`, `E!T`, `||`, `anyerror`, 추론된 error set),
   Swift 6의 typed throws(SE-0413), Kotlin rich errors(KEEP-0441 · KEEP-0462)가 여기에 든다. Kotlin rich errors는
   릴리스된 기능이 아니다. 2026-12-06에 KEEP 저장소에서 확인한 Status는 각각 "Design review"와 "Public discussion"이다.
3. effect로서의 오류. effect system은 식의 부수 효과를 타입과 함께 추적하는 체계로, Gifford & Lucassen(LFP 1986)과
   Lucassen & Gifford, "Polymorphic Effect Systems"(POPL 1988)에서 시작했다. row polymorphism(Wand, LICS 1987; Rémy,
   POPL 1989)은 record · variant의 "나머지"를 변수로 두는 다형성이다. Garrigue의 polymorphic variants(ML Workshop
   1998)는 선언 없는 variant tag의 집합을 타입 변수의 제약으로 추론하는 형태로 이것을 OCaml에 넣었다. algebraic effect와
   handler(Plotkin & Power; Plotkin & Pretnar, "Handlers of Algebraic Effects", ESOP 2009)는 효과를 연산으로 선언하고
   handler가 해석하게 했다. Koka는 row-polymorphic effect type(Leijen, MSFP 2014) 위에 handler를 얹었다(POPL 2017). 산업
   쪽에는 effect.ts의 `Effect<A, E, R>`가 있다.

Cyber의 typed error set(0.5.5)은 effect.ts의 `E` 채널 논의에서 출발했지만(`project_error_sets.md` "계기") handler도 row
변수도 없다. 2번 계보의 Zig 지점에 선다. 오류 값은 전역 심볼이고, 집합은 정적 정보이며, `E!T`는 `!T`와 레이아웃이 같다.
effect system이라 부르면 틀린다.

### 3.3 newtype과 branded type

newtype은 "표현은 같고 타입 검사에서만 구분되는 타입"이다. Haskell의 `newtype` 선언은 Haskell 1.3에서 들어왔다.
haskell.org의 1.2 → 1.3 변경 문서가 주요 기능으로 "A newtype mechanism"을 들고, Haskell 1.4 Report 서문의 "Highlights of
Haskell 1.3"도 "The newtype declaration defines a type that renames an existing datatype without changing the underlying
object representation"이라 적는다. 1.3 보고서의 발표 연도는 1996으로 알려져 있으나 두 문서에서 날짜를 확인하지는 못했다.
Ada 83의 derived type도 같은 자리다.

"brand"라는 말은 Modula-3의 `BRANDED REF` 참조 타입에서 확인된다(Cardelli 외, SRC Research Report 31, 1988-08; 수정판
Report 52, 1989-11). Modula-3는 structural equivalence를 쓰므로 구조가 같은 두 참조 타입(`Apple = BRANDED REF INTEGER`,
`Orange = BRANDED REF INTEGER`)을 가를 표지가 필요했다. 언어 정의는 "Brands distinguish types that would otherwise be
the same; they have no other semantic effect"라고 적는다. `BRANDED`가 1988년 원본에 이미 있었는지, 용어의 최초 사용이
Modula-3인지는 확인하지 못했다.

TypeScript의 branded type은 structural 타입 시스템 위에서 phantom 필드(`number & { __brand: 'UserId' }`)로 nominal
구분을 흉내 내는 관용구다. smart constructor는 Haskell 관용구다. Alexis King의 "Parse, don't validate"(2019 블로그)가
"검사를 거친 값만 타입으로 남긴다"는 목적으로 이를 다시 정식화했다.

Cyber는 newtype을 새 타입 종류가 아니라 "이름 없는 필드 하나의 tuple struct"로 두었다(0.5.4). 연산자는 Nim
`{.borrow.}`처럼 고른 것만 물려받는다(`with Ops[...]`). Go처럼 전부 상속하는 안과 `distinct` 원시 타입은
버렸다(`project_branded_types.md`의 후보 C).

### 3.4 trait, type class, existential

type class(Wadler & Blott, "How to Make Ad-hoc Polymorphism Less Ad Hoc", POPL 1989)는 타입에 따른 ad-hoc 다형성을
사전(dictionary) 전달로 구현했다. traits(Schärli · Ducasse · Nierstrasz · Black, ECOOP 2003)는 클래스에 섞어 넣는 메서드
묶음이었다. Rust trait은 이 둘의 혼성이다. 동적 dispatch 값의 타입 이론적 바탕은 existential type(Mitchell & Plotkin,
"Abstract Types Have Existential Type", TOPLAS 1988)이고, 구현은 Simula · C++ 전통의 vtable이다.

Cyber의 `^Dyn[T]` · `&Dyn[T]`는 Rust의 `&dyn Trait`(인스턴스 포인터 + vtable 포인터)처럼 두 워드의 fat pointer다. 워드의
순서와 내용은 다르다. 첫 워드는 vtable 포인터가 아니라 VM의 vtable 표 인덱스이고, 둘째 워드가 데이터 포인터다(`Trait`
명령, `src/vm.c:1343`; `zCallTrait`가 `vm.vtables.items[...]`로 찾는다, `src/vm.zig:1155`). trait 구현은 `with Trait`로
선언해야 하는 nominal 방식이고, Go `interface`의 structural 만족과 반대다.

### 3.5 parametric polymorphism과 구현 전략

parametric polymorphism은 Girard(1972)와 Reynolds(1974)의 System F, Milner의 "A Theory of Type Polymorphism in
Programming"(JCSS 1978)과 Damas & Milner(POPL 1982)의 let-polymorphism으로 정리됐다. 구현 전략은 셋이다.

- monomorphization(C++ templates, MLton, Rust): 타입 인자마다 코드를 따로 생성한다. 용어의 최초 사용은 확인하지 못했다.
- 공유 코드 + 런타임 타입 정보(Kennedy & Syme, "Design and Implementation of Generics for the .NET Common Language
  Runtime", PLDI 2001).
- 균일 표현(OCaml boxing, Java erasure).

const generics에 해당하는 것은 C++ non-type template parameter, Zig `comptime` 파라미터, Rust RFC 2000이다. Cyber는
monomorphization만 쓴다. 값 파라미터(`const N int`)도 인스턴스 키에 들어간다.

제네릭 본문을 검사하는 시점은 두 진영으로 갈린다. Rust · Swift · Haskell은 bound를 근거로 정의 시점에 본문을 검사한다.
C++ templates는 two-phase lookup으로 비의존 이름만 정의 시점에 보고 나머지는 instantiation에서 검사한다. Zig `anytype`도
instantiation 시점이다. C++20 concepts는 template 인자가 제약을 만족하는지를 사용 지점에서 검사할 뿐이고, 본문이 제약이
보장한 연산만 쓰는지(definition checking)는 검사하지 않는다. definition checking을 포함했던 C++0x concepts 안은 2009년에
표준 초안에서 빠졌다. Cyber는 C++ · Zig 쪽이고, trait 제약 `[T Shape]`는 C++20 concepts와 같은 자리다(4.10절에서 코드로
확인).

### 3.6 타입 인자 추론과 variance

unification은 Robinson(JACM 1965)의 resolution 논문에서 나온 "두 항을 같게 만드는 치환을 찾는 알고리즘"이고 HM 추론의
엔진이다. local type inference(Pierce & Turner, POPL 1998 / TOPLAS 2000)는 subtyping과 impredicative polymorphism이 함께
있어 완전한 추론이 불가능한 언어를 위한 부분 추론이다. 두 방법으로 이루어진다. 하나는 local type argument synthesis로,
polymorphic application의 타입 인자를 그 호출 하나에 국한된 제약 풀이로 정한다. 다른 하나는 둘러싼 application의 기대
타입을 아래로 내려보내 lambda 파라미터의 annotation을 정하는 전파다.

뒤쪽이 bidirectional type checking의 대표적 출처다. 이 방식은 타입을 합성하는 synthesis 모드와 주어진 타입에 맞추는
checking 모드로 나눠 식을 검사한다(서베이는 Dunfield & Krishnaswami, ACM Computing Surveys 2021). Cyber의 `%T`는 이
계열이되 더 약하다. 호출 인자를 왼쪽에서 오른쪽으로 보며 처음 만난 인자의 타입으로 묶고, 호출 단위의 제약 풀이도
없다(4.9.3). HM이라 부르면 틀린다.

variance는 타입 생성자가 subtype 관계를 보존(covariant)하거나 역전(contravariant)하는 방식이다. 함수 타입에서 인자는
contravariant, 결과는 covariant라는 규칙은 Cardelli, "A Semantics of Multiple Inheritance"(Semantics of Data Types, LNCS
173, 1984)에서 정리됐다. 가변 컨테이너의 covariance가 unsound라는 고전 사례는 Java 배열의 `ArrayStoreException`이다.
Cyber는 error set에 대해서만 subtype 관계(E1 ⊆ E2)를 둔다. 함수 타입의 반환 자리만 covariant이고, 파라미터와 컨테이너
안은 invariant다(4.6.4).

soundness는 Milner(1978)의 "well-typed programs cannot go wrong"과 Wright & Felleisen(1994)의 syntactic 증명법을
가리킨다. 이 증명법은 subject reduction을 축으로 하며, 뒤에 progress + preservation이라는 이름으로 굳었다. Cyber에는
형식 증명이 없고, 탐침과 발견 표(F-xx)로 구멍을 좁힌다. 이 장 8절이 남은 구멍을 다룬다.

## 4. Cyber의 메커니즘

3절의 계보에서 Cyber가 고른 자리는 네 질문 모두에서 같다. 정적 정보를 sema에만 두고 런타임 표현은 건드리지 않는다. 4.1 ~
4.5는 그 선택을 떠받치는 기반(심볼 표, 이름 조회, reserve/resolve, 타입 레이아웃)을 다룬다. 그 위에서 질문 1은 4.6(error
set), 질문 2는 4.7(newtype), 질문 3은 4.8 ~ 4.10(trait · template · 본문 검사 시점), 질문 4는 4.9.3(`%T`)이 답한다.
4.5.1에서 보듯 `cast()`는 검사를 하지 않으므로, 이 구조에서는 검사기의 구멍이 곧 메모리 해석 오류다. 그래서 각 절은
메커니즘과 함께 그 검사가 덮지 않는 경로를 적는다.

### 4.1 심볼 · Chunk · Module

이름 있는 것은 모두 `Sym` 머리를 공유한다(`src/sym.zig:47`). `Sym`은 `extern struct`이고 필드는 `parent`,
`type: SymType`, 16비트 `metadata`, 이름 포인터와 길이다. C 쪽 `vmc.SemaSym`과 레이아웃이 같아야 해서 파일 끝 테스트가
`@offsetOf`를 비교한다(`src/sym.zig:1865` 부근). `SymType`은 21종이다(`src/sym.zig:16`): `userVar` · `const_` ·
`hostVar` · `extern_var` · `func` · `type` · `use_alias` · `type_alias` · `type_const` · `chunk` · `enum_case` ·
`choice_case` · `union_case` · `func_template` · `template` · `variant_func` · `variant_member` · `field` 등.
`metadata`는 `resolving`(해석 순환 감지), `private`, 패딩 14비트로 이루어진다(`src/sym.zig:427`).

함수는 두 겹이다. 이름 하나에 `FuncSym`이 하나 있고(`src/sym.zig:547`), 같은 이름의 선언마다 `Func`(`src/sym.zig:980`)가
`next`로 이어진다. `Func.type`은 `FuncKind`(`src/sym.zig:899`)다. `unresolved`에서 시작해 `userFunc` · `hostFunc` ·
`trait` · `extern_` · `generic`(`%T`가 있는 함수) 등으로 정해진다. `FuncInfo`(`src/sym.zig:923`)에는 비트가 늘었다.
0.5.10의 `reached`(`:972`)는 IR이 이 함수를 가리킨다는 뜻이고 lazy body의 근거다. `body_failed`(`:965`)는 세션
컴파일에서 인스턴스 본문이 실패했다는 뜻이다.

`Module`에는 `symMap`(이름 → Sym)과 `overloadedFuncMap`((FuncSym, FuncSig) → Func)만 있다(`src/module.zig:25`). 파일
하나가 `Chunk`이고 그 chunk Sym의 `mod`가 모듈이다. 타입과 템플릿에도 각자 `mod`가 있어서 필드, case, 메서드, 타입 이름
공간 상수가 같은 `symMap` 조회로 풀린다. 이름 공간은 트리 하나다. 등록은 `addUniqueSym`(`src/module.zig:100`) 한 곳을
지나고, 중복은 `reportDupSym`(`:83`)이 두 위치를 보고한다. 오버로드의 유일성은 `isFuncUnique`(`:59`)가 (FuncSym,
FuncSig) 키로 본다. 0.4.4(F-21)부터 파라미터가 같고 반환만 다른 선언은 오류다.

`FuncSig`는 hash-consing된다. (파라미터, 반환, `extern_`, `scope` 파라미터)가 같으면 같은 포인터다. 그래서 함수 타입은
구조적으로 같고(`fn(int) -> int`는 어디서 써도 같은 타입), struct는 선언 이름으로만 같다(nominal). 이 비대칭이 4.6.4의
반환 covariance 구현을 단순하게 만든다(`sema_err.sigFits`는 포인터가 같으면 즉시 참).

### 4.2 이름 조회

식별자는 `getResolvedName`(`src/sema_resolve.zig:1246`)이 조회한다. 순서는 이렇다.

```
1. 현재 ResolveContext의 컴파일 타임 파라미터(template T, N). 값이 Any이면 error.FoundDependentType
2. 함수 본문의 지역 const
3. 템플릿 인스턴스의 파라미터: 함수의 instance, default method면 그 trait의 instance, 부모 심볼 사슬
4. "Self"
5. 조회 문맥 chunk의 모듈(c.getResolvedSym). use 별칭도 여기 있다
6. fallback_modules를 뒤에서 앞으로(core가 항상 들어 있음, src/compiler.zig:2126)
7. resolve_name_fn(임베딩 API의 이름 조회 훅)
```

조회의 기준은 호출한 곳이 아니라 `ctx.chunk`, 곧 선언된 곳의 chunk다. 그래서 사용자가 `Array`를 새로 선언해도 core 내부
코드의 `Array`는 영향을 받지 않는다. `print` · `Map` · `str`을 import 없이 쓸 수 있는 이유는 core가 "마지막 fallback
모듈"이라는 것이 전부다. 별도의 prelude 장치는 없다. 사용자 파일의 `fn print(x int)`는 core의 `print` 오버로드와
합쳐지지 않고 통째로 가린다. 오버로드는 모듈 경계를 넘지 않기 때문이다.

템플릿 인스턴스의 메서드는 조회할 때 처음 만들어진다. `getResolvedSym2`가 인스턴스 모듈에서 이름을 못 찾으면 템플릿의
`variant_func`를 찾아 그 자리에서 예약하고 해석한다(`src/module.zig:905`, 주석 "Lazily load instance sym."). enum이
선언하지 않은 `E.cases()` 같은 함수는 core의 `EnumFns[E]` 인스턴스에서 가져온다(같은 함수 끝부분).

#### 예제로 보기: 가리기는 이름 단위이고 오버로드를 합치지 않는다

`fn print(x int)`만 선언한 파일에서 `print('one')`은 'Expected argument `int`, found `str`, when calling
`fn print(int) -> void`.'다(실행 확인). 조회 순서 5번(자기 모듈)에서 `print`가 풀리면 6번(core)은 보지 않는다. 오류가
'found `str`'에서 끝나고 core의 후보를 언급하지 않는 것이 그 증거다. overload resolution은 `FuncSym` 하나에 매달린
`Func` 목록 안에서만 일어나고, 다른 모듈의 같은 이름은 다른 `FuncSym`이다. C++에서 안쪽 scope의 함수가 바깥 scope의
오버로드를 가리는 규칙과 모양이 같다(C++은 `using`이나 ADL로 되살린다).

되살리는 길은 core를 이름으로 부르는 것이다.

```cy
-- x02_shadow_ok.cy
use core

fn print(x int):
    core.print('<%{x}>')

fn print(x %T):              -- 나머지 타입은 core로 넘긴다
    core.print(x)

fn main():
    print(1)
    print('one')
    print([]int{1, 2})
```

```
<1>
one
{1, 2}
exit=0
```

`print(x int)` 안의 `core.print`는 core 쪽 `FuncSym`이라 자기 재귀가 아니다. 한정 이름은 4.2의 순서를 타지 않고 core
모듈의 `symMap`을 바로 본다. 이 규칙 덕분에 core가 새 오버로드를 더해도 사용자의 `print(1)`이 다른 후보로 옮겨 가지
않는다. 대신 한 타입만 특별 취급하려 해도 나머지를 직접 넘겨야 한다.

### 4.3 가시성 `-`와 모듈 경계

`-`를 붙인 선언은 그 모듈 안에서만 보인다. 0.4.2까지는 파서만 이 표시를 읽고 함수 · 필드 · 변수에서는 강제하지 않았다(옛
02장의 재현). 2026-11-09 `2646638d`(F-30)부터 `module.reserve*` · `declareField` · `reserveTypeSym`이 `hidden`을
`Sym.metadata.private`로 옮기고, 조회가 `check_sym_visible`(`src/module.zig:844`)로 막는다.

판정 `is_sym_visible`(`:828`)은 "접근 노드의 chunk가 선언 chunk와 같은 모듈인가"를 본다. 현재 chunk(`c`)가 아니라 노드의
chunk를 보는 이유는 core 템플릿에 있다. core 템플릿 본문이 사용자 타입으로 확장될 때도 그 본문 안의 core `-fn` 호출을
계속 허용해야 한다(`project_symbol_visibility.md`). `use` 별칭 자체는 언제나 private이지만, 별칭을 거치는
경로(`libc.macos.Stat`)는 통과한다.

newtype의 private 필드 `type Email(-str)`은 이 장치 위에 선다. 다른 모듈은 `Email{...}`로 만들 수도 `.0`으로 읽을 수도
없고 그 모듈의 생성 함수(`Email.parse`)만 쓴다(6.9 실험). 위치 인자 초기화로 private 필드를 채울 수 있던 구멍(F-237)은
0.5.4에서 막았다. core의 `str(x)` · `int(x)` 변환도 private 필드는 언제나 거부한다. core는 호출한 모듈을 모르기
때문이다.

다형성의 경계 `#`과 `@`는 이름 규칙이다. `#`은 컴파일 타임 문맥을 나타낸다(`#if`, `#for`, `#{...}`, `#fn`). `@`로
시작하는 이름은 컴파일러와 런타임이 이름으로 부르는 훅이다(`@init`, `@deinit`, `@copy`, `@destruct`, `@predicate`). 훅은
IR이 이름으로 가리키지 않으므로 lazy body 판정에서 언제나 본문 검사 대상이다(`compiler.needsBody`,
`src/compiler.zig:1465`).

### 4.4 reserve와 resolve, 그리고 본문 검사의 지연

컴파일은 `compileInner`(`src/compiler.zig:985`)가 지휘한다. 선언 쪽 단계만 추리면 이렇다.

```
reserveCoreTypes        builtin 타입 id를 고정 순서로 예약 (src/compiler.zig:998, 정의 :2306)
loadBuiltinChunk(core)  (:1090, 정의 :1881)
loadChunk(c)            파싱 + reserveChunkSyms + core를 fallback에 추가 (:1107, 정의 :2081, :2199, :2126)
resolveChunkSyms(c)     타입 레이아웃 · 함수 시그니처 고정점 반복 (:1108, 정의 :2407, resolveSym :2353)
sema_program(main)      main 본문부터. 템플릿 대부분이 여기서 확장 (:1159, 오류 복구 모드는 :1151)
performChunkSema        각 chunk의 함수 본문 (:1165, 정의 :1332)
resolveImplFuncs        with Trait 구현 검사 · vtable 원본 (:1186, 정의 :2669)
semaReachedFuncs        lazy body 중 도달한 것 (:1193, 정의 :1485)
```

`reserveChunkSyms`는 AST 최상위를 한 번 훑으며 껍데기 심볼과 타입 id만 만든다. `resolveChunkSyms`는 `c.syms`와
`c.funcs`를 인덱스 루프로 도는 고정점 반복이다. 해석이 새 심볼(필드, 템플릿 인스턴스, lambda)을 덧붙이면 다시 돈다.
이렇게 나눈 덕분에 선언 순서가 자유롭고(6.1의 `main`이 맨 위인 파일), `?^B`와 `?^A`가 서로를 가리키는 상호 재귀도 된다.
값으로 서로를 담는 순환은 `Struct.resolving_struct`로 감지해 'A struct cannot contain itself, directly or through its
fields.'로 막는다(`src/sema_type.zig:305`). TypeScript의 binder → checker와 모양이 같다. 다만 TS의 checker는 지연
계산이고, Cyber는 비템플릿 선언을 전부 즉시 해석한다.

본문을 검사하는 시점은 대상마다 다르고, 0.5.10에서 바뀌었다(코드 판독 + 6.10 실행 확인). 0.5.11 ~ 0.5.13은 이 표를
바꾸지 않았다.

| 대상 | 검사 시점 | 근거 |
|---|---|---|
| 사용자 스크립트 · 사용자 모듈의 보통 함수 본문 | 호출 여부와 무관하게 언제나 | `needsBody`가 `lazy_bodies`가 아닌 chunk에 참(`src/compiler.zig:1469`), 6.10 `lazy_user.cy` |
| core · 표준 모듈의 함수 본문 | IR이 가리킬 때만(`FuncInfo.reached`) | `Chunk.lazy_bodies`(`src/chunk.zig:58`), 표준 로더가 켠다(`src/cli.zig:225`의 `C.mod_lazy_bodies`, `src/builtins/core.zig:305`). 임베딩 API는 `cl_mod_lazy_bodies`(`src/lib.zig:937`) |
| 템플릿 선언(타입 · 함수) | 파라미터 이름만. 본문은 보지 않음 | `resolveTemplate`(`src/sema_resolve.zig:166`) |
| 타입 템플릿 인스턴스의 레이아웃 | 처음 쓰인 식에서(`expand_template2`) | `src/template.zig:382` |
| 인스턴스의 메서드 | 그 이름을 처음 조회할 때 | `src/module.zig:905` |
| 함수 템플릿 · `%T` 함수 | 호출이 인자 조합마다 인스턴스를 만들 때 | `expandResolvedFuncTemplate`(`src/template.zig:737`) |
| trait default method | 그 메서드를 물려받는 타입마다. 모든 구현이 덮으면 검사하지 않음 | `reserveDefaultMethods`(`src/sema_type.zig:1444`), docs.md "Default methods" |

`needsBody`는 인스턴스 소속 함수와 `@` 훅에는 언제나 참이다. 그래서 "lazy"는 두 층이다. 템플릿은 언어 설계상 인스턴스
시점에 검사한다. 0.5.10의 lazy body는 표준 라이브러리의 비템플릿 함수까지 그 성질을 넓힌 비용 최적화다. `use os` +
`print(1)`에서 검사하는 본문 696개 가운데 도달하는 것은 약 120개였다(`project_startup_compile_cost.md`). 0.5.10 릴리스
노트는 이 변경으로 그 프로그램이 17.8 ms에서 9.8 ms가 됐다고 적는다.

대가는 릴리스 노트가 명시한 대로 "프로그램이 닿지 않는 core · 표준 모듈 함수 본문의 컴파일 오류는 보고되지 않는다"는
것이다. 이를 `src/cli.zig:745`의 테스트 "Every body of the standard modules compiles."가 보완한다. 이 테스트는 오류 복구
모드(`recover`이면 `needsBody`가 언제나 참)로 모든 본문을 검사한다. 템플릿 본문에는 그런 보완이 없다(8절).

### 4.5 타입 표현과 메모리 레이아웃

#### 4.5.1 `Type` 머리와 kind

`Type`(`src/types.zig:84`)은 `extern struct`다. 필드는 `kind_`, `sym_`, `id_`, 16비트 `info`, 그리고 `dtor` ·
`deinit_obj` · `copy_ctor` 함수 포인터다. kind별 구조체는 `base: Type`을 첫 필드로 둔다. `TypeKind`는 31종이고(0.5.10과
같다) 번호는 `vm.h`의 `TYPE_KIND_*`와 같다(`src/types.zig:17`). 타입 id는 `Sema.types` 배열의 인덱스이고, builtin id는
`reserveCoreTypes`가 고정 순서로 예약한다. 기본형도 템플릿 인스턴스다. `int`는 `Int[64]`, `byte`는 `Raw[8]`, `float`는
`Float[64]`이고, core의 생성 함수가 비트 폭에 따라 고정 id를 고른다.

`cast(.struct_t)`는 `@ptrCast`이고 kind 일치 검사는 `cy.Trace` 빌드에서만 한다(`src/types.zig:533`, 검사는 `:534`.
0.5.13에서도 그대로다, 코드 판독. 10장 S-4). ReleaseSafe CLI에서는 잘못된 cast가 조용히 지나간다. 타입 검사기의 구멍이
곧 메모리 오류가 되는 구조라는 뜻이다. 0.4.4에서 고친 trait 파라미터 미검사(F-22)가 실례다. 이 구멍은 `2.0`을
`4611686018427388000`으로 읽게 만들었다.

#### 4.5.2 `TypeInfo` 비트

`TypeInfo`(`src/types.zig:53`)의 비트는 다음과 같다.

- `ct`: 컴파일 타임 전용
- `borrow_only`
- `managed`: 소멸 필요
- `copy_base`: builtin `@copy` 필요
- `copy_user`: 사용자 `@copy`
- `resolved`
- `no_copy`: `NoCopy`를 구현하거나 포함함
- `generic`
- `ex_borrow`

managed와 no_copy는 자식에서 부모로 전염된다. Option과 Result는 자식의 플래그를 그대로 물려받는다. `?&T` · `!&T`는
`borrow_only`까지 물려받아 borrow의 lifetime 규칙에 묶인다(`src/sema_type.zig:1699` `resolveResultType`, `:1759`
`resolveOptionType`의 주석). 이 비트들이 06장 ownership 검사의 입력이다.

#### 4.5.3 크기 · 정렬 · reg_size

`size()`와 `alignment()`(`src/types.zig:489`, `:447`)가 kind별 값을 돌려주고, VM 슬롯 수는
`reg_size = (size + 7) >> 3`이다(`:284`). struct 필드는 선언 순서 그대로 놓이며 재배치는 없다. 각 필드는 자기 정렬로
올리고, 전체는 최대 정렬로 올린다(`src/sema_type.zig:1068`의 주석 "Alignment follows C-ABI rules."). 필드가 덮지 않는
바이트(패딩)는 0.5.11부터 값을 만들 때 0으로 채운다(6.11, O-21).

0.5.11부터 값 타입 하나의 크기는 65535바이트까지다(`max_value_size`, `src/sema_type.zig:1557`). 크기와 바이트 오프셋을
담는 바이트코드 피연산자가 16비트라서다(N-24). `[8192]int`(65536바이트)는 'The type `[8192]int` is too large: it has
65536 bytes, and a value can have at most 65535. Keep large data in a slice (`[]T`).' 컴파일 오류다(실행 확인). 0.5.10은
같은 타입을 받아 `type.size`가 65536을 찍었다(`rs10` 실행 확인).

6.2에서 잰 크기는 다음과 같다(0.5.13 실행 확인, 0.5.10과 같은 값).

| 타입 | size | 이유 |
|---|---|---|
| `int`, `Fail`(error set), `Color`(enum), `^P`, `fn(int) -> int` | 8 | 워드 하나. enum 태그도 8바이트 |
| `byte` · `i32` | 1 · 4 | 레지스터는 1칸 |
| `P{int, int}` | 16 | |
| `Lo{byte, int, byte}` / `Hi{int, byte, byte}` | 24 / 16 | 선언 순서 레이아웃 |
| `?int`, `?byte`, `?&P` | 16 | 태그 8 + payload. `&P`(borrow kind)는 zero_union 대상이 아님 |
| `?^P` | 8 | zero_union: 0이 none |
| `??int` | 24 | |
| `!int`, `Fail!int`, `!byte` | 16 | 태그 8 + max(8, payload) |
| `!P` | 24 | |
| `Shape{circle float, rect P, point}` | 24 | 태그 8 + 최대 payload 16 |
| `str`, `Array[int]` / `[]int` | 24 / 32 | 3 / 4 슬롯 |
| `[4]int` / `[..4]int` | 32 / 40 | 길이 8바이트 + 원소 |
| `^Dyn[Display]`, `&Dyn[Display]` | 16 | fat pointer |
| `[&]int`, `[&const]int` | 16 | span: 포인터 + 길이. `[&const]T`는 0.5.11 |

#### 예제로 보기: 필드 오프셋과 패딩

크기 표의 24와 16이 어디서 갈리는지를 오프셋으로 본다. `type.info`가 주는 `offset`은 sema가 정한 값 그대로다.

```cy
-- x02_layout.cy
use meta

type Wide:
    a byte
    n int
    b byte
    c i32

type Tight:
    n int
    c i32
    a byte
    b byte

type Nested:
    flag byte
    t Tight

fn dump[T Any]():
    #info := type.info(T).!struct
    print('%{type.name(T)}: size %{type.size(T)}')
    #for 0..info.fields.len() |i|:
        #f := info.fields[i]
        print('  +%{#{f.offset}} %{#{f.name}} %{type.name(#{f.type})}')

fn main():
    dump[Wide]()
    dump[Tight]()
    dump[Nested]()
```

```
Wide: size 24
  +0 a byte
  +8 n int
  +16 b byte
  +20 c i32
Tight: size 16
  +0 n int
  +8 c i32
  +12 a byte
  +13 b byte
Nested: size 24
  +0 flag byte
  +8 t Tight
exit=0
```

`resolveStructFields`(`src/sema_type.zig:1056`)는 필드를 선언 순서로 한 번 돌며 `offset`을 필드 정렬로 올리고, 끝에서
전체를 최대 정렬로 올린다. 두 타입의 차이를 단계로 적으면 이렇다.

| 단계 | `Wide`(byte, int, byte, i32) | `Tight`(int, i32, byte, byte) |
|---|---|---|
| 필드 합 | 1 + 8 + 1 + 4 = 14 | 14 |
| 사이 패딩 | `a` 뒤 7, `b` 뒤 3 | 0 |
| 꼬리 패딩 | 0 | 2 |
| 크기 | 24(3칸) | 16(2칸) |

`Nested`는 `Tight`의 정렬 8을 물려받아 `flag` 뒤에 7바이트를 비운다. 안쪽의 꼬리 패딩 2바이트는 바깥 필드가 재사용하지
않는다.

같은 필드의 Rust struct를 rustc 1.97로 재면 기본 표현은 `n+0 c+8 a+12 b+13`으로 재배치되어 16바이트이고, `#[repr(C)]`는
`a+0 n+8 b+16 c+20`으로 24바이트다(x86_64 실행 확인). Cyber의 모든 struct는 `repr(C)` 쪽이다. 그래서 C 레이아웃을
얻으려고 표시를 붙일 필요가 없고 `type.info`의 순서가 메모리 순서다. 대신 크기는 작성자가 정한 필드 순서에 달려 있고,
`reg_size`가 3칸이면 값 복사와 인자 전달도 3칸이다. 컴파일러는 이 낭비를 알리지 않는다.

#### 4.5.4 Option · Result · choice의 런타임 표현

Option의 표현은 core 생성 함수 `createOptionType`의 한 줄이 정한다(`src/builtins/core.zig:914`, 함수는 `:904`). 자식
kind가 `pointer`, `func_ptr`, `eval_ref`이면 `zero_union`이고 0이 none이다. Rust의 null pointer optimization과 같은
자리다. 그 밖은 i64 태그(none=0, some=1) + payload다(`resolveOptionType`, `src/sema_type.zig:1759`). 자식의 정렬이 8을
넘으면 `std.debug.panic("Unsupported alignment.")`인데, 사용자 코드로 8 초과 정렬을 만들 수단이 있는지는 확인하지
못했다.

Result는 `Result[T, E]`다. 0.5.5에서 파라미터가 둘이 됐다. `!T`는 `Result[T, error]`이고 `E!T`는 `Result[T, E]`다.
`resolveResultType`(`src/sema_type.zig:1699`)은 태그 8바이트 + max(8, payload)로 크기를 정하고, case를 `error`=0,
`result`=1로 둔다. `E`는 `error`나 error set이어야 한다('The error type of a result (`Result[T, E]`) must be `error` or
an error set ...').

choice의 크기는 i64 태그(선언 순서 인덱스) + 최대 payload를 8 정렬로 올린 값이다(`declare_choice_cases`,
`src/sema_type.zig:592`, 크기 계산 `:669`).

6.3의 덤프가 이 표현을 직접 보여 준다. `?int(42)`는 `[1, 42]`, `?^P(none)`은 `[0]`, `Shape.rect(P{7, 8})`는 `[1, 7, 8]`,
`Shape.circle(1.0)`은 `[0, 0x3FF0000000000000]`, `Fail!int`의 실패는 `[0, 53]`이다. 53은 그 프로그램의 심볼 표에서
`Neg`의 id다. `Fail.Neg`와 그것을 열린 `error`로 넓힌 값이 같은 53이다. 집합은 런타임에 흔적을 남기지 않는다.

`.?`는 언제나 검사한다. 태그 있는 Option은 `UnwrapAddr`로 태그가 1인지 보고, zero_union은 `UnwrapNZ`로 0이 아닌지 본다.
실패하면 둘 다 'Expected a value with the choice tag `1`, found `0`.' panic이다(`src/vm.c:1360`, `:1372`). Option을
choice의 특수형으로 구현했다는 사실이 문구에 드러난다. 검사 없는 경로는 `meta.access_option_payload` 같은
`#[bind, unsafe]` 함수뿐이다.

#### 예제로 보기: Option이 태그를 더하는 경우

출력에서 왼쪽은 `T`, 오른쪽은 `?T`의 크기다. 그 아래 줄들은 중첩 Option의 두 none과 zero_union의 풀기 검사를 본다.

```cy
-- x02_option_size.cy
type P:
    x int

fn one() -> int:
    return 1

fn main():
    print('^P       %{type.size(^P)} -> %{type.size(?^P)}')
    print('fn()     %{type.size(fn() -> int)} -> %{type.size(?fn() -> int)}')
    print('&P       %{type.size(&P)} -> %{type.size(?&P)}')
    print('Func     %{type.size(Func[fn() -> int])} -> %{type.size(?Func[fn() -> int])}')
    print('byte     %{type.size(byte)} -> %{type.size(?byte)}')
    print('str      %{type.size(str)} -> %{type.size(?str)}')
    print('?^P      %{type.size(?^P)} -> %{type.size(??^P)}')
    var a ??^P = none
    var b ??^P = ?^P(none)
    print(a == none)
    print(b == none)
    print(b.? == none)
    var f ?fn() -> int = one
    print(f.?())
    f = none
    print(f.?())
```

```
^P       8 -> 8
fn()     8 -> 8
&P       8 -> 16
Func     8 -> 16
byte     1 -> 16
str      24 -> 32
?^P      8 -> 16
true
false
true
1
panic: Expected a value with the choice tag `1`, found `0`.

x02_option_size.cy:24:11 main:
    print(f.?())
          ^
x02_option_size.cy: main
exit=1
```

크기가 그대로인 것은 `createOptionType`의 kind 목록(`pointer`, `func_ptr`)에 든 앞의 둘뿐이다. 나머지에는 태그 8바이트가
붙고, `byte`도 8바이트 정렬에 맞춰 16이 된다. `Func`는 힙 객체를 가리키는 8바이트 값이라 0이 될 수 없지만, kind가
`func`여서 태그를 단다. Q7의 `&P`와 같은 경우다.

`??^P`에서 바깥은 태그를 쓰고 안쪽은 0을 쓴다. 안쪽의 kind가 `option`이라 바깥이 zero_union 대상이 아니기 때문이다.
그래서 `a`는 `[0, _]`, `b`는 `[1, 0]`이고 두 none이 구분된다. 만약 중첩에도 zero_union을 적용했다면 두 상태가 한 값
0으로 겹친다.

같은 자리를 Rust(rustc 1.97, x86_64 실행 확인)로 재면 `Option<Box<i64>>` · `Option<&i64>` · `Option<fn() -> i64>`는 8,
`Option<String>`은 24로 그대로다. `Option<u8>`은 2, `Option<Option<Box<i64>>>`는 16이다. Rust는 타입마다 쓰지 않는 비트
패턴(niche)을 계산해 `String`까지 줄이고, Cyber는 kind 셋만 본다. Cyber는 8바이트를 더 쓰는 대신 단순함을 얻는다. 판정이
한 줄이고 태그의 위치가 언제나 첫 칸이다.

마지막 panic에서 보듯 'choice tag'라는 말은 태그가 없는 zero_union에서도 나온다. `UnwrapNZ`가 `UnwrapAddr`와 같은 문구를
쓰기 때문이다. 여기서 `found 0`은 태그가 아니라 함수 포인터 값 0이다.

### 4.6 typed error set

#### 4.6.1 표현

error set은 새 kind가 아니라 64비트 `.raw` 타입이고, `Raw.err_set: ?*ErrorSet`가 정렬된 심볼 id 배열을
든다(`src/types.zig:881`, `ErrorSet` `:893`). 선언 `type E error:`는 파서가 `enumDecl`(`is_error_set = true`)로 만든다.
`reserve_error_set`(`src/sema_type.zig:394`)은 각 case 이름을 전역 심볼로 확보한 뒤(`ensureSymbol`) 정렬해
`createType(.raw, .{ .bits = 64, .distinct = true, .err_set = set })`을 만든다. 원소가 같은 집합은
`Sema.err_set_map`으로 같은 타입이 된다. 다만 이름 있는 두 집합은 다른 타입이고, 서로 암시 변환된다. `isSubsetOf`는 이진
탐색 기반이며 O(|E1| log |E2|)이다.

이름이 같으면 집합이 달라도 같은 값이다. `FsError.NotFound == ParseError.NotFound`가 `true`다(6.4). 집합은 이름의
묶음이지 이름 공간이 아니다. 이 점은 Zig와 같고, Rust의 enum-per-module과 다르다.

#### 4.6.2 검사 규칙

검사는 `src/sema_err.zig`에 모여 있다.

- `fitTarget`(`:236`): 집합 값을 더 큰 집합, `error`, `?E2`, 결과로 변환한다. 값이 같으므로 IR은 `bitcast`다. 오류 값은
  결과의 payload 타입이 집합이어도(`B!A`) 언제나 오류 case로 들어간다. 한때 payload에 넣는 규칙을 두었다가, `f()!`로
  넘긴 실패가 성공이 되는 버그를 리뷰가 찾아 되돌렸다(`project_error_sets.md` "리뷰 반영").
- `checkPropagate`(`:348`): `f()!`로 전파하려면 피호출자 집합 ⊆ 호출자 집합이어야 한다. 열린 `!U`를 닫힌 함수 안에서
  `!`로 넘기면 오류다(6.4 `errset_prop.cy` · `errset_prop_open.cy`).
- `checkCompareLit`(`:380`): `err == error.X`에서 X가 `err`의 집합에 없으면 오류다. 0.5.4까지는 이런 오타가 조용히 죽은
  분기가 됐지만 이제는 컴파일 오류다(6.4 `errset_typo.cy`).
- `switch` 완전성: 닫힌 집합의 `switch`는 모든 이름을 다루면 `else`가 필요 없고, 빠뜨리면 오류가 빠진 이름을
  나열한다(`sema_switch.zig`). 0.5.7부터 enum · choice도 같은 문구로 빠진 case를 나열하고 `case .X:` + `panic('TODO')`
  fix를 싣는다.
- 점 리터럴(0.5.7): 대상이 닫힌 집합이면 `.X`가 `error.X`다. 열린 `error`에서는 추론하지 않는다('Cannot infer `.X` from
  an open `error`, which can hold any name. ...'). 어떤 이름이든 받는 자리에서 추론하면 오타를 잡지 못하기 때문이다.
- `!else |err|`의 `err`는 결과의 집합 타입이다. `try ... else |err|`의 `err`는 본문에 있는 `!`들의 집합을 모두 합친
  타입이다(`joinErrTypes`, `:394`). 하나라도 열려 있으면 `error`다.

#### 예제로 보기: 막힌 전파를 고치는 세 가지

`NetError!str`을 돌려주는 함수를 다른 집합의 함수에서 `!`로 넘기면 `checkPropagate`가 막는다(6.4 `errset_prop.cy`).
고치는 방법은 셋이고, 호출자가 받는 정보가 서로 다르다.

```cy
-- x02_errset_map.cy
type NetError error:
    case Timeout
    case Refused

type FsError error:
    case NotFound

fn fetch(n int) -> NetError!str:
    if n == 0:
        return .Timeout
    if n == 1:
        return .Refused
    return 'body'

-- 1. 합집합으로 넓힌다
fn load_union(n int) -> (NetError || FsError)!str:
    return fetch(n)!

-- 2. 자기 집합의 이름으로 바꾼다
type LoadError error:
    case Unavailable
    case Retry

fn load_map(n int) -> LoadError!str:
    return fetch(n) !else |err|:
        return switch err:
            case .Timeout => .Retry
            case .Refused => .Unavailable

-- 3. 열린 !T로 놓는다
fn load_open(n int) -> !str:
    return fetch(n)!

fn show(r !str) -> str:          -- 닫힌 결과도 !str 자리에 들어온다
    v := r !else |err|:
        return str(err)
    return v

fn main():
    for 0..3 |n|:
        print('%{n}: %{show(load_union(n))} | %{show(load_map(n))} | %{show(load_open(n))}')
```

```
0: error.Timeout | error.Retry | error.Timeout
1: error.Refused | error.Unavailable | error.Refused
2: body | body | body
exit=0
```

| 꼴 | 부분집합 검사 | 호출자가 아는 것 | 피호출자에 이름이 늘면 |
|---|---|---|---|
| 합 `(NetError \|\| FsError)!str` | `NetError` ⊆ 합 | 모든 이름 | 합이 함께 커지고, 완전 `switch`를 쓴 호출자가 오류를 받는다 |
| 이름 바꾸기 `LoadError!str` | 새 이름만 검사 | 추상화된 이름 | 안쪽 `switch err`가 오류를 받는다 |
| 열린 `!str` | 언제나 통과 | 없음 | 아무 데서도 오류가 나지 않는다 |

둘째 꼴에서는 `switch err`에 `else`가 없는 것이 핵심이다. `err`의 타입이 열린 `error`가 아니라 `NetError`라서 완전성
검사가 걸린다. `.Timeout`과 `.Retry`는 각각 `NetError`와 `LoadError`에서 풀리는 점 리터럴이다. Rust라면
`impl From<NetError> for LoadError`에 한 번 적고 `?`가 부르는 변환을, Cyber는 호출 자리마다 적는다. 변환 코드가 숨지
않는 대신 같은 매핑이 여러 자리에 반복될 수 있다.

`show(r !str)`가 세 결과를 모두 받는 것은 `fitTarget`이 `NetError!T` · `LoadError!T`를 bitcast로 `!T`로 바꾸기 때문이다.
반대 방향(`!str`을 `LoadError!str`에)은 어떤 이름이 들었는지 정적으로 알 수 없어 거부한다.

#### 4.6.3 합 `||`

`||`는 이미 있던 비트 OR 연산자다. 피연산자가 타입이면 집합의 합으로 읽는다. `|` 하나를 쓰지 않은 이유는 그것이 캡처 ·
lambda 구분자(`|err|`, `|a, b|`, `if opt |v|:`)이기 때문이다(`project_error_sets.md` "합치기 연산자"). Zig에는
`A || B!T`가 `A || (B!T)`로 읽히는 함정이 있다. 이를 피하려고 괄호 없는 꼴은 파서가 거부하고, 반환 타입에서는
`(A || B)!T`나 별칭 `type LoadError = A || B`를 쓴다. 피연산자가 열린 `error`이면 거부한다. 열린 집합과의 합은 그냥
`!T`다.

#### 4.6.4 variance

0.5.7(2026-12-01 결정)에서 반환 타입만 covariant가 됐다. `sigFits`(`src/sema_err.zig:151`)는 다음이 모두 참일 때
맞는다고 판정한다.

- 파라미터 개수, `extern_`, `scope` 파라미터 위치가 같다.
- 파라미터 타입이 비트 단위로 같다.
- `retFits`(`:163`)가 참이다.

`retFits`는 같은 payload에서 `errTypeFits(from.err_t, to.err_t)`만 본다. 즉 E1 ⊆ E2이거나 to가 열린 `error`이면 참이다.
이 판정은 함수 심볼을 함수 타입 자리에 넣을 때, 함수 포인터 · `Func` · `&OpaqueFunc`로 변환할 때, trait 구현을 찾을
때(`get_trait_method_impl`, `src/types.zig:720`) 적용한다. 그래서 `os.File.read -> os.Error!int`가
`io.Reader.read -> !int`를 구현한다.

파라미터는 invariant다(6.4 `errset_contra.cy`: `fn(AB) -> int`는 `fn(A) -> int` 자리에 들어가지 않는다).
contravariance는 sound하지만 "결과가 파라미터인 일이 드물고 오버로드 맞추기를 단순하게 둔다"는 이유로 열지 않았다.
컨테이너 안의 집합(`[]A!T`, `Box[A!T]`)도 invariant다. 컨테이너에는 쓸 수 있으므로 covariant이면 집합 밖 이름이
들어간다. Java 배열의 실수를 피한 선택이다.

이 규칙은 모든 변환이 bitcast라서 가능하다. Rust처럼 `E`가 임의 타입이면 `From` 변환이 값을 바꾸므로 함수 타입 수준의
covariance를 줄 수 없다.

#### 예제로 보기: 작은 집합이 큰 집합을 대신하는 자리와 못 하는 자리

`A` ⊆ `AB`일 때 `A!int`가 들어갈 수 있는 자리를 모은다. 값, 함수 타입의 반환, trait 구현의 반환, 옵션의 payload다.

```cy
-- x02_errset_slots.cy
type A error:
    case X
type AB error:
    case X
    case Y

type Reader trait:
    fn read() -> AB!int

type Src:
    with Reader
    n int

fn (&Src) read() -> A!int:       -- 더 작은 집합으로 구현한다
    if self.n < 0:
        return .X
    return self.n

fn small() -> A!int:
    return .X

fn main():
    var v AB!int = small()       -- 값
    print(v !else -1)
    var f fn() -> AB!int = small -- 함수 타입의 반환 자리
    print(f() !else -2)
    var g fn() -> !int = f
    print(g() !else -3)
    var d ^Dyn[Reader] = ^Src{n: -1}
    print(d.read() !else -4)
    var o ?AB = A.X              -- 옵션의 payload로 들어가는 값
    print(o.?)
```

```
-1
-2
-3
-4
error.X
exit=0
```

네 자리 모두 받는 쪽이 읽기만 한다. 넓힌 타입으로 쓴 값이 옛 타입의 자리로 돌아가는 길이 없으므로 covariance가 안전하다.
`f`와 `g`의 대입에 thunk가 없다는 점도 볼 만하다. `sigFits`가 참이면 `semaFitTarget`의 `func_ptr` 분기가 같은 포인터에
bitcast만 씌운다(`src/sema_lit.zig:461`).

가변 컨테이너는 사정이 다르다.

```cy
-- x02_errset_invariant.cy
type A error:
    case X
type AB error:
    case X
    case Y

fn fill(xs &&[]AB!int):
    xs += error.Y

fn main():
    xs := []A!int{1, 2}
    fill(&&xs)
```

```
CompileError: Expected argument `&&[]AB!int`, found `&&[]A!int`, when calling `fn fill(&&[]AB!int) -> void`.

x02_errset_invariant.cy:13:10:
    fill(&&xs)
         ^~~~
exit=1
```

컴파일러가 이 호출을 받아 준다면 `fill`이 `xs`에 `error.Y`를 넣는다. 그런데 `main`에서 `[]A!int`의 원소를 푼 뒤
`case .X`만 적은 `switch`는 완전하다고 통과한다. 그 `switch`에 `Y`가 도달하면 맞는 case가 없다. 4.6.6의 호스트 함수가
일으키는 것과 같은 상태다. Java 배열은 같은 상황을 저장할 때의 런타임 검사로 막고, Cyber는 원소 타입에 `retFits`를
적용하지 않는 것으로 막는다. 읽기 전용인 `&[]AB!int`나 `[&const]AB!int`라면 covariant여도 sound하지만 그 구분은 두지
않았다. 원소 타입이 다른 인스턴스는 포인터가 다른 별개의 타입이라는 규칙(4.9.1)이 우선한다.

#### 4.6.5 `%E!%T`: 집합 infer 파라미터(0.5.10)

고차 함수가 `op fn() -> !%T`를 받으면 결과가 열린 `!T`로 넓어진다. 그러면 호출자의 오타 검사와 닫힌 함수의 `!` 전파가
무너진다. 계기는 `retry` 모듈이었다(`project_error_sets.md` "집합 infer 파라미터"). 0.5.10은 타입 자리의 `%E!%T`를
열었다. `sema_func.inferCtArgs`(`src/sema_func.zig:3212`)의 `.error_union` 분기(`:3289`)는 `err`가 infer 파라미터이면
그것을 `Result`의 둘째 파라미터로 묶는다. 열린 `!T`를 넘기면 `E = error`다. 묶인 뒤에는 뒤따르는 파라미터에서 쓸 수
있다(`when fn(E) -> bool`). 6.5에서 `retry_open`은 `!str`, `retry`는 `NetError!str`을 돌려주고, lambda 안의
`e == .TimedOut` 오타가 잡힌다.

제한이 셋 있다.

1. "오류 타입 파라미터 하나"이고 합집합 추론(`E1 || E2`)은 없다. Kotlin과 Swift에도 같은 자리에 제한이 있다. Kotlin
   KEEP-0462는 union 하나에 `Error`로 bound된 generic 파라미터를 하나만 허용한다("there might be only one generic
   parameter bounded by the `Error` type in a union"). Swift SE-0413은 여러 throw 지점의 union을 계산하지 않고
   `throws(E)`의 `E` 하나만 둔다.
2. lambda 파라미터 타입은 앞선 인자로 정한다. 그래서 `E`를 쓰는 lambda는 `E`를 묶는 인자 뒤에 와야 한다.
   `retry.run_if`가 `(policy, op, when)` 순서인 이유다.
3. 블록 lambda의 `return error.X`와 본문 `!`는 여전히 열린 `!U`로 무너진다. 식 lambda만 본문의 닫힌 결과 타입을 그대로
   쓴다(0.5.7).

#### 4.6.6 FFI 경계: `CHK_ERR_SET`

정적 보장이 런타임 검사로 바뀌는 곳이 하나 있다. `#[bind]` 호스트 함수가 집합을 돌려준다고 선언하면, 컴파일러는 그
선언을 믿고 `else` 없는 `switch`를 허용한다. 호스트 코드가 집합 밖 이름을 돌려주면 어떤 case에도 맞지 않는다. 그래서
코드 생성이 호출 직후에 opcode `CHK_ERR_SET`을 넣는다. 0.5.13에서 그 자리는 MIR을 바이트코드로 내리는 `mir_bc.zig`의
호출 분기다(`src/mir_bc.zig:2233` 이하). 방출 함수는 둘이다(`src/bc_emit.zig`).

- `push_chk_err_set`(`:507`): `hostFunc`를 직접 호출할 때 쓴다. 피연산자에 `*cy.Func`를 싣는다(`mir_bc.zig:2236`).
- `push_chk_err_set_dyn_reg`(`:518`): 함수 값(`call_ptr`) · 함수 union(`call_union`) · trait(`call_trait`)를 거친 호출에
  쓴다. 피호출자를 컴파일 타임에 모르므로 반환 타입 `*cy.Type`을 싣고 mode의 둘째 비트를 켠다(`mir_bc.zig:2242`,
  `:2247`). 0.5.11이 더했다(O-15).

둘 다 반환 타입이 닫힌 집합(`-> E`)이거나 그것을 든 결과(`-> E!T`)일 때만 명령을 낸다. 결과를 버리는
호출(`dest == null`)에는 내지 않는다. VM은 결과가 `E!T`이면 오류 case(태그 0)일 때만 `zCheckErrSet`을
부른다(`src/vm.c:2014`). 그 함수는 `ErrorSet.has`로 이름을 찾고, 없으면 panic한다(`src/vm.zig:1595`). 문구는 호출 방식에
따라 다르다(`writeNativeErrSetPanic`, `:1619`).

- 직접 호출: 'Native function `os.f` returned `error.Foo`, which is not in `os.Error`.'
- 값을 거친 호출: 'A native function called through a function value or a trait returned `error.Foo`, which is not in
  `mod.Error`.'

`-> E!T`이면 성공 경로의 비용은 dispatch 하나와 태그 비교 하나다. `-> E`는 값이 언제나 오류 이름이므로 부를 때마다
`zCheckErrSet`까지 부른다. 값을 거친 호출은 피호출자가 스크립트 함수여도 반환이 닫힌 집합이면 같은 명령을 지난다.
스크립트 함수는 집합을 어길 수 없으므로 이때의 검사는 언제나 통과한다.

0.5.10에서는 직접 호출만 검사했다. 같은 호스트 함수를 `f := host.check`로 부르면 집합 밖 이름이 통과했고, 그 값이 `else`
없는 `switch`에 닿으면 호스트 프로세스가 abort했다(10장 O-15). 이 구멍은 0.5.11에서 닫혔다. 이 장은 호스트 프로그램을
만들지 않았다. 대신 `src/lib_test/api.zig:234`의 시험 "A bind function that returns an error set panics for an error
outside the set."가 직접 호출 · 함수 값 · 함수 포인터 파라미터 · `Func` · `^Dyn` 다섯 경로의 panic 문구를 확인하며,
`adade453`에서 통과한다(회귀 시험 확인).

지금도 검사하지 않는 것은 셋이다(코드 판독, `0.5.11.md` "함수 값으로 부른 `#[bind]`의 error set 검사").

- 다른 타입 안에 든 집합(`?E`, 필드)
- 결과를 버리는 호출
- 컴파일 타임 호출

문서는 "네이티브가 낼 수 있는 이름은 모두 집합에 넣는다"는 규약으로 막는다. 2026-12-01 점검에서는 std · core에 닫힌
집합을 돌려주는 `#[bind]`가 없었다. 이 점검은 0.5.13에서 다시 하지 않았다(기록 인용).

#### 4.6.7 버린 것

버린 것은 다섯이다.

- payload. 실패 내용은 struct · choice 반환이나 `Diag` 인자로 전한다.
- 선언된 함수의 집합 추론. Zig의 inferred error set은 그 함수를 generic으로 만들어 함수 포인터를 얻기 어렵게 하고,
  재귀와 양립하지 않는다. 이때 컴파일러가 `anyerror`로 물러나는 것은 아니다. langref가 그 자리에 명시 집합을 쓰라고
  권하고, 실제로는 `anyerror`를 적는 일이 많다. 그 문제를 피하려고 버렸다.
- 익명 집합 `error{...}`.
- 합집합 추론.
- row polymorphism.

Zig와 갈리는 지점은 "추론하지 않는다"이고, Rust와 갈리는 지점은 "부분집합이 곧 변환이라 변환 코드가 없다, 대신 데이터가
없다"이다.

### 4.7 newtype(branded type)

`type UserId(int)`는 파서의 `parseUnnamedTupleField`가 이름이 `0`인 필드 하나로 읽은 tuple struct다. 별도 kind가 없고
`Struct.tuple = true`(`src/types.zig:1195`)다. 그래서 레이아웃은 필드 타입과 같다(`type.size(UserId)`는 8, 6.6). `==`,
출력, `Map` 키는 struct 일반 규칙을 따르므로 따로 선언하지 않아도 된다. `Map` 키는 0.5.4에서 core `AutoHash`에 struct
분기(필드 해시를 `splitmix64`로 섞음)가 들어오며 풀렸다. Rust `#[derive(Hash)]`는 매크로로 impl을 생성한다. Cyber에서는
core가 컴파일 타임 reflection(`#for`로 필드 순회)으로 해시 함수 본문을 인스턴스마다 펼친다.

연산자는 `with Ops[...]`로 물려받는다. 이것은 trait 구현이 아니다. `resolveOpsImpl`(`src/sema_type.zig:1355`)은 `with`
이름이 core의 표지 trait `Ops`(`sema.ops_sym`, `src/builtins/core.cy:1271`)로 풀릴 때만 인자 목록을 연산자로 읽는다.
읽은 연산자는 `Struct.field_ops` 비트(`BinaryExprOp`마다 1비트, `src/types.zig:1199`)에 남기고 impls 배열에는 넣지
않는다. 스크립트가 선언한 `Ops` trait는 보통 trait다.

검사 `checkOpsField`(`:1404`)는 다음을 본다.

- 필드가 정확히 하나인가.
- 그 필드가 수 타입(int · float · error set이 아닌 raw)인가.
- 같은 연산자 메서드를 따로 선언하지 않았는가.

`==` · `!=`는 선언 없이 이미 되므로 목록에 적으면 오류다.

`sema_expr.semaBinExpr`는 연산자 메서드를 찾기 전에 `fieldOpOf`(`src/sema_expr.zig:3681`, 부르는 곳은 `semaBinExpr`의
`:3308`과 단항 `-`의 `:2784`)로 비트를 본다. 비트가 있으면 필드를 꺼내 기존 수 연산 경로로 계산하고, 산술이면 결과를
다시 감싼다. 6.6의 `cyber compile` 덤프에서 `fn add_m(a Meters, b Meters) -> Meters: return a + b`는
`.fadd: %7 = %5 + %6` 뒤에 `.mov` 하나가 온다. `fn add_f(a float, b float)`의 `.fadd: %0 = %5 + %6`과 명령 하나 차이다.
코드 생성이 트리 IR → MIR → 바이트코드로 바뀐 0.5.13에서도 이 두 함수의 명령열은 0.5.10과 같고 `mov`도 그대로
남는다(실행 확인). "zero-cost"라기보다 "할당 없는 struct + 수 명령으로의 낮춤"이고, 남는 비용은 감싸기에서 생긴 레지스터
이동이다.

버린 대안과 이유는 다음과 같다(`project_branded_types.md`).

- Go처럼 전부 상속: `UserId + UserId`가 열린다.
- 맨 `with Ops`를 전부로 읽기.
- 연산자 묶음(`Ops[arith]`).
- `distinct` 원시 타입: `.int` kind 분기가 src에 34곳 넘게 있어, 새 원시 정체성을 모든 경로에 통과시켜야 한다.

수가 아닌 필드(`str`의 `+`)는 관리 값의 move · copy를 낮춤에서 다뤄야 해서 받지 않는다. 이름이 다른 피연산자가 필요한
연산(길이 × 수)은 메서드로 선언한다(6.6의 ``fn (Meters) `*`(k float) -> Meters``).

Haskell의 `GeneralizedNewtypeDeriving`과 비교하면, 둘 다 "기반 타입의 인스턴스를 골라 물려받기"다. 다만 Cyber는 연산자
목록에 한정되고 양쪽 피연산자가 같은 newtype이어야 한다. GND는 표현이 같다는 사실(GHC 7.8 이후 `Coercible`과 role)을
근거로 인스턴스 사전을 통째로 재사용한다. `with Ops`는 연산자마다 sema가 낮춤을 생성한다.

차원이 깨지는 `Meters * Meters -> Meters`도 ``with Ops[`*`]``라고 적으면 열린다(실행 확인: `Meters{1.5} * Meters{1.5}`가
`Meters{2.25}`). 막는 것은 언어가 아니라 목록이고, 그 판단을 선언에 드러내는 것이 결정의 목적이다. `Meters * float`처럼
피연산자 타입이 다른 연산은 목록으로 열 수 없어 메서드로 선언한다.

#### 예제로 보기: `Ops`로 여는 연산과 메서드로 적는 연산

같은 차원을 지키는 연산은 목록으로, 타입이 바뀌거나 필드가 수가 아닌 연산은 메서드로 선언한다.

```cy
-- x02_ops.cy
type Meters(float):
    with Ops[`+`, `<`]

type Seconds(float):
    with Ops[`+`]

type Speed(float)

type Path(str)

fn (Meters) `/`(t Seconds) -> Speed:       -- 차원이 바뀌는 연산은 메서드
    return Speed{self.0 / t.0}

fn (&Path) `/`(name str) -> Path:          -- 수가 아닌 필드의 연산도 메서드
    return Path{self.0 + '/' + name}

fn main():
    d := Meters{100.0} + Meters{50.0}
    print(d / Seconds{10.0})
    print(Path{'usr'} / 'lib' / 'cyber')
    print(Meters{1.0} < d)
```

```
Speed{15.0}
Path{'usr/lib/cyber'}
true
exit=0
```

`+`와 `<`는 `fieldOpOf`에서 수 명령으로 낮춰지고(`src/sema_expr.zig:3706` `semaFieldOp`), 두 `/`는
`opMethodSym`(`:3755`)이 찾은 메서드의 호출이다. `Meters / Seconds -> Speed`는 목록으로 열 수 없다. `field_ops`가
연산자마다 1비트라서 결과 타입을 적을 자리가 없기 때문이다. 결과는 산술이면 같은 newtype, 비교면 `bool`로 고정된다.

목록에 `+`가 있어도 피연산자는 같은 newtype이어야 한다. `Seconds`에도 `+`를 연 뒤 `Meters{1.0} + Seconds{2.0}`을 쓰면
'Expected type `Meters`, found `Seconds`.'다(실행 확인). 필드 타입만 보면 둘 다 `float`라서 계산할 수 있다. 하지만
`semaFieldOp`는 왼쪽 newtype을 기대 타입으로 삼아 오른쪽을 검사한 뒤에야 필드를 꺼낸다. `Meters{1.0} + 2.0`도 같은
이유로 거부된다.

필드가 수가 아니면(`type Path(str)`에 ``with Ops[`+`]``) 선언에서 멈춘다: '`with Ops` takes the operators of a number
type, and `Path` wraps `str`. Declare the operator as a method.'(실행 확인). `checkOpsField`가 이 오류를 내는 자리는
타입 선언이지 `+`를 쓴 자리가 아니다. 그래서 아무도 `+`를 부르지 않아도 오류다. 템플릿 본문처럼 쓰일 때까지 미루는
검사(4.10)와 대비된다.

### 4.8 trait, `Dyn`, default method, `Display`

`type Shape trait:`는 `generic_trait` 타입이고, 메서드는 `Func(.trait)`로 예약되어 선언 순서대로 vtable 인덱스를
받는다(`resolve_trait_type`, `src/sema_type.zig:154`). 구현 선언 `with Shape`는 struct(0.4 이전부터), enum ·
choice(0.5.0, `project_enum_traits.md`)에서 받는다. 실제 구현 검사는 모든 본문이 끝난 뒤
`resolveImplFuncs`(`src/compiler.zig:2669`)에서 하고, 메서드는 `get_trait_method_impl`(`src/types.zig:720`)이 찾는다.

0.4.4(F-22)부터는 파라미터 개수와 모든 파라미터 타입이 정확히 같고, 반환은 같거나 `retFits`(error set covariance)여야
구현으로 인정한다. 암시 변환(`int` → `float`)은 세지 않는다. 시그니처가 같은 메서드가 여럿이면 공유 수신자 `&T`를
고른다. 다른 수신자(값 · `^T` · `sink T` · `&&T`)는 `get_trait_method_impl`이 막지 않고 돌려주어, 이 함수를 부른 쪽이
거부하게 한다.

`Dyn` 쪽 제약은 Rust의 dyn compatibility(옛 이름 object safety: trait를 `dyn Trait`로 쓸 수 있는 조건)에 해당하는 것을
수신자 규칙 하나로 줄였다. trait 메서드는 수신자 없이 선언되고 언제나 shared borrow(`&T`)로 호출된다. 그래서 `&&T`
메서드는 trait를 구현하지 못한다. 값 · `^T` · `sink T` 수신자는 template 제약으로는 구현이지만 `Dyn`으로 쓸 수
없다(`checkDynReceivers`, `src/sema_type.zig:2047`; 6.7 `dyn_receiver.cy`). Rust에는 dispatch되는 메서드가 타입
파라미터를 가질 수 없다는 조항도 있다. 여기에 대응하는 것은 default method에 template 파라미터를 둘 수 없다는
규칙이다('A default method of a trait cannot have a template parameter.').

default method(0.4.19)는 `reserveDefaultMethods`(`src/sema_type.zig:1444`)가 만든다. 구현 타입마다 수신자가 `&T`인
메서드를 만들어 trait 메서드 본문을 붙인다. 본문 안 `self`의 타입은 `&Dyn[Trait]`다. 그래서 다른 trait 메서드 호출은
동적 dispatch이고 필드에는 접근할 수 없다. 즉 default method는 Haskell type class의 default처럼 사전 위에서만
동작하면서도, 본문은 구현 타입마다 따로 검사하고 생성한다(monomorphized default + dynamic self). 이름과 파라미터가 같은
메서드가 있으면 그것이 덮는다.

`Display`(0.5.0, `src/builtins/core.cy:1287`)는 `fn text() -> str` 하나의 nominal trait다. 구현을 선언하지 않고
`text()`만 있는 타입은 출력이 바뀌지 않는다(Go `Stringer`의 structural 만족과 반대). core의 `to_print_string`과
`str::@init`이 `type.implements(T, Display)`를 컴파일 타임에 물어 갈라지므로, 컨테이너 안 원소(`[]Side{...}`의
`{H, T, H}`)도 따른다(6.7).

trait는 제약으로도 쓴다. `fn total[T Shape](xs []T)`의 `T Shape`가 그 예다. `fn less(a Shape, b Shape)`처럼 trait를
파라미터 타입에 직접 쓰면 함수가 generic이 된다(docs.md "Generic types"; 6.7 `trait_param.cy`에서 `less(Circle, Sq)`가
동작). 멤버 없이 `@predicate(T type) -> bool`만 있는 trait(`Copyable`, `src/builtins/core.cy:1259`)는 컴파일 타임에
술어를 실행해 만족 여부를 정한다(`implements`, `src/sema_type.zig:2067`). Haskell의 type class 제약과 겉은 같다. 그러나
4.10에서 보듯 이 제약은 인스턴스를 만들 때 검사하는 관문일 뿐 본문 검사의 근거가 아니다.

trait · `Dyn[T]` · `Any`는 값의 타입이 아니다. trait는 구현 타입들의 이름이고, `Dyn[T]`는 `^` · `&` 뒤에서만 fat
pointer가 되는 크기 없는 타입이며, `Any`는 템플릿 파라미터의 제약이다. 0.5.10까지 이 구분은 부분적으로만 강제됐다.
0.4.5가 `[]Shape` · `?Shape` · 필드 · `Map` 키를 막았지만 다음은 막지 못했다(N-101 · N-102).

- `fn f(s Dyn[Shape])` · `fn f(n int) -> Shape`는 컴파일러가 'TODO: Dyn'으로 panic했다. 앞의 것은 `rs10`에서 종료 코드
  134로 실행 확인했고, 뒤의 것은 릴리스 노트 인용이다.
- `fn f(p ^Shape)`는 부르지 않으면 통과했다(`rs10` 실행 확인).
- `fn show(x Any)`는 선언은 통과한 뒤 호출에서 'Expected type `Any`. Found `int`.'가 났다.

0.5.13은 선언에서 막는다. 검사는 셋이다(`src/sema_type.zig`).

| 검사 | 자리 | 문구(실행 확인, 6.7) |
|---|---|---|
| `requireValueType`(`:1573`) | 파라미터 · 반환 · 지역 변수 · 전역 변수 · lambda · `fn(...)` 타입 · 역참조 | 'The type `Dyn[Shape]` has no size. It cannot be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.', '`Any` is not the type of a value. It cannot be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.' |
| `requirePointee`(`:1591`) | `^T` · `&T` · `Ptr[T]`의 대상 | 'The trait `Shape` is not the type of a value. It cannot be the target of a reference. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.' |
| `requireHeldTypes`(`:1609`) | core 컨테이너 템플릿(`Slice` · `Map` · `Set` · `Future` 등)의 타입 인자 | 'The trait `Shape` is not the type of a value. It cannot be held by `[]Shape`. Use a reference `^Dyn[Shape]`.', '`Any` is not the type of a value. It cannot be held by `[]Any`. ...' |

필드 · 옵션 · 벡터 원소 · case payload는 0.5.11의 `requireSize`(`:1560`)가 'The type `Dyn[Shape]` has no size. It cannot
be the type of a field.' 꼴로 막는다. `requireHeldTypes`가 따로 있는 이유는 레이아웃만 보아서는 드러나지 않기 때문이다.
`Slice[T]`에는 `Ptr[T]`만 있고 `Map`은 메서드 안에서만 값을 읽는다(함수 주석). 그래서 0.5.10의 `[]Shape{}`는 core 본문
안의 'The type `Shape` has no size.' + "While specializing `new_slice_buffer[Shape]`"로 떨어졌고(`rs10` 실행 확인),
부르지 않는 함수의 시그니처에서는 통과했다.

예외는 하나다. trait를 이름 있는 함수의 파라미터 타입으로 쓰면(`fn less(a Shape, b Shape)`) 전처럼 함수가 generic이
된다. `requireValueType`의 주석이 이 예외를 명시한다. core의 `meta` 함수가 선언하는 `-> Any`도 builtin chunk에 한해
통과시킨다. 앞 판 8절은 "같은 generic type인데 `Any`만 파라미터 자리에서 다르게 동작한다"를 열린 문제로 남겼다. 이제
"trait 이름은 generic 파라미터, `Any`는 `%T`로 쓰라는 오류"로 정리됐다.

#### 예제로 보기: default method의 `self`

default method의 본문이 정적으로 묶이는지 vtable을 거치는지를 덮어쓴 메서드로 구분한다.

```cy
-- x02_default_dispatch.cy
type Shape trait:
    fn name() -> str
    fn describe() -> str:
        return 'a ' + self.name()        -- self는 &Dyn[Shape]: vtable로 부른다

type Sq:
    with Shape
    s int

fn (&Sq) name() -> str:
    return 'square'

type Wide:
    with Shape
    sq Sq

fn (&Wide) name() -> str:
    return 'wide'

fn (&Wide) describe() -> str:
    return self.sq.describe() + ' inside ' + self.name()

fn by_dyn(s &Dyn[Shape]) -> str:
    return s.describe()

fn by_bound[T Shape](s &T) -> str:
    return s.describe()

fn main():
    w := Wide{sq: Sq{s: 1}}
    print(w.describe())
    print(by_dyn(&w))
    print(by_bound[Wide](&w))
    print(by_dyn(&w.sq))
```

```
a square inside wide
a square inside wide
a square inside wide
a square
exit=0
```

`Wide`는 `describe`를 덮으므로 세 경로(직접 호출, `&Dyn[Shape]`, `[T Shape]`) 모두 `Wide`의 것을 부른다. 직접 호출과
템플릿은 컴파일 타임에, `Dyn`은 vtable에서 고르지만 채워진 함수가 같다. `Wide.describe` 안의 `self.sq.describe()`는
`Sq`에 심긴 default이고, 그 안의 `self.name()`은 `square`를 부른다. `self`가 `Sq`를 가리키는 `&Dyn[Shape]`이기 때문이다.
바깥의 `Wide`는 안쪽 default의 `name` 호출을 가로채지 못한다. 구현 상속이 있는 언어에서는 부모 메서드의 `this.name()`이
자식으로 내려간다. 여기서는 포함(`sq Sq`)이라 두 값의 vtable이 따로다.

`self`가 `&Dyn[Shape]`라는 사실은 필드를 읽을 때 드러난다. `describe`의 본문을 `'a %{self.s}'`로 바꾸면 'Field `s` does
not exist in `&Dyn[Shape]`. A default method of a trait cannot access the fields of the implementing type, only the
methods of the trait.'다(실행 확인). 본문은 구현 타입마다 한 번씩 검사되므로(`reserveDefaultMethods`) 컴파일러는 이
시점에 `Sq`에 `s`가 있음을 안다. 그런데도 거부하는 것은 `semaMethodBody2`(`src/sema_local.zig:78`)가 default의 `self`를
`Dyn`으로 다시 묶기 때문이다. 이렇게 하면 어떤 구현에서는 통과하고 어떤 구현에서는 실패하는 default가 생기지 않는다.
trait 선언만 읽어도 본문의 옳고 그름이 정해진다. 템플릿 본문이 인스턴스마다 다르게 판정되는 것과 반대쪽 선택이다.

#### 예제로 보기: 수신자마다 허용되는 다형성

값 수신자로 구현한 타입은 template 제약은 만족하지만 `Dyn`은 되지 못한다.

```cy
-- x02_receiver_ok.cy
type Sized trait:
    fn size() -> int

type Unit:
    with Sized
    n int

fn (Unit) size() -> int:            -- 값 수신자
    return self.n


fn bound[T Sized](x T) -> int:
    return x.size()

fn main():
    print(bound[Unit](Unit{n: 3}))
```

```
3
exit=0
```

```cy
-- x02_dyn_value.cy
type Sized trait:
    fn size() -> int

type Unit:
    with Sized
    n int

fn (Unit) size() -> int:
    return self.n

fn by_dyn(x &Dyn[Sized]) -> int:
    return x.size()

fn main():
    u := Unit{n: 3}
    print(by_dyn(&u))
```

```
CompileError: `Unit` cannot be used as `Dyn[Sized]`. The method `size` takes the receiver as `Unit`, but a call through `Dyn` passes a shared borrow `&Unit`. Declare the method as `fn (&Unit) size(...)`.

x02_dyn_value.cy:17:18:
    print(by_dyn(&u))
                 ^~
exit=1
```

`bound[Unit]`은 인스턴스마다 `Unit.size`를 직접 부르는 코드를 만들므로 수신자를 값으로 넘길 수 있다. `by_dyn`의 코드는
하나이고 넘길 수 있는 것은 데이터 포인터뿐이다. 이 검사가 없으면 값 수신자 메서드가 포인터 비트를 `n`으로 읽는다. 거부는
`&u`를 `&Dyn[Sized]`로 바꾸는 자리(`checkDynReceivers`)에서 일어나므로, `Dyn`으로 쓰지 않는 한 값 수신자 구현은 문제가
없다.

exclusive borrow 수신자는 더 일찍, `with` 선언 자체에서 막힌다. `fn (&&Counter) size() -> int`로 구현한 `Counter`는 한
번도 쓰지 않아도 '`Counter` does not implement `fn size(Sized) -> int` from `Sized`. The method `size` takes an
exclusive borrow `&&Counter`, but a trait method takes a shared borrow `&Counter`. ...'다(실행 확인).

| 구현의 수신자 | `with Trait` | `[T Trait]` | `&Dyn[Trait]` |
|---|---|---|---|
| `&T` | 통과 | 통과 | 통과 |
| `T`, `^T`, `sink T` | 통과 | 통과 | 변환 자리에서 오류 |
| `&&T` | 선언에서 오류 | | |

`&&T`만 선언에서 막는 이유는 trait의 호출이 언제나 shared borrow라는 약속에 있다. `x &T`를 받은 제약 함수가 `x.size()`를
부를 때 값이 바뀐다면, 호출자는 trait 선언만 보고는 그것을 알 수 없다. Rust는 이 정보를 trait 메서드의 수신자(`&self`,
`&mut self`)에 적게 한다. Cyber는 적지 않는 대신 한쪽을 금지한다. 상태를 바꾸는 구현은 오류 문구가 말하는 대로 바꿀 것을
`^T` 뒤에 둔다.

### 4.9 template와 infer 파라미터

#### 4.9.1 인스턴스 캐시

`type Box[T Any]`는 `Template` 심볼이고 틀에는 파라미터 이름만 있다. 인스턴스는 `Instance`(`src/template.zig:16`)다.
`expand_template2`(`:382`)가 `VariantKey{param_types, params}`로 `template.instance_cache`를 찾는다. 없으면 인스턴스를
만들어 캐시에 먼저 넣은 뒤(주석 "Allow circular reference by resolving after the new symbol has been added to the
cache.") `reserve_template_instance`로 껍데기 타입을 만든다. 함수 본문 안의 확장은 `resolve_new_types = true`로
레이아웃까지 즉시 확정하고, 선언 위치(시그니처)의 확장은 핸들만 만든다.

캐시 덕분에 `Box[int]`는 어디서 써도 같은 `*Type`이고, 타입이 같은지는 포인터 비교로 충분하다. 그래서 캐시 키의 `eql`은
타입 시스템 soundness의 일부다.

0.4.2의 `VariantKeyContext.eql`은 Type이 아닌 파라미터를 비교한 자리에서 `return`해 뒤 파라미터를 보지 않았다. 그래서
해시 지문이 우연히 같으면 `Buf[1, 47]`이 `Buf[1, 45]`의 인스턴스로 대체됐다(F-23, 2026-11-08 `1ec8d581`). 지금의
`eql`(`src/template.zig:222`)은 모든 파라미터를 비교하고 다르면 `false`다. 6.8의 `cache_keys.cy`는 `Buf[1, k]`를 k =
1..599로 만들어 `type.size`가 k와 다른 경우를 센다. 0.5.13에서도 0을 출력했다.

#### 4.9.2 const 파라미터

`const` 템플릿 파라미터에 쓸 수 있는 타입은 `is_const_param_type`(`src/template.zig:591`)이 정한다. `type`, 모든 폭의
정수 · raw, `bool`, `EvalInt`, `EvalStr`, enum, 함수 심볼, 그리고 내부용 `PartialStructLayout` · `FuncSig`다. 그 밖의
타입은 'Unsupported `const` parameter type ...' 컴파일 오류다. 0.4.2에서는 해시, 비교, 이름 출력이 지원하는 종류가 서로
달라 `Flag[true]` · `Tag['a']` · `ByLvl[.high]`가 컴파일러 panic이었다(F-28, `bb5d1a05`). 6.8에서
`Flag[true, .high, 'tag']`의 이름이 `Flag[true, Lvl.high, 'tag']`로 나온다. `float`가 빠진 이유(값 동일성과 NaN ·
-0.0)는 `project_template_const_params.md`가 다룬다.

C++ non-type template parameter와 비교하면 같은 값 기반 monomorphization이다. Rust const generics(RFC 2000)보다 넓게
문자열과 함수 심볼까지 받는다. 반면 Zig `comptime`처럼 임의의 구조체 값을 키로 쓰지는 않는다(키는 해시 가능한 원시 값에
한정).

#### 4.9.3 `%T`: local inference

`fn pick(a %T, b T) -> T`처럼 타입 자리에 `%T`를 쓰면 함수가 `FuncKind.generic`이 되고, T는 호출 인자에서
묶인다(0.4.19). 인자는 왼쪽에서 오른쪽으로 맞춘다. 앞선 인자가 묶은 파라미터는 뒤 파라미터의 타입에서 쓸 수 있고, 뒤
파라미터의 타입이 새 파라미터를 선언할 수도 있다(`fn second(x %T, p Pair[T, %U])`).

추론 lambda `|x| expr`은 자기 타입이 없다. 그래서 lambda의 파라미터 타입은 앞선 인자가 묶은 함수 타입에서 받고, 반환 쪽
infer 파라미터(`fn(T) -> %U`)는 lambda 본문의 타입에서 묶는다. 이것이 Pierce & Turner식 local inference의 꼴이다. 기대
타입이 lambda로 흐르는 방향(checking)과 lambda 본문에서 U가 나오는 방향(synthesis)이 한 호출 안에 섞인다.

sema는 모든 식을 해석할 때 `Cstr`(`src/sema.zig:704`)을 내려보내고, 그 안의 `target_t`가 기대 타입이다. 상태는 셋이다.

- `target_t`가 없으면 synthesis에 해당한다.
- `target_t`가 `reqTypeCstr`와 함께 있으면 checking에 해당한다.
- `fit_target = false`이면 기대 타입이 검사가 아닌 hint로만 쓰인다(주석 "`target_t` serves as simply a type hint").

그러므로 기대 타입을 아래로 전파한다는 뜻에서는 bidirectional이라 부를 수 있다. 그러나 식의 형태마다 모드를 정해 둔
규율(introduction은 checking, elimination은 synthesis)로 명세된 것은 아니고, hint 상태가 그 구분을 흐린다. 이 장에서는
"기대 타입 전파가 있는 한 번의 전진 통과"라고만 부르고, 모드의 세부는 03장으로 넘긴다.

Pierce & Turner와의 차이는 타입 인자 쪽이 더 크다. 그들의 local type argument synthesis는 호출 하나의 인자 전체에서
제약을 모아 가장 좋은 타입 인자를 고른다. Cyber는 처음 묶인 값으로 고정한다. 그래서 `pick(1, 2.5)`는 `int → float` 암시
변환이 있는데도 'Expected type `int`, found `float`.' 오류다(0.5.13 실행 확인). `pick(none, 3)`은 뒤 인자를 보지 않고
'Cannot tell the type of `none` here. Write the option type.' 오류를 낸다.

추론이 되는 예는 6.8에 있다. `b.map(|x| 'n%{x}')`의 타입은 `Box[str]`이고, `map({1, 2, 3}, |x| x * 1.5)`의 값은
`{1.5, 3.0, 4.5}`이며, `map({1, 2}, |x| x > 1)`의 타입은 `[]bool`이다.

함수 템플릿 `fn add[T Any](a T, b T)`는 호출에서 타입 인자를 추론하지 않는다. `add[int](1, 2)`처럼 적어야 확장되고, 적지
않으면 오류가 `%`를 쓰라고 안내한다. 0.4.20부터는 템플릿 오버로드가 infer 파라미터 타입의 꼴(`[]%T` 대 `?%T`)로 갈린다.
0.5.10부터는 블록 lambda도 식 lambda처럼 추론 후보에 맞는다. 이것은 호환성 변경이다. `conv(1, |x|):` 블록이
`fn(float) -> float` 후보 대신 `conv(x %T, f fn(T) -> %U)`로 간다.

#### 예제로 보기: 묶는 인자와 맞추는 인자

타입을 정하는 인자는 `%T`가 붙은 하나뿐이고, 나머지는 정해진 타입에 맞춰진다. 다음은 통과하는 꼴을 모은 것이다.

```cy
-- x02_pick.cy
fn pick(a %T, b T) -> T:
    return a

fn first(xs []%T, fallback T) -> T:
    if xs.len() == 0:
        return fallback
    return xs[0]

fn invert(m &Map[%K, %V]) -> Map[V, K]:
    out := Map[V, K]{}
    for m.* |e|:
        out[e.value] = e.key
    return out

fn main():
    print(type.name(type.of(pick(1.5, 2))))        -- T = float, 2는 float로 변환
    print(type.name(type.of(pick(float(1), 2.5)))) -- 앞 인자의 타입을 적어 묶는다
    print(type.name(type.of(pick(?int(none), 3)))) -- none에 타입을 준다
    print(first([]float{}, 1))                     -- []%T가 T를 묶고 1이 맞춰진다
    var m Map[str, int] = {a: 1}
    print(type.name(type.of(invert(&m))))
```

```
float
float
?int
1.0
Map[int, str]
exit=0
```

첫 줄에서 `2`는 `T = float`가 정해진 뒤에 분석되므로 처음부터 `float` 리터럴로 만들어진다. `first([]float{}, 1)`도 같다.
`invert`는 `&Map[%K, %V]`처럼 borrow와 템플릿 인스턴스를 겹친 꼴에서도 두 변수가 묶이는 것을 보여 준다.
`inferCtArgs`(`src/sema_func.zig:3212`)가 매개변수의 타입 식과 인자 타입을 나란히 내려가며 묶는다.

순서를 뒤집은 `pick(1, 2.5)`와 첫 인자에 타입이 없는 `pick(none, 3)`은 위 본문에 적은 대로 오류다. 두 오류는 까닭이
다르다. 앞의 것은 `T = int`가 이미 정해진 뒤에 `2.5`가 맞지 않는 것이고, 뒤의 것은 묶을 타입 자체가 없는 것이다. 뒤 인자
`3`이 `int`라는 정보가 있어도 첫 인자를 분석하는 시점에는 보지 않는다. 고치려면 `x02_pick.cy`의 둘째와 셋째 줄처럼 첫
인자에 타입을 적는다.

두 인자의 최소 공통 타입을 고르는 규칙은 없다. 그래서 두 인자가 대등한 API(`min(a, b)` 꼴)에서는 어느 쪽을 `%T`로 할지가
공개 계약의 일부가 된다.

#### 4.9.4 `type X const:`

`type X const:`의 본문은 컴파일 타임에 실행되어 타입 값을 돌려준다. Zig의 `fn (comptime T) type`과 같은 자리다.
0.4.2에서는 결과 타입의 심볼 이름을 덮어써 `IntBox`가 `Pick[int]`로 개명되는 버그가 있었다(2026-11-04 `ab8163bc`).
0.5.9의 결정(`project_type_const_members.md`, F-272)은 두 가지를 정했다. 조회는 alias처럼 결과 타입을 따른다. 메서드
선언은 본문이 새로 만든 타입(`meta.new_struct`)에만 허용한다. 6.11에서 `Pick[int]`와 `IntBox`는 둘 다 `IntBox`로 나오고,
`Pick[int]{v: 5}` 초기화도 된다.

### 4.10 template 본문은 언제 검사되는가

STORY 4절의 확인 항목이다. 결론부터 말하면 정의 시점 검사는 없다. 근거는 세 가지다.

1. `resolveTemplate`(`src/sema_resolve.zig:166`)은 파라미터 이름 배열만 만든다. 본문 AST는 건드리지 않는다.
2. 템플릿 본문을 다른 경로로 해석하려 하면, 파라미터 값이 `Any` 자리표시자일 때 `getResolvedName`이
   `error.FoundDependentType`을 던진다(`src/sema_resolve.zig:1257`). C++ two-phase lookup의 1단계처럼 의존 이름을 미루는
   장치는 없고, 의존 타입을 만나면 중단한다.
3. trait 제약(`[T Shape]`)은 `check_instance_func_cstr`(`:150`)와 `implements`에서 인스턴스 인자를 거르는 관문으로만
   쓰인다. 제약을 근거로 본문을 검사하는 코드는 없다.

실행 확인은 6.10에 있다. 호출하지 않은 보통 함수의 `return 'xyz'`(`-> int`)는 컴파일 오류다. 그러나
`fn bad[T Shape](x T) -> int: return x.no_such_method() + 'xyz'`와, 인스턴스를 만들고 부르지 않은 `Bad[int].m`은 둘 다
조용히 통과한다. 오류는 부르는 순간에 난다. 0.4.16부터는 'While specializing `Bad[int]` here:'가 사용 지점을 함께 보여
준다(`src/chunk.zig:881`, 인스턴스의 `site`).

결과적으로 Cyber의 `%T`와 template은 C++ templates처럼 duck typing이다. 6.7의 `duck.cy`에서 `Blob`은 `Shape`를 선언하지
않았지만 `area()`가 있으므로 `fn total(xs []%T)`에 들어간다. `int`를 넣으면 'Cannot find the symbol `area` in `&int`.'
오류가 나고 'While specializing `total[int]`'가 붙는다. 제약을 원하면 `[T Shape]`를 써야 한다. 그때 `Blob`은 '`Blob`
does not implement `Shape`, which the parameter requires.'로 거부된다(nominal).

즉 같은 언어 안에 두 방식이 공존한다. 하나는 "선언한 trait로만 만족하는 nominal 제약"이고, 다른 하나는 "본문이 쓰는
이름으로 만족하는 structural duck typing"이다. C++로 옮기면 앞은 `requires`가 붙은 template이고 뒤는 제약 없는
template이다. 어느 쪽도 본문이 제약이 보장한 연산만 쓰는지 정의 시점에 검사하지 않는다는 점까지 C++20과 같다. 다른 점은
둘이다. 첫째는 의존하지 않는 이름이다. C++는 그것을 정의 시점에 검사하고, Cyber는 그것도 인스턴스를 만들 때까지 미룬다.
둘째는 만족을 판정하는 방법이다. C++20 concept은 식의 유효성으로 판정하는 structural 술어이고, Cyber의 trait 제약은
`with` 선언을 요구한다. 술어를 실행하는 것은 `@predicate` trait뿐이다.

### 4.11 함수 타입: `fn(...)`, `Func`, `OpaqueFunc`

함수 타입은 셋이다.

| 타입 | kind | 크기 | 담는 것 |
|---|---|---|---|
| `fn(int) -> int` (`funcptr_t[SIG]`) | `func_ptr` | 8 | 함수, 캡처 없는 lambda |
| `Func[fn(int) -> int]` | `func` | 8 | 위 + 클로저(힙 객체, managed) |
| `&OpaqueFunc[fn(int) -> int]` | borrow | 8 | 무엇이든 borrow로 받음(`sort`의 `less`) |

`Func`와 `OpaqueFunc`는 core 템플릿이다(`src/builtins/core.cy:3299`, `:3306`). 세 타입은 `fn` ⊂ `Func` ⊂ `OpaqueFunc`의
포함 관계다. `Func[F]`는 클로저 전용이 아니라 함수, 캡처 없는 lambda, 클로저를 담는 union이다. `OpaqueFunc`는 거기에
pinned closure까지 받는다. pinned closure는 borrow를 캡처해 호출 동안만 사는 클로저다.

캡처가 있는 lambda의 타입은 처음부터 `Func`이고, 암시 변환은 함수 포인터 → `Func` 방향만 있다. 그래서 6.12의
`var p fn(int) -> int = |x| x + k`는 'Expected type `fn(int) -> int`, found `Func[fn(int) -> int]`. The lambda captures
`k`, so it is a closure, which `fn(int) -> int` cannot hold. Use the type `Func[fn(int) -> int]` to hold it.' 오류다.
둘째 문장부터는 0.5.13이 더한 힌트이고(`sema_hint.funcValueHint`, `src/sema_hint.zig:453`), 0.5.10은 첫 문장만 냈다(두
바이너리로 실행 확인).

클로저는 0.5.0부터 값을 복사해 캡처하므로 `k = 99` 뒤에도 `c(1)`은 11이다. `Func`인 파라미터나 지역 변수를 캡처한
lambda는 0.5.12까지 pinned closure(`OpaqueFunc`)가 되어 함수 밖으로 돌려줄 수 없었다. 0.5.13부터는 `^T` 캡처처럼 참조를
잡아 `Func`가 된다(N-110, 릴리스 노트 인용. 캡처 규칙은 06장).

`Generator[int]`나 `Func[int]`처럼 함수 타입이 아닌 인자를 주면 0.5.13에서 '`Func` takes a function type, such as
`Func[fn() -> int]`, but found `int`.' 컴파일 오류다(N-129, 실행 확인).

`&OpaqueFunc`는 borrow이므로 lambda가 호출 동안만 살면 된다(`apply(|x| x * k, 2)`는 198). 0.5.10부터는 이름 있는 함수든
캡처 없는 lambda든 서명이 다른 것을 `&OpaqueFunc[F]`에 넘기면 컴파일 오류다. 전에는 컴파일되고 실행 중에 'Expected
active choice tag' panic이 났다(릴리스 노트 "호환성"). 오류 집합만 작은 함수는 covariance로 넘어간다.

#### 예제로 보기: 세 함수 타입이 받는 것

같은 세 함수에 이름 있는 함수, 캡처 없는 lambda, 값을 캡처한 lambda, borrow를 캡처한 lambda를 차례로 넘긴다.

```cy
-- x02_func_slots.cy
type Counter:
    n int

fn twice(x int) -> int:
    return x * 2

fn by_ptr(f fn(int) -> int) -> int:
    return f(10)
fn by_func(f Func[fn(int) -> int]) -> int:
    return f(10)
fn by_opaque(f &OpaqueFunc[fn(int) -> int]) -> int:
    return f(10)

fn adder(k int) -> Func[fn(int) -> int]:
    return |x| x + k                 -- 값 캡처: 함수를 벗어날 수 있다

fn main():
    print('%{by_ptr(twice)} %{by_func(twice)} %{by_opaque(twice)}')
    print('%{by_ptr(|x| x + 1)} %{by_func(|x| x + 1)} %{by_opaque(|x| x + 1)}')
    k := 5
    print('%{by_func(|x| x + k)} %{by_opaque(|x| x + k)}')
    c := Counter{n: 0}
    b := &c
    print(by_opaque(|x| x + b.n))    -- borrow 캡처(pinned): 호출 동안만
    print(adder(3)(4))
```

```
20 20 20
11 11 11
15 15
10
7
exit=0
```

| 넘기는 것 | `fn(int) -> int` | `Func[...]` | `&OpaqueFunc[...]` |
|---|---|---|---|
| 함수, 캡처 없는 lambda | 통과 | 통과 | 통과 |
| 값 캡처 lambda | 오류(6.12) | 통과 | 통과 |
| borrow 캡처 lambda | 오류 | 오류 | 통과 |

`adder`가 돌려준 lambda는 `k`의 scope가 끝난 뒤에도 동작한다. `Func`가 `k`의 사본을 담은 힙 객체이기 때문이다. borrow를
캡처한 lambda는 그렇게 할 수 없고, 그 자리는 타입이 막는다.

```cy
-- x02_func_pinned.cy
type Counter:
    n int

fn by_func(f Func[fn(int) -> int]) -> int:
    return f(10)

fn main():
    c := Counter{n: 0}
    b := &c
    print(by_func(|x| x + b.n))
```

```
CompileError: Expected argument `Func[fn(int) -> int]`, found `OpaqueFunc[fn(int) -> int]`, when calling `fn by_func(Func[fn(int) -> int]) -> int`. The lambda captures the borrow `b`, so it is a pinned closure, which `Func[fn(int) -> int]` cannot hold. Declare the parameter as `&OpaqueFunc[fn(int) -> int]`.

x02_func_pinned.cy:11:19:
    print(by_func(|x| x + b.n))
                  ^~~~~~~~~~~
exit=1
```

`by_func`가 `f`를 전역 변수나 필드에 저장하지 않는다는 사실은 본문을 보면 알 수 있지만, 검사는 시그니처만 본다. `Func`
파라미터는 "보관할 수 있다"는 선언이고, `&OpaqueFunc` 파라미터는 "이 호출 동안만 부른다"는 선언이다. 힌트도 후자로
바꾸라고 안내한다.

Rust라면 `impl Fn(i64) -> i64 + 'static`과 `&dyn Fn(i64) -> i64`의 차이에 해당한다. Rust는 그 사이, 곧 함수보다 짧지만
호출보다 긴 lifetime을 lifetime 변수로 적을 수 있다. Cyber에는 두 단계만 있다. 콜백을 부르기만 하는 API를 `Func`로
선언하면 borrow 캡처를 쓸 수 없게 된다. 그래서 `sort`의 `less`가 `&OpaqueFunc`인 것이 표준 모듈의 관례다.

### 4.12 정수 · float 혼합 연산

이항 산술(`+ - * / % **`)과 비교에서 두 피연산자가 수이고 타입이 다르면, 오른쪽을 왼쪽 타입으로 바꿔 보고 안 되면 왼쪽을
오른쪽 타입으로 바꾼다(0.4.20, `project_number_operands.md`). 새 변환은 없다. 암시 변환 표의 `Int[X] → Float[W]`,
`f32 → f64`, 정수 넓히기를 양쪽에 쓸 뿐이다.

결과는 정수로 돌아가지 않는다(`var n int = i * f`는 'Expected type `int`, found `float`.'). 정수 나눗셈은 그대로라서
`var h float = i / 2`는 `3.0`이다. 목표 타입은 변수나 호출이 든 식 안으로 번지지 않는다. 숫자 리터럴만은 예외여서
`var h float = 7 / 2`는 `3.5`다(03장 4.3의 예제). 비트 연산자는 바뀌지 않았다. `symbol`과 `error`는 raw kind지만
distinct라 수로 변환되지 않는다(F-201). 피연산자를 맞추는 규칙은 Julia의 `promote`에 가깝지만, Julia처럼 사용자가 확장할
수 있는 승격 표는 아니다.

이 변경과 함께 구멍 둘이 닫혔다. 하나는 왼쪽이 float인 산술이 오른쪽 타입을 검사하지 않아 비트를 그대로 float로 읽던
것이다(F-196: `f + 'abc'`가 오류 없이 `2.5`). 다른 하나는 컴파일 타임 평가에 있던 같은 구멍이다(F-197). 이것도 "타입
검사기의 구멍이 곧 메모리 해석 오류"인 구조의 사례다.

부호 있는 정수의 overflow는 0.5.0부터 panic('Integer overflow.')이고, 감싸기는 `wrapping_add` 같은 메서드로
명시한다(6.13, 자세한 것은 05장).

## 5. 소스 읽기 지도

줄 번호는 `adade453` 기준이다. 어긋나면 `rg -n 'fn 이름' src/`로 다시 찾는다.

1. `src/sym.zig:16` `SymType` → `:47` `Sym` → `:427` `Metadata` → `:547` `FuncSym` → `:899` `FuncKind` → `:923`
   `FuncInfo`(특히 `:972` `reached`) → `:980` `Func`.
2. `src/module.zig:25` `Module` → `:59` `isFuncUnique` → `:100` `addUniqueSym` → `:828` `is_sym_visible` → `:854`
   `getResolvedSym` → `:905` 인스턴스 메서드의 지연 생성.
3. `src/chunk.zig:58` `lazy_bodies`, `:371` `fallback_modules`, `:374` `syms`, `:378` `funcs`, `:881` "While
   specializing" 출력.
4. `src/compiler.zig:985` `compileInner`(1090 ~ 1195 구간의 단계 순서) → `:1465` `needsBody` → `:1485`
   `semaReachedFuncs` → `:2081` `loadChunk` → `:2199` `reserveChunkSyms` → `:2353` `resolveSym` → `:2407`
   `resolveChunkSyms` → `:2669` `resolveImplFuncs`.
5. `src/sema_resolve.zig:1246` `getResolvedName`, `:166` `resolveTemplate`, `:150` `check_instance_func_cstr`.
6. `src/types.zig:17` `TypeKind` → `:53` `TypeInfo` → `:84` `Type` → `:284` `reg_size` → `:447` `alignment` → `:489`
   `size` → `:533` `cast` → `:720` `get_trait_method_impl` → `:881` `Raw`(`err_set`) → `:893` `ErrorSet` → `:1016`
   `Result` → `:1037` `Option` → `:1165` `Struct`(`:1195` `tuple`, `:1199` `field_ops`).
7. `src/sema_type.zig:193` `ensure_resolved_type` → `:394` `reserve_error_set` → `:592` `declare_choice_cases` → `:1056`
   `resolveStructFields` → `:1355` `resolveOpsImpl` → `:1404` `checkOpsField` → `:1444` `reserveDefaultMethods` →
   `:1557` `max_value_size` → `:1560` `requireSize` → `:1573` `requireValueType` → `:1591` `requirePointee` → `:1609`
   `requireHeldTypes` → `:1699` `resolveResultType` → `:1759` `resolveOptionType` → `:2047` `checkDynReceivers` →
   `:2067` `implements`.
8. `src/sema_err.zig:140` `errTypeFits` → `:151` `sigFits` → `:163` `retFits` → `:236` `fitTarget` → `:348`
   `checkPropagate` → `:380` `checkCompareLit` → `:394` `joinErrTypes`.
9. `src/template.zig:16` `Instance` → `:163` `VariantKeyContext`(`:164` hash · `:222` eql) → `:382` `expand_template2` →
   `:591` `is_const_param_type` → `:737` `expandResolvedFuncTemplate`.
10. newtype 낮춤 `src/sema_expr.zig:3284` `semaBinExpr`(`:3308`), `:3681` `fieldOpOf`. infer `src/sema_func.zig:3212`
    `inferCtArgs`. 함수 값 오류의 힌트 `src/sema_hint.zig:453` `funcValueHint`.
11. FFI 경계 `src/mir_bc.zig:2236` · `:2242` · `:2247` → `src/bc_emit.zig:507` `push_chk_err_set`, `:518`
    `push_chk_err_set_dyn_reg` → `src/vm.c:2014` → `src/vm.zig:1595` `zCheckErrSet`. 패딩 0 채우기
    `src/bc_emit.zig:1427` `push_zero_gaps`. 0.5.10의 `src/bc_gen.zig`는 없어졌다(트리 IR → MIR → 바이트코드, 04장).
12. core 선언: `src/builtins/core.cy:1259` `Copyable`, `:1271` `Ops`, `:1287` `Display`, `:1546` `Slice`, `:2159`
    `AsSpan`, `:2172` `ConstSpan`, `:3299` `Func`, `:3306` `OpaqueFunc`, `:6434` `Result`, `:6454` `Option`, `:7257`
    `Dyn`. 생성 함수 `src/builtins/core.zig:904` `createOptionType`, `:624` `create_dyn_type`.

## 6. 실험

예제는 `ex/02/` 아래에 두었다(작업 폴더, 저장소 밖). 앞 판의 예제 파일은 남아 있지 않아 본문의 코드 블록에서 다시
만들었다. 줄여 적었던 예제(`layout.cy`, 6.3의 덤프, 오류 예제들)는 같은 내용으로 새로 썼다.

모든 예제를 0.5.13 macOS aarch64 ReleaseSafe 바이너리로 실행했다(실행 확인). 아래 출력은 따로 적지 않으면 0.5.10 판의
출력과 글자 단위로 같았다. 달라진 곳은 6.6의 덤프 주소, 6.11의 표, 6.12의 오류 문구, 새로 더한 6.14다.

Linux aarch64(musl 정적, alpine 컨테이너)로는 예제 여섯 개와 6.6의 덤프만 다시 돌렸다. 여섯 개는 `order_cycle.cy`,
`layout.cy`, `repr.cy`, `old_padding.cy`, `old_unwrap2.cy`, `numeric.cy`다. 여섯 예제의 결과는 경로 접두(`/w/`)와 stdout
· stderr가 섞이는 순서 말고는 macOS와 같았다. 덤프는 경로와 포인터 값이 달랐다(6.6). 나머지 예제의 Linux 출력은
0.5.13에서 다시 확인하지 않았다. x86_64는 이번에 돌리지 않았다.

### 6.1 선언 순서와 순환

```cy
fn main():
    a := ^A{v: 1, b: none}
    b := ^B{v: 2, a: a}
    a.b = b
    print(a.b.?.v)
    print(later(3))
    a.b = none            -- 순환을 끊는다. 두지 않으면 종료 시 순환 panic

type A:
    v int
    b ?^B

type B:
    v int
    a ?^A

fn later(n int) -> int:
    return n * K

const K = 10
```

```
2
30
```

`a.b = none` 줄을 빼면 출력 뒤에 'Reference cycle: 2 heap objects are still alive after the program ended: `A` x1, `B`
x1. ...' panic으로 끝난다. 종료 코드는 1이고, macOS와 Linux에서 같다(06장의 순환 탐지). 값으로 서로를
담으면(`type A: b B` / `type B: a A`) 컴파일 오류다.

```
CompileError: A struct cannot contain itself, directly or through its fields.

cycle_error.cy:5:7:
    a A
      ^
cycle_error.cy:3:7:
    b B
      ^
cycle_error.cy:2:1:
type A:
^~~~~~~
```

### 6.2 크기

`layout.cy`는 `type.size(T)`를 타입마다 찍는다. 출력은 4.5.3의 표와 같고(`?&P` 16, `??int` 24, `!P` 24, `Fail` 8,
`^Dyn[Display]` 16, `[&const]int` 16 등), macOS와 Linux에서 같다. 크기 한도는 `bigval2.cy`로 확인했다.
`type.size([8191]int)`는 65528이고, `[8192]int`는 4.5.3의 'too large' 컴파일 오류다.

### 6.3 런타임 표현 덤프

```cy
fn words(name str, p Ptr[int], n int):
    out := name + ':'
    for 0..n |i|:
        out += ' ' + str(p[i])
    print(out)

fn mk(v int) -> Fail!int:
    if v < 0:
        return error.Neg
    return v

fn main():
    o1 := ?int(42)
    words('?int(42)', as[Ptr[int]] &o1, 2)
    -- ... 같은 방식으로 ?int(none), ?^P(none), Shape 세 case, mk(5), mk(-1)
    e := Fail.Neg
    var open error = e         -- 닫힌 집합 → 열린 error: 같은 비트
    words('Fail.Neg', as[Ptr[int]] &e, 1)
    words('error(Fail.Neg)', as[Ptr[int]] &open, 1)
```

```
?int(42): 1 42
?int(none) tag: 0
?^P(none): 0
rect(7,8): 1 7 8
circle(1.0): 0 4607182418800017408
point tag: 2
mk(5): 1 5
mk(-1): 0 53
Fail.Neg: 53
error(Fail.Neg): 53
```

`4607182418800017408`은 `0x3FF0000000000000`, 곧 1.0이다. 심볼 id 53은 0.5.10 판과 같은 값이 나왔고, macOS와 Linux에서
같다. 이 예제는 `as[Ptr[int]]`를 쓰므로 `deny_raw_ptrs`를 켠 임베딩에서는 컴파일 오류다(F-06, 08장).

### 6.4 error set

```cy
type FsError error:
    case NotFound
    case Denied

type ParseError error:
    case Syntax
    case NotFound          -- 같은 이름은 같은 심볼이다

type LoadError = FsError || ParseError

fn read(path str) -> FsError!str:
    if path == '':
        return .NotFound           -- 점 리터럴: 대상이 닫힌 집합
    if path == 'secret':
        return error.Denied
    return 'body of ' + path

fn parse(s str) -> ParseError!int:
    if s.len() > 20:
        return .Syntax
    return s.len()

fn load(path str) -> LoadError!int:
    return parse(read(path)!)!     -- 두 집합 모두 LoadError의 부분집합

fn describe(e LoadError) -> str:
    return switch e:               -- else 없이 완전
        case .NotFound => 'not found'
        case .Denied => 'denied'
        case .Syntax => 'syntax'

fn main():
    for {'a.txt', '', 'secret', 'very-long-file-name.txt'} |p|:
        n := load(p) !else |err|:
            print('%{p}: %{describe(err)} (%{type.name(type.of(err))})')
            continue
        print('%{p}: %{n}')
    print(FsError.NotFound == ParseError.NotFound)
    print(type.name(type.of(load)))
    print(type.name((FsError || ParseError)!int))
    -- 반환 covariance: FsError!str 함수가 !str 함수 타입 자리에
    var f fn(str) -> !str = read
    print(f('x') !else 'failed')
    print(f('') !else 'failed')
```

```
a.txt: 13
: not found (LoadError)
secret: denied (LoadError)
very-long-file-name.txt: syntax (LoadError)
true
fn(str) -> LoadError!int
LoadError!int
body of x
failed
```

별칭 없이 쓴 `(FsError || ParseError)!int`가 `LoadError!int`로 출력된다. 원소가 같은 합은 처음 resolve된 별칭 이름으로
찍는다는 규칙(`ErrorSet.alias`)이다. 다음은 실패하는 예 다섯 개다(0.5.13 실행 확인).

```
-- errset_typo.cy: if err == error.NotFoud:
CompileError: `error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you mean `error.NotFound`? Its names are `Denied` and `NotFound`.

-- errset_missing.cy: switch e: case .NotFound => 1  (FsError에 Denied, Busy가 더 있음)
CompileError: The `switch` on the error set `FsError` does not handle `error.Denied` and `error.Busy`. Add a `case` for each, or an `else`.

-- errset_prop.cy: fn load() -> FsError!str: return fetch()!   (fetch -> NetError!str)
CompileError: `!` would return `error.Timeout` from a function that returns `FsError!str`, but the error set `FsError` does not have it. Add it to `FsError`, or handle the error here with `!else` or `try`.

-- errset_prop_open.cy: fn load() -> FsError!str: return fetch()!   (fetch -> !str)
CompileError: `!` would return any `error` from a function that returns `FsError!str`, but only the names of `FsError` can leave it. The call returns an open `!T`. Handle the error here with `!else` or `try`, or give the function an open `!T` return type.

-- errset_contra.cy: var g fn(A) -> int = takes_ab   (takes_ab(e AB), AB = A || B)
CompileError: Expected type `fn(A) -> int`, found `fn(AB) -> int`.
```

마지막 예는 파라미터가 invariant임을 실행으로 확인한 것이다. sound한 contravariance였다면 통과했을 코드다.

`fn main()` 안에서 `f('x')!`를 쓰면 'Expected a `!T` or `error` return type for `!`. The function `main` returns `void`,
so `!` cannot pass the error on. Declare it `-> !void`, or handle the error here with `!else` or `try`.' 오류다. `!`가
panic으로 동작하는 곳은 최상위 main 블록(함수 없이 쓴 스크립트)뿐이다('panic: Unwrapped error `error.Empty`.',
`errset_top_bang.cy`).

### 6.5 `%E!%T`

```cy
type NetError error:
    case Timeout
    case Refused

fn fetch(n int) -> NetError!str:
    if n < 2:
        return .Timeout
    return 'payload'

-- 열린 !%T: 집합이 error로 넓어진다
fn retry_open(times int, op fn(int) -> !%T) -> !T:
    for 0..times |i|:
        return op(i) !else:
            continue
    return error.Timeout

-- %E!%T: 집합을 E로 묶어 보존한다
fn retry(times int, op fn(int) -> %E!%T, when fn(E) -> bool) -> E!T:
    var last ?E = none
    for 0..times |i|:
        r := op(i)
        v := r !else |err|:
            if not when(err):
                return err
            last = err
            continue
        return v
    return last.?

fn main():
    print(type.name(type.of(retry_open(3, fetch))))
    print(type.name(type.of(retry(3, fetch, |e| e == .Timeout))))
    print(retry(3, fetch, |e| e == .Timeout) !else 'gave up')
    print(retry(3, fetch, |e| e == .Refused) !else 'gave up')
```

```
!str
NetError!str
payload
gave up
```

lambda에 오타를 내 `|e| e == .TimedOut`으로 쓰면 'CompileError: `.TimedOut` is not in the error set `NetError`. Did you
mean `.Timeout`? Its names are `Refused` and `Timeout`.'가 나온다. `E`가 앞 인자에서 묶였기 때문에 lambda 파라미터의
타입이 `NetError`가 되고 점 리터럴이 검사된다. `retry_open`의 결과에서는 이런 오타가 잡히지 않는다. 집합이 열린
`error`로 넓어져서, 호출자가 `err == error.TimedOut`이라고 비교해도 오류가 아니다.

### 6.6 newtype

```cy
type UserId(int)
type OrderId(int)
type Meters(float):
    with Ops[`+`, `-`, `<`]

fn (Meters) `*`(k float) -> Meters:
    return Meters{self.0 * k}

fn owner(id UserId) -> str:
    return 'user %{id.0}'

fn main():
    u := UserId{5}
    print(owner(u))
    print(u)
    print(int(u) + 1)
    print(type.size(UserId))
    print(u == UserId{5})
    m := Map[UserId, str]{}
    m[UserId{1}] = 'ann'
    m[UserId{2}] = 'bob'
    print(m[UserId{2}])
    a := Meters{1.5}
    b := Meters{2.0}
    print(a + b)
    print(-a)
    print(a < b)
    print(a * 3.0)
```

```
user 5
UserId{5}
6
8
true
bob
Meters{3.5}
Meters{-1.5}
true
Meters{4.5}
```

`owner(OrderId{1})`은 'Expected argument `UserId`, found `OrderId`, when calling `fn owner(UserId) -> str`.' 오류다.
`with Ops[`+`]`만 연 `Meters`에서 `a * a`는 'Cannot find the symbol `*` for `Meters`.' 오류다. 다음은 바이트코드를 견준
것이다(`cyber compile newtype_bc.cy`, 발췌).

```
--0 `fn add_m`
0:184 .chk_stk: ret=1, frame=8
0:187 .fadd: %7 = %5 + %6
0:191 .mov: %0 = %7
0:194 .ret: 
--1 `fn add_f`
0:198 .chk_stk: ret=1, frame=7
0:201 .fadd: %0 = %5 + %6
0:205 .ret: 
```

0.5.10 판의 덤프와 견주면 pc가 44씩 작아졌을 뿐 두 함수의 명령은 같다. 함수 사이에는 디버그 정보용 `.nop32` 한 줄이
있는데 발췌에서는 뺐다. 이 덤프는 macOS와 Linux에서 여덟 줄이 달랐다. 한 줄은 chunk 경로이고, 나머지는 모두
`.const_64`로 박힌 포인터 값, 곧 주소다(`2562833663712` 대 `3735628170976`). 명령열은 같다.

### 6.7 trait · `Dyn` · default method · `Display` · 제약

```cy
type Shape trait:
    fn area() -> float
    fn label() -> str:                 -- 기본 메서드
        return 'shape of area %{self.area()}'

type Circle:
    with Shape
    r float

fn (&Circle) area() -> float:
    return 3.0 * self.r * self.r

type Square:
    with Shape
    with Display
    s float

fn (&Square) area() -> float:
    return self.s * self.s

fn (&Square) label() -> str:           -- 기본 메서드를 덮는다
    return 'square %{self.s}'

fn (&Square) text() -> str:
    return '[]%{self.s}'

type Side enum:
    with Display
    case heads
    case tails

fn (&Side) text() -> str:
    return switch self.*:
        case .heads => 'H'
        case .tails => 'T'

-- 정적 dispatch: T Shape 제약, 인스턴스마다 monomorphization
fn total[T Shape](xs []T) -> float:
    sum := 0.0
    for xs |&x|:
        sum += x.area()
    return sum

fn main():
    shapes := []^Dyn[Shape]{^Circle{r: 1.0}, ^Square{s: 2.0}}
    for shapes |s|:
        print(s.label())
    print(total[Circle]({Circle{r: 1.0}, Circle{r: 2.0}}))
    sq := Square{s: 3.0}
    print(sq)
    print('flips: %{[]Side{.heads, .tails, .heads}}')
    print(type.implements(Square, Display))
    print(type.size(^Dyn[Shape]))
```

```
shape of area 3.0
square 2.0
15.0
[]3.0
flips: {H, T, H}
true
16
```

다음은 nominal 제약과 duck typing을 대비한 예다.

```cy
-- duck.cy: Blob은 Shape를 선언하지 않았지만 area()가 있다
fn total(xs []%T) -> float:
    s := 0.0
    for xs |&x|:
        s += x.area()
    return s
-- total({Circle{r: 1.0}}) → 3.0, total({Blob{a: 2.5}}) → 2.5
```

```
-- duck_bound.cy: fn total[T Shape](xs []T), total[Blob](...)
CompileError: `Blob` does not implement `Shape`, which the parameter requires.

-- duck_fail.cy: fn total(xs []%T), total({1, 2})
CompileError: Cannot find the symbol `area` in `&int`.

duck_fail.cy:4:16:
        s += x.area()
               ^~~~
While specializing `total[int]` here:
duck_fail.cy:7:11:
    print(total({1, 2}))
          ^~~~~~~~~~~~~
```

`trait_param.cy`의 `fn less(a Shape, b Shape) -> bool`은 `less(Circle{r: 1.0}, Sq{s: 2.0})`과
`less(Sq{s: 1.0}, Sq{s: 2.0})`에 모두 `true`를 돌려준다. 타입은 파라미터마다 따로 묶인다. 값 수신자 메서드로 구현한 타입을
`Dyn`에 담으면(`var d ^Dyn[Sized] = ^Unit{n: 1}`) 다음 오류가 난다.

```
CompileError: `Unit` cannot be used as `Dyn[Sized]`. The method `size` takes the receiver as `Unit`, but a call through `Dyn` passes a shared borrow `&Unit`. Declare the method as `fn (&Unit) size(...)`.
```

trait, `Dyn`, `Any`를 값 자리에 쓴 다음 예는 0.5.13에서 선언 시점 오류가 되었다(4.8의 표).

```
-- valtype8.cy: fn f(s Dyn[Shape]): pass        (부르지 않는다)
CompileError: The type `Dyn[Shape]` has no size. It cannot be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.

-- old_any.cy: fn show(x Any): print(x)
CompileError: `Any` is not the type of a value. It cannot be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.

-- valtype7.cy: var a Any = 1
CompileError: `Any` is not the type of a value. It cannot be the type of a variable. It only constrains a template parameter, such as `[T Any]`.

-- valtype2.cy: xs := []Shape{}
CompileError: The trait `Shape` is not the type of a value. It cannot be held by `[]Shape`. Use a reference `^Dyn[Shape]`.

-- valtype4.cy: var m Map[str, Shape] = {}
CompileError: The trait `Shape` is not the type of a value. It cannot be held by `Map[str, Shape]`. Use a reference `^Dyn[Shape]`.

-- valtype3.cy: xs := []Any{}
CompileError: `Any` is not the type of a value. It cannot be held by `[]Any`. It only constrains a template parameter, such as `[T Any]`.

-- valtype5.cy: fn f(p ^Shape): pass          (부르지 않는다)
CompileError: The trait `Shape` is not the type of a value. It cannot be the target of a reference. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.

-- valtype.cy: type H: d Dyn[Shape]   /   valtype6.cy: fn f(p ?Shape)
CompileError: The type `Dyn[Shape]` has no size. It cannot be the type of a field.
CompileError: The type `Shape` has no size, so an option cannot hold it.
```

같은 파일을 0.5.10 바이너리로 돌린 결과는 이랬다(`rs10` 실행 확인).

- `valtype8.cy`: 컴파일러가 'TODO: Dyn'으로 panic했다(종료 134).
- `valtype5.cy`: 통과해 `1`을 찍었다.
- `old_any.cy`: 호출 자리에서 'Expected type `Any`. Found `int`.' 오류가 났다.
- `valtype2.cy`: core 본문 안에서 'The type `Shape` has no size.' 오류가 나고 "While specializing
  `new_slice_buffer[Shape]`"가 붙었다.

### 6.8 template

```cy
type Box[T Any]:
    inner T

fn (&Box[]) map(f fn(T) -> %U) -> Box[U]:
    return Box[U]{inner: f(self.inner)}

type Grid[T Any, const N int]:
    cells [N]T

type Lvl enum:
    case low
    case high

type Flag[const B bool, const L Lvl, const S EvalStr]:
    x int

fn pick(a %T, b T) -> T:
    return a

fn map(items []%T, f fn(T) -> %U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

fn main():
    b := Box[int]{inner: 7}
    s := b.map(|x| 'n%{x}')
    print(type.name(type.of(s)))
    print(s.inner)
    g := Grid[int, 3]{cells: {1, 2, 3}}
    print(type.name(type.of(g)))
    print(type.size(Grid[int, 3]))
    print(type.name(Flag[true, .high, 'tag']))
    print(pick(1, 2))
    print(pick(1.5, 2.5))
    print(map({1, 2, 3}, |x| x * 1.5))
    print(type.name(type.of(map({1, 2}, |x| x > 1))))
```

```
Box[str]
n7
Grid[int, 3]
24
Flag[true, Lvl.high, 'tag']
1
1.5
{1.5, 3.0, 4.5}
[]bool
```

`cache_keys.cy`(생성기로 만든 600줄)는 템플릿 캐시가 서로 다른 `const` 인자를 같은 키로 보던 버그(F-23)의 회귀 검사다.
`type Buf[const A int, const N int]: data [N]byte`를 k = 1..599에 대해 만들고 `type.size(Buf[1, k]) != k`인 경우를 센다.
출력은 `mismatches: 0`이다.

### 6.9 가시성

`mods/email.cy`:

```cy
type Email(-str)

fn Email::parse(s str) -> ?Email:
    if s.index('@') == none:
        return none
    return Email{s}

fn (&Email) text() -> str:
    return self.0

-fn secret() -> int:
    return 7
```

`use mail 'mods/email.cy'`로 가져오면 `mail.Email.parse('a@b.c').?.text()`는 `a@b.c`이고 `parse('nope') == none`은
`true`다. 경계를 넘는 세 시도는 다음과 같이 거부된다(0.5.13 실행 확인).

```
-- mail.Email{'not-an-email'}
CompileError: Cannot access the private field `0` in `Email`. A symbol declared with `-` is only visible to the module that declares it.
-- e.0
CompileError: Cannot access the private field `0` in `Email`. A symbol declared with `-` is only visible to the module that declares it.
-- mail.secret()
CompileError: Cannot access the private symbol `secret` in `email`. A symbol declared with `-` is only visible to the module that declares it.
```

### 6.10 본문 검사 시점

```cy
-- lazy_user.cy
fn never() -> int:          -- 한 번도 호출되지 않는 보통 함수
    return 'xyz'
fn main():
    print('ok')
```

```
CompileError: Expected type `int`, found `str`.

lazy_user.cy:2:12:
    return 'xyz'
           ^~~~~
```

```cy
-- lazy_tmpl.cy
type Shape trait:
    fn area() -> float

-- 제약이 있어도 본문은 정의 시점에 검사하지 않는다
fn bad[T Shape](x T) -> int:
    return x.no_such_method() + 'xyz'

type Bad[T Any]:
    v T
fn (&Bad[]) m() -> int:
    return 'xyz'

fn main():
    b := Bad[int]{v: 1}      -- 인스턴스는 만들지만 m은 부르지 않는다
    print('ok %{b.v}')
```

```
ok 1
```

`print(b.m())`를 부르면 오류가 난다.

```
CompileError: Expected type `int`, found `str`.

lazy_tmpl_use.cy:4:12:
    return 'xyz'
           ^~~~~
While specializing `Bad[int]` here:
lazy_tmpl_use.cy:6:10:
    b := Bad[int]{v: 1}
         ^~~~~~~~
```

trace는 메서드가 아니라 타입 인스턴스를 처음 요구한 자리(`site`)를 가리킨다. core와 표준 모듈의 lazy body는 사용자
스크립트로 오류를 재현할 수 없어 코드 판독과 릴리스 노트로만 적었다.

함수 템플릿을 타입 인자 없이 부르면(`fn add[T Any](a T, b T)`에 `add(1, 2)`) '`add` is a function template, so a call
does not infer its template parameters. Give them, `add[int](...)`, or declare them in the parameter types with `%`,
`fn add(x %T)`.' 오류다(`tmplfn.cy`).

### 6.11 옛 02장 발견의 재확인

0.4.2 기준의 옛 02장이 적은 발견과 0.5.10 판이 더한 발견을 0.5.13으로 다시 돌렸다. 표의 "실행"은 이 장의 예제를 0.5.13
바이너리로 돌렸다는 뜻이다. "회귀 시험"은 `adade453`의 `src/test/`에 그 시험이 있고 `src/behavior_test.zig`에 등록돼
있으며, behavior 시험 전체(1739개)가 통과했다는 뜻이다.

| 옛 항목 | 0.5.13 결과 | 검증 | 상태 |
|---|---|---|---|
| trait 파라미터 미검사, 적은 파라미터에서 컴파일러 panic | 타입이 다른 구현(`f22.cy`)과 파라미터가 모자란 구현(`f22b.cy`) 모두 '`C` does not implement `fn scale(Shape, float) -> float` from `Shape`.' | 실행. 회귀 시험 `types/trait_param_type_error.cy` · `trait_param_count_error.cy` · `trait_param_extra_error.cy` | 닫힘. 0.4.4 `40bfa711`(F-22) |
| 반환만 다른 오버로드 | '`f` has already been declared with the same parameters. Overloads must differ in their parameter types, not only in the return type.' | 실행(`f21.cy`) | 닫힘. 0.4.4 `cf4aa84a`(F-21) |
| 템플릿 캐시 `eql` 조기 return | `mismatches: 0`(6.8) | 실행(`cache_keys.cy`) | 닫힘. `1ec8d581`(F-23) |
| `bool` · `EvalStr` · enum const 파라미터 panic | `Flag[true, Lvl.high, 'tag']`(6.8) | 실행 | 닫힘. `bb5d1a05`(F-28) |
| `type X const:`가 결과 타입 개명, `Pick[int]{...}`가 'Unsupported: type_const' | `IntBox` · `IntBox` · `5` | 실행(`typeconst.cy`) | 닫힘. 개명은 `ab8163bc`, 멤버 규칙은 F-272(2026-12-05) |
| `-` 가시성 미강제 | 6.9의 오류 | 실행 | 닫힘. `2646638d`(F-30) |
| `Object.toString()` 뒤 종료 시 'integer overflow' | `Object(^'s')` · `Object(^5)`의 `to_string()` · `downcast(^int)` 뒤 `end`까지 정상 | 실행(`old_object.cy`) | 해소. 어느 커밋인지는 확인하지 못함 |
| `fn show(x Any)` 호출이 'Expected type `Any`. Found `int`.' | 선언에서 '`Any` is not the type of a value. ...'(6.7) | 실행(`old_any.cy`, `rs10`은 옛 문구) | 닫힘. 0.5.13(N-102) |
| 제약 위반 문구 'Expected type `Showable`. Found `type`.' | '`Blob` does not implement `Shape`, which the parameter requires.' | 실행(`duck_bound.cy`) | 개선됨. 커밋 미확인 |
| `?int + 1`의 문구에 힌트 없음 | 'Cannot find the symbol `+` for `?int`. Unwrap it with `.?` first, or give a default with `?else`.' | 실행(`old_optplus.cy`) | 개선됨 |
| docs.md 표의 `^T -> Object`, Type embedding "Planned" | `var o Object = ^5`는 여전히 'Expected type `Object`, found `^int`.' | 실행(`old_objassign.cy`). docs.md 쪽은 다시 읽지 않음 | 문서가 코드에 맞춰짐(0.5.10 판의 확인, 기록 인용) |
| struct 패딩 미초기화(10장 O-21) | `Mixed{a: 1, b: 2, c: 3}`의 셋째 워드: 스택 값과 힙 값(`^Mixed{...}`) 모두 `p[2] == 3`이 `true`. 같은 파일이 0.5.10 바이너리에서는 둘 다 `false` | 실행(`old_padding.cy`, macOS · Linux. `rs10`과 비교). 회귀 시험 `types/struct_padding_zeroed.cy` | 닫힘. 0.5.11(2026-12-12, 빈칸을 0으로) |
| `.?` 실패 문구 | 'Expected a value with the choice tag `1`, found `0`.'(태그 있는 `?int`, zero_union `?^P` 둘 다) | 실행(`old_unwrap.cy`, `old_unwrap2.cy`) | 그대로 |
| `AsSpan[%T]`에서 `T`를 추론하지 못함(10장 O-5, F-225) | 'Expected the template `AsSpan`, found `Slice`.' | 실행(`f225_asspan.cy`) | 열림 |

패딩이 초기화되지 않던 문제(O-21)의 재현은 앞 판보다 엄격하게 했다. 값을 만들기 전에 같은 스택 자리를 `-1`로 채우는
함수(`fill()`)를 부르고, 스택 값과 힙 값을 둘 다 읽는다.

```cy
-- old_padding.cy
type Mixed:
    a byte
    b int
    c byte
fn fill() -> int:
    x := [4]int{-1, -1, -1, -1}
    return x[0] + x[3]
fn mk() -> Mixed:
    return Mixed{a: 1, b: 2, c: 3}
fn main():
    print(fill())
    m := mk()
    p := as[Ptr[int]] &m
    print(p[2] && 0xff)
    print(p[2] == 3)
    h := ^Mixed{a: 1, b: 2, c: 3}
    q := as[Ptr[int]] h
    print(q[2] == 3)
```

```
-2
3
true
true
```

0.5.10 바이너리의 출력은 `-2`, `3`, `false`, `false`다. 고친 방식은 값을 만드는 자리에서 필드가 덮지 않는 바이트를 0으로
채우는 것이다. 첫 빈칸부터 마지막 빈칸까지를 `memsetz` 명령 하나로 채운다(`push_zero_gaps`, `src/bc_emit.zig:1427`).
struct, 옵션, choice, result, `cunion`, 배열이 같고, `cunion` case 대입(`u.i = 7`)은 C처럼 나머지 바이트를 그대로
둔다(`0.5.11.md` "값의 패딩 바이트를 0으로", 뒤 절반은 기록 인용).

### 6.12 함수 타입

```cy
fn add(a int, b int) -> int:
    return a + b

fn apply(f &OpaqueFunc[fn(int) -> int], x int) -> int:
    return f(x)

fn main():
    var p fn(int, int) -> int = add          -- 함수 포인터: 캡처 없음
    print(p(1, 2))
    k := 10
    var c Func[fn(int) -> int] = |x| x + k   -- 클로저: 값 복사 캡처
    k = 99
    print(c(1))
    print(apply(|x| x * k, 2))               -- &OpaqueFunc: 무엇이든 빌려 받는다
    print(type.size(fn(int) -> int))
    print(type.size(Func[fn(int) -> int]))
    print(type.name(type.of(add)))
```

```
3
11
198
8
8
fn(int, int) -> int
```

`var p fn(int) -> int = |x| x + k`를 0.5.13으로 컴파일하면 오류가 캡처한 지역 변수와 쓸 타입을
짚는다(`functype_err.cy`). 0.5.10은 첫 문장뿐이었다.

```
CompileError: Expected type `fn(int) -> int`, found `Func[fn(int) -> int]`. The lambda captures `k`, so it is a closure, which `fn(int) -> int` cannot hold. Use the type `Func[fn(int) -> int]` to hold it.
```

서명이 다른 함수를 `&OpaqueFunc`에 넘기면(`apply(two, 2)`, `two`는 `fn(int, int) -> int`) 'Expected argument
`&OpaqueFunc[fn(int) -> int]`, found `fn(int, int) -> int`, when calling
`fn apply(&OpaqueFunc[fn(int) -> int], int) -> int`.' 오류다(`opaque_err.cy`).

### 6.13 수 혼합

```cy
fn main():
    i := 7
    f := 2.5
    print(i * f)
    print(f * i)
    print(i < f)
    var small i8 = 3
    print(type.name(type.of(small * f)))
    print(small < i)
    var h float = i / 2
    print(h)
    var big int = 9223372036854775807
    print(big.wrapping_add(1))
    print(big + 1)
```

```
17.5
17.5
false
float
true
3.0
-9223372036854775808
panic: Integer overflow.

numeric.cy:14:11 main:
    print(big + 1)
          ^
numeric.cy: main
```

Linux 출력은 경로가 `/w/numeric.cy`인 것 말고 같다. docker가 stdout과 stderr를 합치므로 두 스트림의 순서는 실행마다
달라질 수 있다. 이번에는 `order_cycle.cy`에서 panic 줄이 stdout 두 줄보다 먼저 나왔다.

`small < 300`처럼 i8 비교에 범위 밖 정수 리터럴을 쓰면 'The integer literal does not fit the target type.' 오류다.
리터럴은 왼쪽 타입으로 맞춰진다. `var n int = i * f`는 'Expected type `int`, found `float`.' 오류다.

### 6.14 0.5.11 ~ 0.5.13의 타입 쪽 변경

0.5.11에 읽기 전용 span `[&const]T`가 생겼다(N-3). `str.span()`은 `[&const]byte`를 돌려준다. `[&const]T` 파라미터는
`[]T`와 `[&]T`를 받지만 반대 방향은 거부한다.

```cy
-- constspan.cy
fn w(d [&]byte):
    d[0] = 'J'
fn sum(d [&const]int) -> int:
    t := 0
    for d |x|:
        t += x
    return t
fn main():
    s := 'hello'
    sp := s.span()
    print(type.name(type.of(sp)))
    xs := []int{1, 2, 3}
    print(sum(xs.span()))
    print(type.size([&const]int))
```

```
[&const]byte
6
16
```

끝에 `w(s.span())`을 더하면 'Expected argument `[&]byte`, found `[&const]byte`, when calling `fn w([&]byte) -> void`.'
오류다. 0.5.10에서는 이 호출이 통과해 문자열 리터럴을 바꿨다(N-3). `rs10`에서는 `w(s.span())` 뒤의 `print('hello')`가
`Jello`를 찍는다(실행 확인).

`[&const]T`는 새 kind가 아니라 core의 struct 템플릿 `ConstSpan[T]`(`src/builtins/core.cy:2172`)이고, 레이아웃은 `[&]T`와
같다(포인터 + 길이, 16바이트). const는 타입 이름에만 있고 런타임 표현에는 없다. 이 장의 원칙("검사는 sema에, 표현은
그대로")의 또 한 사례다.

0.5.13은 `if` 식의 `never` 분기와 `never` 식의 오류 문구 일부를 고쳤다(N-103). `if (c) panic('x') else 5`는 다른 분기의
타입 `int`를 따른다(`never.cy`가 `5`를 찍는다). 값이 필요한 자리에 `never` 식을 쓰면 오류가 내부 문구 대신 이유를
말한다.

```
-- never2.cy: x := die() + 1     (fn die() -> never)
CompileError: This operand of `+` has the type `never`, which has no value. Write an expression that does not return as a statement of its own.

-- never3.cy: var x int = int(die())
CompileError: Cannot convert `never` to `int`.
```

0.5.10은 `never2.cy`에 'Can not find the symbol `+` for `never`.'를 냈다(`rs10` 실행 확인).

`Generator`나 `Func`에 함수 타입이 아닌 인자를 주면 오류다(N-129). `fn f(g Generator[int])`는 '`Generator` takes a
function type, such as `Generator[fn() -> int]`, but found `int`.'이고, `fn f(g Func[int])`는 '`Func` takes a function
type, such as `Func[fn() -> int]`, but found `int`.'이다(`n129.cy`, `n129b.cy`).

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

| 릴리스 | 변경 | 근거 |
|---|---|---|
| 0.4.4 | trait 구현은 파라미터 개수 · 타입 · 반환이 정확히 같아야 함(F-22), 반환만 다른 오버로드 금지와 "변환 없이 맞는 후보 먼저"(F-21), `const` 파라미터 타입 제한(F-28) | `docs/releases/0.4.4.md` |
| 0.4.5 | trait 선언을 값 타입 자리(`[]Shape`, `?Shape`, 필드, `Map` 키)에 쓰면 오류, `^Dyn[Shape]`를 쓰라고 안내(F-94). 템플릿 함수는 값으로 쓸 수 없음 | `0.4.5.md` |
| 0.4.16 | 템플릿 안 오류의 "While specializing" trace, choice `==` | `0.4.16.md` |
| 0.4.19 | `%T`를 함수 인자 · 추론 lambda에서 추론, trait default method, 함수 포인터 타입을 타입 자리에 직접. 함수 본문의 `%T`는 오류 | `0.4.19.md` |
| 0.4.20 | 정수 · float 대칭 혼합(F-196 · F-197 · F-201 동반 수정), 템플릿 오버로드가 infer 파라미터 꼴로 갈림 | `0.4.20.md`, `project_number_operands.md` |
| 0.5.0 | `Display` trait, enum · choice의 `with Trait`, `.case(payload)`, 부호 있는 정수 overflow panic, lambda 값 복사 캡처 | `0.5.0.md`, `project_display_trait.md`, `project_enum_traits.md` |
| 0.5.4 | newtype(`type UserId(int)`, `.0`, `int(u)`, `with Ops[...]`), struct · tuple `Map` 키(`AutoHash`), private 필드 위치 초기화 구멍(F-237) | `0.5.4.md`, `project_branded_types.md` |
| 0.5.5 | typed error set(`type E error:`, `E!T`, `||`, 전파 · 비교 · `switch` 검사), `Result[T, E]` 두 파라미터, `CHK_ERR_SET` | `0.5.5.md`, `project_error_sets.md` |
| 0.5.7 | 점 리터럴, 반환 covariance, 식 lambda가 본문의 닫힌 집합을 유지, enum · choice의 빠진 case 나열과 fix, `else` 힌트 | `0.5.7.md` |
| 0.5.9 | `type X const:` 멤버 규칙(F-272) | `0.5.9.md`, `project_type_const_members.md` |
| 0.5.10 | `%E!%T`, 블록 lambda의 결과 타입 추론, `&OpaqueFunc` 서명 검사, core · 표준 모듈 lazy body | `0.5.10.md`, `project_startup_compile_cost.md` |
| 0.5.11 | 읽기 전용 span `[&const]T`(N-3), 함수 값 · 함수 union · trait를 거친 `#[bind]` 호출의 `CHK_ERR_SET`(O-15), 값의 패딩 바이트를 0으로(O-21), 값 타입 크기 한도 65535바이트(N-24), 크기 없는 타입(`fnsym`, trait)의 필드 · 벡터 원소 · payload를 컴파일 오류로(N-27), 타입 자리의 함수 이름은 언제나 오류(N-25), 오버로드된 함수를 함수 타입 자리에서 서명으로 고르기(N-26), choice 값의 상수(N-34) | `0.5.11.md`, `project_const_span.md`, `project_error_sets.md` |
| 0.5.12 | 타입 쪽 변경 없음(코드 생성이 MIR 경유로 바뀐 릴리스. 04장) | `0.5.12.md` |
| 0.5.13 | `Dyn[T]` · `Any` · trait를 값 자리와 core 컨테이너 타입 인자에 쓰면 선언에서 오류(N-101 · N-102 · N-132), `never` 피연산자 · 변환의 문구와 `if`의 `never` 분기(N-103), 함수 타입이 아닌 `Generator[int]` · `Func[int]`(N-129), 이름이 아닌 타입의 수신자 문구와 `fn (Ptr[Node])` 수신자(N-130), 클로저가 `fn(...)` · `Func` 자리에 맞지 않을 때 캡처와 쓸 타입을 짚는 힌트, `Func` 캡처는 참조를 잡아 `Func`로 남음(N-110), `bool`을 돌려주는 `` `!=` `` 메서드 선언은 오류 | `0.5.13.md` |

흐름을 요약하면 두 단계다. 0.4.x는 검사기가 구멍을 내던 자리를 막는 일이었다. 오버로드 선택(F-21), trait 구현
검사(F-22), 템플릿 캐시(F-23), `const` 파라미터(F-28), `-` 가시성(F-30), float 산술의 피연산자 검사(F-196 계열)가 그
자리다. 0.5.x는 같은 sema 위에 새 정적 정보를 얹는 일이었다. 두 단계 모두 런타임 표현은 거의 바꾸지 않았다. error set은
`.raw` 타입 하나와 opcode 하나이고, newtype은 struct 비트 하나(`field_ops`)이며, covariance는 bitcast다.

0.5.11 ~ 0.5.13의 타입 쪽 일은 다시 첫째 종류다. 새 타입 구성은 `[&const]T` 하나뿐이고, 그것도 표현은 `[&]T`와 같다.
나머지는 "타입 표기로는 쓸 수 있지만 값이 없는 타입"이 컴파일러 panic이나 뒤늦은 오류로 떨어지던 자리를 선언 시점 오류로
바꾼 것이다. 표현이 바뀐 것은 패딩을 0으로 채우는 것과 크기 한도 둘이다.

코드 생성은 그 사이에 트리 IR에서 MIR을 거치는 방식으로 통째로 바뀌었다(0.5.12, 트리 경로는 2026-12-20에 삭제). 그러나
이 장이 다루는 심볼, 타입, 템플릿 층의 구조와 6절 예제의 출력은 그대로였다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

1. 템플릿 본문의 정의 시점 검사. 지금은 인스턴스를 만들지 않은 템플릿 코드의 오류가 숨는다(6.10). 0.5.10의 lazy body로
   템플릿이 아닌 std 코드도 같은 성질을 띠게 됐다. 그쪽은 오류 복구 모드 테스트가 전수 검사로 보완하지만, 템플릿
   본문에는 대응하는 장치가 없다. 질문은 둘이다. trait가 bound 역할을 하게 하려면(Rust · Nimony식)
   `FoundDependentType`을 던지는 지금의 조회를 "의존 이름은 trait 멤버로만 푼다"로 바꿀 수 있는가. 그러면 4.10의 duck
   typing(`fn total(xs []%T)`)은 깨지는데, 그것을 허용하는 `%T`와 금지하는 `[T Shape]`를 문법으로 나눌 것인가.
2. `CHK_ERR_SET`이 덮지 않는 경로. 0.5.10에서는 함수 값, 함수 union, trait vtable 경로가 열려 있었고, 0.5.11이 이를
   닫았다(O-15, 4.6.6. 회귀 시험 확인). 그 경로의 실제 증상은 08장과 10장이 0.5.10에서 확인한 대로 호스트 abort였다.
   남은 것은 다른 타입 안에 든 집합(`?E`, 필드), 결과를 버리는 호출, 컴파일 타임 호출이다(코드 판독). 고친 방식은 호스트
   함수 테이블에 메타데이터를 두는 것이 아니라 호출 자리의 정적 반환 타입으로 검사하는 것이다. 그래서 반환이 닫힌 집합인
   모든 함수 값 호출은 피호출자가 스크립트 함수여도 검사 명령을 하나 지난다. 그 비용을 잰 기록은 찾지 못했다.
3. payload 없는 오류의 표현력. `Diag` 인자 관용구가 `%E!%T` 고차 함수와 합성되는가. `retry(op, when)`의 `when`은 이름만
   보고 판단할 수 있다. 그러나 실패 내용이 필요한 재시도 정책은 `Diag`를 클로저로 캡처해야 한다. 클로저는 값을 복사해
   캡처하므로, 결과를 바깥으로 돌려받으려면 `^Diag`가 필요하다.
4. 집합 추론의 경계. 식 lambda와 `try` · `!else`에서만 지역적으로 추론하고, 블록 lambda의 `return error.X`는 열린 `!U`로
   무너진다(4.6.5). `scope` 블록은 블록 안을 추론하되, `s`가 수신자 자리를 벗어나 쓰이면 열린 `error`로 물러난다.
   사용자가 이 경계를 예측할 수 있는가.
5. R 채널. effect.ts의 context `R`을 error set과 같은 규칙(합, 부분집합 변환, 파라미터 하나)으로 들일 수 있는가. Scala 3
   context function, Koka effect row와 견주면 어떤 자리에 서는가(`project_error_sets.md` "계기"의 남은 과제).
6. `Any`의 이중 의미(0.5.13에서 정리됨). 0.5.10에서는 `fn show(x Any)`의 선언이 통과하고 호출에서 'Expected type `Any`.
   Found `int`.' 오류가 났다. 0.5.13은 "`Any`는 값의 타입이 아니다"로 정해 선언에서 막고 `x %T`를 안내한다(N-102, 4.8 ·
   6.7). 남은 비대칭은 설계로 남았다. trait를 파라미터 타입에 쓰면(`fn less(a Shape, b Shape)`) 함수가 generic이 되는데,
   `Any`는 같은 자리에서 오류다. 즉 "제약 없는 generic 파라미터"의 표기는 `%T` 하나이고, 암시적 generic의 표기는 trait
   이름뿐이다. docs.md의 `Any` 설명이 이 결정에 맞게 고쳐졌는지는 이 장에서 다시 읽지 않았다.
7. struct 패딩(0.5.11에서 닫힘, O-21). 0.5.10에서는 패딩 바이트가 초기화되지 않았다. 지금은 값을 만들 때 0으로
   채운다(6.11 실행 확인). 남은 자리는 둘이다. 하나는 `cunion` case 대입 뒤의 나머지 바이트이고, C와 같게 둔 설계다.
   다른 하나는 값을 만든 뒤 raw pointer로 패딩에 직접 쓴 경우다. `==`와 `AutoHash`는 여전히 필드 단위라 패딩을 보지
   않는다.
8. Release에서 검사하지 않는 `cast()`(10장 S-4, 0.5.13에서도 열림, 코드 판독). kind 불일치가 Trace 빌드에서만
   잡힌다(`src/types.zig:533`). 타입 검사기의 논리 오류가 메모리 해석 오류로 번지는 경로를 컴파일러 자신이 막지 않는다.
   trait 구현 검사의 구멍(F-22)과 float 산술의 구멍(F-196)이 이 구조에서 나왔다.
9. Option 정렬. `resolveOptionType`(`src/sema_type.zig:1785`) · `resolveResultType`(`:1727`) · choice(`:653`)는 자식
   정렬이 8을 넘으면 `std.debug.panic`이다(0.5.13에서도 그대로, 코드 판독). 지금 사용자 타입으로 그 정렬을 만들 수
   있는지 확인하지 못했다. 만들 수 있다면 컴파일러 panic 경로다.
10. `AsSpan[%T]` 추론(10장 O-5, 열림). infer 파라미터는 템플릿 인스턴스가 구조적으로 일치할 때만 묶인다(`Slice[%T]`에
    `Slice[int]`). trait `AsSpan[T]`를 구현한 타입에서 `T`를 끌어내지는 않는다(6.11 실행 확인: 'Expected the template
    `AsSpan`, found `Slice`.'). 4.9.3의 "처음 묶인 값으로 고정"과 뿌리가 같고, Rust라면 associated type이 푸는 문제다.
11. 이름 있는 집합의 동일성. 원소가 같은 두 이름 있는 집합은 다른 타입이지만 값으로는 서로 암시 변환된다. 함수 타입과
    trait 메서드에서는 covariance(`errTypeFits`의 부분집합 판정)로 다시 맞는다. "이름이 다른 같은 집합"이 어느 자리에서
    구분되는지는 사용자 문서가 따로 설명하지 않는다.

## 9. 이해도 확인 Q&A

Q1. `Result[T, E]`의 `E`가 임의 타입인 Rust와 달리 Cyber는 error set에 반환 covariance를 줄 수 있었다. 무엇이 이를
가능하게 했고, 같은 논리로 파라미터 contravariance도 공짜인데 왜 열지 않았나?

A. 모든 집합 값이 같은 64비트 심볼이고 `E!T`와 `!T`의 레이아웃이 같아서, E1 ⊆ E2 변환은 값을 바꾸지 않는 bitcast다. 함수
타입 수준의 변환에 thunk가 필요 없으므로 `sigFits`가 반환 타입만 다르게 판정하면 된다. 파라미터 contravariance도 같은
이유로 비용이 없고 sound하다. 열지 않은 이유는 기술이 아니라 설계다. 결과 타입이 파라미터로 오는 경우가 드물고, 오버로드
해석의 "정확히 맞는 후보 먼저"(F-21) 규칙에 subtyping을 더하면 후보 순위가 복잡해진다(`project_error_sets.md` "변성").

Q2. `Box[int]`를 백 번 써도 타입은 하나다. 캐시 키 `eql`의 버그가 왜 soundness 문제인가?

A. 타입이 같은지는 `*Type` 포인터 비교로 판정하고, 그 전제가 "같은 키 ↔ 같은 인스턴스"다. `eql`이 다른 키를 같다고 하면
레이아웃이 다른 인스턴스로 조용히 바뀐다(`Buf[1, 47]`이 45바이트). 그 뒤의 모든 필드 접근과 복사는 틀린 크기로 생성된다.
검사기 전체가 그 위에서 sound해도 결과는 메모리 오류다.

Q3. `fn total(xs []%T)`와 `fn total[T Shape](xs []T)`는 둘 다 monomorphize된다. 둘의 타입 이론적 차이와 Cyber에서의 실제
차이는?

A. 앞은 C++ template식 unconstrained polymorphism이다. 본문이 쓰는 이름이 인스턴스 인자에 있으면 통과한다(structural,
인스턴스 시점). 뒤는 bounded polymorphism이다. 다만 Cyber에서 bound는 인스턴스 인자를 거르는 관문일 뿐이고, 본문은
여전히 인스턴스 시점에 검사된다. 실제 차이는 셋이다.

1. `Blob`처럼 `with Shape`를 선언하지 않은 타입을 앞은 받고 뒤는 받지 않는다.
2. 오류의 위치가 다르다. 앞은 본문 안에서 나고 "While specializing"이 붙으며, 뒤는 호출 인자에서 난다.
3. 뒤는 `total[Circle]`처럼 타입 인자를 적어야 한다.

Q4. newtype을 "zero-cost"라고 쓰면 어디가 부정확한가?

A. 레이아웃은 필드 하나의 struct라 크기가 같고 힙 할당도 없다. 그러나 `a + b`는 필드를 꺼내 수 연산을 한 뒤 다시 감싸는
IR로 낮아지고, 6.6의 바이트코드에는 같은 `fadd`에 `mov` 하나가 더 남았다. 또 `with Ops`가 없는 연산자는 쓸 수 없고, 다른
피연산자 타입이 섞인 연산은 메서드 호출이 된다. "할당 없는 단일 필드 struct + 수 명령으로의 낮춤"이 정확하다.

Q5. `%E!%T`가 있어도 `retry(policy, when, op)` 순서는 동작하지 않는다. 왜인가?

A. `%T` 추론은 인자를 왼쪽에서 오른쪽으로 보는 local inference이고, 추론 lambda의 파라미터 타입은 앞선 인자가 묶은
타입에서만 온다. `when`이 `op`보다 앞이면 `E`가 아직 묶이지 않아 `|e|`의 타입을 알 수 없다. 이때 `evalParamTypeHint`가
`Infer` 자리표시자를 두고, 그것이 lambda 파라미터에 남으면 오류가 된다. HM처럼 제약을 모았다가 한꺼번에 풀지 않기
때문이다.

Q6. 0.5.10의 lazy body는 언어 의미를 바꾸었는가?

A. 프로그램의 실행 의미는 바꾸지 않았지만 "어떤 프로그램이 컴파일 오류인가"는 바꾸었다. core · 표준 모듈의 본문 가운데
프로그램이 닿지 않는 것의 오류는 이제 보고되지 않는다(릴리스 노트 "호환성"). 사용자 코드는 그대로 전수 검사한다.
그러므로 이 변경은 "표준 라이브러리 본문은 표준 라이브러리 테스트가 책임진다"는 계약으로 옮긴 것이다. 그 계약을 지키는
장치가 오류 복구 모드로 모든 본문을 검사하는 CLI 테스트다. 템플릿 본문은 이 계약 밖이다.

Q7. `?^P`는 8바이트, `?&P`는 16바이트다. 둘 다 0이 될 수 없는 포인터인데 왜 다른가?

A. zero_union인지는 "값이 0이 될 수 없다"는 의미 규칙이 아니라 자식 kind 목록(`pointer`, `func_ptr`, `eval_ref`)으로
판정한다(`src/builtins/core.zig:914`). `&P`는 `borrow` kind라 목록에 없다. 의미로 보면 borrow도 0이 아니므로 8바이트로
줄일 여지가 있다. 바꾸더라도 `UnwrapNZ` 경로와 `?&T`의 `borrow_only` 전파는 그대로 쓸 수 있다. 그러나 `?&T`를 다루는
코드 생성(`mir_lower` · `mir_bc` · `bc_emit`)과 VM 코드에서 태그 슬롯을 가정하는 곳을 모두 찾아야 한다(확인하지 않은
비용).

Q8. typed error set을 effect system이라 부르면 안 되는 이유를 메커니즘으로 말하라.

A. effect system은 식마다 효과를 추적하고 효과 다형성(row 변수)으로 합성한다. algebraic effect라면 handler가 효과를
해석한다. Cyber의 error set은 반환 타입에 붙은 평평한 이름 집합이다. 추론은 지역적으로만(식 lambda, `try`) 하고,
다형성은 `%E` 하나뿐이며, row 변수도 handler도 없다. 효과를 "처리"하는 것은 `!else` · `switch`라는 보통의 값 분기다.
계보로는 Zig error set의 자리다.

## 10. 참고

논문 · 보고서

- C. A. R. Hoare, "Notes on Data Structuring", in Structured Programming, Academic Press, 1972.
- R. M. Burstall, D. B. MacQueen, D. T. Sannella, "HOPE: An Experimental Applicative Language", LISP Conference, 1980.
- B. Liskov, A. Snyder, "Exception Handling in CLU", IEEE TSE 5(6), 1979.
- D. K. Gifford, J. M. Lucassen, "Integrating Functional and Imperative Programming", LFP 1986.
- J. M. Lucassen, D. K. Gifford, "Polymorphic Effect Systems", POPL 1988.
- M. Wand, "Complete Type Inference for Simple Objects", LICS 1987.
- D. Rémy, "Type Checking Records and Variants in a Natural Extension of ML", POPL 1989.
- J. Garrigue, "Programming with Polymorphic Variants", ML Workshop 1998.
- G. Plotkin, M. Pretnar, "Handlers of Algebraic Effects", ESOP 2009.
- D. Leijen, "Koka: Programming with Row Polymorphic Effect Types", MSFP 2014; "Type Directed Compilation of Row-Typed
  Algebraic Effects", POPL 2017.
- P. Wadler, S. Blott, "How to Make Ad-hoc Polymorphism Less Ad Hoc", POPL 1989.
- N. Schärli, S. Ducasse, O. Nierstrasz, A. Black, "Traits: Composable Units of Behaviour", ECOOP 2003.
- J. C. Mitchell, G. D. Plotkin, "Abstract Types Have Existential Type", ACM TOPLAS 10(3), 1988.
- R. Milner, "A Theory of Type Polymorphism in Programming", JCSS 17(3), 1978.
- L. Damas, R. Milner, "Principal Type-Schemes for Functional Programs", POPL 1982.
- J. A. Robinson, "A Machine-Oriented Logic Based on the Resolution Principle", JACM 12(1), 1965.
- A. Kennedy, D. Syme, "Design and Implementation of Generics for the .NET Common Language Runtime", PLDI 2001.
- B. C. Pierce, D. N. Turner, "Local Type Inference", ACM TOPLAS 22(1), 2000(POPL 1998).
- J. Dunfield, N. Krishnaswami, "Bidirectional Typing", ACM Computing Surveys 54(5), 2021.
- L. Cardelli, "A Semantics of Multiple Inheritance", Semantics of Data Types, LNCS 173, 1984.
- A. K. Wright, M. Felleisen, "A Syntactic Approach to Type Soundness", Information and Computation 115(1), 1994.
- L. Cardelli, J. Donahue, L. Glassman, M. Jordan, B. Kalsow, G. Nelson, "Modula-3 Report", DEC SRC Research Report 31,
  1988-08; "Modula-3 Report (revised)", Research Report 52, 1989-11. `BRANDED` 참조 타입의 정의는
  https://modula3.github.io/cm3/reference/refs.html 에서 확인.
- "Changes from Haskell 1.2 to Haskell 1.3", https://www.haskell.org/definition/from12to13.html ("A newtype mechanism");
  The Haskell 1.4 Report, Preface "Highlights of Haskell 1.3". 1.3 보고서 원문과 발표 날짜는 확인하지 못함.
- A. King, "Parse, don't validate", 2019(블로그).

언어 문서 · 제안

- Zig Language Reference, "Errors"("Error Set Type", "Merging Error Sets", "Inferred Error Sets", "The Global Error
  Set"), https://ziglang.org/documentation/master/ .
- Rust RFC 243(`?` 연산자), RFC 2000(const generics). The Rust Reference, "Dyn
  compatibility"(https://doc.rust-lang.org/reference/items/traits.html), "Trait objects".
- Swift Evolution SE-0413 "Typed throws"(Status: Implemented, Swift 6.0).
- Kotlin KEEP-0441 "Rich Errors, aka Error Union Types: Motivation and Rationale"(Status: Design review), KEEP-0462
  "Rich Errors, aka Error Union Types"(Status: Public discussion), https://github.com/Kotlin/KEEP/tree/main/proposals .
  상태는 2026-12-06 확인.

저장소

- `docs/decisions/project_error_sets.md`, `project_branded_types.md`, `project_display_trait.md`,
  `project_enum_traits.md`, `project_enum_cases.md`, `project_symbol_visibility.md`, `project_template_const_params.md`,
  `project_type_const_members.md`, `project_number_operands.md`, `project_startup_compile_cost.md`,
  `project_os_error_names.md`, `project_const_span.md`.
- `docs/history/type_system.md`, `docs/history/error_handling.md`(0.3 → 0.4의 동적 타입 제거 경위. 옛 02장 6절의 커밋
  표는 이 문서와 `git show`로 재구성할 수 있다).
- `docs/releases/0.4.4.md`, `0.4.5.md`, `0.4.16.md`, `0.4.19.md`, `0.4.20.md`, `0.5.0.md`, `0.5.4.md`, `0.5.5.md`,
  `0.5.7.md`, `0.5.10.md`, `0.5.11.md`, `0.5.13.md`.
- `docs/docs.md`의 "Newtypes.", "Traits.", "Type templates.", "Infer parameter.", "Function pointer types.", "Function
  union types.", "`error` set type.", "Variance of error sets.", "Implicit casts.", "Generic types." 절.
- 발견 표: [10-findings-register.md](10-findings-register.md)의 F-21 · F-22 · F-23 · F-28 · F-30 · F-196 · F-197 · F-201
  · F-237 · F-249 · F-272, O-5 · O-15 · O-21 · S-4, N-3 · N-24 · N-101 · N-102 · N-103 · N-110 · N-129 · N-132.
- 이어서: [03 의미 분석과 IR](03-sema-and-ir.md)(`semaFitTarget`, 호출 해석, 컴파일 타임 평가), [04 바이트코드
  생성](04-bytecode-gen.md)(`reg_size`, vtable, `CALL_TRAIT`), [06 ownership · borrow](06-memory-ownership.md)(managed ·
  copy 비트의 소비자), [08 임베딩](08-embedding-builtins-tests.md)(`#[bind]`, `deny_raw_ptrs`).
