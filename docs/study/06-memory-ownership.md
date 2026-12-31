---
aliases: [메모리, 소유권, 빌림, ownership, borrow, move, lifetime, borrow checker, ARC, exclusivity]
tags:
  - study
  - cyber
  - memory
  - ownership
  - borrow-checker
  - arc
  - exclusivity
---

# 06. 값 ownership과 borrow checking: region 없는 borrow checker는 어디까지 가는가

> 기준: Cyber 0.5.13, 커밋 `adade453`("Release 0.5.13", 2026-12-22). 소스 위치 `src/file.zig:N`은 모두 이 커밋 기준이다.
> 옛 판은 0.5.10(`c2e4dbd0`) 기준이었다. 그 사이의 변화(런타임 표의 확장, `[&const]T`, slice 버퍼 표시 등)는 7절에
> 모았다.
> 대상 소스: `src/sema_borrow.zig`(2,141줄), `src/sema_move.zig`(1,288줄), `src/sema_alias.zig`(3,000줄),
> `src/sema_local.zig`,
> `src/sema_assign.zig`, `src/sema_stmt.zig`(문장 단위 borrow 종료 · 분기의 move 합류), `src/sema_func.zig`(인자 규약 ·
> 인자 충돌),
> `src/sema_call.zig`(버퍼 재사용), `src/heap.zig` · `src/thread.zig` · `src/vm.zig`(힙 · 순환 검사),
> `src/builtins/core.cy` ·
> `src/builtins/core.zig`(`@destruct` 템플릿, 런타임 borrow 표).
> 선행: [03 의미 분석과 IR](03-sema-and-ir.md)(sema가 IR을 만들며 한 번 훑는 구조), [05 VM
> 런타임](05-vm-runtime.md)(panic · unwind).
> 이어지는 장: [07 코루틴과 동시성](07-coroutines-concurrency.md)(generator 프레임과 borrow, spawn 결과의 ownership).

이 장은 근거를 다음 말로 구별한다.

- "실행 확인"은 adade453에서 빌드한 macOS aarch64 ReleaseSafe 바이너리(`--version`은 `Cyber 0.5.13-DEV build-0-local`)로
  돌려 본 것이다. 누수나 이중 해제를 검사해야 하는 곳은 같은 커밋의 Debug 빌드로도 돌렸다.
- "0.5.10에서는"이라 적은 비교는 c2e4dbd0의 ReleaseSafe 빌드로 확인했다.
- "0.5.13 뒤 고침"은 f3dd45bc 빌드로 확인했다. N-142의 고침은 그 뒤 커밋(`c27c6a50`)이라 그 빌드에 없다.
- "코드 판독"은 소스만 읽고 실행하지 않은 것이다.
- 저장소의 결정 문서에서 옮긴 것은 경로를 붙인다.

예제는 `scratchpad/ex/06/`의 `.cy` 87개이고 6절에 싣는다. 모두 같은 커밋의 Linux aarch64 musl 정적 바이너리(alpine
컨테이너)로도 돌렸고, 결과가 다른 곳은 예제에 적었다. "예제로 보기" 절의 `x06_` 예제는 0.5.13 배포판의 Linux
x86_64(glibc) 바이너리로 돌렸고, 견준 Rust 코드는 rustc 1.97.0으로 컴파일했다.

## 1. 한줄 요약

Cyber 0.5.13은 GC나 전면 ARC가 아니라 sema 단계의 ownership 검사로 메모리 안전을 얻는다. borrow checker도 독립 pass가
아니라 sema가 IR을 만들며 함께 돌리는 검사다.

값은 affine이다(`NoCopy`). `NoCopy` 값을 값으로 넘기는 첫 자리가 move가 된다. 어디서 move할지를 분석해서 정하는 것이
아니라, 앞에서부터 상태를 따라가며 추적한다. 조건부 move는 런타임 drop flag를 쓰지 않고, move하지 않은 분기의 끝에서
값을 소멸시켜 푼다.

borrow는 region 변수 없이 지역 변수 단위의 계수(공유 · 배타)와 블록 깊이로 검사한다. 지역 변수에 담긴 borrow는 그 변수의
이름이 같은 블록에서 마지막으로 나오는 문장이 끝날 때 풀린다. 어느 문장이 마지막인지는 소스 텍스트에 이름이 단어로
나오는지를 보고 정한다. 0.5.11부터는 주석과 문자열의 글자 부분을 빼고 본다. 함수 경계를 넘는 lifetime 관계는 `scope`
수식어 하나로만 적으며, lambda와 함수 타입은 borrow를 돌려줄 수 없다.

지역 계수가 닿지 않는 별칭(전역 변수, `^T` 뒤, 버퍼를 나눠 가진 `[]T` 사본)은 Swift SE-0176처럼 런타임 표로 검사한다.
0.5.10까지는 호출 인자와 `for`가 도는 동안의 borrow만 표에 적었다. 0.5.11 ~ 0.5.13은 다음 borrow까지 적도록 넓혔다.

- 지역 변수에 담은 borrow(마지막 사용까지)
- `scope` 함수의 결과
- 전역 변수 자리의 borrow
- 관리형 원소를 담은 slice의 원소 borrow

`^T`의 ARC가 만드는 순환은 수거하지 않는다. 그 대신 프로그램 끝에 남은 객체를 세어 panic한다.

이 근사들이 새는 자리는 8절에 반례와 함께 적는다. 옛 판이 첫째로 꼽은 구멍은 `^T` 뒤 원소의 borrow를 지역 변수에 담아 둔
채 다른 별칭으로 교체하는 꼴이었다. 이 구멍은 0.5.11에서 panic으로 닫혔다(6.9). 0.5.13에 남은 것 가운데 다음 셋은
실행으로 확인했다. 셋 다 해제된 메모리에 닿아 호스트 프로세스가 죽는다(앞의 둘은 6.12, 셋째는 8.1의 4).

- 호출이 돌려준 slice를 거친 원소 쓰기(등록부 N-56의 남은 꼴)
- `m[k]` 자리를 찾으며 부르는 키의 `hash`가 그 맵을 바꾸는 경우(N-142, 0.5.13 뒤 고침)
- trait 메서드가 돌려준 span의 순회(N-43의 남은 꼴, 0.5.14 뒤 고침)

## 2. 이 장이 다루는 설계 문제

### 2.1 다섯 질문

정적 타입 언어가 GC 없이 메모리 안전을 얻으려면 다음에 답해야 한다.

1. 값을 해제할 책임은 누구에게 있는가(ownership). 그 책임은 어떻게 옮겨 가는가(copy, move).
2. 소유하지 않고 쓰는 참조(borrow)가 주인보다 오래 살지 않음을 어떻게 보이는가(region/lifetime).
3. 같은 메모리에 쓰는 일과 다른 접근이 겹치지 않음을 어떻게 보이는가(aliasing XOR mutability, exclusivity).
4. 정적으로 추적할 수 없는 별칭(전역 변수, 공유 소유 객체 안)은 어떻게 다루는가.
5. 공유 소유(RC)가 만드는 순환은 수거하는가, 탐지하는가, 금지하는가. 클로저는 환경을 어떻게 잡는가.

### 2.2 주류 언어가 고른 메커니즘

| 언어 | ownership · move | borrow lifetime | 별칭 · 쓰기 | 공유 · 순환 |
|---|---|---|---|---|
| C++11 | 비파괴 move(rvalue reference), moved-from 객체가 유효 상태로 남음, 검사 없음 | 검사 없음 | 검사 없음 | `shared_ptr` + `weak_ptr`, 수거 없음 |
| Rust | 파괴적 move + 정적 검사, 조건부 move는 drop flag | region 추론: lexical(2015) → NLL(2018) → Polonius(실험) | `&T`/`&mut T`의 aliasing XOR mutability, 공유 소유 안은 `RefCell` 런타임 계수 | `Rc`/`Arc` + `Weak`, 수거 없음 |
| Swift | 값 타입 COW, 5.9부터 `borrowing`/`consuming`과 noncopyable | 지역 변수 · 값 타입은 정적, 전역 변수 · class 속성은 동적 exclusivity | law of exclusivity | ARC + `weak`/`unowned` |
| Hylo(전 Val) | mutable value semantics, 참조는 일급이 아님 | projection(subscript)이 lifetime을 대신함 | 값 단위 독립 | 공유 객체 없음이 기본 |
| Nim 2 | destructor 기반 move, `lastReadOf`가 마지막 읽기를 move로 | 검사 없음(`var` 매개변수) | 검사 없음 | ORC: RC + 순환 수거 |
| Lean 4 / Koka | 함수형 값, RC가 기본 | 해당 없음 | 해당 없음 | 정밀 RC + reuse(Perceus). Lean 4는 불변이라 순환이 없고, Koka는 mutable reference로 만든 순환을 수거하지 않고 프로그래머에게 맡김 |
| Zig | 수동 | 검사 없음 | 검사 없음 | 수동 |
| Go · Python · JS | GC | 해당 없음 | slice · dict 별칭이 언어 의미 | tracing GC |

Cyber는 이 표의 어느 언어와도 똑같지 않다. ownership과 move는 Rust 쪽이다. borrow lifetime은 Rust의 region 추론을 버리고
D의 `scope`나 second-class reference 쪽으로 좁혔다. 정적으로 닫지 못하는 별칭은 Swift처럼 런타임으로 넘긴다. 순환은
수거도 하지 않고 weak도 두지 않으며, "버그로 보고"한다.

프로젝트는 이 언어를 "타입 있는 자동 메모리 언어"로 규정하고, `move` · `&&` · `NoCopy`를 성능을 다듬을 때 꺼내는 도구로
둔다(`docs/decisions/project_direction.md` "정체성"). 즉 목표는 Rust의 표현력이 아니라 "프로그래머가 ownership을 적지
않아도 되는 안전"이다.

## 3. 이론적 배경과 계보

### 3.1 substructural type: linear가 아니라 affine

