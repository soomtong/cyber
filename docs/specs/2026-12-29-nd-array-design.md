# `numeric` 배열 모듈 설계

작성일 2026-12-29. 상태: 7절을 사용자가 권고대로 확정했다(2026-12-29). 네 단계를 모두 구현했다(8 ~ 11절). `int` · `f32` 원소와 `take`를 더했다(13절).

앞선 문서: `docs/decisions/project_std_ndarray_todo.md`(조사), `project_std_ndarray_survey.md`(numpy · Rust `ndarray` ·
Arraymancer · Zig 비교), `project_index_multi.md`(여러 인덱스).

## 1. 목표와 정해진 것

사용자가 정한 것(2026-12-29):

- 용도는 데이터 처리 스크립트다. CSV를 읽어 열별 통계와 변환을 하는 일이 먼저이고, 행렬곱은 기본만 둔다.
- 차원은 1 · 2차원이고, 나중에 N차원으로 넓힐 수 있게 rank를 타입에 둔다.
- 커널은 순수 Zig로만 쓴다. 외부 BLAS는 쓰지 않는다.
- 모듈 이름은 `numeric`이다. 처음에는 `nd`였고 타입은 `Nd`였다. 2026-12-30에 사용자가 바꿨다(아래 12절).

1차 범위 밖: N차원, rank가 다른 암시적 broadcast, 정수 배열로 고르기(fancy 인덱스), `f32` · `int` 원소의 산술, 분해(LU ·
QR · SVD), 이름 있는 열(데이터프레임), `.npy`, 커널 안의 스레드.

쓰는 모습(목표 코드, 아직 돌지 않는다):

```cy
use csv
use numeric

rows := csv.parse(text)!
m := numeric.from_rows(rows[1..], {blank: numeric.nan})!   -- 빈 칸은 NaN
km := m[.., 1]
print(m.mean({axis: 0}))                                   -- 열마다의 평균
print(km[km > 5.0].median())
z := (km - km.mean()) / km.std()
```

## 2. 확인한 것 (2026-12-29)

Cyber만으로 쓴 프로토타입을 Debug CLI(`521a22ac`)로 돌렸다.

| 가정 | 결과 |
| --- | --- |
| `NdArray[T Any, const N int]`, `[N]int` 필드, `#[cond=N == 2]` 메서드, 반환 타입 `NdArray[T, N - 1]` | 됨 |
| `type Matrix = NdArray[float, 2]` alias, `&numeric.NdArray[%T, 2]` 추론 | 됨 |
| `m[r, c]`, `m[.., 1]`, `m[1, 1..]`, `m[0, ..] = 9.0`, `m[0, 1] += 3.0`, `v[..2] = 7.0` | 됨 |
| 뷰에 쓰면 원본이 바뀜(`c := m[.., 1]` 뒤 `c += 1.0`) | 됨 |
| `{{1, 2}, {3, 4}}` 리터럴(`@init_sequence`, 정수 리터럴도 `float`로) | 됨 |
| `v > 1.0`이 `NdArray[bool, 1]`, `v[v > 1.0]` | 됨 |
| `if m[.., 0] > 0.0:` | 컴파일 오류 'Expected type `bool`, found `NdArray[bool, 1]`.' numpy의 실행 시간 오류보다 낫다 |
| `spawn`으로 넘기기 | 됨(인자로 넘긴 `Matrix`의 합) |
| rank가 틀린 `m[1]` | 컴파일 오류 '`NdArray[float, 2]` takes 2 indexes in `[]`, found 1.' |

설계를 바꾸는 사실:

1. `*`의 오버로드가 `T`와 `&Self` 둘이면 `v * 2`가 'Cannot apply `*` to `NdArray[float, 1]` and `int`.' 오류다. `int` 변수도
   같다. `int`를 받는 오버로드를 하나 더 두면 `v * 2` · `v * k` · `v * 2.5` · `v * v`가 모두 된다.
2. 왼쪽 스칼라(`2 * v`)의 제네릭 함수는 배열을 값으로 받아야 한다(`` fn `*`(k float, a NdArray[float, %N]) ``). `&NdArray[float, %N]`은
   'Expected the template `Borrow`, found `NdArray`.' 오류다. 값으로 받아도 버퍼를 공유하므로 원소는 복사하지 않는다.
