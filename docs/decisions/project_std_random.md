# 표준 모듈 `random` (0.5.1)

상태: 구현됨(2026-11-29). 사용자(2026-11-29): "let's plan to make random module. then that release 0.5.1 version."
메모리 규칙대로 Rust · Zig · Nim · Python을 1차 자료로 비교했다(아래 출처). 정한 것은 아래 "결정" 절에 있다.

## 도입 전 상태

- `math.random() -> float`만 있었다(0.5.1에서 삭제). Zig 바인딩(`src/std/math.zig` `random`)이
  `std.Random.DefaultPrng`(Xoshiro256++)를 쓰고, 첫 호출에 `std.Io.random`으로 시드를 만든다.
- 생성기는 프로세스에 하나뿐인 전역 변수 `pub var rand`다. 같은 프로세스의 VM들과 `spawn` 스레드가 잠금 없이 같이
  쓴다(데이터 경합).
- 시드를 줄 방법이 없어 같은 결과를 다시 낼 수 없다.
- 정수 범위 · `choice` · `shuffle` · 정규분포가 없다. 그래서 스크립트가 `int(math.random() * n)`처럼 쓰는데, 결과가
  편향되고 경계에서 실수하기 쉽다.
- 쓰는 곳은 `examples/coin_flip.cy`, `examples/hello.cy`, 매뉴얼의 예 셋(Hello World, `use m 'math'`, `use *`, REPL),
  `src/test/modules/math.cy`다.
- numpy 같은 배열 모듈(`project_std_ndarray_todo.md`)이 이 모듈 위에 선다.

## 비교 (2026-11-29 조사)

출처: https://docs.python.org/3/library/random.html , https://docs.python.org/3/library/secrets.html , CPython
`Lib/random.py`; https://docs.rs/rand/0.9.5/rand/ , `src/distr/uniform_int.rs`,
https://rust-random.github.io/book/crate-reprod.html ;
https://codeberg.org/ziglang/zig/src/branch/master/lib/std/Random.zig , `Random/Xoshiro256.zig`, `lib/std/Io.zig`(GitHub
저장소는 2025-11-27에 멈춘 미러); https://nim-lang.org/docs/random.html , `lib/pure/random.nim`.

| | Python | Rust `rand` 0.9 | Zig `std.Random` | Nim `std/random` |
| --- | --- | --- | --- | --- |
| 기본 생성기 | Mersenne Twister(624 × 32비트) | `ThreadRng` = ChaCha12, OS 엔트로피로 주기적 재시드 | 없음(값으로 만든다). `DefaultPrng` = Xoshiro256++, `DefaultCsprng` = ChaCha8 | xoroshiro128+ |
| 암묵 생성기 | 모듈 함수 = 숨은 `Random` 인스턴스의 메서드, 스레드 안전 | 스레드 로컬 `rand::rng()` | 없음 | 전역 변수 `state`, "not thread-safe" |
| 기본 시드 | OS 난수(`os.urandom`) | OS | 호출자 | 고정 상수("always starts in the same state"), `randomize()`로 OS |
| 시드 | `seed(a)`(int · str · bytes), `getstate` · `setstate` | `seed_from_u64`, `from_seed([u8; N])` | `init(u64)`, SplitMix64로 상태를 채움 | `initRand(int64)`, `randomize(seed)` |
| 시드 스트림 안정성 | `random()`만 보장, 나머지 "subject to change" | `StdRng` · `SmallRng`는 "non-portable", 재현은 `rand_pcg` 등 고정 알고리즘 crate로 | 언급 없음 | 보장 없음, `initRand`가 한 번 바뀜 |
| float [0, 1) | 53비트 `(a*2^26+b)/2^53` | 53비트 곱셈 | 52비트 가수 + clz 지수(모든 값을 덮음) | 52비트 비트 조립 - 1.0 |
| 정수 범위 | `randrange` 배타, `randint` 포함, 비트마스크 거부 | `random_range(a..b)` · `a..=b`, 편향 1/2^64 이하(Canon), `Uniform`은 Lemire | `intRangeLessThan` 배타, `intRangeAtMost` 포함, Lemire | `rand(a..b)` 포함, 거부 20회 뒤 `mod`(편향 남음) |
| bool | 없음 | `random_bool(p)`, `random_ratio` | `boolean()` | `rand(bool)` |
| choice | `choice`(빈 것은 `IndexError`) | `choose -> Option` | 없음 | `sample(a)`(빈 것은 assert) |
| shuffle | `shuffle` | `shuffle`, `partial_shuffle` | `shuffle` | `shuffle` |
| 가중치 | `choices(weights, k)` | `choose_weighted`, `WeightedIndex` | `weightedIndex` | `sample(a, cdf)` |
| 비복원 추출 | `sample(pop, k)` | `choose_multiple` | 없음 | 없음 |
| 분포 | gauss · normal · expo · triangular · beta · gamma ... | 별도 crate `rand_distr` | `floatNorm` · `floatExp`(ziggurat) | `gauss` |
| 보안 난수 | 별도 모듈 `secrets`(`token_hex` ...) | 기본 생성기가 CSPRNG, `OsRng` | `Io.random` · `Io.randomSecure` | 별도 모듈 `std/sysrand` |
| 잘못된 인자 | 예외(`ValueError` · `IndexError`) | 빈 범위 panic, `choose`는 `Option` | `assert`(ReleaseFast에서 UB) | `assert` |

