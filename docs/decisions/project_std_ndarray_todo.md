# numpy 같은 배열 모듈 (조사, 할 일)

상태: 구현됨(2026-12-30). 모듈 이름은 `nd`에서 `numeric`으로 바꿨다(설계 문서 12절). 설계는 `docs/specs/2026-12-29-nd-array-design.md`, 비교 검토는
`project_std_ndarray_survey.md`에 있다. 아래 "정할 것"은 사용자가 2026-12-29에 정했다: 데이터 처리 스크립트, 1 · 2차원(확장
가능), 순수 Zig 커널, 모듈 이름 `nd`.

처음 상태는 "조사만 함, 미착수"였다. 사용자의 말은 다음과 같다.

- 2026-11-28: "python의 numpy 같은 모듈을 만들기 위해 필요한게 무엇인지 알아보자. 이 모듈은 0.6 릴리즈에 탑재해 보려고
  해."
- 2026-11-29: "save it todos we will do it later".

시작할 때는 아래 "정할 것"부터 묻는다. 그리고 메모리 규칙대로 Python numpy, Rust `ndarray`, Zig, Nim `Arraymancer`를
비교한 문서(`project_std_<name>.md`)를 먼저 쓴다.

## 측정 (2026-11-28, `zig-out/bin/cyber`, arm64 macOS)

원소 1천만 개짜리 `[]float`의 제곱합을 쟀다.

| 방식 | 시간 | 원소당 |
| --- | --- | --- |
| `for 0..n |i|: s += xs[i] * xs[i]` | 0.163 s | 약 16 ns |
| `for xs |x|` | 0.192 s | 약 19 ns |
| Python 순수 루프 | 0.80 s | 약 80 ns |
| numpy `a @ a` | 재지 못함(일반적으로 원소당 1 ns 미만) | |

판단: 원소 연산은 Cyber 코드가 아니라 Zig 바인딩 커널이 해야 한다.

## 있는 기반

- 연산자 메서드 `+ - * / % **`가 있다. `2.0 * a`처럼 왼쪽이 스칼라인 식은 모듈 수준 연산자 함수로
  쓰고(`project_operator_lookup.md`), 수 피연산자는 대칭으로 승격된다(`project_number_operands.md`).
- 복합 대입 메서드가 있다(``fn (&&Slice[]) `+=` ``, `src/builtins/core.cy`).
- 제네릭과 `#if T == float` 분기가 있고, `math`에 `Vec2[T]` · `Mat4[T]`가 있다.
- `[&]T` span이 Zig에 `{ptr, len}` extern struct로 복사 없이 넘어간다(`src/std/os.zig`의 `cmdRun`).
- 모듈을 등록하는 꼴이 정해져 있다. `src/std/math.zig`의 `cl_mod_bind_*`와 함수 표, `src/cli.zig` · `src/compiler.zig`의
  모듈 표를 따른다.
- slice 버퍼는 `new_slice_buffer`로 메모리 상한 회계를 거친다.
- 람다가 값을 캡처하므로(`project_closure_copy_capture.md`) `apply(|x| x > limit)` 꼴을 쓸 수 있다.
- 방향 결정과 충돌하지 않는다. `project_planned_features.md`는 언어 차원의 SIMD 벡터 타입을 뺐고 런타임 안의 SIMD는
  그대로 두었다. 배열은 라이브러리 타입이고 SIMD는 Zig 커널 안에 있다.

## 빠진 것

언어 · 컴파일러:

1. 다차원 인덱스 `a[i, j]`. 파서는 인자 여럿을 받지만 sema가 'Unsupported array expr.'를 낸다(`src/sema_access.zig`
   `semaIndexExpr`, `src/sema_assign.zig`). 인자를 여럿 받는 `@index` · `@set_index` · `@index_addr`와, `a[1..3, 0]`처럼
   범위와 정수가 섞인 인덱스를 위한 `@slice` · `Range`가 필요하다.
2. 원소별 비교. `< <= > >=`는 왼쪽 타입의 메서드만 찾고, `==`는 core `@eq`다. 마스크를 돌려주는 비교를 `a.lt(b)`
   메서드로 둘지 연산자의 반환 타입을 열지 정해야 한다. `<`가 `bool`이 아닌 타입을 돌려줄 수 있는지는 확인하지 않았다.
3. 2차원 리터럴 `{{1, 2}, {3, 4}}`. `@init_sequence`로 들어오는지 시험해야 한다.
4. 융합. `a * b + c`는 임시 배열을 만든다. Julia 검토(`docs/study/11-design-principles-review.md` 3.3.3)는 "점
   broadcast는 대상 타입이 없어 가져오지 않음"으로 판정했는데, 배열 타입이 생기면 이 판정을 다시 본다.

런타임 · 모듈:

5. Zig 커널: 원소별 연산, 축별 합 · 평균 · 최대최소, 내적, 행렬곱, ufunc(`sqrt` · `exp` ...). `src/simd.zig`와
   `@Vector`를 쓴다.
6. 메모리 배치: shape, strides, offset을 두는 뷰(numpy · `ndarray`)와 연속 버퍼만 두는 쪽 가운데서 고른다. 뷰는 borrow
   모델과 맞춰야 한다(F-221, `[&]T` 쓰기 제약).
7. BLAS: `#[extern]`과 TCC FFI로 부르는 길은 `deny_ffi` · `-Dffi=false`에서 막힌다. 순수 Zig를 권고한다.
8. 난수: 이미 있는 `random` 모듈(`src/std/random.zig`, `project_std_random.md`)을 쓴다.
9. 입출력: CSV와 `.npy`를 어디까지 다룰지 정한다.
10. 출력: `Display`를 구현하고 `float.fmt({digits: ...})`로 열을 맞춘다.

## 순서 제안

1. 비교 검토 문서.
2. 언어 변경: 다중 인자 인덱스 훅, 원소별 비교 방식.
3. 1차 범위(0.6): `float` 1 · 2차원, 원소별 산술과 스칼라 broadcast, 축별 축약, 행렬곱, slice 뷰, 출력.
4. 뒤로 미루는 것: N차원 일반 broadcast, 마스크 · fancy 인덱싱, 분해(LU · QR · SVD), 정수 dtype.

## 정할 것 (사용자)

- 용도: 데이터 처리 스크립트(CSV 통계)인지 에이전트 루프의 수치 계산인지. 이에 따라 범위가 달라진다.
- 차원: 2차원까지인지 N차원인지.
- 외부 BLAS를 허용할지.
- 모듈 이름: `array` · `nd` · `num` 등.