3. 뷰를 slice를 잘라(`data[start..]`) 만들면 빈 배열이나 끝에서 시작하는 뷰(`m[2.., 1]`)가 범위 밖 panic을 낸다. 그래서
   `offset`을 필드로 둔다.
4. `Range` 값은 `for`로 순회할 수 없다. 모듈 안에서는 `w.start..w.end`로 쓴다.

커널 후보의 시간(같은 기기, ReleaseSafe, 15회 중 최소, 한 스레드, f64):

| 일 | 시간 |
| --- | --- |
| 원소 100만 개 덧셈(`@Vector(4)`) | 0.32 ms |
| 100만 개 합(pairwise, `@Vector(8)`) | 0.14 ms |
| 1000 x 1000을 열 순서로 합 | 1.12 ms |
| 200 x 200 행렬곱(i-k-j 순서, 블록 없음) | 1.48 ms |

Cyber 루프는 원소당 약 16 ns이므로(2026-11-28 측정) 100만 개에 약 16 ms다. 커널은 그 수십 분의 1이다. 이 기기에는
numpy가 없어 견주지 못했다. 비교는 1단계 끝에서 한다.

## 3. 타입

```cy
type NdArray[T Any, const N int]:
    with Display
    -data    []T
    -offset  int
    -dims    [N]int
    -steps   [N]int      -- 원소 단위

type Vector = NdArray[float, 1]
type Matrix = NdArray[float, 2]
```

- 필드는 감춘다. 모양과 stride가 어긋나면 커널이 범위 밖을 읽기 때문이다. 읽기는 `shape()` · `rows()` · `cols()` · `len()`로
  한다.
- 커널은 스스로도 `offset + Σ (dims - 1) * strides`가 버퍼 안인지 호출마다 한 번 검사한다. 메모리 안전을 Cyber 쪽 코드의
  정확성에만 맡기지 않는다.
- `N`은 1과 2만 받는다. 다른 값은 컴파일 오류로 막는다. 지금은 `NdArray[float, 3]`이 메서드 없이 만들어진다.
- 원소는 산술에 `float`, 마스크에 `bool`이다. 다른 `T`도 컴파일 오류로 막고, `int`와 `f32`는 다음에 연다.
- 새로 만든 배열은 행 순서(C order)로 이어진다. 이어진 배열은 SIMD 경로로, 아니면 안쪽 축을 도는 stride 경로로 간다.

## 4. 뷰와 복사

numpy처럼 인덱스는 버퍼를 나누는 뷰다. `[]T`의 복사가 버퍼를 나누는 것과 같은 규칙이라 새로 배울 것이 없다.

| 식 | 결과 |
| --- | --- |
| `b := a`, `m[.., 1]`, `m[1..3, ..]`, `m.t()`, `m.row(i)` · `m.col(j)` | 뷰. 쓰면 원본도 바뀐다 |
| `a.copy()`, 산술, 비교, `a[mask]`, `sorted()` | 새 배열 |
| `reshape` | 이어진 배열이면 뷰, 아니면 panic하고 `.copy()`를 권한다 |

- numpy의 `reshape`는 뷰일 때도 복사일 때도 있다. 쓰기가 원본에 닿는지 읽어서 알 수 없으므로 따르지 않는다.
- 제자리 연산의 입력과 출력이 겹칠 수 있다(`m += m.t()`). 같은 배치로 완전히 겹치면 그대로 돌고, 어긋나게 겹치면 커널이
  입력을 먼저 복사한다. 시험에 이 꼴을 넣는다.
- 작은 뷰가 큰 버퍼를 붙든다. 매뉴얼에 `.copy()`로 푸는 법을 적는다.

## 5. 1차 API