배울 점:

- 스크립트 언어(Python · Nim)는 모듈 함수로 바로 쓰게 하고, 시스템 언어(Rust · Zig)는 생성기 값을 들게 한다. 둘 다
  필요하다. 짧은 스크립트는 `random.int(1..=6)`으로 쓰고, 재현이 필요한 시험 · 시뮬레이션은 시드를 준 생성기 값을 쓴다.
- 넷 다 시드 스트림을 보장하지 않거나 약하게 보장한다. 생성기를 Zig std에 맡기면 Zig를 올릴 때 스트림이 조용히 바뀔 수
  있다.
- 정수 범위의 편향은 Lemire 방식으로 없앤다(Rust `Uniform`, Zig). Nim의 "20회 뒤 `mod`"는 따르지 않는다.
- 보안 난수는 이름부터 갈라 둔다(Python `secrets`, Nim `sysrand`).

## 제안

이름은 `random`이고 `use random`으로 쓴다. 계산과 OS 엔트로피만 쓰므로 CLI 로더와 라이브러리 기본 로더 둘 다에 넣는다.

생성기:

- 알고리즘은 Xoshiro256++(상태 4 × 64비트)이고, 정수 시드는 SplitMix64로 펼친다. Zig `DefaultPrng`와 같은 알고리즘이지만
  이 저장소의 Zig 코드로 따로 둔다.
- 시드 스트림(`next`, `float`, `int`, `shuffle`, `choice`의 결과)을 매뉴얼의 약속으로 삼는다. 바꾸면 릴리스 노트의
  호환성 절에 적는다. 기준값은 Xoshiro256++ · SplitMix64 참조 C 구현의 출력으로 테스트에 박는다.
- float은 `(next >> 11) * 2^-53`이고 범위는 [0, 1)이다. 정수는 나눗셈이 거의 없는 Lemire 방식으로 뽑아 편향이 없다.

API(모듈 함수 = 암묵 생성기, 같은 이름의 `Rng` 메서드):

| 함수 | 뜻 | 잘못된 인자 |
| --- | --- | --- |
| `float() -> float` | [0, 1) | |
| `uniform(lo float, hi float) -> float` | [lo, hi) | `lo > hi` 또는 유한하지 않으면 panic |
| `int(r Range) -> int` | `int(0..n)`, `int(1..=6)` | 빈 범위 panic: 'The range 5..5 is empty.' |
| `chance(p float) -> bool` | 확률 `p`로 `true` | `p`가 [0, 1] 밖이면 panic |
| `choice(xs []T) -> ?T` | 원소 하나, 비면 `none` | |
| `shuffle(xs &&[]T)` | 제자리 Fisher-Yates | |
| `normal(mean float, sd float) -> float` | 정규분포(Marsaglia polar) | `sd < 0` panic |
| `seed(n int)` | 암묵 생성기를 다시 시드 | |

