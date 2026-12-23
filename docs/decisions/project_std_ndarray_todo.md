# numpy 같은 배열 모듈 (조사, 할 일)

상태: 언어 준비 끝(2026-12-21), 모듈 미착수. 비교 검토와 준비 상태는 `project_std_ndarray_survey.md`. 아래 "정할 것"과 `Range` step은
사용자가 0.6 이후로 미뤘다(2026-12-21). 처음 상태: 조사만 함, 미착수. 2026-11-28 사용자: "python의 numpy 같은 모듈을 만들기 위해 필요한게 무엇인지 알아보자. 이 모듈은 0.6
릴리즈에 탑재해 보려고 해." 2026-11-29 사용자: "save it todos we will do it later". 시작할 때 아래 "정할 것"부터 묻고, 메모리 규칙대로
Python numpy · Rust `ndarray` · Zig · Nim `Arraymancer` 비교 문서(`project_std_<name>.md`)를 먼저 쓴다.

## 측정 (2026-11-28, `zig-out/bin/cyber`, arm64 macOS)

원소 1천만 개 `[]float`의 제곱합.

| 방식 | 시간 | 원소당 |
| --- | --- | --- |
| `for 0..n |i|: s += xs[i] * xs[i]` | 0.163 s | 약 16 ns |
| `for xs |x|` | 0.192 s | 약 19 ns |
| Python 순수 루프 | 0.80 s | 약 80 ns |
| numpy `a @ a` | 재지 못함(일반적으로 원소당 1 ns 미만) | |

판단: 원소 연산은 Cyber 코드가 아니라 Zig 바인딩 커널이어야 한다.

## 있는 기반

- 연산자 메서드 `+ - * / % **`, 왼쪽이 스칼라인 `2.0 * a`는 모듈 수준 연산자 함수(`project_operator_lookup.md`), 수 피연산자 대칭
  승격(`project_number_operands.md`).
- 복합 대입 메서드(`fn (&&Slice[]) `+=``, `src/builtins/core.cy`).
- 제네릭 · `#if T == float` 분기, `math`의 `Vec2[T]` · `Mat4[T]`.
- `[&]T` span이 Zig에 `{ptr, len}` extern struct로 복사 없이 넘어간다(`src/std/os.zig`의 `cmdRun`).
- 모듈 등록 꼴: `src/std/math.zig`의 `cl_mod_bind_*` + 함수 표, `src/cli.zig` · `src/compiler.zig`의 모듈 표.
- 슬라이스 버퍼는 `new_slice_buffer`로 메모리 상한 회계를 거친다.
- 람다의 값 캡처(`project_closure_copy_capture.md`)로 `apply(|x| x > limit)` 꼴이 된다.
- 방향 결정과 충돌하지 않는다: `project_planned_features.md`는 언어 차원의 SIMD 벡터 타입을 뺐고 런타임 안의 SIMD는 그대로다.
  배열은 라이브러리 타입, SIMD는 Zig 커널 안.

## 빠진 것

언어 · 컴파일러:

1. 다차원 인덱스 `a[i, j]`: 파서는 인자 여럿을 받지만 sema가 'Unsupported array expr.'(`src/sema_access.zig` `semaIndexExpr`,
   `src/sema_assign.zig`). 인자 여럿의 `@index` · `@set_index` · `@index_addr`, 범위와 정수가 섞인 `a[1..3, 0]`의 `@slice` · `Range`.
2. 원소별 비교: `< <= > >=`는 왼쪽 타입 메서드만, `==`는 core `@eq`. 마스크를 돌려주는 비교는 `a.lt(b)` 메서드로 둘지 연산자의
   반환 타입을 열지. `<`가 `bool` 아닌 타입을 돌려줄 수 있는지는 확인 안 함.
3. 2차원 리터럴 `{{1, 2}, {3, 4}}`가 `@init_sequence`로 들어오는지 시험.
4. 융합: `a * b + c`의 임시 배열. Julia 검토(`docs/study/11-design-principles-review.md` 3.3.3)의 "점 broadcast는 대상 타입이 없어
   가져오지 않음" 판정을 배열 타입이 생기면 다시 본다.

런타임 · 모듈:

5. Zig 커널: 원소별 연산, 축별 합 · 평균 · 최대최소, 내적, 행렬곱, ufunc(`sqrt` · `exp` ...). `src/simd.zig` · `@Vector`.
6. 메모리 배치: shape · strides · offset 뷰(numpy · `ndarray`) 대 연속 버퍼만. 뷰는 빌림 모델(F-221, `[&]T` 쓰기 제약)과 맞춰야 한다.
7. BLAS: `#[extern]` + TCC FFI는 `deny_ffi` · `-Dffi=false`에서 막힘. 순수 Zig 권고.
8. 난수: 이미 있는 `random` 모듈(`src/std/random.zig`, `project_std_random.md`)을 쓴다.
9. 입출력: CSV · `.npy` 범위.
10. 출력: `Display`, `float.fmt({digits=...})`로 열 맞춤.

## 순서 제안

1. 비교 검토 문서.
2. 언어 변경: 다중 인자 인덱스 훅, 원소별 비교 방식.
3. 1차 범위(0.6): `float` 1 · 2차원, 원소별 산술 + 스칼라 broadcast, 축별 축약, 행렬곱, 슬라이스 뷰, 출력.
4. 뒤로: N차원 일반 broadcast, 마스크 · fancy 인덱싱, 분해(LU · QR · SVD), 정수 dtype.

## 정할 것 (사용자)

- 용도: 데이터 처리 스크립트(CSV 통계)인지 에이전트 루프의 수치 계산인지. 범위가 달라진다.
- 차원: 2차원까지 대 N차원.
- 외부 BLAS 허용 여부.
- 모듈 이름: `array` · `nd` · `num` 등.