| 묶음 | 이름 |
| --- | --- |
| 만들기 | `numeric.vector(xs)` · `numeric.matrix(rows)` · 중첩 리터럴, `zeros` · `ones` · `full`, `range(0..n)`, `linspace(a, b, n)`, `identity(n)` |
| 표에서 | `numeric.from_rows(rows [][]str, opts)` -> `numeric.Error!Matrix`, 실패한 행 · 열은 `Diag`에 |
| 모양 | `shape` · `rows` · `cols` · `len` · `t` · `row` · `col` · `reshape` · `copy` · `to_slice` |
| 합치기 | `numeric.stack_rows` · `stack_cols` |
| 산술 | `+ - * / **`와 `-a`, 스칼라 양쪽, `+= -= *= /=` |
| 비교 | `< <= > >= == !=` -> 마스크. 마스크의 `any` · `all` · `count` · `negate` · `both` · `either` |
| 고르기 | `v[mask]`, `m.filter_rows(mask)`, `numeric.where(mask, a, b)` |
| 함수 | `sqrt` · `exp` · `ln` · `abs` · `round` · `clip`(메서드), 그 밖은 `map(f)` |
| 축약 | `sum` · `mean` · `min` · `max` · `variance` · `std` · `argmin` · `argmax` · `cumsum` |
| 순서 | `median` · `quantile(p)` · `sorted` · `argsort` · `histogram(bins)` |
| 결측 | `is_nan` · `drop_nan` · `fill_nan(v)` |
| 행 · 열 broadcast | `m.add_row(v)` · `sub_row` · `mul_row` · `div_row`와 `_col` 꼴 |
| 선형대수 | `dot` · `matmul` |

규칙:

- 축은 `{axis: 0}`으로 적는다. 0은 행을 따라 줄여 열마다 하나, 1은 행마다 하나다(numpy와 같다). 축이 없으면 전체를 줄여
  `float`를 돌려준다.
- 모양이 다르면 두 모양을 적어 panic한다: 'Cannot add arrays of shapes [2, 3] and [3, 2].' 프로그램의 잘못이기 때문이다.
  `from_rows`처럼 데이터가 원인인 실패는 `Error!T`다.
- `std`와 `var`는 표본(`n - 1`)이 기본이고 `{ddof: 0}`으로 바꾼다. pandas · R · `examples/col_stats.cy`와 같고 numpy(`n`)와
  다르다. 매뉴얼에 밝힌다.
- NaN은 전파한다. 결측을 빼려면 `drop_nan()`을 부른다. `nanmean` 같은 짝 함수는 두지 않는다. 2차원 축약에는
  `{axis: 0, skip_nan: true}`를 둔다. 열마다 빠지는 칸이 달라 `drop_nan`으로는 안 되기 때문이다.
- 빈 배열의 `sum`은 0, `mean` · `median`은 NaN, `min` · `max` · `argmin`은 panic이다.
- `sum`은 pairwise로 더한다. SIMD 폭은 플랫폼과 관계없이 8로 고정해 어디서나 같은 끝자리를 낸다.
- `==`는 마스크다. 전체 비교는 `a.equal(b)`, 오차를 둔 비교는 `a.close_to(b)`다.
- 원소별 `*`와 행렬곱을 헷갈리지 않게 행렬곱은 `matmul`로만 쓴다.
- 출력은 열을 맞추고 유효 숫자 6자리, 행이나 열이 많으면 가운데를 `...`로 줄인다.
- 난수로 채우기와 가중치 선택 · 비복원 추출은 `random`에 둔다. `random`이 `numeric`을 끌어오면 시작이 느려지므로 `[]float`를
  돌려주고 `numeric.array`로 감싼다.

## 6. 구현

- `src/std/numeric.cy`: 타입, 인덱스, 모양 검사, 오류 문구. 바인딩은 `#[bind] -fn`과 `[&]float` span을 쓴다.
- `src/std/numeric.zig`: 커널. 연산을 enum으로 받는 함수 몇 개(`binary_` · `scalar_` · `unary_` · `compare_` · `reduce_` ·
  `matmul_`)로 묶어 바인딩과 바이너리 크기를 줄인다.
- 결과 버퍼는 Cyber 쪽이 `[]float`로 잡는다. 그래서 메모리 한도(`MemAccount`)가 그대로 걸린다.
- 원소 수에 비례하는 커널은 중단 요청과 fuel을 보지 않는다(1단계에서 정함). 스크립트가 잡은 메모리만큼만 돌고, 100만 개가 1
  ms 아래다. `matmul`은 메모리보다 오래 돌 수 있으므로 4단계에서 `peg.zig`처럼 중단 요청을 본다.