- `Rng`: `random.Rng(42)`는 시드를 준 생성기이고, `random.Rng()`는 OS 엔트로피로 시드한다. 메서드는 위 표와 같고
  `next() -> r64`와 `seed(n)`이 더 있다. 복사하면 같은 스트림이 둘이 되므로 `NoCopy`로 둔다(메서드 수신자 `&&Rng`).
- 모듈에는 암묵 생성기를 OS 엔트로피로 다시 시드하는 `seed_os()`도 있다.
- 암묵 생성기는 스레드마다 하나이고, 처음 쓸 때 OS 엔트로피로 시드한다. VM끼리, `spawn` 스레드끼리 섞이지 않는다.
- panic은 프로그래머 오류(빈 범위, 확률 범위 밖)에만 쓴다. 빈 시퀀스의 `choice`는 `?T`로 알린다(`pop() -> ?T`,
  `index -> ?int`와 같은 꼴).
- `shuffle`이 `[&]T`가 아니라 `&&[]T`를 받는 이유: span `[&]T`를 거쳐 관리형 원소(`str` 등)를 바꾸는 것은 컴파일
  오류다(F-221). `Array` 오버로드는 두지 않는다(아래 "구현").

1차에서는 다음을 뺀다(2차 후보).

- 가중치 선택(`weighted(weights [&]float) -> int`)
- 비복원 추출 `sample(xs, k)`
- 지수 · 감마 등 분포
- `bytes(n)`
- 상태 저장 · 복원

## 구현 메모

- 스레드별 상태의 자리: Cyber `global`이 `spawn` 스레드에서 어떻게 보이는지부터 확인한다. 스레드마다 따로가 아니면 Zig
  쪽 `Thread`에 상태를 둔다(`vm.h`의 `ZVM` 패딩 주의는 `VM` 구조체에만 해당).
- 핫 경로: `next`와 정수 범위는 Zig 바인딩으로 둔다. VM 루프가 원소당 약 16 ns인데, Cyber로 짜면 호출 한 번에 비트
  연산이 수십 개 든다. `shuffle` · `choice`는 Cyber로 쓰고 `int`를 부른다.
- 시험할 것:
  - 참조 출력 기준값
  - 범위 경계(`int.min..int.max` 근처, 길이 1)
  - 카이제곱 대략 검사(고정 시드라 결정적)
  - `spawn` 스레드의 독립성
  - 기존 `src/test/modules/math.cy`
- 문서: 매뉴얼 새 절, `docs/api.json`, `docs/releases/unreleased.md`, tars-agent 프롬프트 · 스펙(메모리 규칙)을 고친다.
  예제 `coin_flip.cy` · `hello.cy`는 `random`을 쓰도록 바꾼다.

## 결정 (사용자, 2026-11-29)

"agree all of 4. 가중치, 샘플 작업은 array(nd) 쪽 할 때 다시 검토. 보안 난수도 이번 작업에 포함. 같은 시드는 같은 수열.
기존 random 함수는 이동 안내 오류 내기"

1. `math.random()`은 지우고 이동 안내 오류를 낸다(권고와 다름). `sema_hint.zig`의 `moved_module_syms`에 한 줄을 더한다:
   'Cannot find the symbol `random` in `math`. Use `random.float` from `use random`.' 0.5.1의 호환성 절에 적는다.
2. 같은 시드는 같은 수열을 낸다. 이것을 매뉴얼의 약속으로 둔다.
3. 보안 난수 `secure_bytes(n)` · `secure_int(r)` · `token_hex(n)`을 넣는다.
4. 1차 API는 제안 표 그대로다. 가중치 선택 · `sample`은 배열 모듈(`project_std_ndarray_todo.md`) 때 다시 본다.