linear logic(Girard, "Linear Logic", TCS 50, 1987)은 가설을 정확히 한 번 쓰게 하는 논리였다. Wadler("Linear Types Can
Change the World!", 1990)는 그것을 "한 번만 쓰이는 값은 제자리에서 바꿔도 관찰되지 않는다"는 프로그래밍 언어의 타입으로
옮겼다. Walker("Substructural Type Systems", ATTAPL, 2005)는 exchange · weakening · contraction 규칙을 하나씩 빼서
linear(정확히 한 번), affine(많아야 한 번), relevant(적어도 한 번)를 정리했다. Clean의 uniqueness typing(Barendsen &
Smetsers, MSCS 6(6), 1996)은 "참조가 유일하다"는 타입 성질로 같은 목적을 이뤘다.

affine type은 weakening(쓰지 않고 버리기)을 허용하고 contraction(복제)을 금지한 체계다. Rust의 non-`Copy` 값이
affine이고, Cyber의 `NoCopy` 값도 affine이다. 쓰지 않고 블록을 벗어나면 소멸자(`@deinit`)가 돈다. "정확히 한 번 써야
한다"는 linear 제약은 Cyber에 없다. 닫지 않은 파일을 컴파일 오류로 만드는 것이 그런 제약의 예다.

### 3.2 region과 ownership types

region-based memory management(Tofte & Talpin, POPL 1994; 정리판 Information and Computation 132(2), 1997; ML Kit)는
원래 GC를 대체하는 기법이었다. 모든 값을 정적으로 추론한 스택형 region에 할당하고 region 단위로 해제한다.
Cyclone(Grossman · Morrisett · Jim · Hicks · Wang · Cheney, "Region-Based Memory Management in Cyclone", PLDI 2002)은
region을 C 포인터의 정적 안전 검사로 바꾸었다. 포인터 타입에 붙은 이 region 이름이 Rust lifetime의 직접 선례다.
ownership types(Clarke · Potter · Noble, OOPSLA 1998)는 객체 그래프에 "owner 문맥"을 붙여 별칭이 캡슐화를 넘지 못하게
하는 타입 체계였다.

Cyber는 region 이름을 타입에 두지 않는다. borrow 타입 `&T`에는 lifetime 변수가 없다. lifetime은 "그 borrow를 담은 지역
변수의 주인인 지역 변수"라는 sema 내부의 관계로만 존재한다(4.3).

### 3.3 move semantics: C++의 비파괴 move와 Rust의 파괴적 move

C++ move semantics(Hinnant · Dimov · Abrahams, WG21 N1377, 2002 → C++11 rvalue reference)는 비파괴 move다. 자원을 훔치되
원 객체를 "유효하지만 지정되지 않은 상태"로 남긴다. 원 객체의 소멸자는 여전히 돌고, moved-from 객체를 써도 정적으로
검사되지 않는다. Rust는 move를 파괴적으로 만들었다. move한 변수는 초기화되지 않은 것으로 보고 사용을 컴파일 오류로
막는다. Cyber는 Rust 쪽이다. move한 지역 변수는 sema에서 `.dead`가 되고, 블록 끝에 그 변수의 소멸 코드를 내지
않는다(4.2).

### 3.4 Rust borrow checker: lexical → NLL → Polonius

borrow checker의 원칙은 aliasing XOR mutability다(Rust 커뮤니티의 표현). Rust 1.0(2015)의 lifetime은 lexical
scope(블록이나 식의 범위)에 묶여 있었다.

NLL(non-lexical lifetimes, Rust RFC 2094, Matsakis 외, 2017; 2018 edition은 Rust 1.31, 2015 edition은 1.36에서 켜짐)은
lifetime을 MIR control-flow graph 위 점들의 집합으로 본다. 각 점에서 변수의 liveness로 region 제약을 만든 뒤 그 제약을
푼다. liveness는 어떤 점 이후 값이 다시 읽히는가를 말하며, Kildall의 dataflow 틀("A Unified Approach to Global Program
Optimization", POPL 1973) 위의 역방향 분석으로 구한다.

Polonius(Matsakis의 2018 블로그 "An alias-based formulation of the borrow checker"; Datalog 규칙으로 쓴 origin/loan
모델)는 "region은 점의 집합"을 "origin은 loan의 집합"으로 바꾼 다음 세대다. RFC 2094가 problem case #3으로 든 조건부
반환을 받아들이려 한다. 구현된 NLL은 이것을 거절한다. 안정판의 borrow checker는 NLL이고 Polonius는 nightly 실험
단계다(지금 상태는 웹으로 다시 확인하지 못함).

형식화로는 다음이 있다.

- RustBelt(Jung · Jourdan · Krebbers · Dreyer, POPL 2018): Iris 위의 λRust로 의미론적 건전성을 증명했다. `unsafe`를 쓰는
  표준 라이브러리 타입 일부(`Cell`, `RefCell`, `Rc`, `Arc`, `Mutex` 등)까지 다룬다.
- Stacked Borrows(Jung · Dang · Kang · Dreyer, POPL 2020): 메모리 위치마다 tag의 스택을 두고 포인터가 tag를 지니는
  operational aliasing 모델이다.
- Tree Borrows(Villani · Hostert · Dreyer · Jung, PLDI 2025): Stacked Borrows의 후속이다. 스택을 tree로 바꿔 Stacked
  Borrows가 거절하던 unsafe 패턴을 더 받아들인다.
- Oxide(Weiss · Gierczak · Patterson · Ahmed, arXiv:1903.00982, 초판 2019, 4판 2021): source 수준 Rust의 형식 모델이다.

RustBelt는 타입 체계의 건전성을 다루고 Stacked/Tree Borrows는 `unsafe` 코드가 지켜야 할 aliasing 규칙을 다루므로 층이
다르다. Cyber의 모델에는 이 어느 층의 형식화도 없다(8.3의 1).

Rust의 two-phase borrow(RFC 2025 "nested method calls", 2017)도 NLL과 함께 들어왔다. `v.push(v.len())`에서 `&mut v`를
예약만 해 두고 인자를 평가한 뒤 활성화하는 규칙이다. Cyber에서 같은 자리는 "인자 충돌 규칙"과 그 예외로 나타난다(4.3
규칙 4, 6.3).

### 3.5 drop flag와 drop check

조건부 move 뒤에 변수를 소멸시킬지 말지는 런타임에만 정해진다. Rust는 이것을 dynamic drop으로 둔다. RFC 320("Non-zeroing
dynamic drops")은 값 안의 drop 표지와 메모리 0-채움을 걷어 내고, 필요할 때만 두는 함수 프레임의 boolean drop flag로
바꾸었다.

그 앞의 RFC 210은 static drop semantics를 제안했다. 분기가 합류하는 곳에서 컴파일러가 소멸을 앞당겨 넣는 방식이다. 이
제안은 "앞당겨 넣는 소멸 위치가 직관적이지 않다"는 이유로 철회됐다(RFC 320 본문: 'its policy for inserting early drops
into the code is non-intuitive'. RFC PR #210 "Static drop semantics"는 2014-09-24에 작성자 pnkfelix가 'withdrawing in
favor of #320'으로 닫았다).

drop check(RFC 769 "Sound generic drop", 뒤에 RFC 1238)는 borrow가 소멸자보다 오래 살아야 한다는 규칙이다. 소멸자가
borrow를 읽을 수 있기 때문이다.

Cyber는 Rust가 버린 static drop 쪽을 골랐다. 합류에 닿는 분기가 하나라도 변수를 move한 채 끝나면, move하지 않은 분기의
끝에 소멸을 넣고 합류 뒤에는 그 변수를 죽인다(4.2.3, 6.1). drop check의 관찰은 "소멸자가 있는 borrow 지역 변수는
non-lexical 종료에서 뺀다"는 규칙으로 들어왔다(4.4).

### 3.6 second-class reference와 lifetime 표기의 축소판

second-class value(Osvald · Essertel · Wu · González-Alayón · Rompf, "Gentrification Gone Too Far? Affordable 2nd-Class
Values for Fun and (Co-)Effect", OOPSLA 2016)는 "저장하거나 반환할 수 없는 값은 escape하지 않으므로 lifetime 추론 없이
안전하다"는 관찰이다. Pascal의 `var` 매개변수, Ada의 `in out`, C#의 `ref` 매개변수(C# 7의 ref return 전), Swift의
`inout`이 실무 선례다. C++의 reference는 반환하거나 멤버로 저장할 수 있으므로 second-class가 아니다. Hylo의 mutable
value semantics(Racordon · Shabalin · Zheng · Abrahams · Saeta, "Implementation Strategies for Mutable Value Semantics",
JOT 21(2), 2022)는 참조를 아예 일급으로 두지 않고, subscript projection으로 내부를 borrow하게 해 준다.

lifetime 표기를 줄인 실무 설계로는 다음이 있다.

- D의 `scope` · `return scope`(DIP1000)
- C# 11의 ref safety 규칙과 `scoped`
- Swift의 nonescapable type(SE-0446 "Nonescapable Types", Swift 6.2에서 구현. lifetime dependency 표기는 'a future
  proposal'로 남김)

Cyber의 borrow는 이 사이의 "1.5급"이다. 지역 변수, 인자, borrow 컨테이너에는 둘 수 있다. borrow 컨테이너는 `borrow_only`
타입, 곧 borrow를 품은 struct, span `[&]T`, `?&T`, pinned closure다. 힙 컨테이너(`[]&T`, `Array[&T]`, `Map`의 값)에는 둘
수 없고, 반환은 `scope` 매개변수에 묶인 것만 된다. D의 `return scope`와 가장 가깝다.

### 3.7 동적 exclusivity: Swift SE-0176

Swift의 law of exclusivity(SE-0176 "Enforce Exclusive Access to Memory", J. McCall; Ownership Manifesto, McCall, 2017)는
"수정 접근은 같은 메모리의 다른 접근과 겹칠 수 없다"는 규칙이다. 지역 변수와 값 타입은 정적으로 검사하고, 전역 변수,
class 속성, escaping closure의 캡처는 런타임 표로 검사한다.

SE-0176은 Swift 4.0에서 구현됐다. Swift 4에서는 런타임 검사가 Debug 빌드에서만 켜졌고, Swift 5(2019)가 Release
빌드에서도 기본으로 켰다(swift.org 블로그 "Swift 5 Exclusivity Enforcement"로 확인. `project_alias_exclusivity.md`의
"Swift 5" 표기는 Release 기본 적용 시점을 가리킨다).

Rust의 `RefCell<T>`은 같은 일을 타입 수준에서 한다. `borrow()` · `borrow_mut()`이 런타임에 계수를 세고, 겹치면
panic한다(문구는 지금의 `core::cell` 기준 'RefCell already borrowed'다).

Cyber 0.5.8은 Swift 방식을 골랐다(4.9). `RefCell` 방식은 `^T`를 쓰는 모든 코드의 타입을 바꿔야 해서 버렸다.

### 3.8 reference counting과 last-use 계보

reference counting(Collins, "A Method for Overlapping and Erasure of Lists", CACM 3(12), 1960)은 순환을 수거하지 못한다.
순환 수거는 Lins의 lazy mark-scan(1992)과 Bacon & Rajan의 trial deletion("Concurrent Cycle Collection in Reference
Counted Systems", ECOOP 2001)으로 정리되었고, CPython · PHP가 비슷한 방식을 쓴다. ARC(Objective-C ARC, Apple/clang 2011;
Swift)는 RC 연산을 컴파일러가 넣는 방식이다.

함께 볼 연구와 언어는 다음과 같다.

- Lean 4의 "Counting Immutable Beans"(Ullrich & de Moura, IFL 2019)와 Koka의 Perceus(Reinking · Xie · de Moura · Leijen,
  PLDI 2021)는 정밀한 RC 삽입, borrowed parameter, reuse analysis를 보였다. reuse analysis는 RC가 1인 셀의 메모리를 다음
  생성에 재사용한다(FBIP).
- Nim의 ARC(1.2, 2020) · ORC(1.4, 2020; 2.0에서 기본)는 destructor 기반 move와 `lastReadOf` 재작성을 쓴다. 마지막 읽기는
  move가 되고, 뒤에 읽기가 있으면 copy로 떨어진다.
- Vale의 generational references(Ovadia, Vale 블로그 2021, 2023 개정)는 할당마다 세대 번호를 두고 역참조할 때 비교하는
  런타임 검사다.
- Lobster(van Oortmerssen)는 컴파일 타임 ownership 분석으로 RC 연산 대부분을 지운다고 문서에 적는다(문서 "Memory
  Management in Lobster"의 수치는 런타임 RC 연산의 약 95%. 문서에 날짜가 없고 논문은 찾지 못함).

이 계보는 "RC가 기본이고 last-use로 RC 연산을 줄인다"는 방향이다. Cyber는 반대쪽에서 온다. 유일 소유가 기본이고,
last-use에 가까운 규칙으로 `move` 표기를 줄인다. 두 계보는 "프로그래머는 ownership을 적지 않는다"에서 만난다.

### 3.9 클로저의 캡처

closure(Landin, "The Mechanical Evaluation of Expressions", Computer Journal 6(4), 1964)와 funarg 문제(Moses, "The
Function of FUNCTION in LISP", 1970)는 "함수가 자기를 만든 환경보다 오래 살 때 환경을 어떻게 잡는가"를 묻는다. 언어마다
답이 다르다.

- 참조로 캡처하는 언어(Python · Go · Swift · Nim)는 캡처한 지역 변수를 힙으로 옮긴다.
- Rust는 필요한 만큼 borrow하거나 `move`로 값을 가져간다.
- C++는 `[=]`/`[&]`를 쓰는 쪽이 고른다.
- Java는 effectively final 지역 변수의 값만 복사한다.

Cyber 0.5.0은 값 복사를 기본으로 골랐다(4.6).

### 3.10 계보에서 고른 것과 버린 것

2.1의 다섯 질문에 Cyber가 위 계보에서 무엇을 골랐는지 모으면 다음과 같다. 4절은 이 표의 "고른 것"을 구현 순서로
따라가고, 8절은 "치른 값" 열을 반례와 함께 다시 본다.

| 질문 | 고른 것 | 버린 것 | 치른 값 | 절 |
|---|---|---|---|---|
| 1 소유 · move | affine 값, 파괴적 move, 첫 값 전달이 move, static drop | linear 제약, IR liveness 기반 last-use, drop flag | 소멸 시점이 분기 끝으로 당겨짐, 합류에 닿는 분기가 하나라도 move한 채 끝나면 합류 뒤 변수 사용 불가 | 4.2 |
| 2 borrow lifetime | 지역 변수 단위 계수 + 블록 깊이, 문장 단위 텍스트 판정, `scope` 하나 | region 변수와 추론(NLL · Polonius), lifetime 매개변수, higher-ranked 함수 타입 | 조건부 사용 · 리터럴 필드 이름의 오탐(주석 · 문자열 속 이름은 0.5.11에 없앰), 반복문의 거부 규칙, 두 주인 중 하나를 돌려주는 시그니처 불가 | 4.3 ~ 4.5 |
| 3 별칭과 쓰기 | 관리형 값의 교체에만 배타 접근 요구(R6, 규칙 8) | Rust의 `&T` 불변 보장 | `noalias`류 최적화와 "borrow한 동안 불변" 추론 | 4.3.4 |
| 4 추적 못 하는 별칭 | Swift SE-0176식 런타임 표. 호출 인자 · `for` · 지역 변수에 담은 borrow(0.5.11) · slice 원소 borrow(0.5.13)를 기록 | 정적 금지, `RefCell`식 타입, 모든 접근 기록 | 다시 읽을 수 없는 경로(호출 결과, 계산 키) 아래의 use-after-free, 안전 쪽 panic(원소 하나의 borrow가 slice 전체를 막음) | 4.9 |
| 5 순환 · 캡처 | 종료 시 계수로 탐지 후 panic, 값 복사 캡처 | cycle collector, weak reference, 참조 캡처 기본 | 장수 세션에서 탐지 없음, `NoCopy` 지역 변수는 캡처에 표기 필요 | 4.6, 4.10 |

고른 것들의 공통 원인은 하나다. ownership 검사가 IR을 만드는 sema의 전진 통과 안에서 돈다(4.1). CFG도 고정점도 region
제약 풀이도 없다. 그래서 계보에서 가져올 수 있는 것은 "한 번 훑으며 지역 상태로 판정되는 것"으로 한정된다.

## 4. Cyber의 메커니즘

### 4.1 값의 분류와 세 층

ownership 전용 패스는 없다. sema가 AST를 앞에서부터 한 번 훑으며 트리 IR을 만들고, 그 자리에서 ownership 이전, borrow
계수, 소멸 코드 삽입을 같이 한다([03](03-sema-and-ir.md)). 그래서 이 장의 모든 판정은 "IR이 완성되기 전에, 그 지점까지
본 정보로" 내려진다. 이것이 Cyber가 Rust의 MIR liveness 같은 IR 분석을 쓰지 못하는 구조적
이유다(`project_borrow_model.md` "비어휘적 수명": "borrow checking은 IR을 만들며 함께 돌아 IR 분석의 결과를 쓸 수
없다").

0.5.12에 코드 생성이 트리 IR → MIR → 바이트코드로 바뀌었다([04](04-bytecode-gen.md)). 그러나 Cyber의 MIR은 sema가 끝난
뒤의 코드 생성용 중간 표현이고, ownership 검사는 여전히 그 앞의 sema에 있다. MIR 위의 데이터 흐름(move · drop 정리,
반복문의 고정점 검사)은 계획의 3 · 4단계로 남아 있다(`docs/specs/2026-12-14-mid-ir-plan.md`, `project_borrow_model.md`
N-46 절).

타입 요약 `TypeInfo`의 비트가 복사와 정리를 정한다(코드 판독, `src/types.zig`의 `TypeInfo`).

| 비트 | 뜻 | 결과 |
|---|---|---|
| `managed` | 정리할 것이 있다(자식이 managed이거나 `@deinit`) | 블록 끝 · 재대입에 소멸 코드 |
| `copy_base` / `copy_user` | 복사에 코드가 필요(retain, `@copy[T]`) | 복사 자리에 호출 |
| `no_copy` | `with NoCopy` 또는 그런 멤버 | 암시적 복사가 오류, 첫 값 전달은 move |
| `borrow_only` | borrow거나 borrow를 품음 | 지역 변수 · 인자에만, 반환은 `scope` |
| `ex_borrow` | exclusive borrow(`&&T`)거나 그것을 품음 | 담은 지역 변수를 주인의 exclusive borrow로 셈 |

세 층의 대응은 다음과 같다.

```
 언어 층                         sema 층(이 장)                                 런타임 층
 ------------------------------  ---------------------------------------------  -----------------------------
 a := b (NoCopy)  move           semaOwn -> canMoveImplicitly -> semaMove       흔적 없음(슬롯 복사)
 if c: take(a)    갈래 move      branch_moves, joinBranchMoves: 갈래 끝 소멸     평범한 소멸 호출
 r := &a[0]       빌림           semaBorrow / bindBorrowLocal: 주인 계수 +1     주소 하나
 블록 끝 / 마지막 이름 문장       popLocals2 / endBorrowsAfter: 계수 -1          없음
 for h.xs |x| (h ^H)  별칭 빌림  sema_alias.markLoop: 숨은 BorrowMark 지역      스레드 표 push/pop
 r := &h.xs[0] (h ^H) 담은 빌림  keepLocalBorrow -> endStmtHolds: _ref, _mark   표 push, 마지막 사용 뒤 pop
 t := &xs[0][0]   슬라이스 원소  holdSliceBuffers: 슬라이스마다 _mark           표 push(원소 전체 범위)
 g.xs = v (^/전역)  별칭 쓰기    sema_alias.checkWrite                          표 검사, 겹치면 panic
 ys[0] = v (관리형 원소)          checkSliceWrite / checkSliceElemWrite          표 검사, 겹치면 panic
 전역(관리 타입) 주소             global_addr 명령                               spawn 스레드면 panic
 ^T               공유 소유      semaLift                                       헤더 rc, release -> @deinitObject
 프로그램 끝                      -                                              VM.checkCycles: 남은 객체 = 순환
```

런타임 층은 짧게 정리한다(코드 판독). 힙 객체는 8바이트 헤더(타입 id, rc) 뒤에 본문이 온다. 본문이 32바이트 이하면 풀에
둔다(`PoolObject`, `src/heap.zig:637`; `HeapPage`는 102칸, `:643`). 그보다 크면 본문을 allocator 블록에 두고, 풀에는
포인터 객체 한 칸을 둔다(`allocBigObject`, `:1145`). 스레드마다 힙이 따로라서 rc 증감은
비원자적이다([07](07-coroutines-concurrency.md)).

해제 경로는 VM이 아니라 Cyber 템플릿이다. `Release` 명령은 rc를 내리고, 0이면 다음 명령(`@deinitObject[T]` 호출)으로
떨어질 뿐이다. `@deinitObject`(`src/builtins/core.cy:4505`)가 `@destruct`(`:4597`)를 부른 뒤 메모리를 돌려준다.
`@destruct`는 사용자 `@deinit`을 먼저 부르고, 그다음 managed 필드를 선언 순서로 소멸시킨다(Rust의 `Drop::drop` → 필드
drop 순서와 같다). 부분 move된 값은 `@partial_destruct`(`:4565`)가 컴파일 타임 레이아웃으로 펼친다.

### 4.2 소유 이전: last-use 분석이 아니라 전진 상태 추적

#### 4.2.1 `semaOwn`: 값을 새 주인에게 넘기는 모든 자리

초기값, 대입, 인자, 필드 · 원소 초기화, 반환이 모두 `semaOwn`(`src/sema_move.zig:556`)을 지난다.

```zig
// src/sema_move.zig:556
pub fn semaOwn(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (expr.owned) {
        return expr;
    }
    if (expr.type.info.no_copy and canMoveImplicitly(c, expr)) {
        if (isPersistedMainLocal(c, expr.recParentLocal().?)) return reportCopyPersistedLocal(c, expr, node);
        return semaMove(c, expr, node);
    }
    ...
    return sema_expr.sema_copy(c, expr, node);
}
```

`semaOwn`은 값을 셋으로 나눠 다룬다.

- `owned`(rvalue, 호출 결과, `move x`)면 그대로 넘긴다.
- `NoCopy` 값이고 `canMoveImplicitly`(`:575`)가 참이면 `semaMove`(`:755`)를 부른다. 사용자가 `move x`를 적은 것과 같다.
- 아니면 복사한다.

위 코드에서 생략한 가운데 분기는 진단이다. 바깥 블록의 `NoCopy` 지역 변수를 move할 수 없는 블록에서 읽었을 때, 복사 오류
대신 'Cannot move `x` here: it is declared outside this block. ...'을 낸다(`reportMoveAcross`).

`canMoveImplicitly`의 조건은 다음과 같다.

- IR이 지역 변수 읽기이거나, 지역 변수에서 시작하는 필드 사슬이다.
- 사슬 중간에 `@deinit`을 가진 struct가 없다.
- 숨은 지역 변수 · 참조 매개변수 · borrow 타입이 아니다.
- 바깥 블록의 지역 변수면 필드 사슬이 아니라 변수 전체를 읽은 것이다. 그리고 `canMoveAcross`가 허락하거나, 그 변수에
  대입하는 문장의 오른쪽이다(`movesIntoAssign`, 4.2.4).
- 지역 변수 전체를 읽은 것이면 그 변수가 부분 move된 상태가 아니다.

여기서 핵심은 "이것이 마지막 사용인지"를 묻지 않는다는 점이다(`project_last_use.md` 결정: "뒤에서 다시 쓰면 오류이므로
마지막 사용인지를 미리 알 필요가 없다"). 첫 값 전달이 move다. 뒤에서 다시 쓰면 그때
`semaLocal`(`src/sema_expr.zig:388`)이 죽은 지역 변수를 만나 '`a` was moved at 9:6. Borrow it with `&a` or clone it to
use it here.'를 낸다(6.1).

Nim의 `lastReadOf`는 뒤에 읽기가 있으면 copy로 떨어지지만 Cyber는 오류로 떨어진다. `NoCopy` 값에는 copy로 떨어질 길이
없으므로, 직선 코드에서는 두 방식이 같은 프로그램을 받아들이고 오류 위치만 다르다. 분기와 반복에서는 Nim이 CFG 위에서
판정하므로 같지 않다(4.2.3). 복사 가능한 타입은 이 경로를 타지 않고 그대로 복사된다.

그래서 "암시적 move"는 last-use analysis가 아니다. Rust의 move 검사(MIR 위 maybe-initialized 상태의 forward dataflow)와
방향이 같은 전진 상태 추적이다. 다만 CFG와 고정점 없이 sema의 한 번 통과 안에서 한다. 고정점이 없다는 점이 4.2.3의
반복문 제약으로 나타난다.

#### 4.2.2 왜 IR 위 역방향 liveness를 두지 않았나

`project_last_use.md`는 IR 위의 역방향 활성 분석(안 A)을 "따로 만들지 않는다"로 결정했다. 이유는 두 가지다. (1) borrow
checking과 소멸 삽입이 IR을 만들면서 함께 돌므로, IR 분석의 결과를 받으려면 sema와 ownership 검사를 두 패스로 나눠야
한다. (2) move 쪽은 전진 상태만으로 충분하다. 비용 모델로 보면 이 선택은 컴파일 시간이 O(문장 수)인 한 패스를 지킨다. 그
대신 borrow 종료에서 텍스트 조사라는 근사(4.4)를 받아들였다.

#### 4.2.3 갈래를 넘는 move: drop flag 없는 static drop

바깥 블록의 지역 변수를 `if` · `switch` · `if` 언랩의 분기, `begin:` 블록, `try` 본문, `scope` 블록 안에서 move할 수
있다(0.4.17). 블록마다 `move_branch` 종류(`branch`, `if_outer`, `if_cond`, `plain`, `else_cond`, `none`)를 둔다.
`canMoveAcross`(`src/sema_move.zig:684`)는 지역 변수의 블록까지 가는 길에 `none`이 없을 때만 허락한다.

```zig
// src/sema_move.zig:684
fn canMoveAcross(c: *cy.Chunk, id: sema.LocalId) bool {
    // The `Scope` of a `scope` block stays where it is: the block joins its fibers at the end.
    if (c.varStack.items[id].scope_block) return false;
    var i = moveBlock(c);
    if (id >= c.semaBlocks.items[i].varStart) return true;
    const kind = c.semaBlocks.items[i].move_branch;
    if (kind != .branch and kind != .plain) return false;
    while (i > c.proc().block_start) {
        i -= 1;
        const b = c.semaBlocks.items[i];
        if (id >= b.varStart) return true;
        if (b.move_branch == .none or b.move_branch == .else_cond) return false;
    }
    return false;
}
```

분기에서 한 move는 `Chunk.branch_moves`에 쌓인다. 분기가 끝나면(`endIfBranch`, `src/sema_stmt.zig:2749`) 그 분기가
move한 지역 변수를 다시 살려, 다음 분기를 그 변수가 살아 있는 상태로 검사한다. 합류(`joinBranchMoves`, `:2766`)에서는
"끝에 닿으면서 그 지역 변수를 move하지 않은 분기의 끝"에 소멸을 넣는다(`destructBranchEnd` `:2818`, `spliceBranchEnd`
`:2847`). `else`가 없으면 마지막 분기 끝에 `break`를 더해 암시적 `else` 자리를 만들고 거기에 소멸을 넣는다. 합류 뒤 그
지역 변수는 `.dead`다. 런타임 flag는 하나도 없다.

그래서 Rust와 의미가 달라진다. 6.1의 `run(false)`에서 `a`의 소멸은 함수 끝이 아니라 `if` 문 직후(`join` 출력 전)에 돈다.
Rust라면 `a`의 drop flag가 "초기화됨"이라 함수 끝에서, `b`보다 늦게(선언 역순) drop된다. Cyber는 소멸 시점을 앞당기는
대가로 flag와 그 flag를 보는 분기를 없앴다. 자원 해제 시점이 관찰 가능한 `@deinit`(파일 닫기, 로그)이라면 이 차이는
프로그램 의미의 일부다.

반복문은 더 좁다. 반복문 밖의 지역 변수를 본문에서 move하면 다음 반복이 읽으므로 오류다('Cannot move `a` here: it is
declared outside the loop, and the next iteration reads it. ...', 6.1). 본문이 move한 뒤 `break` · `return`으로 떠나거나
다시 대입하는 길만 받는다.

반복문의 소멸은 자리를 먼저 잡아 두고 나중에 채운다. 반복문마다 감싸는 블록 W를 둔다(`pushLoopWrap`
`src/sema_stmt.zig:1071`, `popLoopWrap` `:1090`). `break`마다 move한 집합이 다를 수 있으므로, `break` 앞에 빈 IR
`block`을 "나중에 채우는 자리"로 둔다. 반복문을 다 본 뒤 합집합에서 그 `break`의 집합을 뺀 것의 소멸을 거기에
채운다(`semaMovedBreak` `:1184`). `try` 본문의 실패한 `!`도 같은 수단(`Chunk.try_exits`)을 쓴다. 이것은 Rust의 drop
elaboration이 MIR에서 하는 일을 sema 전진 통과 안에서 "자리 예약 + 사후 채움"으로 흉내 낸 것이다.

조건부로 평가되는 식(`and` · `or`의 오른쪽, `?else` · `!else`의 기본값)은 `none`으로 남았다. 식마다 분기 합류를 만들어야
해서 하지 않기로 했다(`project_last_use.md` "`and` · `or`의 왼쪽과 `scope` 블록").

#### 예제로 보기: 갈래마다의 상태와 합류

한 지역 변수가 분기마다 다른 상태로 끝날 때 소멸이 어디에 들어가는지를 본다. 네 분기는 각각 move, 읽기만, move 뒤
되살림, 함수 탈출이다.

```cy
-- x06_branch_states.cy
type R:
    with NoCopy
    id int

fn (&R) @deinit():
    print('    deinit %{self.id}')

fn take(r R):
    print('    take %{r.id}')

-- 갈래마다 상태가 다르다: move / 그대로 / move 뒤 되살림 / 함수를 떠남
fn run(k int):
    print('run(%{k})')
    a := R{id: k}
    switch k:
        case 0: take(a)
        case 1: print('    look %{a.id}')
        case 2:
            take(a)
            a = R{id: 20}
        else:
            return
    print('    join')

for 0..4 |k|:
    run(k)
```

```
run(0)
    take 0
    deinit 0
    join
run(1)
    look 1
    deinit 1
    join
run(2)
    take 2
    deinit 2
    deinit 20
    join
run(3)
    deinit 3
exit=0
```

분기 끝에서 `a`의 상태와 `joinBranchMoves`가 한 일은 다음과 같다.

| 분기 | 분기 끝의 `a` | 합류에 닿는가 | 넣은 소멸 |
|---|---|---|---|
| `case 0` | 죽음(`take`가 소유) | 예 | 없음 |
| `case 1` | 살아 있음 | 예 | 분기 끝(`deinit 1`) |
| `case 2` | 살아 있음(되살린 20) | 예 | 분기 끝(`deinit 20`) |
| `else` | 살아 있음 | 아니오(`return`) | `return`이 나가며 지역 변수를 정리(`deinit 3`) |

볼 것은 `case 2`다. 이 분기만 놓고 보면 `a`는 온전하다. 그러나 `case 0`이 `a`를 죽였으므로, 합류 뒤의 상태를 하나로
맞추려고 되살린 값까지 `join` 전에 소멸한다. 합류의 규칙은 "한 분기라도 죽었으면 모두 죽는다"이다. 죽은 값을 만들어 낼
수 없으므로 살아 있음 쪽으로 맞출 방법은 없다. 함수를 떠나는 분기는 합류에 닿지 않으므로 이 계산에서 빠진다.

합류 뒤에 `a`를 쓰는 코드는 실제로 도는 경로와 상관없이 거절된다. `x06_branch_after_err.cy`는 `if cond: take(a)` 뒤에
`print(a.id)`를 두고 `run(false)`로만 부르는데, '`a` was moved at 12:14. Borrow it with `&a` or clone it to use it
here.'로 거절된다. 고쳐 쓰는 꼴은 셋이다.

```cy
-- x06_branch_after_ok.cy
type R:
    with NoCopy
    id int

fn (&R) @deinit():
    print('deinit %{self.id}')

fn take(r R):
    print('take %{r.id}')

-- 꼴 1: 쓰는 자리를 갈래 안으로 옮긴다
fn split(cond bool):
    a := R{id: 1}
    if cond:
        take(a)
    else:
        print(a.id)

-- 꼴 2: move한 갈래가 다시 채운다. 모든 갈래의 끝에서 살아 있으므로 합류 뒤에도 쓴다
fn refill(cond bool):
    b := R{id: 2}
    if cond:
        take(b)
        b = R{id: 3}
    print(b.id)

-- 꼴 3: 있을 수도 없을 수도 있음을 값으로 옮긴다(손으로 만든 drop flag)
fn option(cond bool):
    c := ?R(R{id: 4})
    if cond:
        if move c |r|: take(r)
        c = none
    if c == none:
        print('gone')
    else:
        print(c.?.id)

split(false)
refill(true)
option(true)
option(false)
```

```
1
deinit 1
take 2
deinit 2
3
deinit 3
take 4
deinit 4
gone
4
deinit 4
exit=0
```

셋은 같은 정보를 다른 곳에 둔다. 꼴 1은 프로그램 카운터에 둔다. 어느 분기에 있는지가 곧 상태다. 꼴 2는 불변식에 둔다.
값은 언제나 살아 있다. 꼴 3은 값에 둔다. `?R`의 태그는 Rust가 프레임에 숨겨 두는 drop flag를 프로그래머가 타입으로 적은
것과 같고, 읽는 쪽도 그 태그를 검사해야 한다. Cyber는 flag를 없앤 것이 아니라 필요한 자리에만 드러내게 한 셈이다.

반복문은 같은 규칙에 back-edge가 더해진 경우다. 본문 끝이 다음 반복의 시작과 합류한다. 그래서 지역 변수가 본문 끝에서
살아 있거나, 그 변수를 move한 길이 본문 끝에 닿지 않아야 한다.

```cy
-- x06_loop_move.cy
type Buf:
    with NoCopy
    xs []int

fn send(b Buf):
    print('send %{b.xs}')

fn peek(b &Buf) -> int:
    return b.xs.len()

-- 되살림: 본문이 끝날 때 `buf`는 언제나 살아 있다
buf := Buf{xs: {}}
for 0..5 |i|:
    buf.xs << i
    if peek(&buf) == 2:
        send(buf)
        buf = Buf{xs: {}}
print('rest %{buf.xs}')

-- 떠남: move 뒤에 다음 반복이 없다
one := Buf{xs: {7}}
for 0..5 |i|:
    if i == 3:
        send(one)
        break
print('end')
```

```
send {0, 1}
send {2, 3}
rest {4}
send {7}
end
exit=0
```

첫 반복문은 move한 분기 안에서 다시 대입하므로 어느 경로로 끝나도 `buf`가 살아 있다. 둘째는 move 뒤 `break`라
back-edge에 닿지 않는다. 둘째에서 `break`를 지우고 범위를 `0..4`로 줄이면 move가 마지막 반복에서만 일어나 실제로는
안전하지만, 오류는 그대로다(실행 확인). `checkLoopMoves`(`src/sema_stmt.zig:1157`)는 반복 횟수를 모르고 "move한 뒤 본문
끝에 닿는 길이 있는가"만 본다.

#### 4.2.4 move한 지역에 다시 대입, 부분 move

대입문은 오른쪽을 본 뒤 왼쪽 지역 변수가 죽어 있으면 옛 값의 소멸을 건너뛰고 되살린다(`reviveLocal`,
`src/sema_assign.zig:1290`). 그래서 `r = eat(move r)`가 반복 본문에서도 된다(`movesIntoAssign` `:1275`). 오른쪽이 지역
변수를 move한 뒤 `break` · `continue` · 실패한 `!`로 문장을 떠나면 도착 지점의 상태가 어긋나므로
막는다(`checkAssignMoveJump` `:1323`).

부분 move(`move f.b`)는 지역 변수마다 `[]bool` 상태 벡터를 두고 죽은 칸을 기록한다(`project_partial_move.md`). 하위
필드의 상태는 `@deinit`이 없는 struct 필드에서만 펼친다. `@deinit`이 있는 타입의 멤버는 move할 수 없다('Cannot move a
member out of `Res`. The type has a custom `@deinit`.').

부분 move된 값을 통째로 복사 · borrow · move하면 오류다(6.10). move해 나간 멤버에 대입하면 그 칸이 되살아난다(Rust와
같다). 멤버가 빠진 값을 다른 변수로 넘기게 하는 안은 버렸다. 넘기는 순간 상태가 지역 변수의 경계를 넘어 런타임 flag나
부분 타입이 필요해지기 때문이다(같은 문서 "설계 메모").

#### 예제로 보기: `@deinit`이 있는 타입에서 멤버 꺼내기

멤버를 비운 채로 사용자 `@deinit`을 부르면 소멸자가 해제된 필드를 읽는다. 그래서 아래 `Conn`에서 `log := move c.log`는
'Cannot move a member out of `Conn`. The type has a custom `@deinit`.'이다(`x06_partial_deinit_err.cy`). 고치는 꼴은
멤버를 비워 두지 않고 같은 자리에 빈 값을 끼우는 것이다.

```cy
-- x06_partial_deinit_ok.cy
type Conn:
    name str
    log  []str

fn (&Conn) @deinit():
    print('close %{self.name}, %{self.log.len()} lines')

-- 멤버를 구멍 내지 않고 바꿔 낀다. `c`는 언제나 온전하다
fn (&&Conn) take_log() -> []str:
    out := self.log
    self.log = {}
    return out

c := Conn{name: 'db', log: {'open'}}
log := c.take_log()
print(log)
```

```
{'open'}
close db, 0 lines
exit=0
```

Rust에서도 같은 자리에서 `Drop`을 구현한 struct의 필드 move를 E0509로 막고 `std::mem::take(&mut self.log)`를 쓰게 한다.
차이는 `out := self.log`가 move가 아니라 복사(버퍼 참조 하나 증가)라는 점이다. 필드가 `Array`처럼 `NoCopy`면 이 꼴은
'Cannot copy `Array[int]`: the type implements `NoCopy`.'로 막힌다(실행 확인). 그때는 `@deinit`이 필요한 부분을 따로
struct로 떼어, 바깥 struct가 부분 move될 수 있게 나눈다.

### 4.3 borrow: 지역 단위 계수 모델

#### 4.3.1 borrow 타입

| 표기 | 뜻 | 비고 |
|---|---|---|
| `&T` | shared borrow | 관리형이 아닌 값은 이것으로도 제자리에 쓸 수 있다(규칙 8) |
| `&&T` | exclusive borrow | 크기를 바꾸는 메서드(`append`)의 수신자, 관리형 값의 교체 |
| `[&]T` | span(원소의 shared borrow + 길이) | 0.5.8부터 인자 자리에서 `[]T` · `Array[T]` · `[N]T`가 저절로 변환됨(`spanArg`, `src/sema_func.zig:1921`) |
| `[&const]T` | 읽기 전용 span(0.5.11, 내부 이름 `ConstSpan[T]`) | `@index_addr`가 없어 원소에 쓰면 컴파일 오류다. `str.span()`이 이것을 돌려준다. `[]T` · `Array[T]` · `[N]T` · `[&]T`가 인자 자리에서 저절로 변환되고, 반대 방향은 오류다(6.5) |
| `?&T`, `!&T`, borrow 필드를 가진 struct | borrow 컨테이너(`borrow_only`) | borrow와 같은 규칙. 반환은 `scope` |
| `[]&T`, `Array[&T]` | 금지 | 'keeps values of the borrow type `&int` in a buffer, where a borrow is not checked.'(`reportBorrowInBuffer`, `src/sema_type.zig:1034`) |
| `[&&]T` | 없음 | span을 거친 관리형 원소 교체는 'Take the slice as `&&[]T`.' |

`[]&T` 금지(R3, 0.4.16)는 "borrow는 힙에 들어가지 않는다"를 문법으로 박은 것이다. 이것으로 escape 경로가 지역 변수,
인자, borrow 컨테이너, 반환 네 가지로 줄고, 각 경로에만 검사를 두면 된다. Rust는 `Vec<&'a T>`를 region으로 검사하지만
Cyber는 그 표현력을 버렸다.

`[&const]T`(`project_const_span.md`)는 4.3.4의 귀결이다. Cyber의 shared borrow는 "해제를 막는 borrow"라서 관리형이 아닌
원소는 `[&]T`로도 쓸 수 있다(Zig의 `[]u8`과 같다). 0.5.10까지 `str.span()`은 그 쓰기 가능한 `[&]byte`를 돌려줬다. 그래서
`fn w(d [&]byte): d[0] = 'J'`가 문자열 리터럴을 바꿨다(다음 `print('hello')`가 `Jello`, 등록부 N-3). 읽기 전용은 별도의
타입이어야 해서 Zig의 `[]const u8` 꼴을 골랐다. `[&]T`를 읽기 전용으로 하고 `[&&]T`를 더하는 안은 `&T`가 쓰기를 허용하는
규칙과 어긋나 버렸다.

#### 4.3.2 지역 `Local`의 borrow 필드

`Local`(`src/sema.zig:150`)이 borrow 상태를 들고 있다.

```zig
// src/sema.zig:157 (발췌)
    /// If this is an owning local, track the borrows stored in other locals for the exclusivity check.
    /// Only borrows that live in a local count; a borrow passed as an argument ends with its statement.
    active_borrows: u8,
    active_ex_borrows: u8,
    ...
    undef_init: bool = false,            // `var x T = undef`(관리 타입), 첫 대입 전(N-120, 0.5.13)
    elem_copy: bool = false,             // `for xs |x|`의 복사 캡처. 필드 대입은 오류(N-123, 0.5.13)
    /// If this local holds a borrow, the owning local it borrows from (`cy.NullId` otherwise).
    parent_local: LocalId,
    ex_borrow: bool = false,
    borrow_via: LocalId = cy.NullId,     // 거쳐 온 빌림 컨테이너
    borrow_places: bool = false,         // 다른 컨테이너의 자리를 가리킬 수 있음
    borrow_alias: LocalId = cy.NullId,   // 같은 빌림의 복사 묶음
    borrow_field: u16 = borrow_field_unknown,  // 주인의 어느 필드를 가리키나
    borrow_inline: bool = false,         // 자리 자체(&x, &x.a)인가, 버퍼 안(&x.xs[0])인가
    scope_block: bool = false,
    borrow_ended: bool = false,          // non-lexical 종료 뒤
    borrow_deep: bool = false,           // `scope` 함수에서 `scope` 매개변수가 아닌 참조를 지난 빌림(N-42, 0.5.11)
```

`undef_init`은 move된 지역 변수와 같은 길을 쓴다. `var s str = undef`로 선언한 관리 타입 지역 변수는 첫 대입 전까지 죽은
상태다. 그래서 첫 대입이 옛 값을 해제하지 않고, 블록 끝도 소멸시키지 않는다. 0.5.12까지는 첫 대입이 정의되지 않은 옛
값을 해제해 crash했다(N-120). 값이 없는 채 읽거나, 선언한 블록 밖(분기 · 반복문 안)에서 첫 대입을 하면 컴파일
오류다(6.11).

계수가 `u8`이지만 넘치지 않는다. 함수의 지역 변수(숨은 임시 포함)가 256개로 제한되어, 한 주인을 borrow할 수 있는 지역
변수는 255개가 상한이다. 256번째 borrow 지역 변수는 'Too many local variables. A function can have at most 256 locals,
including hidden temporaries.'로 거절된다(6.11, 실행 확인).

주인이 둘 이상인 값(`Pair{a: &&x, b: &&y}`, `if (c) &y else &a[0]`)은 하나를 `parent_local`에, 나머지를
`Chunk.borrow_loans`(대여 목록)에 적는다(R4, 0.4.16). 분기마다 주인을 모으는
`joinBranchOwner`(`src/sema_borrow.zig:346`)가 `if` · `switch` 식, `?else` · `!else`에 쓰인다(0.4.18).

#### 4.3.3 규칙

`project_borrow_model.md`의 규칙 1 ~ 10을 묶어 적는다. 규칙 번호는 그 문서의 것이다.

| # | 규칙 | 자리 | 오류 문구 |
|---|---|---|---|
| 1 | 지역 변수 `L`의 값이 borrow면 `L.parent_local = P`, `P`의 계수 +1. `L`이 끝날 때 -1 | `bindBorrowLocal` `src/sema_borrow.zig:966`, `unbindBorrowLocal` `:1058` | - |
| 2 | exclusive borrow를 만들 때 `P`에 다른 borrow가 없어야 한다 | `checkExclusiveBorrow` `:1470`, `sema_ex_borrow2` `:1758` | 'This needs exclusive access to `a`, but another borrow of it is alive.' |
| 3 | shared borrow를 만들 때 `P`에 exclusive borrow가 없어야 한다 | `checkSharedBorrow` `:1462`, `semaBorrow` `:2124` | 'Cannot borrow `a` while an exclusive borrow of it is alive.' |
| 4 | 한 호출의 인자 안에서 exclusive borrow 인자의 주인이 다른 인자의 주인과 같으면 오류(순서 무관). 관리형도 borrow도 포인터도 아닌 값 인자는 빼고 센다 | `matchFuncSig` `src/sema_func.zig:589`, 문구 `:925` | 'Cannot pass an exclusive borrow of `a` together with another argument that borrows `a`.' |
| 5 | borrow 지역 변수에 재대입할 때 새 주인의 블록이 더 깊으면 오류 | `checkBorrowOutlives` `src/sema_borrow.zig:1496` | '`ref` cannot outlive `b`.' |
| 6 | `scope`가 아닌 함수 결과는 borrow가 아니다. 컨테이너 · 클로저에 든 borrow는 그 값을 담은 지역 변수가 센다 | - | - |
| 7 | 이미 `&&T`인 값을 `&&` 매개변수에 넘길 때, 그 값을 읽어 온 지역 변수의 주인에 다른 borrow가 없어야 한다(필드가 다르면 예외) | `checkExclusiveBorrowOfField` `:1415` | 규칙 2와 같음 |
| 8 | 옛 값을 해제하는 대입(지역 변수 · 필드 · 원소 · `p.* = v`)도 규칙 7로 검사한다. 관리형 값일 때만 | `checkWriteAccess` `:1480` | 같음 |
| 9 | borrow 컨테이너를 거쳐 읽은 borrow는 그 컨테이너보다 오래 살지 못한다 | `checkViaOutlives` `:1545` | - |
| 10 | `_`에 넣은 borrow는 묶지 않는다(문장과 함께 끝남) | - | - |
| R6 | `&T`를 거쳐 닿는 자리에서 관리형 값 교체와 `&&` 생성 금지 | `placeThroughShared` `:1249` | 'Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.', 'Cannot borrow exclusively through a shared borrow. ...' |
| 반복(0.5.11, N-46) | 반복문 앞 지역 변수가 본문에서 전에 없던 주인의 borrow를 얻고, 반복문이 그 지역 변수나 새 주인을 다른 곳에서도 부르면 오류 | `checkLoopOwners` `:432`, 완화 `followedByBreak` `:468` · `loopKeepsHeldBorrow` `:504` | '`t` gets a borrow of `s2` in this loop that it did not hold when the loop began, ...' |
| 깊은 borrow(0.5.11, N-42) | `scope` 함수는 `scope` 매개변수가 아닌 참조(`^`)를 지난 borrow를 돌려줄 수 없다. 지역 변수를 거치는 흐름은 `Local.borrow_deep` 비트가 전파한다 | `sema_alias.valueDeep` `src/sema_alias.zig:2775`, `checkReturnHops` `:2760`, `checkLoopDeep` `:2788` | - |

끝의 두 줄은 0.5.10 뒤에 더해졌다. 반복 규칙은 단일 전진 통과의 한계를 그대로 드러낸다. 검사기는 반복문 본문을 반복문
시작 때의 borrow 상태로 한 번만 지난다. 그래서 본문이 `q = t; t = &s2[0]`처럼 다음 반복으로 넘기는 borrow(back-edge)를
보지 못한다. 0.5.10에서는 그 뒤 반복문 밖의 `s2 = {...}`가 통과해 `q`가 해제된 버퍼를 읽었다.

본문을 고정점까지 두 번 검사하는 안은 버렸다. sema가 IR을 내며 지나가므로 되풀이할 수 없다. 그 대신 거부 규칙을
택했다(`project_borrow_model.md` "루프 back-edge로 넘어가는 다른 주인의 빌림"). 이름을 세는 방법은 4.4와 같은 텍스트
판정이다(`codeText`, `isLiteralFieldName`). 대입 뒤 바로 `break`하는 꼴과 `for xs |&x|: ...; prev = x` 꼴은 따로
완화했다.

인자로 넘긴 borrow는 그 문장과 함께 끝나므로 계수에 들어가지 않는다. 대신 한 문장 안의 충돌은 규칙 4와
`Chunk.call_arg_borrows`(`HeldBorrow`, `src/sema_borrow.zig:1085`)가 본다. 앞 인자가 borrow한 지역 변수를 뒤 인자가
move하거나 그 버퍼를 바꾸면(`two(&xs[0], grow(&&xs))`) 막는다.

Rust의 two-phase borrow가 받는 `a.append(a.len())`은 Cyber에서도 된다(6.3). `a.len()`의 결과가 `int`라 "borrow하는 것이
없는 값 인자"이기 때문이다. 같은 꼴이라도 인자가 관리형 값이면 이 까닭이 성립하지 않는다. `xs.append(xs)`가 되는 것은
인자를 `AsSpan[T]`로 복사하는 overload가 먼저 잡히기 때문이다(`project_span_arg.md` "오버로드에서는 마지막 수단").

#### 예제로 보기: 계수가 오르내리는 자리

주인 `d` 하나의 `active_borrows`가 어떻게 바뀌는지를 문장마다 따라간다.

```cy
-- x06_count.cy
type Doc:
    title str
    body  Array[int]

fn grow(d &&Doc):
    d.body << 9

d := Doc{title: 't', body: {1, 2}}
r := &d.body[0]        -- 공유 1
r2 := r                -- 공유 2 (사본도 자기 몫을 센다)
print(r.*)             -- r의 마지막 문장: 공유 1
print(r2.*)            -- r2의 마지막 문장: 공유 0
grow(&&d)              -- 배타 borrow를 만들 수 있다
print(d.body.len())
```

```
1
1
3
exit=0
```

| 문장 | 한 일 | `d.active_borrows` |
|---|---|---|
| `r := &d.body[0]` | `bindBorrowLocal`: `r.parent_local = d` | 1 |
| `r2 := r` | 사본도 `parent_local = d`로 묶임 | 2 |
| `print(r.*)` | `r`의 이름이 나오는 마지막 문장 → `unbindBorrowLocal` | 1 |
| `print(r2.*)` | `r2`도 끝 | 0 |
| `grow(&&d)` | 규칙 2의 검사(`checkExclusiveBorrow`)가 0을 봄 | 0 |

사본을 따로 세지 않으면 `print(r.*)` 뒤에 계수가 0이 된다. 그러면 `grow(&&d)`를 그 자리로 당기고 `r2`를 나중에 읽는
프로그램이 통과했을 것이다. 이때 `r2`가 읽는 자리는 `grow`가 버퍼를 옮긴 뒤의 옛 메모리다. 지금은 거절된다(아래 표의 첫
줄).

계수는 주인인 지역 변수 하나에 붙는다. 다만 규칙 7 · 8의 검사는 계수가 0이 아닐 때 어느 borrow가 정말 겹치는지를 한 번
더 거른다(`checkExclusiveBorrowOfField`, `src/sema_borrow.zig:1415`). 거르는 단위는 필드까지이고 원소는 아니다.

| 파일 | 꼴 | 결과 |
|---|---|---|
| `x06_count_copy_err.cy` | `r`의 마지막 사용 뒤, `r2`의 사용 앞에 `grow(&&d)` | 거절: 'This needs exclusive access to `d`, but another borrow of it is alive.' |
| `x06_disjoint.cy` | 위의 `d`에서 `r := &d.body[0]` 뒤 `d.title = 'new'`, `print(r.*)` | 수락(`1`). `borrow_field`가 `body`라 `title`과 겹치지 않음 |
| `x06_elem_disjoint.cy` | `xs := Array[str]{'a', 'b'}`, `r := &xs[0]` 뒤 `xs[1] = 'c'`, `print(r.*)` | 거절: 'This needs exclusive access to `xs`, but another borrow of it is alive.' |
| `x06_outlive_err.cy` | 규칙 5. `r := &a[0]` 뒤 안쪽 블록에서 `b := Array[int]{7, 8}`, `r = &b[0]` | 거절: '`r` cannot outlive `b`.' |
| `x06_outlive_ok.cy` | 같은 프로그램에서 `b`의 선언을 `if` 앞으로 | 수락(`7`) |

필드 번호는 컴파일 타임 상수라 비교할 수 있지만 원소 번호는 일반적으로 값이라 비교할 수 없다. `0`과 `1`처럼 리터럴인
경우만 특별히 받는 것은 하지 않았다. Rust도 `Vec`에서 같은 선을 긋고 `split_at_mut`로 넘는다.

규칙 5는 계수가 아니라 위치를 본다. region을 추론하는 대신 "주인을 `r`과 같은 블록이나 더 바깥에 선언한다"는 위치 규칙
하나로 줄인 것이다. 그래서 고치는 방법도 선언을 옮기는 것뿐이다.

#### 4.3.4 `&T`는 Rust의 shared reference가 아니다

규칙 8의 예외가 이 모델의 성격을 정한다. 관리형이 아닌 값(`int`, 그런 필드만 가진 struct)의 제자리 대입은 borrow와
충돌하지 않는다. `c := &x; x = 7; print(c.*)`는 7을 찍는다(6.4, 실행 확인). Rust는 이것을 E0506으로 거절한다. 같은
이유로 `fn (&Foo) bump(): self.n += 1`도 된다.

Cyber의 판단은 "메모리 안전"과 "별칭 불변성"을 떼어 놓는 것이다. 관리형이 아닌 값의 제자리 쓰기는 borrow가 가리키는
메모리를 해제하지 않으므로 use-after-free를 만들지 않는다. 대가는 "shared borrow 뒤의 값은 변하지 않는다"는 보장이
없다는 것이다. 이 보장에 기대는 최적화(Rust가 LLVM에 `noalias`/`readonly`로 넘기는 정보)와 추론(borrow를 쥔 동안 값이
고정)이 불가능하다. exclusive borrow(규칙 7)에는 이 예외가 없다. `&&T`는 메모리 안전만이 아니라 "별칭이 없다"는 약속이기
때문이다.

R6(0.4.16)은 반대 방향의 결정이다. 0.4.15까지는 `&T`로 관리형 필드를 교체하거나 `&&`를 만들 수 있었다. 호출자가 같은
주인의 다른 borrow를 든 채 넘기면 해제된 버퍼를 읽었다. 고치는 데 std의 179자리(대입 100, `&&` 생성 79, 하한)가 걸렸다.
효과 추론 안은 본문이 `&T`를 거쳐 쓰는 함수를 표시하는 것인데, 함수 값 · trait · 재귀에서 구멍을 닫지 못해
버렸다(`project_borrow_model.md` "R6 다시 재기"). 결과는 "관리형 값의 교체 = 배타 접근"이라는 Rust의 규칙을 관리형
값에만 적용한 형태다.

### 4.4 borrow lifetime: 같은 블록 · 문장 단위 · 텍스트 판정

0.4.17의 non-lexical 종료 규칙(`project_borrow_model.md` "비어휘적 수명")은 다음과 같다. 블록의 문장이 선언한 지역
변수가 `borrow_only`이고 소멸자가 없으면(`isManaged()`가 거짓), 그 borrow는 "그 지역 변수의 이름이 나오는 같은 블록의
마지막 문장"이 끝날 때 풀린다.

```zig
// src/sema_stmt.zig:119 (발췌)
fn endBorrowsAfter(c: *cy.Chunk, ends: *BorrowEnds, stmts: []const *ast.Node, i: usize, var_start: usize) !void {
    // A local of the REPL's top level is read by later inputs.
    if (c.vm.config.persist_main and c.proc().func == null and c.semaBlocks.items.len == 1) return;
    var id = var_start;
    while (id < c.varStack.items.len) : (id += 1) {
        const local = c.varStack.items[id];
        if (local.type != .local or local.inner.local.hidden) continue;
        if (!local.decl_t.info.borrow_only or local.decl_t.isManaged()) continue;
        const last = lastNamingStmt(c, stmts, i, local.name()) orelse continue;
        try ends.append(c.alloc, .{ .local = @intCast(id), .last = last });
    }
    // A local that another live local points into (`hr := &h`) keeps its borrows while that local lives ...
    ...
            sema_borrow.unbindBorrowLocal(c, local);
            local.borrow_ended = true;
    ...
    // The runtime marks of the places behind a reference whose owner no local borrows now.
    try cy.sema_alias.endFreeHolds(c, stmts[i]);
```

`semaStmts`(`src/sema_stmt.zig:24`)가 문장마다 `endBorrowsAfter`를 부른다. 끝의 `endFreeHolds`는 0.5.11에 더해진 줄로,
정적 계수가 풀린 주인의 런타임 표시를 같은 시점에 지운다(4.9). 판정 함수는 넷이다.

- `stmtText`(`:222`): 문장의 텍스트 범위를 정한다. 문장 `k`의 범위는 `pos(k)`부터 다음 문장의 `pos`까지이고, 마지막
  문장은 끝 줄의 줄바꿈까지다. 문장의 소스가 다르면(템플릿에서 온 노드) null을 돌려주고, borrow를 끝내지 않는다.
- `countNames`(`:204`): 이름이 단어로 나오는 횟수를 센다. 앞이 `.` 하나면(`h.r`) 멤버라 세지 않고, `..` 뒤(`0..n`)는
  센다.
- `sema_borrow.codeText`(`src/sema_borrow.zig:573`, 0.5.11): 문장 텍스트의 사본에서 주석(`-- ...`)과 문자열 · 백틱
  리터럴의 글자 부분을 공백으로 지운다. 보간 `%{x}` 안은 남긴다.
- `lastNamingStmt`(`:169`): 지금 문장부터 블록 끝까지 이름이 나온 마지막 문장의 번호를 준다. 날 텍스트에 이름이 있으면
  `codeText`로 지운 사본에서 다시 센다. 그래서 주석 · 문자열에만 있는 이름은 사용으로 치지 않는다. 최상위의 함수 · 타입
  · `const` · `global` · `use` 선언 문장은 main 블록의 지역 변수를 읽을 수 없으므로 건너뛴다(`isStaticDecl`, `:190`,
  N-44).

0.5.10까지는 주석과 문자열 속 이름도 사용으로 셌다(옛 판 6.2, 등록부 S-5). 0.5.11이 이것을 고친 계기는 사용성이 아니라
런타임 표시였다. 전역 변수의 자리를 빌린 지역 변수(`gg := &G`)가 살아 있는 동안 표에 표시가 남게 되었다(N-51). 그러면서
마지막 사용을 판정하는 텍스트 일치가 컴파일 오류뿐 아니라 실행 시간 panic까지 좌우하게 됐고, 주석 한 줄이 맞는
프로그램을 panic시켰다(`332715c5`, `docs/releases/0.5.11.md`).

판정은 여전히 토큰이나 AST가 아니라 텍스트다. 구조체 리터럴의 필드 이름(`P{elem: 5}`)은 지금도 사용으로 센다(6.2). 반복
규칙(4.3.3)에서 이름을 셀 때만 `isLiteralFieldName`으로 그것을 뺀다.

안전망이 하나 있다. 끝낸 지역 변수에 `borrow_ended`를 달고, 그 뒤 이름 조회가 그 지역 변수에 닿으면 'Internal error: the
borrow of `x` was ended before this use.'로 컴파일을 멈춘다(`src/sema_local.zig:1426`). 텍스트 조사가 언급을 놓치면
받아들이지 않고 멈추는 장치다.

Rust NLL과의 차이를 메커니즘으로 적는다.

| | Rust NLL | Cyber 0.5.13 |
|---|---|---|
| 단위 | MIR CFG의 점(문장 안의 위치) | 같은 블록의 문장(블록 문장이면 그 블록 전체) |
| liveness | 역방향 dataflow, 경로마다 | 소스 텍스트에 이름이 나오는 마지막 문장 |
| 조건부 사용 | `if c { use(r) } else { mutate(a) }` 수락 | `if` 문 전체가 이름을 말하므로 거절(6.2 `03_nll_branch`) |
| 반복문 | 반복문의 back-edge를 따라 live | 이름이 나오는 마지막 문장이 반복문이면 그 반복문 끝까지 |
| 주석 · 문자열 | 영향 없음 | 0.5.11부터 세지 않음(6.2). 보간 `%{elem}`은 코드라 셈. 리터럴 필드 이름 `P{elem: 5}`는 여전히 사용으로 셈 |
| 소멸자 있는 지역 | scope 끝의 drop이 사용으로 계산되어(drop-live) borrow가 거기까지 연장된다 | non-lexical 종료에서 제외, 블록 끝까지 |
| 템플릿 · 매크로 노드 | 해당 없음 | 끝내지 않음 |
| 비용 | 컴파일 시간에 CFG 구축 + 고정점 | 지역 변수마다 남은 문장 텍스트 스캔 O(블록 길이 × 텍스트), 고정점 없음 |

이 방식의 건전성 논증은 "이름을 말하지 않는 문장은 그 지역 변수를 읽을 수 없다"는 관찰에 기댄다. 별명(alias)으로 읽는
길은 따로 막는다.

- 복사본(`r2 := r`)은 자기 계수를 갖는다.
- 컨테이너가 가리키는 지역 변수는 `isPointedInto`(`src/sema_borrow.zig:1026`)가 참이면 끝내지 않는다. 0.4.23에서 이
  판정의 구멍을 닫았다. 처음에 borrow가 없던 컨테이너가 나중에 자리를 받으면 판정이 그 컨테이너를 건너뛰었다(F-216).
- 클로저 캡처는 pinned closure가 소멸자를 가져 제외된다.

텍스트 판정은 이름 공간이 아니라 문자열을 보므로 언제나 borrow가 길어지는 쪽(보수적)이다. 맞는 프로그램을 거절할 수는
있어도, 이름으로 읽는 사용을 놓친 경우는 안전망이 잡는다. 이름을 거치지 않는 길을 빠뜨린 경우(F-216)는 안전망이 잡지
못한다(9절 Q3). `codeText`는 이 논증에 조건을 하나 더한다. 주석 · 문자열로 판정해 지운 부분에 실제 코드가 없어야 한다.
그 판정이 토크나이저와 어긋나면(따옴표 · 보간 중괄호의 짝을 잘못 세면) 사용을 놓칠 수 있고, 그때도 `borrow_ended`
안전망이 컴파일을 멈춘다.

#### 예제로 보기: 같은 갈래 코드를 두 checker에 넣기

6.2의 `03_nll_branch.cy`는 한 `if` 문의 두 분기가 각각 사용과 변경을 하는 프로그램이다. Rust로 옮기면 컴파일되고 `4`를
찍는다(rustc 1.97.0). NLL에서 `elem`은 `else` 분기의 시작점에서 이미 죽어 있다. 거기서 출발해 `elem`을 읽는 길이 없기
때문이다. Cyber에서 `elem`의 끝은 `lastNamingStmt`가 고른 문장, 곧 `if` ... `else` 전체의 끝이다. 그래서 `else` 안에서는
계수가 1이다.

받아들여지는 꼴은 셋이다. `if` 문이 `elem`의 마지막 문장이 되지 않게 하거나, `elem`을 그 안에 가두거나, borrow를 만들지
않는다.

```cy
-- x06_nll_forms.cy
a := Array[int]{1, 2, 3}
c := false

-- 꼴 1: 사용과 변경을 다른 문장으로 가른다. 조건은 값이라 두 번 물어도 된다
elem := &a[2]
if c: print(elem.*)
if not c: a.append(4)

-- 꼴 2: borrow를 갈래 안에서 만든다
if c:
    e := &a[2]
    print(e.*)
else:
    a.append(5)

-- 꼴 3: 복사할 수 있는 원소면 borrow 대신 값을 꺼낸다
v := a[2]
if c: print(v)
else: a.append(6)
print('%{a.len()} %{v}')
```

```
6 3
exit=0
```

반복문에서는 두 checker가 다시 같은 답을 낸다. `x06_nll_loop.cy`는 `r := &a[0]` 뒤 `for 0..2 |i|:` 안에서 `i == 0`이면
`r`을 읽고 `i == 1`이면 `a.append(3)`을 한다. 실제 실행은 안전하지만 둘 다 거절한다. Cyber의 오류는 'This needs
exclusive access to `a`, but another borrow of it is alive.'이고 rustc의 오류는 E0502다.

거절의 이유는 다르다. rustc는 back-edge를 따라 "다음 반복이 `r`을 읽을 수 있다"를 계산했고, Cyber는 반복문이 한
문장이라서 거절했다. 진단의 차이도 여기서 나온다. rustc는 borrow를 만든 곳과 살려 둔 사용을 둘 다 가리키는데, 그 두 점은
liveness 계산이 이미 갖고 있는 값이다. Cyber도 `BorrowEnds.last`에 마지막 문장의 번호를 갖고 있다. 하지만
`checkExclusiveBorrow`에는 계수만 전해져 문구가 '다른 borrow가 있다'에서 멈춘다.

### 4.5 함수 경계: `scope` 하나

lifetime 매개변수가 없으므로, 함수가 borrow를 돌려주려면 반환 타입과 매개변수 하나에 `scope`를 붙인다. "반환된 borrow는
그 인자와 같은 주인을 갖는다"고 적는 것이다. `scope`가 없으면 'Returning a borrow requires a `scope`
modifier.'(`src/sema_resolve.zig:1512`)로 거절된다. 돌려주는 borrow가 지역 변수를 가리키면 'The returned borrow must
point to what the `scope` parameter `xs` borrows.'로 거절된다(6.4).

호출 자리에서는 `matchFuncSig`가 `scope` 인자의 주인을 결과의 `parent_local`로 이어 준다. 0.5.8에서 제너릭
경로(`matchGenericFuncRt`, `src/sema_func.zig:218`)도 같은 일을 하게 고쳤다. 그 전에는 `keep(mk().span())`이 컴파일되고
segfault했다(`project_span_arg.md` 리뷰 4).

`scope` 함수의 본문 검사는 0.5.11에서 한 겹 깊어졌다. `scope` 매개변수 `h &H`에서 출발해도 다른 참조를 지나면 그 자리는
`h`가 아니라 `^` 뒤 객체의 것이다. `next ?^H`를 지나는 `&h.next.?.xs[0]`이 그렇다. 호출자는 인자 자리만 표시하므로(4.9),
그런 borrow를 돌려주면 표시 밖의 메모리를 가리킨다. `sema_alias.valueDeep`과 `Local.borrow_deep` 비트가 이것을 추적해
반환을 거절한다(N-11 · N-12 · N-42).

처음에는 IR 꼴을 하나씩 대조했지만(`deepRef`) 꼴이 끝없이 나왔다. 그래서 borrow checker의 전파에 비트를 얹는 쪽으로
바꿨다(`project_alias_exclusivity.md` "깊은 빌림을 빌림 검사기가 전파"). 그 대가로 `Local`이 한 워드 늘었다.

Rust로 옮기면 `fn first<'a>(xs: &'a [i32]) -> &'a i32`처럼 `'a`가 하나뿐인 경우만 적을 수 있는 셈이다. 두 인자에서 꺼낸
borrow 중 하나를 돌려주는 `longest<'a>(x: &'a str, y: &'a str)`나, 구조체에 borrow를 넣는
`fn set<'a>(o: &mut Outer<'a>, p: &'a i32)`는 다르게 다룬다.

뒤의 것은 "매개변수 저장 규칙"(0.4.23)이 푼다. 매개변수 뒤의 값(`&&H` 등)에는 그 함수의 `scope` 매개변수가 borrow한 것만
넣을 수 있다. 부르는 쪽은 `scope` 인자를 다른 borrow 컨테이너 인자에 "넣은 것처럼" 검사한다(`ArgBorrows.lendScopeArg`,
`src/sema_func.zig:883`). 함수가 실제로 넣지 않아도 넣은 것으로 본다. 본문 요약을 호출 자리에 전달하는 안은 버렸다. 검사
순서(뒤에 오는 함수, 재귀) 때문에 요약을 아직 모를 수 있고, 함수 값에서는 요약을 알 수 없기 때문이다.

#### 예제로 보기: 두 인자 중 하나를 돌려주기

`longest`를 적어 보면 `scope` 하나라는 제약이 두 단계로 막는다. 두 매개변수에 모두 붙이면 선언이
거절된다(`x06_longest_err.cy`: 'Only one parameter can have the `scope` modifier.', `src/sema_resolve.zig:1492`).
`x`에만 붙이면 `return y`가 거절된다(`x06_longest_one_err.cy`: 'The returned borrow must point to what the `scope`
parameter `x` borrows.'). 같은 일을 하는 꼴은 둘이다.

```cy
-- x06_longest_ok.cy
-- 꼴 1: 어느 쪽인지를 값으로 돌려주고, borrow는 부르는 쪽이 만든다
fn first_longer(x &Array[int], y &Array[int]) -> bool:
    return x.len() > y.len()

a := Array[int]{1, 2}
b := Array[int]{3}
r := if (first_longer(&a, &b)) &a[0] else &b[0]
print(r.*)
a << 9
b << 9

-- 꼴 2: 주인을 하나로 모은다
type Both:
    x Array[int]
    y Array[int]

fn (scope &Both) longest() -> scope &Array[int]:
    if self.x.len() > self.y.len(): return &self.x
    return &self.y

both := Both{x: a, y: b}
print(both.longest().len())
```

```
1
3
exit=0
```

꼴 1이 되는 이유는 `if` 식의 결과 borrow가 주인을 둘 다 갖기 때문이다(`joinBranchOwner`, `src/sema_borrow.zig:346`).
`r`이 살아 있는 동안 `b << 9`를 하면 실제로 `&a[0]`이 골라졌어도 거절된다(`x06_join_owner_err.cy`: 'This needs exclusive
access to `b`, but another borrow of it is alive.'). Rust에서 `longest(&a, &b)`의 결과를 든 채 `b.push(9)`를 하면 나는
E0502와 같은 판정이다(rustc 1.97.0으로 확인).

즉 "주인이 둘인 borrow"는 함수 안에서는 표현되고, 함수 경계를 넘을 때만 표현되지 않는다. 막힌 것은 checker의 상태가
아니라 시그니처의 어휘다. 꼴 2는 두 주인을 struct 하나로 묶어 그 어휘에 맞춘 것이다. 대신 결과가 사는 동안 `both` 전체가
묶인다.

#### 예제로 보기: `scope` 매개변수는 저장된 것으로 본다

매개변수 저장 규칙이 과잉 근사라는 점은 `scope`를 필요 없이 붙였을 때 드러난다. `fn peek(s &&Slot, scope q &int)`는
borrow 필드 `p &int` 하나를 가진 `Slot`을 받고 `q`를 읽기만 한다. 이 함수에 `s`보다 안쪽 블록의 지역 변수 `y`를 넘기면
'`s` cannot outlive `y`.'로 거절된다(`x06_store_param.cy`). 부르는 쪽은 본문을 보지 않고 시그니처만으로 `s`가 `y`의
borrow를 얻었다고 본다. 그리고 `y`가 `s`보다 먼저 죽으므로 규칙 5를 적용한다. `peek`에서 `scope`를 빼면 `2`, `1`을 찍고
끝난다.

반대로 저장하는 `put`에서 `scope`를 빼면 이번에는 본문이 거절된다(`x06_store_noscope_err.cy`: 'The value behind `s`
cannot outlive `q`.', `src/sema_borrow.zig:1644`). 그래서 `scope`는 호출자와 본문 사이의 계약이고 양쪽에서 검사된다.
없으면 본문이 저장할 수 없고, 있으면 호출자가 저장됐다고 가정한다. 거짓으로 붙이는 것은 안전하고, 거짓으로 빼는 것은
컴파일되지 않는다.

#### lambda와 함수 타입은 borrow를 반환할 수 없다(0.5.6)

0.5.5까지는 `fn(n int) -> &int: return &n`이나 `fn(s []int) -> &int: return &s[0]`이 검사 없이 컴파일되었다. 돌려준
borrow는 람다 프레임이나 해제된 slice를 가리켰다(F-239 ~ F-246 묶음). 함수 값 호출은 결과를 인자에 묶지 않고, 람다에는
본문을 검사할 `scope` 매개변수가 없다. 0.5.6은 이 경로를 아예 닫았다(`resolveUserLambda`, `src/module.zig:369`; 함수
타입 `src/sema_type.zig:1549`).

- 'A lambda cannot return a borrow (`&int`). Declare a named function with a `scope` parameter and a `scope` return
  type.'
- 'A function type cannot return a borrow. Only a named function with a `scope` parameter and a `scope` return type
  can.'

`scope`를 `FuncSig`의 키에 넣어 함수 타입이 그것을 잃지 않게 하는 길도 있었다. 실제로 `&&h` 인자 처리는 그 키를 쓴다.
하지만 함수 타입에 `scope`를 허용하면 고차 함수의 시그니처가 lifetime 다형성을 요구한다. Rust의
`for<'a> Fn(&'a T) -> &'a U`(higher-ranked trait bound)에 해당하는 것을 들이지 않기로 한 셈이다.

#### generator

generator의 프레임은 `yield`에서 힙에 저장되었다가, 소비자가 `next()`를 부르는 다른 스택 위치로 복원된다. 그래서
`generator fn`은 borrow 매개변수를 받지 못한다(0.4.4, F-14, `project_generator_borrow_params.md`). 지역 변수의 borrow도
`yield`를 건너 살 수 없다(`checkNoBorrowAcrossYield`, `src/sema_stmt.zig:59`). non-lexical 종료가 이 검사와 맞물려,
`yield p.*`가 `p`의 마지막 문장이면 된다. 자세한 것은 [07](07-coroutines-concurrency.md)에 있다.

### 4.6 클로저: 값 복사 캡처(0.5.0)

0.4.x의 람다는 `^T`나 `&T`로 선언한 지역 변수만 잡았다. `^T`는 공유 캡처이고 힙 closure `Func[F]`가 된다. `&T`는 borrow
캡처이고, 밖으로 나가지 못하는 pinned closure `OpaqueFunc[F]`가 된다. 0.5.0은 나머지 지역 변수를 "만들 때의 값 복사"로
잡게 했다(`project_closure_copy_capture.md`).

- 복사는 람다 식이 평가되는 순간 한 번이다. 반복 안의 람다는 반복마다 자기 값을 갖는다. Python의 late binding이나 Go
  1.22 전 `for` 변수의 문제가 없다(6.6).
- 람다 안에서 복사한 지역 변수에 대입하면 오류다('Cannot assign to `count` in the lambda. The lambda keeps a copy of it
  from when it was created. Declare it with `^T` to share it with the lambda.', `checkConstPart`,
  `src/sema_assign.zig:920`). 바깥이 바뀐다고 오해할 대입을 막는 것이 목적이다. C++ `[=]`의 `mutable` 없는 경우, Java의
  effectively final과 같은 자리다.
- `NoCopy` 지역 변수는 복사할 수 없어 오류다('... `m` of the type `Map[str, int]` cannot be copied (`NoCopy`). Declare
  it with `^T`, or borrow it before the lambda (`b := &m`) ...'). borrow를 자동으로 만드는 안(Rust 기본 캡처)은 버렸다.
  같은 이름이 지역 변수의 타입에 따라 복사도 되고 borrow도 되면, 람다 타입(`Func` vs `OpaqueFunc`)과 lifetime이 보이지
  않게 달라지기 때문이다.
- 구현은 다음과 같다(코드 판독). `captureParentLocal`(`src/sema_local.zig:1128`)이 캡처 종류를 고르고,
  `popLambdaProc`(`:1569`)이 복사마다 `^copy(x)` IR을 람다 식에 단다. 복사 하나에 `^T` 하나를 할당하므로 클로저 하나의
  할당은 1 + (복사 캡처 수)다. pinned closure는 캡처를 소유하지 않으므로 `numCaptured: u64`를 `u32` 둘(`numCaptured`,
  `owned` 비트마스크)로 나눴다. 그래서 borrow와 복사를 함께 잡는 람다의 복사는 앞 32개까지다.
- 참조 캡처(`^T`나 borrow인 지역 변수)도 "참조의 사본"을 갖는다는 점에서 같은 규칙이다. 람다 안에서 그 지역 변수에
  대입하면(`n = ^5`) 'Cannot assign to `n` in the lambda. The lambda keeps its own copy of the reference `n`, so the
  assignment would not change the local outside. Change the value that both share instead: `n.* = v`.'로
  거절된다(0.5.12, N-85). 전에는 코드 생성 단계의 내부 오류 'error.Unsupported'였다.
- `Func` 값을 캡처한 람다는 0.5.13부터 `^T` 캡처처럼 참조를 잡아 `Func`가 된다. 전에는 pinned closure(`OpaqueFunc`)가
  되어 `fn compose(f, g F) -> F: return |x| g(f(x))`의 람다를 돌려줄 수 없었다(N-110). `OpaqueFunc` 캡처는 그대로
  pinned다.
- `spawn`의 진입 함수는 여전히 클로저를 받지 않는다. 클로저를 인자로 보내는 것은 미릴리스 변경으로 된다. 캡처의
  복사본이 가고, borrow를 담을 수 있는 `OpaqueFunc`는 보내지 않는다(`docs/decisions/project_closure_send.md`).

비교하면 Cyber의 캡처는 Rust의 `move` 클로저, Swift의 캡처 목록 `[x]`, C++의 `[=]`와 같은 계열이다. 공유가 필요하면
`^T`로 지역 변수 자체를 힙에 두는데, 이것이 Swift, Nim, Go의 참조 캡처에 해당한다. 두 방식은 선언 타입으로 갈린다.

#### 예제로 보기: 캡처 종류 넷과 클로저의 타입

지역 변수를 무엇으로 선언했는가가 캡처의 뜻과 클로저의 타입을 함께 정한다.

```cy
-- x06_capture_modes.cy
type Fn = Func[fn() -> int]

-- 복사: 클로저마다 자기 `n`
fn by_copy() -> Fn:
    n := 1
    f := fn() => n
    n = 100
    return f

-- 공유: 바깥과 클로저가 같은 객체를 본다
fn by_ref() -> Fn:
    n := ^1
    f := fn() => n.*
    n.* = 100
    return f

-- 복사본의 `&&` 메서드: 클로저 안에서만 늘어난다
fn by_copy_state() -> Fn:
    xs := []int{}
    return fn() -> int:
        xs.append(0)
        return xs.len()

print(by_copy()())
print(by_ref()())
g := by_copy_state()
h := by_copy_state()
print('%{g()} %{g()} %{h()}')

-- borrow: NoCopy 값을 옮기지 않고 본다. 클로저가 사는 동안 `m`이 빌려진 상태다
m := Map[str, int]{a: 7}
b := &m
look := fn() => b['a']
print(look())
print(type.name(type.of(look)))
```

```
1
100
1 2 1
7
OpaqueFunc[fn() -> int]
exit=0
```

`by_copy`와 `by_ref`의 본문은 선언(`1` 대 `^1`)과 `.*`만 다르다. 바뀐 값을 보는지(`1` 대 `100`)는 람다가 아니라 지역
변수의 타입에서 결정된다. `g`와 `h`는 각자의 `xs` 사본을 갖고 호출 사이에 상태를 이어 가므로 `1 2 1`이다. 마지막
`look`은 `Func`가 아니라 `OpaqueFunc`다. borrow를 품은 클로저는 `borrow_only` 값이라 4.3의 규칙이 그대로 적용된다.
여기서 결과가 둘 나온다.

첫째, 함수 밖으로 나갈 수 없다. `Map` 지역 변수의 borrow `b`를 잡은 람다를 `Func[fn() -> int]`로 돌려주면 'Expected type
`Func[fn() -> int]`, found `OpaqueFunc[fn() -> int]`. The lambda captures the borrow `b`, so it is a pinned closure,
...'로 거절된다(`x06_capture_escape_err.cy`). 지역 변수를 `m := ^Map[str, int]{a: 7}`로 선언하고 `fn() => m['a']`를
돌려주면 된다(`x06_capture_escape_ok.cy`, `7`). ownership을 지역 변수에서 힙 객체로 옮긴 것이다.

둘째, pinned closure는 소멸자가 있어 non-lexical 종료를 받지 못한다. 마지막 호출이 끝났어도 borrow는 블록 끝까지 산다.
`b := &m`, `look := fn() => b['a']`, `print(look())` 뒤에 `m['b'] = 8`을 하면, `look`을 더 부르지 않아도 'This needs
exclusive access to `m`, but another borrow of it is alive.'로 거절된다(`x06_capture_hold_err.cy`). `endBorrowsAfter`가
`isManaged()`인 지역 변수를 건너뛰기 때문이다(4.4의 표에서 "소멸자 있는 지역"). 지역 변수의 lifetime을 줄이는 수단은
블록뿐이라, 앞의 세 문장을 `begin:` 블록에 넣으면 된다(`x06_capture_hold_ok.cy`).

Rust에서 같은 모양의 클로저(`let look = || b["a"]`)는 drop할 것이 없어 마지막 호출에서 borrow가 끝나고, 블록 없이
컴파일된다(실행 확인). 차이는 규칙이 아니라 표현에서 온다. Cyber의 클로저는 캡처를 타입에 드러내지 않고 `OpaqueFunc[F]`
하나로 지운다. 그래서 소멸이 필요한 캡처가 들었는지 타입으로 알 수 없다.

### 4.7 컨테이너 자리: `m[k]`, `get_or_put`, 평가 순서

0.5.8 전까지 `m[k].append(x)`는 컴파일되고 실행되지만 아무 일도 하지 않았다(F-259). `m[k]`가 `@index`로 값을 복사해
돌려주고, 메서드는 그 임시 값을 바꾼 뒤 버렸다. Go는 `m[k].f = 1`을 컴파일 오류로 막고, Rust는 맵이 `IndexMut`을
구현하지 않아서 막힌다. 같은 자리에서 Cyber는 조용히 틀렸다. `project_map_place.md`의 결정은 Swift의
`d[k, default: []].append(x)` 쪽이다.

- `m[k]`가 바꾸는 자리(메서드 수신자, 필드 대입, 복합 대입)에 오면 place expression이 된다. `Map`에
  `@index_addr(key) -> scope &V`를 두어 `sema_access`가 이미 쓰던 `@index_addr` 우선 경로를 탄다. 읽기(`v := m[k]`)는
  전처럼 복사다.
- `get_or_put(key, val) -> scope &&V`(`src/builtins/core.cy:3559`)를 더했다. Python의 `setdefault`, Rust의
  `entry().or_insert()`, Zig의 `getOrPutValue`에 해당한다.
- 맵을 바꾸는 메서드는 수신자를 `&&`로 받는다. 전에는 `&`라 `r := &m['a']; m.remove('a')`가 컴파일되었다(6.7에서 지금은
  오류).
- 평가 순서도 정했다(F-260). 키는 소스 순서대로 인자보다 먼저 계산하고, 자리(버퍼 안 주소)는 인자를 계산한 뒤에 찾는다.
  전에는 인자가 같은 맵에 넣어 버퍼가 옮겨지면 먼저 찾은 자리가 해제된 메모리였다(`m['a'] += ins(&&m)`). 지금 순서는
  Python의 `d[k] += f()`와 같은 결과를 낸다. Python은 값을 읽고, `f`를 부르고, 자리를 다시 찾아 쓴다.
- 전역 리스트나 맵의 버퍼 안을 borrow한 것은 지역 변수에 둘 수 없다(F-261). 어느 호출이든 이름으로 전역 변수에 닿아
  버퍼를 옮길 수 있고, 지역 계수는 전역 변수를 따라가지 않기 때문이다. 0.5.11이 이 규칙을 `scope` 메서드의 결과, 분기
  값, 구조체 리터럴, 캡처를 거친 꼴로 넓혔다(N-43 · N-47 · N-48).
- 대입의 평가 순서는 인덱스와 키 → 우변 → 받는 자리다(0.5.13, N-79 · N-64 · N-73, `StorePlace`,
  `src/sema_assign.zig:452`). 0.5.12까지는 우변이 받는 쪽 객체나 리스트를 바꾸면 먼저 찾아 둔 자리, 곧 해제된 메모리에
  썼다. `R.v = f()`에서 `f`가 `^T` 전역 변수 `R`을 바꾸는 경우와 `xs[0].v = grow(&&xs)`가 그렇다. F-260이 맵 자리에 한
  일을 필드, 원소, `.?` 아래 자리 전체로 넓힌 것이다. 복합 대입은 왼쪽의 인덱스 호출을 한 번만
  계산한다(`stabilizeOpAssignLeft`, `:696`).
- 전역 변수의 `&&` 메서드 수신자(`G.xs.append(v)`)는 borrow하지 않고 꺼내 두기(take-and-restore)로 처리한다. 값을 숨은
  지역 변수로 옮기고 자리에는 빈 값을 두었다가 호출 뒤 돌려놓는다(`takeGlobal`, `src/sema_move.zig:1086`,
  `restoreGlobal` `:1260`). 0.5.13에서 값은 인자를 계산한 뒤에 옮기지만(`finishGlobalTake`, `:1167`) 자리는 인자 전에
  정해진다. 그래서 인자가 `^T` 전역 변수 자체를 바꾸면 값이 옛 객체로 간다(6.12, N-133, 0.5.13 뒤 고침).
- `for xs |&&x|`는 원소를 고치며 도는 캡처다(0.5.13, N-123). 파서가 색인 반복으로 풀고 본문 처음에 `x := &&xs[i]`를
  둔다. 리스트나 벡터의 복사 캡처(`for xs |d|`)에서 필드에 대입하면 복사본만 바뀌므로 컴파일 오류다(`Local.elem_copy`,
  6.7). 전에는 아무 오류 없이 지나갔다.

### 4.8 버퍼 재사용: `xs = xs.appended(v)`

0.4.15는 Go의 slice 별칭 함정을 API 분리로 없앴다. 이 함정은 용량이 남으면 `append`가 원본 버퍼를 공유하는 의미를
말한다(Go 블로그 "Go Slices: usage and internals"). Cyber에서 크기를 바꾸는 것은 제자리 `&&` 메서드(`append`)이고, 새
목록을 만드는 것은 항상 복사하는 `-ed` 메서드(`appended`)다(`project_slice_append_aliasing.md` 결정 3). 제자리 메서드는
버퍼가 유일하지 않으면 먼저 복사한다. Swift의 `isKnownUniquelyReferenced` 기반 COW와 같은 검사다.

그러면 `xs = xs.appended(v)` 반복은 매번 O(n) 복사라 O(n²)다. 0.4.17은 Perceus의 reuse analysis가 RC로 하는 일을
정적으로 한다. `reuseSliceBuffer`(`src/sema_call.zig:367`)는 다음 조건이 모두 맞으면 호출을
`_reuse := move xs; _reuse.append(v); _reuse.own_buffer(); move _reuse`로 바꾼다.

- 수신자가 지역 변수 이름 하나다.
- 그 변수에 다시 대입하는 꼴(`xs = xs.appended(v)`)이면 문장 텍스트에 그 이름이 두 번만 나온다. 지역 변수는 바깥 블록의
  것이어도 되고, 뒤 문장이 그 이름을 말해도 된다.
- 그 밖의 꼴(`ys := xs.removed(0)`)이면 이 블록의 지역 변수이고, 문장 텍스트에 그 이름이 한 번만 나오며, 블록의 뒤
  문장이 그 이름을 말하지 않는다.

"마지막 사용"은 4.4와 같은 텍스트 조사다. 대입 꼴은 인자가 문장을 떠날 수 있으면 복사로 물러난다(`canLeaveAssign`,
`:522`). `break`와 `continue`가 그렇고, 지역 변수가 `try`나 `scope` 본문 밖에 선언됐을 때 그 본문 안의 `!`가 그렇다.

멤버 꼴(`s.xs = s.xs.appended(v)`)은 `reuseMemberSliceBuffer`(`:441`)가 맡는다. 다중
대입(`xs, n = xs.appended(v), n + 1`)은 0.5.6에서 들어갔다. 전에는 다중 대입이 매번 복사해서 Release 3만 번에 340.7 ms가
걸렸다고 `project_last_use.md`가 적는다. 재사용하면 2.0 ms다.

6.8에서 3만 번을 측정했다(실행 확인, macOS). 재사용 경로는 1 ms이고, 옛 값을 다른 이름이 들고 있어 매번 복사하는 경로는
약 310 ms다.

#### 예제로 보기: 재사용이 켜지고 꺼지는 조건

결과 값은 언제나 같으므로 재사용 여부는 버퍼 주소로만 보인다. 네 함수는 `xs.removed(0)`의 앞뒤만 다르다.

```cy
-- x06_reuse.cy
type P:
    xs int

fn addr(xs []int) -> int:
    return as[int] xs.ptr

fn last_use() -> bool:
    xs := []int{1, 2, 3}
    p := addr(xs)
    ys := xs.removed(0)
    return p == addr(ys)

fn used_later() -> bool:
    xs := []int{1, 2, 3}
    p := addr(xs)
    ys := xs.removed(0)
    _ = xs.len()
    return p == addr(ys)

fn named_later() -> bool:
    xs := []int{1, 2, 3}
    p := addr(xs)
    ys := xs.removed(0)
    q := P{xs: 1}
    return p == addr(ys)

fn shared() -> bool:
    keep := []int{1, 2, 3}
    xs := keep
    p := addr(xs)
    ys := xs.removed(0)
    return p == addr(ys) or keep.len() != 3   -- keep이 바뀌었다면 true

print(last_use())
print(used_later())
print(named_later())
print(shared())
```

```
true
false
false
false
exit=0
```

| 함수 | 정적 판정(`reuseSliceBuffer`) | 런타임 유일성 | 결과 |
|---|---|---|---|
| `last_use` | 뒤 문장이 `xs`를 부르지 않음: `_reuse := move xs` | 유일 | 제자리 |
| `used_later` | 뒤 문장이 `xs`를 읽음: null을 돌려주고 평범한 `removed` | 보지 않음 | 복사 |
| `named_later` | 필드 이름 `P{xs: 1}`을 지역 변수 `xs`로 셈 | 보지 않음 | 복사(놓친 기회) |
| `shared` | 마지막 사용으로 판정해 move | `keep`과 나눠 가짐 | 제자리 메서드가 먼저 복사 |

`shared`가 안전의 근거를 보여 준다. 정적 판정은 "이름 `xs`가 끝났다"만 말하고 "버퍼의 주인이 하나다"는 말하지 않는다.
뒤의 것은 런타임 검사가 맡으므로, 정적 판정이 별칭을 몰라도 `keep`은 온전하다. 반대로 `named_later`는 값이 틀리지
않으면서 할당과 복사가 하나 더 생기는 경우다. `appended`라면 분할 상환 O(1)이 O(n)이 되는 성능 절벽인데 진단은 없다.

### 4.9 지역 계수가 닿지 않는 별칭: 런타임 exclusivity(0.5.8, 0.5.11 ~ 0.5.13에 확장)

borrow checker는 지역 변수만 센다. 하지만 전역 변수는 어느 함수든 이름으로 닿고, `^T` 뒤의 값은 같은 객체를 가리키는
다른 `^`로 닿는다. 0.5.8 전에는 `for h.xs |x|: bump()`가 해제된 원소를 읽었다. `bump`가 전역 별칭 `g`로 `g.xs = {}`를 한
경우다. 이것을 정적 오류로 막는 안은 버렸다. 메서드 수신자(`node.find(k)`)와 `for`까지 막아야 해서 `^` 객체의 메서드를
거의 못 부르게 되기 때문이다(`project_alias_exclusivity.md`).

0.5.8의 첫 구현은 "호출 인자와 `for` 동안"만 표에 적었다. 지역 변수에 담은 borrow는 선언 문장 동안만 적혔고, 옛 판은 그
틈을 use-after-free로 재현했다(6.9, 등록부 O-3 = N-1). 그것을 고친 0.5.11의 작업은 리뷰마다 이웃한 꼴을 드러냈다. 그래서
2026-12-09 ~ 12-22 사이 `sema_alias.zig`가 288줄에서 3,000줄이 됐다. 이 절은 0.5.13의 구조를 적는다.

#### 4.9.1 표와 세 builtin

- 표는 스레드마다 있는 `BorrowMark{id, addr, size, ex, local, what}` 목록이다(`Thread.borrow_marks`,
  `src/thread.zig:429` · `:495`). `ex`는 배타 표시다. `local`은 지역 변수가 든 borrow이고, 이때 문구가 달라진다.
  `what`은 자리의 소스 텍스트다.
- builtin은 셋이다(`src/builtins/core.cy:7386` ~ `:7388`, 본체 `src/builtins/core.zig`).
  - `@borrow_push`(`borrow_push`, `:1450`)는 적기 전에 겹침을 본다. 배타 표시는 어떤 표시와 겹쳐도 panic이고, 공유
    표시는 배타 표시와 겹치면 panic이다.
  - `@borrow_check`(`borrow_check`, `:1500`)는 쓰기 자리가 어떤 표시와든 겹치면 panic이다.
  - `@borrow_pop`(`:1484`)은 id로 지운다.
  - 0.5.16 뒤에는 `@borrow_mark`와 `@borrow_pop` 호출이 host 호출이 아니라 VM 명령 `borrow_mark` · `borrow_end`로 나온다
    (`project_vm_fast_calls.md`). 아래 덤프는 그 전의 것이다.
- 숨은 지역 변수 `BorrowMark_`(`core.cy:7391`)가 표의 줄을 갖고 그 `@deinit`이 pop한다. 그래서 `return` · `break` · 오류
  · 취소에서도 지워진다.
- 단위는 주소 범위다. `h.xs`를 도는 동안 `h.ys` 교체는 된다. Swift의 stored property 단위와 같다(6.9
  `10_exclusivity_field_ok`).

#### 4.9.2 적는 자리

| 무엇을 | 언제까지 | 자리 | 들어온 때 |
|---|---|---|---|
| 전역 안 · `^` · 포인터 뒤 자리를 borrow해 넘긴 호출 인자 | 호출이 끝날 때(borrow를 돌려주는 호출은 문장 끝) | `markCallArgs` `src/sema_alias.zig:278`, `endCallMarks` `:1052` | 0.5.8 |
| `for`가 도는 그런 자리 | 반복문 끝 | `markLoop` `:1131` | 0.5.8 |
| 그런 자리를 가리키는 borrow를 담은 지역(`r := &h.xs[0]`, `scope` 호출 결과, 구조체 리터럴 · 갈래 값 안) | 정적 계수가 그 주인을 놓을 때(마지막 사용 문장 뒤), 아니면 블록 끝 | `keepLocalBorrow` `:1692` → `endStmtHolds` `:1801`, 끝은 `endFreeHolds` `:2205` | 0.5.11(N-1, N-11 ~ N-20, N-43) |
| 메모리를 관리하는 전역 자리 자체를 빌린 지역(`gg := &G`, `xs := &G.xs`) | 같음 | 같은 경로(`Chunk.alias_global_created`) | 0.5.11(N-51) |
| 관리형 원소 슬라이스의 원소 borrow를 담은 지역(`t := &xs[0][0]`) | 같음 | `holdSliceBuffers` `:2683` | 0.5.13(N-61, N-56) |
| 그런 슬라이스를 `|&x|` · `|&&x|`로 도는 반복문 | 반복문 끝 | `markLoopSlice` `:2600`, `markExLoopSlice` `:2622`, `markOuterSlices` `:2610` | 0.5.13 |

적는 단위는 그 자리의 가장 바깥 그릇이다(`anchorOf`, `:30`). `h.m[k]`면 `h.m`이다. 원소는 그릇이 커지면 옮겨지기
때문이다. 마지막 포인터가 지역 변수가 아니면 숨은 `_ref` 지역 변수에 한 번 계산해 둔다(`holdPointer`, `:98`). `^T`는
복사해 붙잡으므로 그 `^`를 바꿔도 객체가 산다.

지역 변수에 담은 borrow의 표시는 문장이 끝난 뒤에 만든다. 문장이 borrow를 지역 변수에 담으면 `Chunk.alias_pending`에
대상 지역 변수, 정적 주인, 초기값 IR을 적어 둔다. `semaStmt`가 끝날 때 `endStmtHolds`가 초기값 IR에서 빌린 자리를
모은다. 그리고 그 경로를 다시 읽는 코드를 복제해 `_ref` · `_mark` 지역 변수를 선언한다.

그래서 경로는 "다시 읽어도 같은 자리"여야 한다. 필드, `.*`, `.?`, 살아 있는 지역 변수만 지나는 경로가 그렇다. 0.5.13의
slice 표시는 상수나 지역 변수인 인덱스와 문자열 리터럴 키까지 받는다(`slicePath`, `:2459`). 다시 읽을 수 없는 경로는
꼴에 따라 컴파일 오류이거나(`&hs[0].xs[0]`), 표시 없이 지나간다(8.1).

표시의 끝은 정적 검사의 주인 지역 변수를 열쇠로 한다(`AliasHold`, `:1341`). 4.4의 non-lexical 종료가 계수를 풀면 같은
문장 끝에서 `endFreeHolds`가 표시를 소멸시킨다. 그래서 복사(`r2 := r`), 컨테이너(`W{p: r}`), 대여는 정적 계수가 덮는 만큼
덮인다. 옛 판 8.1이 고치는 방향 (a)로 적은 것("표의 줄을 borrow 지역의 non-lexical 종료와 같은 시점에 지운다")이 이
구현이다. 방향 (b)인 정적 거절은 너무 많은 코드를 막아서 버렸다(사용자 결정 2026-12-09).

표시가 그 borrow보다 먼저 끝나는 꼴은 컴파일 오류로 막는다. slice 버퍼의 표시는 예외다. 안쪽 블록에서 바깥 지역 변수에
담은 원소 borrow는 막지 않고, 표시만 블록과 함께 끝난다(8.1의 1).

- 바깥 블록의 지역 변수가 안쪽 블록에서 그런 borrow를 받는 것(`if c: r = &a.*[1]`, `checkHoldOutlives`, `:2320`)
- `^T` 뒤 리스트를 도는 `for p.* |&x|`의 캡처를 반복문 앞의 지역 변수에 담는 것(`noteLoopCapture`, `:1140`, 0.5.13,
  N-57)
- 같은 문장의 뒤쪽 호출이나 대입이 표시 전에 자리를 바꾸는 것(`r, k := &h.xs[0], grow(h2)`)

slice 버퍼의 표시(0.5.13)는 다른 종류의 별칭을 다룬다. `[]T`의 사본, 범위, 인자는 원소 버퍼를 나눠
갖는데(`project_slice_append_aliasing.md` 결정 4) 정적 계수는 이름 단위다. 그래서
`t := &xs[0][0]; v := xs[0..1]; v[0] = {...}; print(t.*)`가 `^`도 전역 변수도 없이 해제된 메모리를 읽었다(N-61). 같은
함수의 slice 지역 변수를 사본 관계로 묶는 정적 안(`500a6faf`)은 되돌렸다. 리뷰가 구멍 여섯을 재현했기 때문이다(`move`,
`if` 식, 메서드 안 `w := self.xs` 등). 그 대신 실행 시간 주소 표시로 갔다.

이 표시의 단위는 slice가 보는 원소 전체(`xs.ptr`부터 `xs._len * size(T)`)다. 원소가 관리형인 slice만 다룬다. 관리형이
아닌 원소는 제자리 쓰기라 해제가 없다(4.3.4). 빌린 자리에서 뿌리까지 지나는 관리형 slice마다 표시를 둔다.
`t := &zs[0][0][0]`은 `zs`와 `zs[0]`에 둔다.

#### 4.9.3 검사하는 자리

- 전역 변수 안이나 `^` · 포인터 뒤에 있는 자리의 관리형 값을 바꾸거나 move하는 곳에서 검사한다(`checkWrite`, `:2351`).
  필드 대입, 전역 변수 대입, `@index_addr` 대입, `p.* = v`, 전역 변수 꺼내 두기가 여기에 든다. 표가 비면 바로 지나간다.
- 관리형 원소 slice의 원소 쓰기도 검사한다(0.5.13). `@set_index` 경로는 수신자 slice로 검사하고(`checkSliceWrite`,
  `:2555`), `@index_addr` · 필드 · `p.*` 쓰기는 `checkWrite` 안에서 검사한다(`checkSliceElemWrite`, `:2574`). 원소를
  `&&` 인자나 수신자로 스크립트 함수에 넘기는 호출(`ys[0].reset()`)은 표시 대신 검사 하나다. 표시(push/pop)를 두는 안은
  원소 수신자 호출을 3배 느리게 해서 버렸다.
- 스크립트 코드를 부르지 않는 builtin 호출(`h.xs.len()`)은 적지 않는다. 그런 builtin의 `&&` 수신자(`h.xs.append(v)`)는
  호출 시점의 쓰기 검사 하나로 처리한다. "스크립트를 부르지 않는다"는 `callMayRunScript`(`:1112`)가 판정한다. 다음
  조건을 모두 갖춘 builtin이 그렇다.
  - 템플릿 함수의 인스턴스가 아니다.
  - 함수 값이나 trait 인자가 없다.
  - `#[runs_script]` 속성이 없다(`sema_call.funcRunsScript`).
  - 프로그램의 코드를 부를 수 있는 타입 인자를 받은 템플릿 타입의 메서드가 아니다(`sema_call.instanceRunsScript`).
- 0.5.11은 타입 인자의 훅을 부를 수 있는 템플릿 타입 메서드를 "스크립트를 부르지 않는" 쪽에서 뺐다(N-5,
  `typeRunsScript`, `src/sema_call.zig:661`). `List[T].sort`가 그 예다. 훅은 연산자, `@deinit` · `@copy` 같은 `@` 함수,
  `text`, `hash`다. 옛 판 8.1의 2가 열어 둔 가정이 이것으로 닫혔다(6.11에서 `@deinit` · `<` · `hash` 셋을 실행 확인).
  borrow를 돌려주는 메서드(`@index_addr`, `span`)만 일부러 예외로 남겼다(8.1의 3).
- 겹치면 panic이다. 호출 · 반복문의 표시와 겹치면 문구는 'Cannot change `g.xs` while a call or a loop up the stack
  borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or
  loop ends.'다. 지역 변수의 표시와 겹치면 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, which shares its
  memory, because the borrow would point to freed memory. Change it after the last use of that local.'다(6.9).

#### 4.9.4 spawn 스레드와 전역

전역 변수는 VM에 하나인데 힙은 스레드마다 따로다. 그래서 0.5.10까지 spawn 스레드가 관리 타입 전역 변수에 쓴 값은 스레드
힙과 함께 해제돼 dangling이 됐다(F-273, 등록부 O-1). main과 같은 전역 컨테이너를 동시에 쓰는 data race도 있었다(O-2).

0.5.11은 이것을 정적 검사가 아니라 명령 하나로 닫았다. 관리 타입 전역 변수의 주소를 얻는 명령을 `const_64`에서
`global_addr`로 바꿨다. 이 명령은 스레드 id를 비교하고, spawn 스레드면 'A spawned thread cannot use the global `names`.
A global that holds heap values belongs to the main thread. ...'로 panic한다(`zPanicGlobalOffMain`, `src/vm.zig:1586`,
`project_spawn_globals.md`, 6.11). 힙 값이 없는 전역 변수(`int`, 숫자 구조체)는 전처럼 잠금 없이 함께 쓴다. `Ptr[T]`는
검사 밖이다. 자세한 것은 [07](07-coroutines-concurrency.md)에 있다.

#### 4.9.5 비용과 Swift와의 차이

- 0.5.8의 비용은 `^` borrow가 몰린 micro bench에서 ReleaseFast 약 9%다(저장소 측정, 다시 재지 않음). 지역 변수만 거치는
  코드는 표를 건드리지 않으므로 0이다. Swift는 최적화로 증명된 접근의 동적 검사를 지운다. Cyber는 같은 효과를 "지역
  경로는 처음부터 적지 않음"으로 얻는다.
- 0.5.13의 slice 표시는 저장소의 측정값이 있다(`project_alias_exclusivity.md` "비용", ReleaseFast 3백만 회, 다시 재지
  않음).
  - `&&` 원소 수신자 호출 `xs[i].bump()`는 30 ms → 46 ms다. 관리형 원소 쓰기와 `|&x|` · `|&&x|` 반복은 그대로다.
  - 반복문 안에서 원소 borrow를 지역 변수에 담으면 반복당 약 25 ns가 든다. 짧은 `|&x|` 반복문은 시작마다 약 25 ns가
    든다.
  - `|&&x|`를 반복마다 표시하면 2.8배 느려져 반복문 앞의 배타 표시 하나로 바꿨다.

Swift와의 차이는 "무엇을 접근으로 보는가"다. Swift는 모든 read · modify 접근의 시작과 끝을 적고 최적화가 증명된 것을
지운다. Cyber는 borrow를 만드는 표면 문법마다 표시 규칙을 따로 두었다. 호출 인자, `for`, 지역 변수의 선언과 대입,
`scope` 결과, 분기 값, 리터럴 필드, 캡처가 그런 문법이다. 2026-12의 N-1 ~ N-61은 그 빈칸을 하나씩 메운
기록이다([10장](10-findings-register.md) 7.1).

0.5.13의 틈은 두 종류다. 첫째, 표시가 "다시 읽을 수 있는 경로"에 기대므로 호출 결과나 계산 키 아래의 자리는 적히지
않는다. 검사가 놓치는 쪽의 틈이다(8.1의 1). 둘째, 표시의 단위가 그릇 전체나 slice 전체이고 읽기와 쓰기를 가리지 않아,
겹치지 않는 원소의 쓰기도 panic이다. 이쪽은 오탐이다(8.2).

#### 예제로 보기: 표에 줄이 생기고 지워지는 순서

별칭 `h`와 `h2`가 같은 객체를 가리킬 때 표의 내용이 문장마다 어떻게 바뀌는지를 주석에 적었다.

```cy
-- x06_excl_seq.cy
type H:
    xs []str
    n  int

fn set(h ^H, v str):
    h.xs = {v}

h := ^H{xs: {'aa'}, n: 0}
h2 := h

h2.n = 1               -- 1. 표가 비어 있다
r := &h.xs[0]          -- 2. 문장 끝에 h.xs 자리를 적는다
h2.n = 2               -- 3. 다른 필드, 관리형도 아니다: 검사 없음
print(r.*)             -- 4. r의 마지막 문장: 표시를 지운다
set(h2, 'bb')          -- 5. 표가 비어 있다
q := &h.xs[0]          -- 6. 다시 적는다
print('%{h.n} %{q.*}') -- 7. 지운다
s := &h.xs[0]          -- 8. 적는다
set(h2, 'cc')          -- 9. h2.xs는 같은 주소다: panic
print(s.*)
```

```
aa
2 bb
panic: Cannot change `h.xs` while a local borrows `h.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.

x06_excl_seq.cy:7:5 set:
    h.xs = {v}
    ^
x06_excl_seq.cy:20:1 main:
set(h2, 'cc')          -- 9. h2.xs는 같은 주소다: panic
^
exit=1
```

5와 9는 넘기는 문자열만 다른 같은 호출이고, 결과를 가르는 것은 표의 내용이다. `set`은 자기를 부른 쪽이 무엇을 빌리고
있는지 모른다. 정적으로는 `set`의 `h`와 main의 `h2`, `h` 사이에 아무 관계도 기록되지 않는다. 0.5.10에서는 9가 통과하고,
마지막 줄이 해제된 문자열을 읽어 호스트가 abort했다(종료 134, 실행 확인).

`RefCell`과 견주면 검사의 끝이 다르다. `r`의 마지막 사용 뒤에 다른 이름으로 바꾸는 프로그램을 본다. Cyber로 적은
`x06_refcell_same.cy`는 `r := &h.xs[0]`, `print(r.*)`, `h2.xs = {'bb'}`, `print('done')`이고, `aa`, `done`으로 끝난다.
Rust에서는 `xs`를 `RefCell<Vec<String>>`로, `h`를 `Rc<H>`로 두고
`let guard = h.xs.borrow(); let r = &guard[0]; println!("{}", r); *h2.xs.borrow_mut() = ...`로 적는다. 이것을 실행하면
`aa` 뒤에 'RefCell already borrowed'로 panic한다(rustc 1.97.0, 종료 101).

`RefCell`의 계수는 guard 값의 `Drop`이 내리고, drop은 어휘 범위 끝에서 돈다. NLL이 줄여 주는 것은 참조의 region이지
guard 값이 살아 있는 기간이 아니다. Cyber의 표시도 숨은 지역 변수 `BorrowMark_`의 `@deinit`이 지운다. 하지만
`endFreeHolds`가 정적 계수의 종료 시점에 그 소멸을 당겨 넣는다. 그래서 런타임 검사이면서 끝은 정적 판정을 따른다. 대가는
4.4의 텍스트 판정이 실행 시간 동작에 들어온다는 것이다.

#### 예제로 보기: exclusivity panic을 고치는 세 꼴

6.9의 `10_exclusivity_panic.cy`처럼 순회하는 리스트를 다른 이름으로 바꾸는 프로그램을, 무엇을 하려던 것인지에 따라 세
꼴로 고친다.

```cy
-- x06_excl_fix.cy
type H:
    xs []str

global g ^H = ^H{xs: {'a', 'b'}}

fn drop_all():
    g.xs = {}

h := g

-- 꼴 1: 순회할 값을 먼저 꺼낸다. 버퍼의 몫을 하나 더 쥐므로 교체가 해제로 이어지지 않는다
snap := h.xs
for snap |x|:
    drop_all()
    print(x)
print(g.xs.len())

-- 꼴 2: 읽는 동안에는 할 일만 모으고, 반복문이 끝난 뒤 바꾼다
g.xs = {'c', 'd'}
clear := false
for h.xs |x|:
    if x == 'd': clear = true
if clear: drop_all()
print(g.xs.len())

-- 꼴 3: borrow의 마지막 사용을 쓰기 앞에 둔다
g.xs = {'e'}
r := &h.xs[0]
print(r.len())
drop_all()
print(g.xs.len())
```

```
a
b
0
0
1
0
exit=0
```

꼴 1에서 `snap`은 `^` 뒤 자리가 아니라 지역 변수라 이 반복문은 표에 적지 않는다. 버퍼의 참조가 하나 늘어 있으므로
`g.xs = {}`가 버퍼를 해제하지도 않는다. 비용은 참조 증감 한 번이지만 반복 중의 변경은 보이지 않는다(`a`, `b`를 모두
돈다). 꼴 2는 변경이 다음 순회에 보여야 할 때, 꼴 3은 borrow가 필요 이상으로 길 때 쓴다.

panic 문구의 'Change it after that call or loop ends.'는 꼴 2를, 'after the last use of that local'은 꼴 3을 가리킨다.
가장 흔히 맞는 꼴 1은 말하지 않는다.

#### 예제로 보기: 지역 경로와 `^T` 경로의 바이트코드

"지역만 거치는 코드는 비용이 0"이라는 주장은 덤프로 확인할 수 있다. 두 함수는 같은 원소 borrow를 만드는데, 한쪽은 지역
변수에서, 한쪽은 `^H` 뒤에서 만든다.

```cy
-- x06_mark_cost.cy
type H:
    xs Array[int]

fn first_local() -> int:
    h := H{xs: {1, 2}}
    r := &h.xs[0]
    return r.*

fn first_ref(h ^H) -> int:
    r := &h.xs[0]
    return r.*

print(first_local())
print(first_ref(^H{xs: {3}}))
```

```
1
3
exit=0
```

`cyber compile x06_mark_cost.cy`에서 `r`을 만들고 읽는 부분만 옮긴다.

```
--0 `fn first_local`                                (발췌)
0:236 .addr: %13 = &%5
0:239 .const_16s: %14 = 0
0:242 .call: %8 = Array.@index_addr(%13..%15) 8
0:247 .load_64: %0 = [%8 + 0]

--1 `fn first_ref`                                  (발췌)
0:283 .mov: %11 = %5
0:286 .const_16s: %12 = 0
0:289 .call: %6 = Array.@index_addr(%11..%13) 8
0:294 .mov: %12 = %5
0:297 .const_16s: %13 = 24
0:300 .false: %14 = false
0:302 .true: %15 = true
0:304 .const_str: %8..%11 = 'h.xs[0]' ascii=true
...
0:332 .call_host: %19 = @borrow_push(%24..%29)
...
0:345 .load_64: %0 = [%6 + 0]
0:349 .mov: %14 = %7
0:352 .call_host: %10 = @borrow_pop(%14..%15)
```

`@borrow_push`의 인자는 4.9.1의 `BorrowMark` 필드와 그대로 대응한다. `%12`는 그릇의 주소, `24`는 `size`, `false`는 `ex`,
`true`는 `local`, 문자열은 `what`이다. `size`는 `Array[int]` 전체의 크기이고 원소 8바이트가 아니다.

문구에 쓸 소스 텍스트는 정상 경로에서도 인자로 만들어져 넘어간다. 명령 수로는 호출 자체보다 이 준비가 더 많다. 원소
하나를 읽는 함수에서 원래 일은 넷(`mov`, `const`, `call`, `load`)이고 나머지가 검사 비용이다. 같은 값을
`return h.xs[0]`으로 읽으면 담아 둔 borrow가 없어 `@borrow_push`도 없다(덤프로 확인). 0.5.14에서는 `@borrow_push`의 인자
`entry`가 하나 늘어 슬롯과 pc가 조금 다르다.

### 4.10 `^T`의 ARC와 종료 시 순환 검사(0.5.9)

약한 참조는 2026-11-24에 계획에서 뺐다(`project_planned_features.md`). 순환은 지원할 구조가 아니라 버그라는 입장이다.
0.5.9는 매뉴얼의 약속("스레드 끝에서 순환을 찾아 panic")을 구현했다(`project_ref_cycles.md`, F-43). 이것은 cycle
collector가 아니다.

핵심은 프로그램이 끝난 시점에는 root가 없다는 관찰이다. main 블록의 지역 변수와 전역 변수는 이미 소멸했다. 그러므로 그때
힙에 남은 객체는 모두 힙의 다른 객체가 살려 두는 것, 곧 순환이거나 순환에 매달린 것이다. 그래서 mark도 trial deletion도
그래프 순회도 필요 없고, 힙 페이지를 한 번 세면 된다. `check_memory`(`src/thread.zig:1675`)가 `heap.count_objects()`를
돌려준다. 실행 중 비용은 0이다.

```zig
// src/vm.zig:709 (발췌)
    fn checkCycles(self: *VM) !void {
        if (self.config.persist_main or self.config.single_run) return;
        if (self.main_thread.objects_at_eval_start > 0 or self.env_local_saves.items.len > 0) return;
        if (self.main_thread.host_retained) return;
        if (self.compiler.main_func) |main_func| {
            if (main_func.sig.ret.isManaged()) return;
        }
        const t = self.main_thread;
        const check = try t.check_memory();
        if (check.num_cyc_objects == 0) return;
```

검사하지 않는 경우가 이 정책의 한계를 보여 준다.

- `persist_main`(REPL, tars-agent 세션): 지역 변수가 다음 eval로 넘어간다.
- `single_run`(ReleaseFast CLI): main 지역 변수의 release를 건너뛰고 sweep한다.
- 호스트가 들고 있는 값이 있는 eval(`objects_at_eval_start`, `host_retained`): 호스트의 참조와 순환은 셈만으로 가를 수
  없다.

spawn 스레드의 순환은 `await`한 쪽이 'Spawned thread panicked: Reference cycle: ...'로 받는다. 순환에 낀 객체는
`@deinit` 없이 sweep된다(6.10 `11_cycle_panic`).

"끝에 남은 객체 = 순환"이라는 등식은 "끝에서 모든 root가 올바로 풀렸다"에 기댄다. 0.5.13에는 그 전제가 깨져 순환이 아닌
것을 'Reference cycle'로 보고하는 경로가 하나 있었다. 전역 변수를 선언 순서로 소멸한다. 그래서 뒤에 선언한 전역 변수의
`@deinit`이 앞 전역 변수에 쓰면 이미 소멸한 리스트에 넣게 되고, 남은 버퍼가 순환으로 세어진다(6.12
`27_global_deinit_order`, N-134). 0.5.13 뒤에 고쳤다. 이제 선언의 역순으로 소멸하고, 소멸한 전역 변수를 쓰면 panic한다.

0.5.13이 고친 것 가운데도 같은 부류가 있다. `^`로 올린 `Func`가 풀리지 않아 'Reference cycle: ... `Func` x1.'이 나던
것이다(N-109).

판정이 맞아도 그 뒤의 정리가 틀릴 수 있었다. 0.5.13의 순환 panic은 spawn 스레드를 멈추지 않은 채 힙을 sweep한다. 그래서
스레드가 도는 중에 진짜 순환을 찾으면 호스트가 'reached unreachable code'로 abort했다(N-124, 종료 134, 등록부 기록).
0.5.13 뒤에 스레드를 멈춘 뒤 정리하도록 고쳤다(`f3dd45bc`).

비교하면, Swift ARC와 Rust `Rc`는 `weak`으로 순환을 끊게 하고 수거하지 않으며 누수는 조용하다. CPython과 Nim ORC는
수거한다. Cyber는 수거도 weak도 없이 "끝에서 크게 실패"한다. 1.0 전에는 구멍을 경고 없이 오류로 만든다는 프로젝트 방침과
맞물린 선택이다.

#### 예제로 보기: 부모 포인터 순환과 색인으로 고치기

순환이 가장 흔히 생기는 꼴은 자식이 부모를 가리키는 트리다. `x06_cycle_parent_err.cy`는
`Node{name, parent ?^Node, children []^Node}`에서 `leaf.parent = root`와 `root.children << leaf`를 함께 두고, 순환 밖의
`lone`도 하나 만든다. 이 프로그램은 `end`, `deinit lone` 뒤에 'Reference cycle: 3 heap objects are still alive after the
program ended: `Node` x2, `RawBuffer` x1. ...'로 panic한다. `Node` 둘은 순환이고, `RawBuffer`는 `root.children`의 버퍼로
순환에 매달린 것이다.

검사는 어느 변수가 순환을 만들었는지 모른다. 아는 것은 남은 객체의 타입별 개수가 전부다. 그래서 문구의 타입 이름으로 `^`
간선을 되짚는 것은 사람의 일이다.

간선을 하나 끊으면(`x06_cycle_break.cy`: 끝에 `root.children = {}`) `end`, `deinit leaf`, `deinit root`로 끝난다. 다만
끊는 자리를 잊을 수 있으므로, 문구가 권하는 것은 구조를 바꾸는 쪽이다.

```cy
-- x06_cycle_index.cy
type Node:
    name     str
    parent   int           -- 부모의 번호. 소유하지 않는다
    children []int

type Tree:
    nodes []Node

fn (&&Tree) add(name str, parent int) -> int:
    id := self.nodes.len()
    self.nodes << Node{name: name, parent: parent, children: {}}
    if parent >= 0: self.nodes[parent].children << id
    return id

fn (&Tree) path(id int) -> str:
    n := self.nodes[id]
    if n.parent < 0: return n.name
    return self.path(n.parent) + '/' + n.name

t := Tree{nodes: {}}
root := t.add('root', -1)
lib := t.add('lib', root)
os := t.add('os', lib)
print(t.path(os))
print(t.nodes[root].children)
```

```
root/lib/os
{1}
exit=0
```

노드의 주인은 `Tree.nodes` 하나이고 `parent`와 `children`은 번호다. ownership 그래프가 트리가 되므로 순환이 생길 수
없고, `^`도 없어 런타임 표도 쓰지 않는다. 대신 검사할 일은 없어진 것이 아니라 옮겨 갔을 뿐이다. 지운 노드의 번호를 다시
쓰면 컴파일러도 순환 검사도 말해 주지 않고 다른 노드를 조용히 읽는다. Rust에서 arena와 색인을 쓸 때의 대가와 같다. weak
reference를 두지 않은 결정(`project_planned_features.md`)이 이 비용을 자료 구조 쪽에 넘긴 것이다.

## 5. 소스 읽기 지도

| 주제 | 진입점 | 위치(adade453) |
|---|---|---|
| 지역의 borrow 상태 | `Local` | `src/sema.zig:150` |
| 값 넘기기 · 암시적 move | `semaOwn`, `canMoveImplicitly`, `semaMove` | `src/sema_move.zig:556`, `:575`, `:755` |
| 갈래 move 허가 | `canMoveAcross`, `moveBlockFrom` | `src/sema_move.zig:684`, `:709` |
| 갈래 합류 · 소멸 삽입 | `endIfBranch`, `joinBranchMoves`, `destructBranchEnd` | `src/sema_stmt.zig:2749`, `:2766`, `:2818` |
| 반복문 move | `pushLoopWrap`, `popLoopWrap`, `checkLoopMoves`, `semaMovedBreak` | `src/sema_stmt.zig:1071`, `:1090`, `:1157`, `:1184` |
| 대입 되살리기 | `movesIntoAssign`, `reviveLocal`, `checkAssignMoveJump` | `src/sema_assign.zig:1275`, `:1290`, `:1323` |
| 대입의 평가 순서 | `StorePlace`, `stabilizeOpAssignLeft` | `src/sema_assign.zig:452`, `:696` |
| 문장 단위 borrow 종료 | `semaStmts`, `endBorrowsAfter`, `lastNamingStmt`, `isStaticDecl`, `countNames`, `stmtText` | `src/sema_stmt.zig:24`, `:119`, `:169`, `:190`, `:204`, `:222` |
| 주석 · 문자열 지우기 | `codeText`, `isLiteralFieldName` | `src/sema_borrow.zig:573`, `:700` |
| 안전망 | 'Internal error: the borrow of ...' | `src/sema_local.zig:1426` |
| yield 건너 borrow | `checkNoBorrowAcrossYield` | `src/sema_stmt.zig:59` |
| borrow 묶기 · 풀기 | `bindBorrowLocal`, `isPointedInto`, `unbindBorrowLocal` | `src/sema_borrow.zig:966`, `:1026`, `:1058` |
| 규칙 2 · 3 | `checkSharedBorrow`, `checkExclusiveBorrow`, `semaBorrow`, `sema_ex_borrow2` | `src/sema_borrow.zig:1462`, `:1470`, `:2124`, `:1758` |
| 규칙 5 · 9 · 자리 | `checkBorrowOutlives`, `checkViaOutlives`, `checkPlaces`, `checkFieldBorrowOutlives` | `src/sema_borrow.zig:1496`, `:1545`, `:1601`, `:1613` |
| R6 | `placeThroughShared`, `checkWriteAccess` | `src/sema_borrow.zig:1249`, `:1480` |
| 갈래가 주는 borrow | `joinBranchOwner`, `joinCaseOwner` | `src/sema_borrow.zig:346`, `:370` |
| 반복문의 새 주인 | `checkLoopOwners`, `followedByBreak`, `loopKeepsHeldBorrow` | `src/sema_borrow.zig:432`, `:468`, `:504` |
| 반환 검사 | `checkReturnOwners`, `pointsIntoFrame` | `src/sema_borrow.zig:77`, `:137` |
| 깊은 borrow의 반환 | `checkReturnHops`, `valueDeep`, `checkLoopDeep`, `deepRef` | `src/sema_alias.zig:2760`, `:2775`, `:2788`, `:2888` |
| 인자 충돌 · `scope` 인자 대여 | `matchFuncSig`, `ArgBorrows.lendScopeArg` | `src/sema_func.zig:589`, `:883` |
| 인자 소유 규약 | `ownOrManageArg` | `src/sema_func.zig:1888` |
| span 인자 변환(`[&]T`, `[&const]T`) | `spanArg` | `src/sema_func.zig:1921` |
| `[]&T` 거절 | `reportBorrowInBuffer` | `src/sema_type.zig:1034` |
| lambda · 함수 타입 borrow 반환 | `resolveUserLambda`, 함수 타입 검사 | `src/module.zig:369`(문구 `:380`), `src/sema_type.zig:1549` |
| 캡처 | `captureParentLocal`, `isCopyCapture`, `popLambdaProc`, `checkConstPart` | `src/sema_local.zig:1128`, `:1152`, `:1569`, `src/sema_assign.zig:920` |
| 버퍼 재사용 | `reuseSliceBuffer`, `reuseMemberSliceBuffer`, `canLeaveAssign` | `src/sema_call.zig:367`, `:441`, `:522` |
| 전역 꺼내 두기 | `takeGlobal`, `finishGlobalTake`, `mayRunScript`, `restoreGlobal` | `src/sema_move.zig:1086`, `:1167`, `:1200`, `:1260` |
| 스크립트를 부르는 builtin 판정 | `callMayRunScript`, `funcRunsScript`, `instanceRunsScript`, `typeRunsScript` | `src/sema_alias.zig:1112`, `src/sema_call.zig:620`, `:629`, `:661` |
| 런타임 exclusivity: 호출 · 반복문 | `anchorOf`, `holdPointer`, `markCallArgs`, `endCallMarks`, `markLoop`, `checkWrite` | `src/sema_alias.zig:30`, `:98`, `:278`, `:1052`, `:1131`, `:2351` |
| 런타임 exclusivity: 지역에 담은 borrow | `keepLocalBorrow`, `endStmtHolds`, `endFreeHolds`, `checkHoldOutlives`, `noteLoopCapture`, `AliasHold` | `src/sema_alias.zig:1692`, `:1801`, `:2205`, `:2320`, `:1140`, `:1341` |
| 런타임 exclusivity: 슬라이스 버퍼 | `slicePath`, `checkSliceWrite`, `checkSliceElemWrite`, `markLoopSlice`, `markOuterSlices`, `markExLoopSlice`, `holdSliceBuffers` | `src/sema_alias.zig:2459`, `:2555`, `:2574`, `:2600`, `:2610`, `:2622`, `:2683` |
| 런타임 표 | `BorrowMark`, `Thread.borrow_marks`, `borrow_push`, `borrow_pop`, `borrow_check`, `BorrowMark_` | `src/thread.zig:429`, `:495`, `src/builtins/core.zig:1450`, `:1484`, `:1500`, `src/builtins/core.cy:7391` |
| spawn 스레드의 전역 | `global_addr` 명령, `zPanicGlobalOffMain` | `src/mir_lower.zig:1297`, `src/vm.zig:1586` |
| 소멸 | `semaDestructLocal`, `popLocals2`, `popBlock` | `src/sema_local.zig:793`, `:28`, `:929` |
| 소멸 템플릿 | `@deinitObject`, `@partial_destruct`, `@destruct` | `src/builtins/core.cy:4505`, `:4565`, `:4597` |
| 힙 | `PoolObject`, `HeapPage`, `allocBigObject`, `allocPoolObject` | `src/heap.zig:637`, `:643`, `:1145`, `:1225` |
| 순환 검사 | `VM.checkCycles`, `Thread.check_memory`, `allocCycleMsg` | `src/vm.zig:709`, `src/thread.zig:1675`, `:1684` |

읽는 순서는 `Local` → `semaOwn` → `bindBorrowLocal`/`unbindBorrowLocal` → `semaStmts`/`endBorrowsAfter` →
`matchFuncSig`의 `ArgBorrows` → `sema_alias.zig`의 머리 주석과 `anchorOf` · `markCallArgs` · `checkWrite`를 권한다.

`sema_borrow.zig`(2,141줄)의 절반 이상은 0.4.18 ~ 0.4.23의 보강과 0.5.11의 반복 규칙이다. 앞의 보강은 자리(place), 대여,
복사 묶음을 다룬다. 처음 읽을 때는 규칙 1 ~ 5의 함수만 따라가도 모델이 보인다.

`sema_alias.zig`는 0.5.10의 288줄에서 3,000줄로 늘었다(함수 131개). 늘어난 대부분은 꼴 대조다. 지역 변수에 담은 borrow의
초기값 IR에서 빌린 자리를 찾아 그 경로를 다시 읽는 코드를 만드는 일이다. 통독보다 `project_alias_exclusivity.md`의
절(날짜순)과 대응시켜 읽는 편이 빠르다. 각 절 끝의 시험 이름(`src/test/memory/alias_*.cy`, `slice_share*.cy`)이 그 꼴의
최소 재현이다.

## 6. 실험

모든 예제는 `scratchpad/ex/06/`에 있고, 0.5.13(adade453)의 macOS aarch64 ReleaseSafe 바이너리로 돌렸다(실행 확인). 출력
끝의 `exit=`는 종료 코드다. 같은 커밋의 Linux aarch64 musl 정적 바이너리로도 전부 돌려 비교했다. 다른 것은 넷뿐이고 각
예제에 적었다.

- `14_reuse.cy`: musl 빌드는 FFI가 꺼져 `os.now()`가 panic한다.
- `22_slice_share_hole.cy`, `36_hash_index_addr.cy`: 종료 코드가 다르다(134 대 139).
- `11_cycle_panic.cy`: stdout과 stderr가 섞이는 순서가 다르다.

"0.5.10에서는"은 c2e4dbd0 ReleaseSafe 빌드로, "0.5.13 뒤"는 f3dd45bc 빌드로 같은 파일을 돌린 결과다.

### 6.1 암시적 move와 갈래 move

```cy
-- 01_move.cy
type R struct:
    with NoCopy
    id int

fn (&R) @deinit():
    print('deinit %{self.id}')

fn take(r R):
    print('take %{r.id}')

a := R{id: 1}
take(a)          -- move 없이 옮긴다
print('after take')
b := R{id: 2}
c := b           -- 초기값도 같은 자리
print('c=%{c.id}')
```

```
take 1
deinit 1
after take
c=2
deinit 2
exit=0
```

`take` 뒤에 `print(a.id)`를 쓰면(`01_move_err.cy`):

```
CompileError: `a` was moved at 9:6. Borrow it with `&a` or clone it to use it here.

01_move_err.cy:10:7:
print(a.id)
      ^
exit=1
```

분기 안의 move와 소멸 위치(`02_branch_move.cy`):

```cy
fn run(flag bool):
    a := R{id: 1}
    if flag:
        take(a)
    print('  join')
    b := R{id: 2}
    print('  end of run')
```

```
run(true)
take 1
deinit 1
  join
  end of run
deinit 2
run(false)
deinit 1
  join
  end of run
deinit 2
exit=0
```

`run(false)`에서는 `deinit 1`이 `join`보다 먼저 나온다. 암시적 `else`에 소멸이 들어갔기 때문이다(4.2.3). Rust였다면 drop
flag가 서고 `a`는 함수 끝에서, `b`보다 뒤에 drop된다.

다음 두 꼴은 컴파일 오류다.

- 합류 뒤에 `print(a.id)`를 쓰면(`02_branch_move_err.cy`) '`a` was moved at 11:14. ...'다.
- 반복문 본문에서 바깥 지역 변수를 move하면(`02_loop_move_err.cy`) 'Cannot move `a` here: it is declared outside the
  loop, and the next iteration reads it. A loop body can move it where it then leaves the loop with `break` or `return`,
  or gives it a value again. Borrow it with `&a`.'다.

반복문이 borrow를 다음 반복으로 넘기는 꼴도 여기서 본다. 4.3.3의 반복 규칙(0.5.11)이 다루는 꼴이다.

```cy
-- 02_loop_gain_err.cy
s1 := []str{'a'.repeat(30)}
s2 := []str{'b'.repeat(30)}
t := &s1[0]
q := &s1[0]
for 0..2 |i|:
    q = t
    t = &s2[0]
s2 = {'c'}
print(q.len())
```

```
CompileError: `t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop uses `t` again. The next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.

02_loop_gain_err.cy:7:9:
    t = &s2[0]
        ^~~~~~
exit=1
```

0.5.10에서는 이 파일이 컴파일됐다. 실행하면 `q`가 해제된 `s2`의 버퍼를 읽었고, 호스트가 'integer does not fit in
destination type'으로 abort했다(종료 134, 실행 확인. 등록부 N-46).

#### 예제로 보기: drop flag가 있는 Rust와 없는 Cyber

위의 `02_branch_move.cy`를 Rust로 옮겨 소멸 순서를 견준다.

```rust
// x06_drop_order.rs
struct R(i32);
impl Drop for R {
    fn drop(&mut self) { println!("deinit {}", self.0); }
}
fn take(r: R) { println!("take {}", r.0); }

fn run(flag: bool) {
    let a = R(1);
    if flag { take(a); }
    println!("  join");
    let _b = R(2);
    println!("  end of run");
}

fn main() {
    println!("run(true)");
    run(true);
    println!("run(false)");
    run(false);
}
```

```
run(true)
take 1
deinit 1
  join
  end of run
deinit 2
run(false)
  join
  end of run
deinit 2
deinit 1
```

(rustc 1.97.0.) `run(true)`의 출력은 같고, `run(false)`의 `deinit 1`만 자리가 다르다. Rust의 `a`는 선언의 역순에 따라
`b`보다 뒤에 소멸한다. Cyber에 flag가 없다는 것은 바이트코드에서 확인할 수 있다. 다음은 위의 Cyber 프로그램을
`x06_drop_order.cy`로 저장하고 `cyber compile`로 덤프한 `run`의 머리다(발췌).

```
0:629 .const_16s: %5 = 1
0:632 .jump_f: if (!%4) jmp @645
0:635 .mov: %10 = %5
0:638 .call: x06_drop_order.take(%10..%11) 1
0:643 .jump: jmp @653
0:645 .addr: %10 = &%5
0:648 .call: core.@destruct(%10..%11) 9
0:653 .const_str: %6..%9 = '  join' ascii=true
```

`if flag:`의 조건 분기(`jump_f`) 하나가 move와 소멸을 함께 가른다. 645 ~ 648이 소스에 없는 암시적 `else`다. 두 분기는
653에서 만나고, 어느 쪽으로 왔든 `%5`는 죽은 상태다. drop flag 방식이라면 flag를 세우는 명령과, 함수 끝에서 flag를 읽는
둘째 분기가 필요하다.

순서가 중요한 자원이라면 `b`가 `a`를 빌리게 적는다. `b`가 `a`를 쓰는 동안 `a`가 살아 있어야 하는 경우가 그렇다. 그러면
합류 뒤의 `&a`가 'was moved at' 오류가 되어, 앞당긴 소멸이 조용히 지나가지 않는다.

### 6.2 문장 단위 borrow 종료와 텍스트 판정

```cy
-- 03_nll_ok.cy
a := Array[int]{1, 2, 3}
elem := &a[2]
print(elem.*)
a.append(4)
print(a.len())
```

```
3
4
exit=0
```

`elem`을 `append` 뒤에 쓰면(`03_nll_err.cy`) 'This needs exclusive access to `a`, but another borrow of it is
alive.'다(3:1). 여기까지는 Rust NLL과 같다. 다른 점은 `append` 뒤에 `elem`이라는 글자가 다시 나오는 경우에 드러난다.

| 파일 | `append` 뒤에 둔 것 | Rust NLL | 0.5.10 | 0.5.13 |
|---|---|---|---|---|
| `03_nll_comment.cy` | `print('done')      -- elem 은 이제 쓰지 않는다` | 수락 | 거절 | 수락(`3`, `done`) |
| `03_nll_string.cy` | `print('elem')` | 수락 | 거절 | 수락(`3`, `elem`) |
| `03_nll_ok_trailing.cy` | `a.append(4)` 줄 끝의 주석 `-- elem 의 마지막 사용은 윗 문장` | 수락 | 거절 | 수락(`3`, `4`) |
| `03_nll_interp.cy` | `print('last %{elem.*}')` (보간은 코드다) | 거절 | 거절 | 거절 |
| `03_nll_member.cy` | `p := P{elem: 5}` (구조체 필드 이름) | 수락 | 거절 | 거절 |
| `03_nll_branch.cy` | `if c: print(elem.*) else: a.append(4)` (한 `if` 문 안) | 수락 | 거절 | 거절 |

거절은 모두 `a.append(4)` 줄의 'This needs exclusive access to `a`, but another borrow of it is alive.'다. 0.5.10 열
가운데 `03_nll_comment.cy`는 c2e4dbd0 빌드로 다시 돌려 확인했고, 나머지는 옛 판의 기록이다.

옛 판을 쓰며 처음 만든 `03_nll_ok.cy`에는 `a.append(4)` 줄 끝에 주석이 있었고(위 `03_nll_ok_trailing.cy`), 그 주석
때문에 거절되었다. 주석이 `a.append(4)` 문장의 텍스트 범위에 들어가, 그 문장이 `elem`을 말하는 마지막 문장이 됐기
때문이다. 0.5.11의 `codeText`(4.4)는 주석과 문자열의 글자 부분을 지워, 표의 앞 세 줄에 있던 거절을 없앴다.

남은 둘은 성격이 다르다. 필드 이름(`03_nll_member`)은 텍스트 판정에 남은 오탐이고, 조건부 사용(`03_nll_branch`)은 문장
단위라는 모델 자체의 한계다. 오류 문구는 지금도 "다른 borrow가 있다"만 말하고, 어느 줄이 그 borrow를 살려 두는지는 짚지
않는다(등록부 S-5의 남은 부분).

이름이 마지막으로 나오는 문장이 반복문이면 borrow는 그 반복문 끝에서 풀린다. `20_loop_borrow.cy`는 `for` 안에서 `r.*`를
읽고, 반복문 뒤의 `a.append(4)`가 된다(출력 `1`, `2`, `4`).

### 6.3 인자 충돌과 two-phase borrow

```cy
-- 04_twophase.cy
a := Array[int]{1, 2, 3}
a.append(a.len())
print(a[3])
```

```
3
exit=0
```

```cy
-- 04_argconflict_err.cy
fn grow(xs &&Array[int], first &int):
    xs.append(first.*)

a := Array[int]{1, 2, 3}
grow(&&a, &a[0])
```

```
CompileError: Cannot pass an exclusive borrow of `a` together with another argument that borrows `a`.

04_argconflict_err.cy:5:6:
grow(&&a, &a[0])
     ^~~
exit=1
```

0.4.3까지 이 호출은 검사를 통과해 해제된 버퍼에 썼다(옛 06장 7.1의 2번, F-25).

옛 7.1의 5번인 `f(a, &a)`도 같은 규칙에 걸린다. `^T` 지역 변수를 +0으로 넘기면서 같은 지역 변수의 borrow도 넘기는
꼴이다. `12_old5_alias_arg.cy`의 `f(a, &&a)`가 같은 오류다. 필드를 넘기는 꼴(`f(bx.r, &&bx)`, `12_old5b_alias_arg.cy`)은
통과한다. `ownOrManageArg`가 필드 인자를 retain(+1)하므로, 함수가 `b.r = ^99`로 바꿔도 `x`가 살아 있고 `1`을 찍는다.

### 6.4 `scope` 반환과 `&T` 쓰기

```cy
-- 05_scope_ok.cy
fn first(scope xs &Array[int]) -> scope &int:
    return &xs[0]

a := Array[int]{10, 20}
r := first(&a)
print(r.*)
a.append(30)
print(a.len())
```

```
10
3
exit=0
```

`r`을 `append` 뒤에 쓰면(`05_scope_err.cy`) 결과가 `a`에 묶여 있어 'This needs exclusive access to `a`, but another
borrow of it is alive.'다(6:1). 다음 두 꼴도 컴파일 오류다.

- `scope`를 빼면(`05_noscope_err.cy`) 'Returning a borrow requires a `scope` modifier.'다.
- 지역 변수를 돌려주면(`05_local_ret_err.cy`) 'The returned borrow must point to what the `scope` parameter `xs`
  borrows.'다.

`&T`로 쓰기(`07_*`):

```cy
-- 07_shared_write_err.cy
fn reset(f &Foo):
    f.n += 1          -- 관리형이 아닌 값: 제자리 쓰기
    f.xs = {7}        -- 관리형 값의 교체
```

```
CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.

07_shared_write_err.cy:7:5:
    f.xs = {7}        -- 관리형 값의 교체
    ^~~~~~~~~~
exit=1
```

6행(`f.n += 1`)은 통과했다. `fn (&Foo) grow(): self.xs.append(1)`은 'Cannot borrow exclusively through a shared borrow.
Declare the borrow as `&&T`.'다(`07_shared_grow_err.cy`). 규칙 8의 예외(`07_inplace_ok.cy`:
`x := 1; c := &x; x = 7; print(c.*)`)는 `7`을 찍는다.

### 6.5 escape 경로 닫기와 읽기 전용 span

| 파일 | 내용 | 결과 |
|---|---|---|
| `08_buffer_borrow_err.cy` | `fn mk() -> []&int: x := 41; return {&x}` | '`[]&int` keeps values of the borrow type `&int` in a buffer, where a borrow is not checked. Use an owned type, `^T` or a vector `[N]T`.' |
| `06_lambda_ret_err.cy` | `f := fn(p &int) -> &int: return p` | 'A lambda cannot return a borrow (`&int`). Declare a named function with a `scope` parameter and a `scope` return type.' |
| `06_functype_err.cy` | `fn apply(f fn(&int) -> &int, x &int) -> int` | 'A function type cannot return a borrow. Only a named function with a `scope` parameter and a `scope` return type can.' |
| `21_const_span.cy` | `fn w(d [&]byte): d[0] = 'J'`에 `w(s.span())`(`s := 'hello'`) | 'Expected argument `[&]byte`, found `[&const]byte`, when calling `fn w([&]byte) -> void`.'(0.5.10에서는 리터럴이 바뀌었다, N-3) |
| `21_const_span_write_err.cy` | `fn w(d [&const]byte): d[0] = 'J'` | 'Cannot write an element of `[&const]byte`, a read-only span. Take `[&]T` to write the elements.' |
| `21_const_span_read.cy` | `fn sum(d [&const]byte) -> int`에 `sum(s.span())` | `532` |

### 6.6 클로저 캡처

```cy
-- 09_copy_capture.cy
limit := 10
over := fn(n int) => n > limit
limit = 100
print(over(50))
fs := Array[Func[fn() -> int]]{}
for 0..3 |i|:
    fs.append(fn() => i * 10)
for fs |f|:
    print(f())
```

```
true
0
10
20
exit=0
```

`over`는 만들 때의 `limit`(10)을 본다. `|n| n > limit` 꼴의 짧은 람다는 대상 타입이 없으면 'Cannot infer the function
type. Declare the function with `fn`.'이다. 그래서 `fn(n int) =>`로 썼다.

다음 세 꼴의 오류 문구는 4.6에 적었다.

- 람다 안의 대입(`09_capture_assign_err.cy`)
- 캡처한 `^T` 지역 변수에 하는 대입(`09_capture_ref_assign_err.cy`, 0.5.12)
- `Map` 캡처(`09_capture_nocopy_err.cy`)

`NoCopy` 지역 변수는 문구가 알려 주는 대로 borrow를 먼저 만들어 잡는다. `29_nocopy_capture_borrow.cy`에서 `b := &counts`
뒤의 `names.sort(|x, y| b[x] < b[y])`는 `{'b', 'c', 'a'}`를 준다. 사용 방식에서 캡처 모드를 추론하는 Rust식 캡처는
여전히 없다(등록부 O-8, 표현력의 과제로 열려 있다).

### 6.7 맵 자리

```cy
-- 13_map_place.cy
index := Map[str, []int]{}
words := []str{'a', 'b', 'a', 'c', 'a'}
for words |i, w|:
    index.get_or_put(w, {}).append(i)
index['b'].append(99)
print(index['a'])
print(index['b'])
counts := Map[str, int]{}
for words |w|:
    counts.get_or_put(w, 0).* += 1
counts['c'] += 10
print(counts['a'])
print(counts['c'])
```

```
{0, 2, 4}
{1, 99}
3
11
exit=0
```

`r := &m['a']; m.remove('a'); print(r.*)`(`13_map_borrow_err.cy`)는 'This needs exclusive access to `m`, but another
borrow of it is alive.'다(4:1).

원소를 고치며 도는 캡처(0.5.13):

```cy
-- 24_ex_capture.cy
type D:
    path str

xs := []D{{path: 'a'}, {path: 'b'}}
for xs |&&d|:
    d.path = d.path + '!'
print(xs[0].path)
print(xs[1].path)
```

```
a!
b!
exit=0
```

`|&&d|`를 `|d|`로 바꾸면(`24_copy_capture_err.cy`) '`d` is a copy of the element, so this changes only the copy. Write
`|&&d|` to change the elements in place, or assign the copy to a new variable.'다(6:5). 0.5.12까지는 복사본만 바꾸고
조용히 지나갔다(N-123).

### 6.8 버퍼 재사용

```cy
-- 14_reuse.cy (발췌)
fn reuse(n int) -> int:
    xs := []int{}
    for 0..n |i|:
        xs = xs.appended(i)
    return xs.len()

fn copy(n int) -> int:
    xs := []int{}
    for 0..n |i|:
        old := xs
        xs = old.appended(i)
        if old.len() < 0:
            print('never')
    return xs.len()

a := []int{1, 2, 3}
p := as[int] a.ptr
b := a.removed(0)
print(p == as[int] b.ptr)
```

```
true
30000
30000
true
reuse 1 ms, copy 309 ms
exit=0
```

`removed`의 결과는 `a`의 버퍼 주소를 그대로 갖는다(재사용). 두 함수는 결과가 같고 복사 횟수만 다르다.

시간은 `os.now()`의 차다. 0.5.13의 `os.now()`는 `Error!int` 나노초라 `os.now()!`로 받는다. Linux musl 빌드에서는 시간을
재지 못했다. FFI가 꺼져 `os.now()`에서 'Calling an extern function requires FFI, which this build disables
(-Dffi=false).' panic이 나기 때문이다. 첫 줄 `true`까지는 같다.

### 6.9 런타임 exclusivity와 그 바깥

```cy
-- 10_exclusivity_panic.cy
type H:
    xs []str

global g ^H = ^H{xs: {'a', 'b'}}

fn bump():
    g.xs = {}

h := g
for h.xs |x|:
    bump()
    print(x)
```

```
panic: Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.

10_exclusivity_panic.cy:7:5 bump:
    g.xs = {}
    ^
10_exclusivity_panic.cy:11:5 main:
    bump()
    ^
exit=1
```

같은 반복문에서 다른 필드(`g.ys`)를 바꾸면(`10_exclusivity_field_ok.cy`) `a`, `b`, `z`를 찍고 끝난다. 검사가 주소 범위
단위이기 때문이다.

다음은 지역 변수에 담은 borrow다. 0.5.10에서는 이런 borrow가 그 문장 동안만 표에 적혔다. 그래서 전역 변수도 호출도 없이
use-after-free가 재현됐다. 옛 판이 8.1의 첫 구멍으로 꼽은 예제다(등록부 O-3 = N-1).

```cy
-- 17_alias_direct.cy
type H:
    xs []str

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
r := &h.xs[0]
h2.xs = {'zz'}
print(r.len())
```

```
0.5.10:  thread 74795620 panic: integer does not fit in destination type
         Cannot print stack trace: stack tracing is disabled
         exit=134

0.5.13:  panic: Cannot change `h2.xs` while a local borrows `h.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.

         17_alias_direct.cy:7:1 main:
         h2.xs = {'zz'}
         ^
         exit=1
```

0.5.10의 것은 Cyber의 panic이 아니다. 호스트(Zig 런타임)의 안전 검사가 해제된 문자열 헤더의 쓰레기 길이를 잡고
프로세스를 끝낸 것이다(c2e4dbd0 빌드로 다시 돌려 확인).

원인은 두 검사의 틈이었다. 정적 계수는 `r`을 지역 변수 `h`에 묶는다(`r.parent_local = h`). 그래서 같은 이름으로 쓰는
`h.xs = {'zz'}`는 규칙 8에 걸려 'This needs exclusive access to `h`, but another borrow of it is alive.'로
거절된다(`17_alias_same_name_err.cy`, 0.5.13에서도 같다). 그러나 계수의 단위는 객체가 아니라 지역 변수다. 같은 객체를
가리키는 `h2`는 계수가 0인 다른 지역 변수라 정적 검사에 걸리지 않는다. `h2.xs = ...`에는 `checkWrite`가 넣은 런타임
검사가 돌았지만, 표는 `r := ...` 문장이 끝날 때 이미 비어 있었다.

0.5.11부터는 `r`이 `h`를 빌리는 동안 `h.xs`의 표시가 표에 남는다(4.9.2). 0.5.13에서 다시 돌린 변형은 다음과 같다(모두
실행 확인, Linux musl도 같음).

| 파일 | 꼴 | 0.5.13 결과 |
|---|---|---|
| `17_alias_direct.cy` | `r := &h.xs[0]` 뒤 다른 `^` 지역 변수로 `h2.xs = {'zz'}` | panic 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, ...' |
| `17_alias_ref_hole.cy` | `h2`를 함수로 넘겨 그 안에서 `h.xs = {'zz'}` | panic 'Cannot change `h.xs` while a local borrows `h.xs[0]`, ...'(`swap` 안 5:5) |
| `17_alias_local_hole.cy` | 전역 변수 별칭 `g`로 `g.xs = {'zz'}` | panic 'Cannot change `g.xs` while a local borrows `h.xs[0]`, ...' |
| `17_alias_call_panic.cy` | borrow가 호출 인자인 동안 callee가 `h.xs = {'zz'}` | panic 'Cannot change `h.xs` while a call or a loop up the stack borrows `h.xs[0]`, ...'(0.5.10과 같음) |
| `17_alias_place_ok.cy` | 자리 자체의 borrow `r := &h.xs` 뒤 `h2.xs = {'zz'}`, `r.*[0]` | panic 'Cannot change `h2.xs` while a local borrows `h.xs`, ...'. 0.5.10에서는 통과해 새 값 `zz`를 읽었다. 자리 borrow는 교체되어도 매달리지 않으므로 이것은 안전 쪽 오탐이다(표시는 버퍼 안과 자리를 가리지 않는다) |
| `17_alias_after_last_use.cy` | `print(r.len())`을 `h2.xs = ...` 앞으로 옮김 | `30`, `zz`(마지막 사용 뒤라 표시가 지워짐) |
| `17_alias_outer_err.cy` | 안쪽 블록에서 바깥 지역 변수에 `r = &h.xs[1]` | 컴파일 오류 '`r` would keep a borrow of a place behind a reference after this block ends, but the place is checked only while the block runs. ...' |
| `30_global_local_borrow.cy` | 전역 변수 자리의 borrow `gg := &G` 뒤 함수가 `G.xs = {}` | panic 'Cannot change `G.xs` while a local borrows `G`, ...'(N-51) |
| `30_global_buffer_err.cy` | 전역 리스트 원소 `r := &G[0]` | 컴파일 오류 '`&G[0]` borrows into a list or a map that a global holds, ...'(F-261, 0.5.8부터) |

다음은 `^T` 뒤의 리스트를 도는 반복문에서 캡처를 반복문 뒤까지 담는 꼴이다(0.5.13, N-57).

```cy
-- 23_loop_capture_err.cy
p := ^[]str{'a'.repeat(30), 'b'}
q := p
var prev ?&str = none
for p.* |&x|:
    prev = x
q.* = {}
print(prev.?.len())
```

```
CompileError: `prev` would keep a borrow of a loop capture after the loop ends, but the place behind a reference is checked only while the loop runs. Borrow the place before the loop and iterate that (`l := &p.*`, then `for l |&x|:`), or keep a copy of the value.

23_loop_capture_err.cy:5:12:
    prev = x
           ^
exit=1
```

문구가 권하는 대로 `l := &p.*`로 먼저 빌리고 그것을 돌면(`23_loop_prebind.cy`. `for l |&x|:`와 `for l.* |&x|:`가 같다)
표시가 `l`의 마지막 사용까지 간다. 그래서 `print(prev.?.len())` 뒤의 `q.* = {}`가 된다(출력 `1`, `0`).

다음은 버퍼를 나눠 가진 slice다(0.5.13, N-61). `^`도 전역 변수도 없는 직선 코드다.

```cy
-- 22_slice_share.cy
xs := [][]str{{'a'.repeat(30)}, {'b'}}
t := &xs[0][0]
v := xs[0..1]
v[0] = {'zz'}
print(t.len())
```

```
0.5.10:  thread 74795404 panic: integer does not fit in destination type      (호스트 abort, exit=134)

0.5.13:  panic: Cannot change `v[0]` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.

         22_slice_share.cy:4:1 main:
         v[0] = {'zz'}
         ^
         exit=1
```

`print(t.len())`을 `v := ...` 앞으로 옮기면(`22_slice_share_ok.cy`) `30`, `zz`로 끝난다.

표시의 단위는 원소 하나가 아니라 slice가 보는 원소 전체다. 그래서 겹치지 않는 원소를 써도 panic이다.
`22_slice_share_fp.cy`의 `first := &xs[0]; rest := xs[1..]; rest[0] = 'bb'`가 'Cannot change `rest[0]` while a local
borrows `xs[0]`, ...'다. 이것은 안전 쪽 오탐이다(8.2).

`for xs |&&x|` 동안 사본을 거쳐 쓰는 것도 잡힌다. `32_ex_loop_write.cy`에서 `ys := xs` 뒤 반복문 안의 `ys[0] = {'zz'}`가
'Cannot change `ys[0]` while a call or a loop up the stack borrows `xs`, ...'다. 이 표시가 닿지 않는 꼴은 6.12에 있다.

### 6.10 부분 move와 순환

```cy
-- 15_partial.cy
type Foo:
    a int
    b str

f := Foo{a: 123, b: 'abc'}
b := move f.b
print(b)
print(f.a)
f.b = 'again'
g := move f
print(g.b)
```

```
abc
123
again
exit=0
```

`b := move f.b; g := f`(`15_partial_err.cy`)는 'Cannot copy a partially moved value.'다(7:6).

순환은 `11_cycle_panic.cy`로 본다. `Node{name str, next ?^Node}` 둘이 서로 가리키고, `@deinit`이 이름을 찍는다.

```
end of main
panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. A cycle of `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.

exit=1
```

Linux(musl, 컨테이너)에서는 `end of main`이 panic 문구 뒤에 나온다(0.5.13에서 다시 확인). 컨테이너 안에서는 stdout이
블록 버퍼라 종료 때 비워지기 때문이다. 순환이 없으면(`11_nocycle.cy`) `end of main`, `deinit b`, `deinit a`로 정상
종료한다.

### 6.11 기타 확인

| 파일 | 확인한 것 | 결과 |
|---|---|---|
| `16_borrow_count_255.cy` | 한 주인을 borrow하는 지역 변수 255개 + `append` | 'This needs exclusive access to ...'(계수 정상) |
| `16_borrow_count_overflow.cy` | 256개 | 'Too many local variables. A function can have at most 256 locals, including hidden temporaries.'(u8 계수는 넘칠 수 없음) |
| `18_global_ex_err.cy` | `str` 필드를 가진 전역 struct의 `&&` 메서드 | 'Cannot exclusively borrow the global `G`. A function could reach it by its name while it holds the borrow, and an assignment to it frees the memory that `H` owns. Copy it into a local and assign it back: `g := G`, change `g`, `G = g`.' |
| `18_global_ex_ok.cy` | 수만 가진 전역 struct의 `&&` 메서드(0.5.6) | `2` |
| `19_print_view.cy` | `print(m)`, 보간이 `NoCopy` 맵을 move하지 않음(`#[view]`) | `{'a': 1}`, `m={'a': 1}`, `2` |
| `12_old10_copy_nocopy.cy` | `NoCopy` 멤버(`Array`)가 있는 struct에 `@copy` | `2`(옛 7.1의 10번은 지금 됨) |
| `12_old11_longlit.cy` | 70000바이트 문자열 리터럴 | 'The string literal is too long. A string literal can have at most 65535 bytes. ...'(옛 11번은 잘림 대신 오류) |
| `12_old12_sizedown.cy` | 버퍼를 나눈 `b`의 `size_down(0)` 뒤 `a` 읽기 | `2`, `40`(옛 12번, 0.4.15 API 분리로 없어짐) |
| `25_undef_local.cy` | `var a []int = undef; a = {1, 2}; print(a.len())` | `2`(0.5.13, N-120: 첫 대입이 옛 값을 해제하지 않음) |
| `25_undef_read_err.cy` | `var a []int = undef; print(a.len())` | '`a` has no value yet: it was declared with `undef` at 1:15. Assign it a value first.' |
| `25_undef_outer_err.cy` | 함수 안 `var s str = undef` 뒤 `if c: s = 'yes' else: s = 'no'` | 'Cannot assign to `s` here. It has no value yet (`undef` at 2:17) and is declared in an outer block, so a path could leave it without one. Assign it in the block that declares it.' 두 분기가 모두 대입해도 거절한다(4.2.3의 합류 규칙과 같은 보수성) |
| `34_deinit_runs_script.cy` | `^H` 뒤 `h.xs.remove(0)`가 부르는 원소 `@deinit`이 전역 변수 별칭으로 `g.xs = {}` | panic 'Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, ...'(스택: `E.@deinit` ← `@destruct[E]` ← `Slice.remove`) |
| `34_sort_runs_script.cy` | `h.xs.sort()`가 부르는 원소의 `<`가 `g.xs = {}` | 같은 panic(N-5) |
| `36_hash_runs_script.cy` | `h.m.contains(k)`가 부르는 키의 `hash`가 `g.?.m = {}` | 같은 panic('Cannot change `g.?.m` while ... borrows `h.m`, ...') |
| `35_spawn_global.cy` | spawn 스레드가 전역 `[]str`에 `<<` | `await`가 'Spawned thread panicked: A spawned thread cannot use the global `names`. A global that holds heap values belongs to the main thread. ...'(0.5.11, 등록부 O-1 · O-2) |
| `28_scope_cond_fp.cy` | `if first(&g.xs).* == 1: g.xs = {9}`(조건식 안의 `scope` 호출) | `{9}`. 0.5.10에서는 panic 'Cannot change `g.xs` while a call or a loop up the stack borrows it: ...'였다(등록부 O-4, 0.5.11에 닫힘: 조건의 임시는 조건이 끝날 때 정리) |

### 6.12 0.5.13에 남은 것

8.1에 적은 구멍과 8.2에 적은 오탐 가운데 이 장에서 실행으로 확인한 것이다. 모두 `unsafe` 없는 스크립트다.

첫째는 호출이 돌려준 slice를 거친 원소 쓰기다(N-56의 남은 꼴, `project_alias_exclusivity.md` "남은 것"). 6.9
`22_slice_share.cy`의 `v := xs[0..1]; v[0] = ...`를 함수 결과로 바꾼 것이다.

```cy
-- 22_slice_share_hole.cy
fn id(xs [][]str) -> [][]str:
    return xs

xs := [][]str{{'a'.repeat(30)}, {'b'}}
t := &xs[0][0]
id(xs)[0] = {'zz'}
print(t.len())
```

```
thread 74763143 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
exit=134
```

이것은 Cyber의 panic이 아니다. 호스트의 안전 검사가 해제된 문자열 머리를 읽고 프로세스를 끝낸 것이다(0.5.10의
`17_alias_direct.cy`와 같은 증상). Debug 빌드는 `heap.zig:953`의 `len`에서 같은 panic이 나고, Linux musl은 종료 139다.
f3dd45bc도 같다.

`t`의 표시는 `xs`가 보는 원소 범위에 적혀 있다. 그러나 쓰기 쪽 `id(xs)[0] = ...`의 수신자는 다시 읽을 수 없는 호출
결과라, 검사할 slice가 없다(4.9.2의 "다시 읽을 수 있는 경로" 조건). 임베딩 호스트에서 스크립트 하나가 프로세스를 죽일 수
있다는 점은 옛 판의 O-3과 같다. 닿는 꼴이 더 좁아졌을 뿐이다.

둘째는 `m[k]` 자리가 부르는 키의 `hash`다(N-142). 6.11의 `36_hash_runs_script.cy`는 `contains`라 잡혔다. 같은 `hash`를
자리 접근 `h.m[k]`가 부르면 표시가 없다.

```cy
-- 36_hash_index_addr.cy
type K:
    id int

type H:
    m Map[K, []str]

global g ?^H = none
global armed int = 0

fn (&K) hash() -> int:
    if armed == 1:
        armed = 0
        g.?.m = {}
    return self.id

h := ^H{m: {}}
g = h
h.m[K{id: 1}] = {'a'.repeat(40)}
armed = 1
h.m[K{id: 1}].append('b'.repeat(40))
print(h.m.size())
```

```
Segmentation fault at address 0x1
Cannot print stack trace: stack tracing is disabled
thread 75091933 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
exit=134
```

Debug 빌드도 segfault이고(`src/vm.c:1115`), Linux musl은 종료 139다. 0.5.10과 f3dd45bc도 같다.

표시가 없는 것은 일부러 둔 예외다. borrow를 돌려주는 메서드(`@index_addr`, `span`)는 "접근"이라 표시하지 않기로
했다(`instanceRunsScript`, `src/sema_call.zig:633`). 표시하면 문장 끝까지 남아 `G[0].name = v` 같은 흔한 대입을 막는다.
매뉴얼은 "the `hash` or `==` that `M[k]` calls must not change `M`"이라고 계약으로 적었지만(`docs/docs.md` "Changing a
borrowed place through another name"), 어기면 panic이 아니라 use-after-free다. 등록부에는 번호가 없어서 이 장의 재검증이
N-142로 올렸다. 0.5.13 뒤에 자리를 찾는 동안만 유효한 표시(`sema_alias.markMapEntry`)를 두어 고쳤고, 이제 이 예제도
`contains`처럼 panic한다.

그 밖에 실행으로 확인한 것은 다음과 같다.

| 파일 | 꼴 | 0.5.13 | 등록부 |
|---|---|---|---|
| `31_index_addr_fp.cy` | 사용자 `@index_addr`가 돌려준 자리의 제자리 호출: 전역 `v`의 `v[0].arr << 4` | panic 'Cannot change `v[0].arr` while a call or a loop up the stack borrows `v`, ...'. 멀쩡한 코드를 거부한다. f3dd45bc도 같음 | N-138(열림) |
| `33_arg_view_swap.cy` | `R.xs.append(viewx(&loc))`에서 borrow를 돌려주는 인자 `viewx`가 `^T` 전역 `R`을 바꿈 | `{100}`: 값 7이 옛 객체로 가서 사라짐. f3dd45bc도 같음 | N-136(열림) |
| `26_global_take.cy` | `R.xs << swap()`에서 `swap`이 `R`을 바꿈 | `{100}`: 값 7 유실. f3dd45bc는 `{100, 7}` | N-133(0.5.13 뒤 고침) |
| `27_global_deinit_order.cy` | 뒤에 선언한 전역 변수의 `@deinit`이 앞 전역 변수에 `DONE << self.id` | `end of main` 뒤 틀린 panic 'Reference cycle: 1 heap object is still alive after the program ended: `RawBuffer` x1. ...', 종료 1. f3dd45bc는 정상 종료 | N-134(0.5.13 뒤 고침) |

N-137과 N-126은 이 장에서 돌리지 않았다(기록 인용, [07](07-coroutines-concurrency.md)). N-137은 전역 변수 필드의
`&&self` 메서드가 suspend한 채 fiber가 취소되면 꺼내 둔 값이 돌아오지 않는 문제다. N-126은 `@send`가 만든 자원을 누가
소유하는지의 문제다.


## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

0.4.2의 borrow checking은 서로 맞물리지 않는 세 조각이었다(옛 06장 7.1의 1 ~ 3번, `project_borrow_model.md` "배경").

- `semaBorrow`는 계수를 올리기만 했다. 계수를 내리는 코드는 `parent_local`이 대입되지 않아 죽어 있었다.
- `sema_ex_borrow2`는 아무것도 기록하지 않고 `active_borrows`만 봤다.
- 수신자의 암시적 borrow는 세지 않았다.

borrow 재대입에는 lifetime 검사가 없었다. 매뉴얼은 NLL을 약속했지만 구현이 없었다.

| 릴리스(날짜) | 변화 | 근거 |
|---|---|---|
| 0.4.4(2026-11-09) | 지역 계수 모델(규칙 1 ~ 6), 어휘적 lifetime 검사. generator borrow 매개변수 금지(F-14), `?&T`가 borrow. 부분 move 상태 모델(F-27), `Array.append`가 값을 move하고 성장은 비트 이동(F-26) | `project_borrow_model.md`, `project_generator_borrow_params.md`, `project_partial_move.md`, `project_array_append_move.md` |
| 0.4.15(2026-11-18) | `Slice` API 분리(`&&` 제자리 vs `-ed` 복사), 포인터 · borrow로 지역 변수를 대입할 때의 이중 해제(F-161) | `project_slice_append_aliasing.md` 결정 3 |
| 0.4.16(2026-11-21) | 쓰는 자리 검사(규칙 7 ~ 10), R1(exclusive borrow 컨테이너), R3(`[]&T` 거절), R4(대여 목록), R5, R6(`&T`로 관리형 교체 · `&&` 생성 금지, std 179자리 수정) | `project_borrow_model.md` "쓰는 자리 검사", "남은 구멍 조사", "R6 구현" |
| 0.4.17(2026-11-22) | 문장 단위 non-lexical borrow 종료(C), 암시적 move(D), 분기 · 반복 · `try` · `scope` 블록의 move(E), 버퍼 재사용(B), move한 지역 변수 되살리기 | `project_last_use.md`, `project_borrow_model.md` "비어휘적 수명" |
| 0.4.18(2026-11-22) | 분기가 주는 borrow(`switch` 식, `?else`, `if` 식)의 주인 합류, `!&T`의 `borrow_only` 전파, 컨테이너 안 borrow의 복사(`copyOutOf`) | 같은 문서 "갈래가 주는 borrow" |
| 0.4.23(2026-11-27) | 자리 대상 지역 변수 목록, 매개변수 저장 규칙(`lendScopeArg`), F-216(늦게 borrow를 받은 컨테이너) | 같은 문서 "다른 컨테이너의 자리 ...", "`&&h` 인자의 자리 대상" |
| 0.5.0(2026-11-29) | 람다의 값 복사 캡처, span을 거친 관리형 원소 교체 금지(F-221) | `project_closure_copy_capture.md`, `project_borrow_model.md` "span `[&]T`를 거친 쓰기" |
| 0.5.6(2026-12-01) | lambda · 함수 타입의 borrow 반환 금지(F-239 ~ F-246 묶음), 관리 값 없는 전역 변수의 `&&`, 다중 대입 버퍼 재사용, 오류 문구 `&>T` → `&&T` | `docs/releases/0.5.6.md` |
| 0.5.7(2026-12-02) | `?.` 결과가 옵션 지역 변수를 빌리는 동안의 대입(F-257), `?.`가 임시 값을 빌리는 경우(F-250) | `docs/releases/0.5.7.md` |
| 0.5.8(2026-12-04) | 런타임 exclusivity(`sema_alias.zig`), `m[k]` 자리 · `get_or_put`(F-259), 자리 평가 순서(F-260), 전역 버퍼 borrow 금지(F-261), 인자 자리 span 변환, 제너릭 `scope` 결과 lifetime, `print`의 `#[view]` | `project_alias_exclusivity.md`, `project_map_place.md`, `project_span_arg.md`, `project_print_view.md` |
| 0.5.9(2026-12-05) | 종료 시 `^T` 순환 panic(F-43), `cl_thread_check_memory`가 실제 개수 | `project_ref_cycles.md` |
| 0.5.10(2026-12-06) | ownership 모델 변화 없음(시작 비용 · 타이머) | `docs/releases/0.5.10.md` |
| 0.5.11(2026-12-14) | "빌림 마감"(2026-12-07 ~ 12-13, N-1 ~ N-56). 지역 변수에 담은 borrow의 런타임 표시를 마지막 사용까지(N-1 = 옛 O-3), `scope` 함수 결과 · 참조 옵션 payload · 값 인자에 감싼 borrow · 분기 값의 표시(N-11 ~ N-20, N-43), `scope` 함수가 다른 `^` 너머를 돌려주는 것 금지(`borrow_deep`, N-42), 반복문 back-edge의 거부 규칙(N-46), 전역 자리 borrow의 표시와 전역 버퍼 borrow 금지의 확장(N-47 ~ N-53), 타입 인자의 훅을 부르는 builtin 메서드의 표시(N-5), `.span()` 결과의 기록(N-6), 읽기 전용 span `[&const]T`(N-3), spawn 스레드의 관리 타입 전역 변수 접근 panic(`global_addr`, F-273 · N-2 = 옛 O-1 · O-2), 조건식 안 `scope` 호출의 오탐 제거(옛 O-4), 마지막 사용 판정에서 주석 · 문자열 제외(S-5 일부) | `project_alias_exclusivity.md`의 2026-12-09 ~ 12-13 절, `project_borrow_model.md` N-46 절, `project_const_span.md`, `project_spawn_globals.md`, `docs/releases/0.5.11.md` |
| 0.5.12(2026-12-19) | 코드 생성이 트리 IR → MIR → 바이트코드로(ownership 검사는 그대로 sema). 람다가 잡은 `^T` · borrow 지역 변수에 대입하거나 그 변수를 빌리는 것을 sema 오류로(N-85) | `project_mid_ir.md`, `docs/releases/0.5.12.md` |
| 0.5.13(2026-12-22) | slice 버퍼의 런타임 표시(N-61, N-56 대부분), 대입의 평가 순서 "키 → 우변 → 자리"(N-79 · N-64 · N-73), `^T` 뒤 리스트의 반복문 캡처를 반복문 뒤까지 담기 금지(N-57), `for xs \|&&x\|`와 복사 캡처 필드 대입 오류(N-123), `var x T = undef`의 관리 타입 지역 변수(N-120), `Func` 캡처가 참조를 잡음(N-110), `^`로 올린 `Func`의 해제(N-109), `Func` 매개변수를 받는 generator의 이중 해제(N-111), `Dyn[T]` · `Any` · trait을 값 자리에 쓰면 컴파일 오류(N-101 · N-102 · N-132). 트리 코드 생성 경로 삭제(2026-12-20) | `project_alias_exclusivity.md` 끝의 두 절, `project_eval_order.md`, `docs/releases/0.5.13.md` |
| 0.5.13 뒤(0.5.14) | 제자리 호출이 인자 뒤에 자리를 찾음(N-133), 전역 변수를 선언 역순으로 소멸하고 소멸한 전역 변수를 쓰면 panic(N-134), 프로그램 끝의 순환 panic이 spawn 스레드를 멈춘 뒤 정리(N-124) | `docs/releases/0.5.14.md`, 커밋 `79662d1f` · `f3dd45bc` |

0.5.10 뒤의 흐름은 한 문장으로 줄일 수 있다. 옛 판이 8.1의 1로 적은 틈 하나를 메우는 일이 2주 동안 N 번호 60여 개가
됐다. 정적 계수는 지역 변수 단위이고 런타임 표는 호출 · 반복문 동안만 적힌다는 틈이다. 번호가 이렇게 늘어난 것은 표시
규칙이 borrow를 만드는 표면 문법마다 따로 있어야 했기 때문이다(4.9.5). 2026-12-13의 "마감 판정"은 남은 안전 쪽 오탐을
고치지 않기로 하고 꼴 대조를 멈췄다(`project_alias_exclusivity.md` "마감 판정").

다음은 옛 06장(0.4.2 기준) 7.1 표의 지금 상태다. 0.5.13에서 다시 실행한 것은 "재확인"이라 적는다. 커밋 해시는 옛 판의
기록을 인용한 것이다.

| 옛 # | 내용 | 지금 |
|---|---|---|
| 1 ~ 3 | borrow 계수 미감소, `&&` 뒤 `&` 미검사, 재대입 lifetime | 0.4.4 `77d3e881`(F-25). 6.2 · 6.3에서 재확인 |
| 4 | 관리 struct의 부분 move 불가 | 0.4.4 `19873949`(F-27). 6.10 재확인 |
| 5 | `f(a, &a)` +0 전달과 별칭 재대입 | 규칙 4와 암시적 move로 막힘. 6.3 재확인 |
| 6 ~ 8 | `Array.append` 3중 `@deinit`, `clone`, `ArrayStore.append` 중복 | 0.4.4 `3979bb13`(F-26) |
| 9 | `Ex[T].ex_borrow()` 컴파일 불가 | `type Ex[T Any]`는 `src/builtins/core.cy:1304`에 남아 있음. 이번에 다시 시험하지 않음 |
| 10 | `@copy`를 달아도 `NoCopy` 멤버면 `no_copy` | 지금은 `@copy`가 쓰임. 재확인(고친 커밋은 찾지 않음) |
| 11 | 65536바이트 이상 문자열 리터럴 잘림 | 컴파일 오류로 바뀜. 재확인 |
| 12 | `size_down` 뒤 원본 읽기 | 0.4.15 API 분리. 재확인 |
| 13 | 순환 누수 | 0.5.9 종료 시 panic(F-43). 재확인(6.10) |
| 14 | panic · `single_run`에서 `@deinit` 미실행 | 계약으로 문서화(F-29). 0.4.21에 `cl_vm_add_cleanup`으로 열린 파일 · 디렉터리는 panic 뒤에도 닫힘(F-210) |
| 15 | 전역 변수의 `@deinit`이 main의 지역 변수보다 먼저 | 0.4.4 `19873949`(F-29) |
| 19 · 20 | move해 나간 멤버 재대입, 부분 move 뒤 하위 필드 읽기 | `96007fe5`(F-79 · F-80). 6.10 재확인 |
| 16 · 17 · 18 | 호스트 `destructValueAt`의 `@deinit` 생략, trace 빌드 free list, trace dangling retain 경로 | 0.5.13에서도 다시 보지 않음 |

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

### 8.1 남아 있는 건전성 구멍

옛 판(0.5.10)이 적은 넷은 다음과 같이 됐다.

| 옛 8.1 | 내용 | 0.5.13 | 확인 |
|---|---|---|---|
| 1 | 지역 변수에 담은 `^T` 뒤 버퍼 borrow + 다른 별칭의 교체(O-3 = N-1) | 닫힘(0.5.11). 표시를 마지막 사용까지 둔다 | 실행 확인(6.9), 회귀 시험 `src/test/memory/alias_local_borrow*.cy` |
| 2 | builtin이 스크립트를 부르지 않는다는 가정(`@deinit`, 사용자 `hash` · `==`) | 대부분 닫힘(0.5.11, N-5). borrow를 돌려주는 메서드는 예외로 남음(아래 3) | 실행 확인(6.11의 셋) |
| 3 | 인스턴스화되지 않은 템플릿 본문은 쓰일 때 검사 | 그대로(성질이지 구멍이 아니다) | 코드 판독 |
| 4 | spawn 스레드와 관리 타입 전역 변수(F-273, O-1 · O-2) | 닫힘(0.5.11). `global_addr`가 panic | 실행 확인(6.11 `35_spawn_global`) |

0.5.13에 남은 것은 다음과 같다. 1 · 2 · 4는 호스트 abort로 재현했다.

1. 다시 읽을 수 없는 경로 아래의 slice 원소 쓰기(N-56의 남은 꼴, 6.12 `22_slice_share_hole.cy`, 실행 확인: 호스트
   abort). slice 버퍼의 표시는 "빌린 자리의 경로를 문장 뒤에 다시 읽어 주소를 얻는다"에 기댄다. 그래서 다음 꼴이 표시
   밖이다(`project_alias_exclusivity.md` "남은 것", `docs/docs.md` Slices 절 끝).
   - 호출이나 계산 키의 맵이 돌려준 slice에 쓰는 것(`id(xs)[0] = v`, `m[key][0] = v`).
   - 문자열 리터럴이 아닌 맵 키나, 상수도 지역 변수도 아닌 인덱스 아래의 slice(`&m[key][0][0]`, `&xs[f()][0][0]`은
     바깥만 표시한다).
   - `scope` 함수가 인자 아래에서 돌려준 borrow(`first(&rows)`가 `&rows[0][0]`을 돌려준다).
   - 안쪽 블록에서 바깥 지역 변수에 담은 borrow. 표시가 블록과 함께 끝난다.
   - `&` 인자로 넘긴 원소를 callee가 다른 사본을 거쳐 바꾸는 것.
   - 원소를 `&&`로 받은 callee가 그 안을 빌린 채 다른 사본을 거쳐 쓰는 것.

   첫 꼴(`id(xs)[0] = v`)만 돌렸고 나머지는 기록 인용이다. 등록부의 재현 `docs/study/repro/n56_call_slice_write.cy`도
   segfault다(종료 134). 뿌리는 `[]T` 사본이 버퍼를 공유한다는 값 의미의 결정(`project_slice_append_aliasing.md` 결정
   4)이고, 1.0 전 설계 항목으로 남아 있다.
2. `m[k]` 자리 접근이 부르는 키의 `hash` · `==`가 그 맵을 바꾸는 경우(N-142, 0.5.13 뒤 고침, 6.12
   `36_hash_index_addr.cy`, 실행 확인: segfault). 매뉴얼이 계약으로 적어 둔 한계지만 어기면 use-after-free다. `==` 쪽은
   돌리지 않았다.
3. borrow를 돌려주는 builtin 메서드(`@index_addr`, `span`) 일반. 2의 뿌리다. 이런 메서드는 호출 동안 표시하지 않는다.
   그래서 그 본문이 부르는 프로그램 코드가 수신자를 바꿀 수 있는 다른 경로가 있으면 같은 구멍이다(코드 판독,
   `src/sema_call.zig:633`).
4. trait 메서드가 돌려준 span의 순회(`for d.items() |x|`, N-43의 남은 것, 0.5.14 뒤 고침). 반복문 안에서 다른 이름으로
   그 객체의 리스트를 바꾸면 해제된 버퍼를 읽는다(실행 확인: `docs/study/repro/n43_trait_span_for.cy`가 `30`을 찍은 뒤
   'Segmentation fault at address 0xaaaaaaaaaaaaaaa6', 종료 134). 표시하려면 trait 객체의 대상 크기를 VM에서 찾아야 해서
   한계로 두었다(`project_alias_exclusivity.md` "마감 판정").
5. 사용자 `@send`가 만든 자원의 ownership(N-126). 보내는 스레드의 정리가 받는 쪽이 쥔 fd를 닫을 수 있다. 메모리가 아니라
   fd 번호의 재사용 문제다([07](07-coroutines-concurrency.md), 기록 인용). 0.5.13에서 열려 있었고, 그 뒤 `File`은
   `File.@send`로 고쳤지만 `Trap`은 남았다.
6. 평가 순서의 틈. 0.5.13에는 넷이 있었고, 뒤의 둘은 0.5.13 뒤에 고쳤다(6.12).
   - borrow를 돌려주는 인자가 받는 쪽 참조를 바꾸면 제자리 호출의 값이 옛 객체로 간다(N-136, 6.12 `33_arg_view_swap.cy`,
     실행 확인: 값 유실, 메모리 오류는 보지 못함).
   - 취소된 fiber가 꺼내 둔 전역 변수의 값을 돌려놓지 않는다(N-137, 기록 인용).
   - 인자가 `^T` 전역 변수를 바꾸는 `R.xs << swap()`도 값을 잃었다(N-133).
   - 전역 변수의 소멸 순서 때문에, 이미 소멸한 리스트에 쓸 수 있었다(N-134).

건전성 논증의 관점에서 0.5.10과 달라진 점은 구멍의 모양이다. 0.5.10의 구멍은 "지역 변수에 담은 borrow"라는 흔한 꼴
전체였다. 0.5.13의 구멍은 "표시 규칙이 다시 읽을 수 없는 경로"와 "일부러 표시하지 않기로 한 접근"이라는 두 예외에 몰려
있다. 둘 다 결정 문서와 매뉴얼에 적혀 있다. 그래도 임베딩(tars-agent)에서 스크립트 하나가 호스트 프로세스를 죽일 수
있다는 사실은 그대로다.

### 8.2 근사의 경계(오탐과 표현력)

- 텍스트 기반 last-naming. 0.5.11이 주석과 문자열의 글자 부분을 뺐다(4.4). 남은 문제는 둘이다(S-5의 남은 부분). 하나는
  리터럴의 필드 이름을 사용으로 세는 것이다(6.2 `03_nll_member`). 다른 하나는 오류 문구가 "다른 borrow가 있다"만 말하고,
  그 borrow가 왜 살아 있는지(어느 줄이 이름을 말했는지)를 말하지 않는 것이다. 0.5.11부터 이 판정이 런타임 표시의 끝도
  정하므로(4.9.2), 같은 오탐이 컴파일 오류뿐 아니라 실행 시간 panic으로도 나타난다. 근본 대안은 여전히 AST의 식별자
  노드만 세는 것이다. `codeText`는 토크나이저의 문자열 · 주석 규칙을 텍스트 스캐너로 한 번 더 구현한 것이라, 두 구현이
  어긋날 위험을 새로 들였다(10장 계통 D "두 번째 해석기"의 작은 판).
- 조건부 사용(6.2 `03_nll_branch`)과 분기별 liveness는 문장 단위로는 표현할 수 없다. IR 위의 역방향 분석으로 바꾸려면
  sema와 borrow checking을 분리해야 한다(03장의 구조 제약). MIR 계획의 3 · 4단계가 그 자리다.
- 반복문의 거부 규칙(4.3.3, N-46). 고정점을 구하지 않으므로 "반복문 앞 지역 변수가 본문에서 새 주인의 borrow를 얻는"
  꼴을 막는다. 남은 오탐은 둘이다(기록 인용). `for 0..ys.len() |i|: ... hit = &ys[i]`는 반복문의 머리가 `ys`를 불러서
  막힌다. 분기 하나만 다음 반복으로 가는 경우도 막힌다.
- 런타임 표시의 단위가 거칠다. 다음은 모두 안전 쪽 오탐이다. 그러나 컴파일 오류가 아니라 실행 시간 panic이라, 시험이
  닿지 않은 경로에서 처음 드러난다.
  - 원소 하나의 borrow가 slice가 보는 원소 전체를 막는다(6.9 `22_slice_share_fp`).
  - 자리 자체의 borrow도 버퍼의 borrow처럼 막는다(`17_alias_place_ok`).
  - 읽기만 하는 `cfg := &Config`가 사는 동안 `Config`의 필드를 바꾸면 panic이다(마감 판정).
  - 사용자 `@index_addr`가 돌려준 자리의 제자리 호출은 늘 panic이다(N-138, 6.12 `31_index_addr_fp`).
- 표시가 먼저 끝나는 꼴은 컴파일 오류다(slice 버퍼의 표시는 빼고, 8.1의 1). 안쪽 블록에서 바깥 지역 변수에 `^` 뒤의
  borrow를 담는 것(`17_alias_outer_err`), 반복문 캡처를 반복문 뒤까지 담는 것(`23_loop_capture_err`), `^Node` 커서
  반복문(`cur = &cur.next.?.*`)이 막힌다. 마지막 것은 `var cur ^Node`로 쓴다.
- 같은 배열의 다른 원소(`e := &xs[0]` 뒤 `xs[1] = v`), 컨테이너에 복사한 borrow, 순회 중 `&&self` 메서드 호출은 알고 둔
  오탐이다(Rust와 같다).
- 함수 경계의 관계를 적는 수단은 `scope` 하나다. 두 인자 중 하나를 돌려주는 함수나 lifetime이 둘 이상인 구조체는 쓸 수
  없다. 함수 타입은 borrow를 돌려줄 수 없다. `scope` 함수는 `scope` 매개변수가 아닌 참조 너머의 borrow를 돌려줄 수
  없다(0.5.11).
- 조건부로 평가되는 식(`and` · `or`의 오른쪽, `?else`의 기본값) 안의 move는 막혀 있다. `undef`로 선언한 관리 타입 지역
  변수의 첫 대입은 선언한 블록에서만 된다(6.11).
- `NoCopy` 지역 변수를 캡처하려면 borrow를 손으로 만들어야 한다(O-8, 6.6).

### 8.3 연구 과제

1. 건전성 정리. "지역 계수 + 블록 깊이 + `scope` 묶기 + 힙 컨테이너 금지 + 규칙 7 ~ 10 + R6"이 use-after-free를
   배제한다는 주장을 Oxide나 Stacked Borrows 같은 모델에 대응시키는 일이다. 반례 집합으로는 0.4.4 ~ 0.5.8에 닫은
   구멍(F-25, R1 ~ R6, F-216, F-221, F-239 ~ F-246, F-257, F-260, F-261), 0.5.11 ~ 0.5.13의 N-1 ~ N-61, 8.1의 1 · 2를
   쓴다. 관리형이 아닌 값의 제자리 쓰기 예외(규칙 8)를 포함한 모델은 Rust의 형식화와 다르다. 그래서 "메모리 안전 +
   비관리형 별칭 쓰기 허용"이라는 중간 성질을 정의하는 것부터가 과제다.
2. 정적 · 동적 경계의 최적점. Swift는 동적 검사를 기본으로 두고 최적화가 지운다. Cyber는 반대쪽에서 출발해, 표시할 표면
   문법을 하나씩 더했다. 옛 판이 과제로 적은 "borrow 지역의 종료 시점(`endBorrowsAfter`)을 런타임 pop과 연결"은 0.5.11이
   구현했다. 남은 과제는 그 결과를 재는 일이다.
   - (a) 표시 규칙을 표면 문법이 아니라 IR의 "포인터를 지난 자리의 주소를 얻는 연산"에 하나로 두면 `sema_alias.zig`의 꼴
     대조가 얼마나 줄고 8.1의 1 · 2가 닫히는가.
   - (b) 읽기와 쓰기, 자리와 버퍼를 가리는 표시로 8.2의 오탐을 얼마나 줄일 수 있고 비용은 얼마인가.
3. 순환 정책. `persist_main`(REPL, 에이전트 세션)은 끝에서 순환을 검사하지도 panic하지도 않는다. 장수 세션에서는 순환이
   VM 폐기까지 쌓인다. 대안은 둘이다.
   - (a) 순환 가능 타입을 정적으로 판정해 LSP 진단을 주는 것. 타입 그래프에 `^T` 순환이 없으면 그 타입의 객체는 순환에
     들지 못한다. Nim ORC에서 프로그래머가 `{.acyclic.}` pragma로 적는 성질을 추론하는 방향이다(11장 4.1의 Nimony 검토
     항목).
   - (b) eval 경계에서 세션의 지역 변수를 root로 mark하는 것. 타입별 런타임 자식 순회가 필요해 지금 구조와 맞지 않는다.
4. last-use 계보와의 수렴. Cyber는 유일 소유에서 출발해 `move` 표기를 지웠고, Perceus는 RC에서 출발해 RC 연산을 지웠다.
   `Slice` 버퍼 재사용(4.8)은 Perceus의 reuse를 텍스트 조사로 근사한 것이다. RC 1 검사(`@isUniqueRef`)와 정적 last-use를
   결합하면 `-ed` 메서드 전반으로 일반화할 수 있는가.

## 9. 이해도 확인 Q&A

### Q1. Cyber의 암시적 move를 "last-use analysis"라 부르면 왜 틀리는가. 같은 프로그램 집합을 받아들이는가?

A: `semaOwn`은 "이 사용이 마지막인가"를 묻지 않는다. `NoCopy` 값을 처음 값으로 전달할 때 move로 처리하고, 뒤에서 이름이
다시 읽히면 그때 오류를 낸다(전진 상태 추적, `src/sema_move.zig:556`). Nim의 `lastReadOf`는 뒤에 읽기가 있으면 copy로
떨어진다.

직선 코드에서는 두 방식이 받아들이는 프로그램이 같다. `NoCopy` 값은 copy로 떨어질 수 없기 때문이다. 차이는 오류를 어디서
내느냐(move 자리 vs 재사용 자리)다.

분기와 반복에서는 같지 않다. Nim은 CFG 위에서 판정한다. Cyber는 고정점 없는 한 번 통과라, 합류에 닿는 분기가 하나라도
변수를 move한 채 끝나면 합류 뒤 그 변수를 죽이고, 반복 본문의 move를 `break` · `return` · 재대입으로 끝나는 길에만
허락한다.

복사 가능한 값은 Cyber에서 항상 복사된다. 그래서 Nim처럼 마지막 읽기를 move로 바꿔 복사를 줄이는 최적화는 없다. 그
역할은 `Slice` 버퍼 재사용(4.8)이 특정 메서드에 한해 텍스트 조사로 한다.

### Q2. 런타임 drop flag 없이 조건부 move를 처리하는 대가는 무엇인가. Rust RFC 320이 버린 길과 어떻게 연결되는가?

A: 대가는 소멸 시점이 블록 끝에서 분기 끝으로 당겨지는 것이다(6.1의 `run(false)`). move하지 않은 분기 끝에 소멸을 넣고
합류 뒤 변수를 죽이기 때문이다(`joinBranchMoves`). `@deinit`에 관찰 가능한 효과가 있으면 의미가 바뀐다. 합류 뒤에 그
변수를 쓰는 코드는 실제로 지나는 경로에서 살아 있어도 거절된다. 합류에 닿는 모든 분기의 끝에서 살아 있을 때만
받는다(4.2.3의 `refill`).

Rust는 RFC 210의 static drop semantics를 "앞당긴 drop 위치가 직관적이지 않다"는 이유로 철회하고 RFC 320의 dynamic drop +
프레임 flag로 갔다. Cyber는 반대로 갔다. 그 결과 런타임에는 flag도 분기도 없다. 대신 sema가 분기마다 상태를 되돌리고
합치는 일과, 반복 · `try`에서 "나중에 채우는 자리"를 예약하는 일을 떠맡았다.

### Q3. borrow 종료를 소스 텍스트로 판정하는 방식은 왜 건전한가. 어떤 가정이 깨지면 불건전해지는가?

A: 이 방식은 가정 하나와 보완 하나에 기댄다. 가정은 "어떤 문장이 지역 변수 `x`를 읽으려면 그 문장 텍스트에 `x`가 단어로
나와야 한다"는 것이다. 보완은 이름 없이 `x`의 borrow에 닿는 길(복사본, 컨테이너, 클로저, `borrow_via` 사슬)을 따로 세는
것이다(`isPointedInto`, 소멸자 있는 지역 변수 제외). 텍스트 매칭은 필드 이름처럼 지역 변수가 아닌 등장에도 맞으므로,
판정은 borrow가 길어지는 쪽이다. 0.5.11부터 주석과 문자열의 글자 부분은 지우고 세는데(`codeText`), 이것은 "지운 부분에
코드가 없다"는 가정을 하나 더한다.

깨지는 경우는 둘이다.

- (1) 이름 없이 지역 변수를 읽는 구문. 템플릿 · 매크로 확장이 그렇다. 그래서 소스가 다른 문장에서는 종료를 멈춘다.
- (2) 컨테이너를 거친 간접 참조를 추적에서 빠뜨리는 것. F-216이 실제 사례다. 처음에 borrow가 없던 컨테이너가 나중에
  자리를 받으면 `isPointedInto`가 건너뛰었다.

(1)은 안전망 'Internal error: the borrow of `x` was ended before this use.'가 컴파일을 멈춰 막는다. (2)는 이름을 통한
읽기가 아니므로 안전망이 잡지 못한다. 그래서 F-216 같은 구멍은 탐침으로만 찾을 수 있다. `codeText`가 코드를 주석 ·
문자열로 잘못 지우는 경우는 (1)과 같은 꼴이라 안전망이 잡는다.

0.5.11부터는 같은 판정이 런타임 표시의 끝도 정한다(4.9.2). 그래서 사용을 놓쳤는데 안전망도 닿지 않는 경로가 있다면,
표시가 일찍 지워지는 쪽으로도 샌다.

### Q4. `&T`로 `int` 필드를 바꾸는 것은 허용하고 `[]int` 필드를 바꾸는 것은 거절하는 근거는? 이 결정으로 잃는 보장은?

A: 기준은 "별칭 불변"이 아니라 "메모리 안전"이다. 관리형이 아닌 값의 대입은 같은 메모리에 제자리로 쓴다. 그래서 그
자리를 가리키는 다른 borrow가 해제된 메모리를 가리키지 않는다. 관리형 값의 교체는 옛 버퍼를 해제하므로 그 버퍼 안을
가리키는 borrow가 매달린다(R6, 규칙 8).

잃는 것은 Rust의 `&T`가 주는 "borrow한 동안 값이 변하지 않는다"는 보장과, 그에 기대는 최적화(`noalias`, 값 재사용)와
추론이다. exclusive borrow `&&T`에는 이 예외가 없어서 `&&T`는 Rust `&mut`과 같은 "별칭 없음"을 약속한다.

### Q5. `scope` 하나로 Rust의 lifetime 매개변수를 대신할 때 표현할 수 없는 시그니처를 둘 들고, 0.4.23의 매개변수 저장 규칙이 그중 무엇을 메우는지 설명하라.

A: 표현할 수 없는 시그니처 둘은 다음과 같다.

- (1) `fn longest<'a>(x: &'a str, y: &'a str) -> &'a str`: 결과가 두 인자 중 하나에 묶이는 경우다. `scope`는 매개변수
  하나에만 붙는다.
- (2) `fn set<'a>(o: &mut Outer<'a>, p: &'a i32)`: 인자의 borrow를 다른 인자가 가리키는 구조체에 저장하는 경우다.

0.4.23은 (2)를 규칙 둘로 메웠다(`lendScopeArg`). 매개변수 뒤의 값에는 `scope` 매개변수가 빌린 것만 넣을 수 있다. 부르는
쪽은 `scope` 인자를 다른 borrow 컨테이너 인자에 넣은 것처럼 검사한다. 함수가 실제로 넣지 않아도 넣은 것으로 보는 과잉
근사다. 본문 요약을 호출 자리로 넘기는 정밀한 안은 검사 순서와 함수 값 때문에 버렸다. (1)은 여전히 표현할 수 없다.

### Q6. 0.5.6이 lambda의 borrow 반환을 금지하지 않고 `scope`를 함수 타입에 실어 보내는 길을 택했다면 무엇이 필요했을까?

A: 함수 값 호출의 결과를 인자에 묶으려면 함수 타입이 "어느 매개변수의 borrow를 돌려주는가"를 담아야
한다(`fn(scope &int) -> scope &int`). 그러면 고차 함수 `map(f fn(scope &T) -> scope &U)` 같은 시그니처에서 호출마다 다른
인자에 묶이는 lifetime 다형성이 생긴다. Rust의 higher-ranked trait bound(`for<'a> Fn(&'a T) -> &'a U`)에 해당하는 개념이
들어오는 것이다. 또 람다 본문을 그 `scope` 매개변수에 비추어 검사하는 경로가 필요하다.

0.5.6은 이 복잡도 대신 "borrow를 돌려주는 것은 이름 있는 `scope` 함수뿐"이라는 작은 규칙을 골랐다. 남은 비용은 표현력
손실이다. borrow를 돌려주는 콜백(예: 키 추출 함수)을 쓸 수 없다.

### Q7. Cyber의 런타임 exclusivity 검사는 Swift SE-0176과 무엇이 같고 무엇이 다른가. 6.9의 `17_alias_direct.cy`가 0.5.10에서 통과한 이유와 6.12의 `22_slice_share_hole.cy`가 0.5.13에서 통과하는 이유를 이 차이로 설명하라.

A: 같은 점은 다음과 같다.

- 지역 변수는 정적으로, 전역 변수와 공유 객체(Swift class, Cyber `^T`) 뒤는 동적으로 검사하는 이원 구조다.
- 접근 표를 스레드마다 둔다.
- 겹치는 접근 가운데 수정이 있으면 멈춘다.
- 접근의 단위가 메모리(속성) 범위다.

다른 점은 무엇을 적느냐다. Swift는 모든 read · modify 접근의 시작과 끝을 적고, 최적화가 증명된 것을 지운다. Cyber는
borrow를 만드는 표면 문법마다 표시 규칙을 따로 둔다.

`17_alias_direct.cy`가 0.5.10에서 통과한 것은 표시가 일찍 지워졌기 때문이다. 0.5.10은 호출 인자와 `for`만 적었고, 지역
변수에 담은 borrow는 그 문장 동안만 적었다. 그래서 `r := &h.xs[0]`은 문장이 끝나면 표에서 사라졌다. 정적 계수는 `r`을
지역 변수 `h`에 묶을 뿐이다. 다른 참조 `h2`를 거친 쓰기를 두 검사가 모두 놓쳤다. 0.5.11이 표시를 `r`의 마지막 사용까지
늘려 닫았다.

`22_slice_share_hole.cy`가 0.5.13에서 통과하는 것은 표시가 아니라 검사 쪽의 빈칸 때문이다. `t`의 표시는 표에 있다.
그러나 쓰기 `id(xs)[0] = ...`의 수신자가 호출 결과라 "검사할 slice를 다시 읽을 수 있는 경로"가 없고, 그래서 검사가
생기지 않는다.

두 경우 모두 Swift라면 접근 자체가 기록 단위라 생기지 않는 틈이다. Cyber의 "문법 꼴마다 규칙" 방식은 꼴을 열거할 때 빠진
자리에 구멍을 남긴다. 두 경우는 이 구조가 같다.

### Q8. 종료 시 순환 검사가 root 탐색 없이 힙을 세는 것만으로 충분한 이유와, 그 논리가 성립하지 않는 실행 형태를 들라.

A: 정상 종료 시점에는 main 블록의 지역 변수와 전역 변수가 모두 소멸했으므로 프로그램 쪽 root가 없다. 그때 힙에 남은
객체는 힙의 다른 객체가 살려 두는 것뿐이므로, 순환이거나 순환에 매달린 것이다. 따라서 개수만 세면 된다(`VM.checkCycles`
→ `check_memory`).

이 논리는 root가 남는 실행에서 성립하지 않는다.

- `persist_main`: 세션의 지역 변수가 다음 eval의 root다.
- 호스트가 값을 들고 있는 eval(`objects_at_eval_start`, `host_retained`).
- 관리 값을 돌려주는 `fn main() -> T`.
- main의 지역 변수 release를 건너뛰는 `single_run`.

이 경우들은 모두 검사를 끈다. 즉 이 기법은 "프로그램 끝"이라는 사건이 있는 배치 실행에서만 쓸 수 있고, 장수 세션에는
다른 수단이 필요하다(8.3의 3).

### Q9. 값 복사 캡처에서 "람다 안 대입은 오류, `&&self` 메서드 호출은 허용"은 일관적인가?

A: 구문을 기준으로 보면 일관적이고, 의미를 기준으로 보면 일관적이지 않다.

대입 금지의 목적은 "바깥 변수가 바뀐다"는 오해(Python의 `nonlocal` 자리)를 막는 것이다. `count += 1`은 바깥 `count`를
바꾸는 것처럼 읽힌다. `acc.add(x)`처럼 복사본에 값을 바꾸는 메서드를 부르는 것은 막지 않는다. 이것도 바뀌는 것은 람다의
복사본이라 같은 오해의 여지가 있지만, 결정 문서는 이것을 명시적으로 허용했다(`project_closure_copy_capture.md` 결정 2).
일관성 기준을 "구문이 바깥 변수를 가리키는 대입처럼 보이는가"로 잡은 것이다. 의미 기준, 곧 복사본이 바뀌는지로 보면 둘은
일관적이지 않다. C++ `[=]`는 `mutable` 없이는 둘 다 막는다(const 멤버 함수만 호출 가능).

## 10. 참고

논문 · 언어 문서

- J.-Y. Girard, "Linear Logic", Theoretical Computer Science 50, 1987.
- P. Wadler, "Linear Types Can Change the World!", IFIP TC 2 Working Conference on Programming Concepts and Methods, 1990.
- D. Walker, "Substructural Type Systems", in Advanced Topics in Types and Programming Languages(ed. B. C. Pierce), MIT
  Press, 2005.
- E. Barendsen, S. Smetsers, "Uniqueness Typing for Functional Languages with Graph Rewriting Semantics", MSCS 6(6), 1996.
- M. Tofte, J.-P. Talpin, "Region-Based Memory Management", Information and Computation 132(2), 1997.
- D. Grossman, G. Morrisett, T. Jim, M. Hicks, Y. Wang, J. Cheney, "Region-Based Memory Management in Cyclone", PLDI 2002.
- D. G. Clarke, J. M. Potter, J. Noble, "Ownership Types for Flexible Alias Protection", OOPSLA 1998.
- H. E. Hinnant, P. Dimov, D. Abrahams, "A Proposal to Add Move Semantics Support to the C++ Language", WG21 N1377, 2002.
- Rust RFC 2094 "Non-lexical lifetimes"; RFC 2025 "Nested method calls"(two-phase borrow); RFC 320 "Non-zeroing dynamic
  drops"; RFC PR #210 "Static drop semantics"(철회); RFC 769 "Sound generic drop", RFC 1238.
- N. D. Matsakis, "An alias-based formulation of the borrow checker", 블로그, 2018(Polonius).
- R. Jung, J.-H. Jourdan, R. Krebbers, D. Dreyer, "RustBelt: Securing the Foundations of the Rust Programming Language",
  POPL 2018.
- R. Jung, H.-H. Dang, J. Kang, D. Dreyer, "Stacked Borrows: An Aliasing Model for Rust", POPL 2020.
- N. Villani, J. Hostert, D. Dreyer, R. Jung, "Tree Borrows", PLDI 2025.
- A. Weiss, O. Gierczak, D. Patterson, A. Ahmed, "Oxide: The Essence of Rust", arXiv:1903.00982(v1 2019-03, v4 2021-10).
- L. Osvald, G. Essertel, X. Wu, L. I. González-Alayón, T. Rompf, "Gentrification Gone Too Far? Affordable 2nd-Class
  Values for Fun and (Co-)Effect", OOPSLA 2016.
- D. Racordon, D. Shabalin, D. Zheng, D. Abrahams, B. Saeta, "Implementation Strategies for Mutable Value Semantics",
  JOT 21(2), 2022.
- Swift Evolution SE-0176 "Enforce Exclusive Access to Memory"(Swift 4.0 구현); swift.org 블로그 "Swift 5 Exclusivity
  Enforcement"(2019, Release 빌드 기본 적용); J. McCall, "Ownership Manifesto", 2017; SE-0377(`borrowing`/`consuming`,
  Swift 5.9), SE-0390(noncopyable struct · enum, Swift 5.9), SE-0446(Nonescapable Types, Swift 6.2).
- D 언어 DIP1000 "Scoped Pointers"; C# 11 ref safety · `scoped`.
- G. E. Collins, "A Method for Overlapping and Erasure of Lists", CACM 3(12), 1960.
- D. F. Bacon, V. T. Rajan, "Concurrent Cycle Collection in Reference Counted Systems", ECOOP 2001.
- S. Ullrich, L. de Moura, "Counting Immutable Beans: Reference Counting Optimized for Purely Functional Programming",
  IFL 2019.
- A. Reinking, N. Xie, L. de Moura, D. Leijen, "Perceus: Garbage Free Reference Counting with Reuse", PLDI 2021.
- Nim 문서 "Nim Destructors and Move Semantics"; E. Ovadia, Vale 블로그 "Generational References"(2021, 2023 개정);
  Lobster 문서 "Memory Management in Lobster"(날짜 없음).
- G. A. Kildall, "A Unified Approach to Global Program Optimization", POPL 1973.
- P. J. Landin, "The Mechanical Evaluation of Expressions", The Computer Journal 6(4), 1964; J. Moses, "The Function of
  FUNCTION in LISP", 1970.
- Go 블로그 "Go Slices: usage and internals".

저장소

- 결정: `docs/decisions/project_borrow_model.md`, `project_last_use.md`, `project_alias_exclusivity.md`(2026-12-09 ~
  12-22의 절이 4.9의 근거), `project_const_span.md`, `project_spawn_globals.md`, `project_eval_order.md`,
  `project_program_deinit_order.md`, `project_mid_ir.md`, `project_ref_cycles.md`, `project_closure_copy_capture.md`,
  `project_partial_move.md`, `project_map_place.md`, `project_span_arg.md`, `project_slice_append_aliasing.md`,
  `project_array_append_move.md`, `project_generator_borrow_params.md`, `project_spawn_result_ownership.md`,
  `project_print_view.md`, `project_direction.md`.
- 이력: `docs/history/ownership_memory.md`.
- 릴리스: `docs/releases/0.4.4.md`, `0.4.15.md` ~ `0.4.18.md`, `0.4.23.md`, `0.5.0.md`, `0.5.6.md` ~ `0.5.9.md`,
  `0.5.11.md` ~ `0.5.13.md`, `0.5.14.md`(N-124 · N-133 · N-134).
- 매뉴얼: `docs/docs.md`의 "Moving", "Borrows", "Exclusive borrows", "Changing a borrowed place through another name",
  "Cycle detection", "Closures".
- 테스트: `src/test/memory/`(488개. borrow_* · move_* · partial_move_* · span_* · slice_reuse_* · ref_cycle_panic,
  0.5.11 뒤의 alias_* 126개 · slice_share* 17개 · undef_local*), `src/test/core/map_place*.cy`. adade453의 behavior 시험
  전체가 통과한다.
- 재현: `docs/study/repro/n43_trait_span_for.cy`, `n56_call_slice_write.cy`(8.1).
- 관련 장: [03 의미 분석과 IR](03-sema-and-ir.md), [07 코루틴과 동시성](07-coroutines-concurrency.md), [11 설계 원칙
  검토](11-design-principles-review.md) 2절.