- 행 곱하기 열의 넘침은 할당 전에 검사한다.

단계마다 시험 · 매뉴얼 · `unreleased.md` · 코드 리뷰를 함께 끝낸다.

| 단계 | 내용 | 끝난 기준 |
| --- | --- | --- |
| 1 | 타입, 만들기, 인덱스 · 뷰, 산술, 출력, `sum` · `mean` | 100만 개 덧셈이 Cyber 루프의 1/10 이하, `use numeric` 시작 비용을 재서 기록 |
| 2 | 비교 · 마스크, 고르기, 나머지 축약, 순서 통계, 결측 | 축약과 순서 통계가 numpy와 차분 시험에서 일치(끝자리 오차 허용) |
| 3 | `from_rows`, 행 · 열 broadcast, `histogram`, `random` 추가분 | `examples/col_stats.cy`의 계산을 `numeric`으로 옮긴 예제가 같은 출력을 냄 |
| 4 | `dot` · `matmul`(블록), 비교 벤치, `docs/std/numeric.md`, 에이전트 안내, tars-agent · cyber.nvim 반영 | `task verify` 통과 |

등록할 자리(`cbor` 기준): `src/compiler.zig`, `src/cli.zig`, `src/capi.zig`, `src/behavior_test.zig`, `src/doc_cli.zig`,
`docs/gen-docs.cy`, `docs/gen-api-json.cy`, `docs/agent-guide.md`의 "Modules".

차분 시험에는 numpy가 필요하다. 이 기기에는 없으므로 scratchpad의 가상 환경에 두고, 저장소에는 결과값만 넣는다.

## 7. 결정 (사용자, 2026-12-29: 넷 모두 권고대로)

1. 뷰: 인덱스가 버퍼를 나눈다(4절, 권고). 다른 안은 늘 복사하는 것이다. 안전하지만 `m[.., 1] += 1.0`이 원본을 바꾸지 못한다.
2. `==`가 마스크를 돌려준다(권고). 다른 안은 `==`만 `bool`로 두고 `eq(b)`로 마스크를 만드는 것이다.
3. `std` · `var`의 기본이 표본(`n - 1`)이다(권고). 다른 안은 numpy처럼 `n`이다.
4. `Range` step(`m[(0..10).step_by(2), 0]`)은 1차에서 뺀다(권고). stride가 있어 나중에 더해도 깨지지 않는다.

## 8. 1단계 기록 (2026-12-29)

`src/std/numeric.cy` · `numeric.zig`. 설계와 달라진 것:

- 만들기 함수를 `numeric.vector`와 `numeric.matrix` 둘로 나눴다. `numeric.array`를 `[&]float`와 `[&][]float`로 오버로드하면
  `{{1, 2}, {3, 4}}`가 'Cannot make a value of type `float` from this initializer.' 오류다.
- `@set_index`와 `+=`의 배열 인자는 값으로 받는다. `&Self`면 'Expected argument `&V`, found `V`'다. 뷰의 복사라 원소는 복사하지
  않는다.
- 겹치는 입력은 메모리 범위로 보수적으로 판단한다(`overlaps_`). 한 행렬의 두 열도 겹친 것으로 보고 입력을 복사한다.
- 합은 행마다 pairwise로 더한 뒤 행끼리 다시 반씩 더한다. 뷰와 그 `copy()`의 합이 끝자리까지 같다.
- 출력은 네이티브다. Cyber로 쓴 첫 판은 `print(m)` 하나에 컴파일이 약 5 ms 늘었다.

측정(ReleaseSafe, 원소 100만 개, 9회 중 최소, 할당 포함):

| 일 | 시간 |
| --- | --- |
| Cyber 루프 `zs[i] = xs[i] + ys[i]` | 12.0 ms |
| `a + b` | 0.59 ms(루프의 1/20) |
| `c += b` | 0.26 ms |
| `sum()` · `sum({axis: 0})` | 0.12 · 0.30 ms |
| `m.t() + m` | 1.29 ms |