## 구현 (2026-11-29)

- `src/std/random.zig`: SplitMix64 · Xoshiro256++ · Lemire · 53비트 float · polar · `randomSecure`를 구현한다.
  바인딩마다 함수가 둘이다. `t_*`는 스레드의 생성기를 쓰고, 나머지는 `Rng`의 상태 span `[&]int`를 첫 인자로 받는다.
- 스레드의 상태는 `cy.Thread.rng`(`?[4]u64`)다. 처음 쓸 때 `std.Io.random`의 64비트를 SplitMix64로 펼쳐 채운다. Cyber
  `global`은 `spawn` 스레드와 공유되므로(scratchpad에서 확인) 쓰지 않았다.
- `src/std/random.cy`: 인자 검사(panic), `choice` · `shuffle`, `secure_int`, `token_hex`가 있다. `shuffle`은
  Fisher-Yates를 Cyber로 쓴 것이고 정수는 `range_`로 뽑는다. `secure_int`는 2^64 아래의 `n`의 배수로 거부 표본을 쓴다.
- 모듈 안에서 `int` · `float`는 이 모듈의 함수다. 처음에 `fn float() -> float`가 컴파일러를 죽였다(F-223). 타입을
  `core.int` · `core.float`로 적어 피했더니 그 이름이 `docs/api.json` · `cyber doc` · hover의 시그니처에 드러났다.
  그래서 우회 대신 언어 규칙을 더했다.
  - 규칙: builtin 타입 이름을 가진 함수는 타입 자리에서 그 builtin 타입을 가리킨다. 다른 이름(`fn foo() -> foo`)은
    오류다. 같은 모듈의 `int.max` 같은 식은 여전히 함수를 가리킨다.
  - 구현: `cte.builtinTypeOverFunc`를 타입을 기대하는 `evalExpr`과 `deriveCtExprType`이 쓴다. 값도 받는 연산자 `^T` ·
    `!T` · `E!T`의 피연산자는 `evalTypeOperand`가 맡는다(N-23).
- `shuffle(xs &&[]%T)`의 타입 추론이 안 됐다(F-224, `.ex_borrow` 분기를 더해 수정). `Array` 오버로드는 같은 시그니처라는
  오류가 나고, `AsSpan[%T]`는 추론되지 않는다(F-225). 그래서 `choice` · `shuffle`은 `[]T`만 받는다.
- 기준값은 `src/test/modules/random.cy`에 박았다. 시드 0 · 42 · -1의 `next`와 시드 42의 float은 참조 C
  코드(scratchpad에서 `cc`로 빌드)와 맞췄다. 시드 7의 `int` · `uniform` · `normal` · `shuffle` · `choice`는 Python으로
  다시 짠 알고리즘과 맞췄다.
- 등록한 곳은 `compiler.zig`(라이브러리 기본 로더) · `cli.zig` · `capi.zig` · `cyber.h`(`cl_mod_bind_random`) ·
  `doc_cli.zig` · `docs/gen-api-json.cy` · `docs/gen-docs.cy`다.

## 처음 제안할 때의 질문

1. `math.random()`을 어떻게 할지. 남기고 `random` 모듈의 암묵 생성기로 돌리는 안(권고, 패치 릴리스라 깨지 않는다)과,
   지우고 '`math.random` moved to `random.float`' 오류를 내는 안이 있다.
2. 시드 스트림을 매뉴얼의 약속으로 둘지(권고), Rust처럼 "바뀔 수 있음"으로 둘지.
3. 보안 난수(`random.secure_bytes(n)`, `token_hex(n)` 같은 것)를 0.5.1에 넣을지, 뒤로 미룰지. 권고는 에이전트가 토큰을
   만들 일이 있으면 넣고, 없으면 뒤로 미루는 것이다.
4. 1차 API 범위가 위 표로 충분한지. 가중치 선택과 `sample`을 1차에 넣을지.

## 가중치 선택 · 비복원 추출 (0.5.18, 2026-12-30)