`a + b`는 처음에 3.27 ms였고 그 가운데 3.1 ms가 결과 버퍼를 0으로 채우는 시간이었다. core의 `[]T(n, v)`를 네이티브로 채우게 해서
줄였다. 시작 비용은 `print(1)` 6.1 ms에 견줘 `numeric.zeros(2, 3)`가 6.8 ms, 산술 · 축 평균 · 출력을 함께 쓰면 8.3 ms다.

아직 못 한 것: numpy와의 속도 비교(이 기기에 numpy가 없다). 배열끼리의 `==`는 2단계에서 마스크가 된다.

## 9. 2단계 기록 (2026-12-30)

1단계 리뷰에서 나온 것: 배열끼리의 `==`가 필드를 비교해 수가 같은 뷰를 다르다고 했다(마스크로 바꾸며 해결). 축별 합이 그 열만의
합과 끝자리에서 달랐다(더하는 순서를 하나로 맞춤, `sumColumns`). wasm32에서 4 GiB를 넘는 할당이 프로세스를 멈췄다(panic으로).

설계와 달라진 것:

- `not`은 예약어라 `negate`다. `var`도 선언 키워드라 `variance`로 했다.
- 옵션 구조체로는 오버로드할 수 없다(`f({ddof: 0})`이 첫 후보의 'Field `ddof` does not exist'로 실패). 그래서 행렬의
  `std` · `variance`는 `SpreadOptions`(축 필수), 벡터는 `DdofOptions` 하나씩만 받는다. 행렬 전체를 `ddof: 0`으로 구하려면
  `reshape`로 벡터를 만든다.
- 연산자가 아닌 메서드의 배열 인자는 값으로 받는다. `&Self`는 `both(v < 5)` 같은 임시값을 받지 못한다.
- `argmin` · `argmax` · `cumsum` · `sorted` · `argsort`는 벡터에만 있다.
- `min` · `max`는 빈 배열에서 panic이고, `skip_nan`으로 남는 수가 없는 줄은 NaN이다.
- `histogram`은 3단계에 있다.

numpy 2.6.0과의 차분 시험: 무작위 배열 240개(NaN · 같은 값 · 전치 뷰 포함)의 21,120건이 상대 오차 1e-10 안에서 모두 같다.

측정(원소 100만 개, 5회 중 최소, 할당 포함, ms):

| 일 | `numeric` | numpy |
| --- | --- | --- |
| `a + b` · `a += b` | 0.62 · 0.25 | 0.36 · 0.26 |
| `a * 2 + 1` | 1.05 | 0.33 |
| `sum` · 축별 `sum` | 0.12 · 0.19 | 0.19 · 0.17 |
| `std` · 축별 `std` | 0.25 · 0.64 | 0.71 · 0.73 |
| `a > k` · `a[a > k]` · `where` | 0.22 · 1.68 · 0.73 | 0.35 · 3.38 · 0.81 |
| `max` · `median` · `sorted` | 0.14 · 5.8 · 23 | 0.11 · 7.1 · 25 |

새 배열을 만드는 연산이 numpy보다 느린 것은 결과 버퍼를 먼저 0으로 채우기 때문이다.

2단계 리뷰에서 고친 것(2026-12-30): 원소 65,536개부터 wasm32의 `median`이 프로세스를 멈추던 넘침, 무한대나 아주 큰 수가 섞인
분위수가 NaN · inf가 되던 것(numpy와 달리 소수부가 0이면 그 수를 그대로 준다), 오름차순 입력의 위쪽 분위수가 53 ms 걸리던
피벗(아홉 수의 중앙값으로 바꿔 어느 꼴이든 5 ms 아래). `test.eq(a, b)`나 배열을 담은 구조체의 `==`는 컴파일 오류이고, 문서가
`equal`을 안내한다. core의 `@eq`는 바꾸지 않았다.

## 10. 3단계 기록 (2026-12-30)