위 결정 4에서 미룬 두 함수를 배열 모듈 `numeric` 작업 때 넣었다(`00a56301`). 모듈 함수와 `Rng` 메서드에 모두 있다.

- `weighted(weights [&]float) -> int`: 가중치에 비례해 인덱스를 고른다. 누적합을 선형 탐색하므로 호출마다 O(n)이다. 음수 ·
  유한하지 않은 가중치, 0보다 큰 가중치가 없음, `float`를 넘는 합은 panic한다.
- `sample(xs []T, k int) -> []T`: 서로 다른 자리의 원소 `k`개를 무작위 순서로 돌려준다. 리스트를 복사해 Fisher-Yates의 앞
  `k`단계를 돌리므로 O(n)이고 원본은 바뀌지 않는다. `k < 0`이거나 길이보다 크면 panic한다.

## `uuid7` · `uuid5` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.9.

### 비교

| | v7 | v7의 같은 밀리초 | v5 | v5 인자 순서 |
| --- | --- | --- | --- | --- |
| Python 3.14 | `uuid.uuid7()` | 42비트 카운터(RFC 9562 6.2 방법 1), 넘치면 시각을 올림 | `uuid.uuid5(ns, name)` | namespace, name |
| Bun | `Bun.randomUUIDv7(encoding?, timestamp?)` | 문서에 단조성 설명이 없다 | `Bun.randomUUIDv5(name, ns)` | name, namespace |
| Rust `uuid` | `Uuid::now_v7()` | 카운터(크레이트 안의 문맥) | `Uuid::new_v5(&ns, name)` | namespace, name |
| Node | 없음(`crypto.randomUUID`는 v4) | | 없음 | |
| Zig · Nim | std에 없음 | | | |

### 정한 것

1. `random`에 둔다. 모듈 함수만 두고 `Rng` 메서드는 두지 않는다(`uuid4`처럼 보안 소스를 쓰고, `uuid5`는 난수가 아니다).
2. `uuid7`의 꼴은 Python 3.14와 같다: 48비트 Unix 밀리초, 버전, 42비트 카운터(12비트 + 변형 + 30비트), 보안 난수
   32비트. 새 밀리초는 카운터를 2^41 아래의 난수로 시작해 올라갈 자리를 남긴다. 같은 밀리초이거나 시계가 뒤로 가면
   카운터를 1 올리고, 42비트를 넘으면 마지막 시각을 1 ms 올린다. 상태는 `random.zig`의 전역 변수이고 `std.Io.Mutex`가
   지킨다. 그래서 한 프로세스의 UUID는 스레드를 넘어서도 늘 커진다. 문자열 비교 순서도 같다(소문자 16진수, 고정 길이).
3. 타임스탬프를 넘겨받는 꼴(Bun의 `timestamp`)은 두지 않았다. 단조성이 깨진다.
4. `uuid5(namespace str, name str)`: 인자 순서는 RFC · Python · Rust를 따른다. SHA-1은 `random.zig`에서 Zig
   `std.crypto`로 계산한다(`random`이 `hash`를 쓰지 않게). namespace는 36자 UUID이고 16진수 대소문자를 다 받는다. 다른
   꼴은 panic이다. namespace는 대개 상수라 오류 처리보다 바로 알리는 편이 낫다.
5. `uuid3`(MD5)는 두지 않았다. RFC 9562가 v5를 권한다.
6. 바인딩 선언은 파일 앞이 아니라 uuid 함수 옆에 둔다. 앞에 두면 panic 시험의 trace 줄(`random:111` 등)이 밀린다.

### 확인

- `modules/random.cy`: RFC 9562 A.4의 `uuid5(ns_dns, 'www.example.com')`, Python의 값 둘, 대문자 namespace, 버전 ·
  변형 · 꼴, `uuid7`의 시각이 전후 `time.now()` 사이, 2000개 연속 증가, 두 스레드의 1000개가 모두 다르고 각자 증가.
- `modules/random_uuid5_namespace_panic.cy`: 잘못된 namespace의 panic.