- `from_rows(rows, opts, &&diag)`: 옵션은 `cols`(열 인덱스)와 `blank`(빈 칸의 수)다. 빈 칸은 `blank`를 주지 않으면 `error.Type`이다.
  조용히 NaN이 되면 결측을 모르고 지나간다. 칸 앞뒤의 스페이스는 뺀다. `cols` 없이 행 길이가 다르면 `error.FieldCount`다.
- broadcast는 `add_row` · `sub_row` · `mul_row` · `div_row`와 `_col` 넷이다. 벡터를 step 0인 행렬로 보아 복사하지 않는다.
- `histogram(bins)`은 `Histogram{counts, edges}`를 준다. 수가 놓이는 구간은 돌려준 `edges`가 정한다. 수가 모두 같으면 앞뒤로
  0.5씩 넓힌다(numpy와 같음).
- `random.weighted(weights)`와 `random.sample(xs, k)`. `sample`은 목록을 복사해 앞의 `k`개만 섞는다. `weighted`는 부를
  때마다 합을 구한다(무게 1,000개에 16 us).
- `examples/col_stats.cy`의 계산을 `numeric`으로 옮겼다. 이전 판과 100가지 입력에서 비교해 99건이 같고, 1건은 열째 자리의 반올림이 다르다.
  두 수의 평균이 이제 중앙값과 같게 나온다. 옛 계산은 `-3e20`과 `4`가
  섞인 열에서 마지막 구간의 끝을 0으로 냈고, `numeric`은 최댓값 4를 낸다. 도메인 판 `examples/data/col_stats.cy`도 함께 옮겼다.
- numpy와의 차분 시험(`histogram`, 행 · 열 산술) 300건이 모두 같다. `from_rows`는 20만 행 × 3열에 75 ms, `histogram`은 100만 개에
  4.8 ms다.

## 11. 4단계 기록 (2026-12-30)

- `v.dot(w)`는 합처럼 반씩 나눠 더한다. `m.matmul(v)`는 행마다 `dot`이고, `m.matmul(m2)`는 두 행렬의 블록을 이어 붙여 복사한 뒤
  4 × 8칸씩 곱한다. 임시 버퍼는 최대 1.2 MB다.
- 곱과 합을 한 명령(FMA)으로 묶지 않는다. 그러면 플랫폼마다 끝자리가 달라진다.
- 블록(최대 96 × 256 × 512번의 곱)마다 중단 요청을 본다. `peg`처럼 커널이 결과 없이 돌아오고 스크립트의 반복문에서 멈춘다. fuel도
  곱 128번을 checkpoint 하나로 센다.
- numpy와의 차분 시험 158건(블록 경계의 크기 포함)이 모두 1e-12 × 안쪽 길이 안에서 같다. `a · b`와 `(bᵀ · aᵀ)ᵀ`는 끝자리까지 같다.

측정(n × n, 최소, ms). numpy의 행렬곱은 Accelerate(BLAS, 여러 코어나 전용 장치를 쓴다)이고, `einsum`은 BLAS를 쓰지 않는 numpy다.

| n | `matmul` | numpy | numpy `einsum` | `matmul(v)` | numpy |
| --- | --- | --- | --- | --- | --- |
| 50 | 0.018 | 0.003 | 0.027 | 0.001 | 0.001 |
| 200 | 0.76 | 0.08 | 1.40 | 0.008 | 0.005 |
| 1000 | 99 | 5.5 | | 0.19 | 0.49 |

tars-agent의 세션 모듈은 허용 목록이라 `numeric`을 열지는 거기서 정한다(후보로 적음). cyber.nvim은 문법이 그대로라 고칠 것이 없다.

4단계 리뷰(2026-12-30)는 메모리 안전과 계산에서 결함을 찾지 못했다. 중단 시험이 커널의 검사 없이도 통과하던 것을 시간으로 가르게
고쳤고, fuel을 세게 했다. 남겨 둔 것: wasm32에서 길이 0과 2^32 이상의 차원을 함께 가진 배열(`numeric.zeros(0, 1 << 40)`)의 계산은
'Invalid argument.' panic이다.

4단계 뒤에 찾은 결함(N-285): 한 차원이 0이면 다른 차원은 메모리에 묶이지 않는다. `zeros(int.max, 0)`의 원소별 커널이 끝나지 않았다. 원소가
없는 모양은 커널에서 0 x 0으로 읽는다(`shapeOf`). 새 커널도 이것으로 모양을 읽는다. `matmul` 밖의 커널은 중단을 보지 않으므로, 도는
시간이 원소의 수에 묶여야 한다.

## 12. 이름을 `nd`에서 `numeric`으로 (2026-12-30)

사용자의 지적: `nd`는 너무 줄인 이름이라, 이 분야를 모르는 사람과 초급자는 뜻을 짐작할 수 없다. 릴리스 전이라 옛 이름은 남기지
않고 바꿨다. 이 문서의 코드와 본문도 새 이름으로 고쳤고, 파일 이름과 앞선 조사 문서는 그대로 뒀다.

- 모듈은 `numeric`이다. 줄이지 않은 낱말이고 벡터, 행렬, 통계에 모두 맞는다. numpy의 전신인 Python 패키지가 Numeric이었다.
- 배열 타입은 `Nd[T, N]`에서 `NdArray[T, N]`으로 바꿨다. 보통 쓰는 이름 `Vector` · `Matrix` · `Mask`는 그대로다.
- `math`와 헷갈릴 수 있어 문서 첫머리에 `math`는 수 하나, `numeric`은 여러 수라고 적었다.

택하지 않은 이름: `array`(core의 `Array`와 겹친다), `matrix`(`matrix.matrix(rows)`처럼 겹치고 1차원 통계에 맞지 않는다),
`table`(열 이름이 있는 표를 기대하게 한다), `grid`(화면 격자로 읽힌다), `tensor`(더 어렵다), `dimension`(배열이 아니라 배열의
속성을 가리킨다).

## 13. `take`와 `int` · `f32` 원소 (2026-12-30)

1차 범위 밖이던 둘을 사용자가 릴리스에 넣기로 했다. `argsort`가 인덱스 목록을 주는데 그것을 쓸 방법이 없어, 표를 한 열로
정렬할 때마다 함수를 직접 써야 했다.

| | 인덱스 목록으로 고르기 | 정수 배열의 넘침 | 정수 배열의 `/` | 다른 타입끼리 |
| --- | --- | --- | --- | --- |
| NumPy | `a[idx]`, `np.take` | 조용히 돈다 | `float` | 저절로 넓힌다 |
| Rust `ndarray` | `select(Axis, &idx)` | debug panic, release는 돈다 | 몫 | 컴파일 오류 |
| Nim Arraymancer | `index_select`, `t[idx]` | debug 오류 | `div`(몫) | 컴파일 오류 |
| Zig std | 배열 모듈이 없다 | 안전 모드 panic | `@divTrunc` | 컴파일 오류 |

- 고르기는 메서드 `take` · `take_rows` · `take_cols`다. 결과는 새 배열이다. `v[idx]`는 두지 않았다. 리터럴 `v[{3, 0}]`이 다른
  인덱스와 섞이고, 범위 인덱스와 달리 뷰가 아니다.
- 계산은 그 타입의 수 하나와 같다. `int`는 넘침과 0으로 나누기가 panic이고 `/`는 몫이다. `sum`은 128비트로 더해 합계만 맞으면 된다.
- 타입이 다른 배열끼리와 `int` 배열 옆의 `float`는 컴파일 오류다. `a.to(T)`로 바꾼다. `f32` 배열 옆의 수는 `f32`가 된다(NumPy 2도 같다).
- 통계는 모두 `float`로 계산한다. `f32`의 `sum`도 `float`다. `f32`의 축약 · 정렬은 `float`로 바꿔 돌린다.
- 행렬곱과 `sqrt` 같은 함수는 `float`만 받는다. 쓸 일이 생기면 연다.

100만 개의 시간(ReleaseSafe, 최소, ms): `int` 덧셈 0.62, 수 곱하기 0.80, 나누기 0.93, `sum` 0.72, `take` 1.57, `f32` 덧셈 0.39.
`float` 연산은 전과 같다. 시작 시간은 0.2 ~ 0.5 ms, 실행 파일은 80 KB 늘었다.
