# 배열 모듈 비교 검토: numpy · Rust `ndarray` · Zig · Nim Arraymancer

상태: 검토(2026-12-21). `project_std_ndarray_todo.md`의 순서 1번이다.

같은 날 사용자가 승인한 0.6 준비 계획은 `!=` 내부 오류 수정, 범위가 섞인 인덱스, 이 문서의 순서였고, 이 문서가 마지막
단계다. "정할 것"(용도 · 차원 · BLAS · 모듈 이름)과 `Range` step은 사용자가 0.6 이후로 미뤘다(2026-12-21).

## 계기

사용자가 vx 언어(vxlang.org)의 `Tensor<f32, [?, ?]>` 예제를 보고, numpy 같은 모듈을 만들기 전에 언어가 갖출 것을 물었다.

vx의 행렬곱은 보통 3중 루프와 같다. GPU에서 실행하려면 프로그래머가 `spawn on` 영역과 `across blocks` · `across lanes`
표지를 붙여야 한다. vx는 MLIR · LLVM AOT 언어이고 대상이 ML 커널 작성자다. Cyber는 바이트코드 VM이라 루프를 컴파일하는
이 모델을 가져올 수 없다. 원소 연산 하나에 약 16 ns가 들므로(`project_std_ndarray_todo.md` 측정) numpy 모델, 곧 배열
전체 연산을 Zig 커널로 보내는 쪽을 택한다.

## 비교

| 항목 | numpy | Rust `ndarray` | Nim Arraymancer | Zig |
| --- | --- | --- | --- | --- |
| 원소 타입 | 실행 시점 `dtype` | 타입 매개변수 `A` | 타입 매개변수 `Tensor[T]` | 표준 배열 타입 없음. `@Vector(n, T)`는 SIMD 값 |
| rank | 실행 시점 | 타입: `Ix0`~`Ix6`, 실행 시점은 `IxDyn` | 실행 시점(`t.rank`) | 해당 없음 |
| 인덱스 · 슬라이스 | `a[0:2, 1]`, `a[:, j]`, step `::2` | 매크로 `s![0..2, 1]`, `s![.., j]` | `t[0..1, _]`, `^1`(끝에서), step `|2` | 해당 없음 |
| 정수 인덱스와 차원 | 차원이 하나 준다 | 준다(유지는 `slice_collapse`) | 문서로 확인 못함 | |
| 뷰 | 기본 slicing은 뷰(참조 계수 `base`), fancy · 마스크 인덱스는 복사 | `ArrayView` · `ArrayViewMut`, lifetime이 있는 borrow | `var b = a`가 데이터 공유, 깊은 복사는 `clone` | |
| broadcast | 암시적, N차원 규칙 | 오른쪽 피연산자만 broadcast | 명시 연산자 `+.` `-.` `*.` `./`, `bc` | |
| 원소별 비교 | `a > 0` → bool 배열 | 연산자 없음(`mapv`, `Zip`) | `.>` `.==` `.!=` → `Tensor[bool]` | |
| 행렬곱 | `@`(PEP 465), `dot` | `.dot()` | `*`(원소별 곱은 `*.`) | |
| 융합 | 없음(임시 배열), `out=` 인자 | `Zip` · `azip!` | 없음 | |
| BLAS | 사실상 필수(OpenBLAS 등) | 선택 기능 `blas` | float 가속용 선택 | 없음, 순수 Zig 커널 |
| 병렬 | BLAS 안에서 | 선택 기능 `rayon`(`par_azip!`) | OpenMP 모듈(사용 방식 확인 못함) | `std.Thread.Pool` |

출처: numpy indexing 문서(numpy.org/doc/stable/user/basics.indexing.html), PEP 465, docs.rs `ndarray` 0.17(`s!` 매크로,
"ndarray for NumPy users"), Arraymancer 튜토리얼(first_steps · slicing · broadcasting · linear_algebra).

## Cyber에 맞춘 판단

1. 원소 타입은 템플릿 매개변수로 둔다(Rust · Arraymancer). 처음에는 `float`(f64)만 하고 `f32` · `int`는 다음에 한다.
2. rank는 타입에 두고(Rust식 `const N int`) 각 축의 길이는 실행 시점에 정한다. rank별 메서드는 `#[cond=N == 2]`로
   가른다. 2026-12-21에 시험하니 `Nd[2]`의 `m[1]`은 '`Nd[2]` takes 2 indexes in `[]`, found 1.'이고, 축 축약의 반환
   `Nd[N - 1]`도 된다. 실행 시점 rank(numpy · Arraymancer)는 인덱스 개수 오류를 실행 시점으로 미루므로 택하지 않는다.
3. 인덱스: `a[i, j]`는 된다(`project_index_multi.md`). 범위가 섞인 `a[0..2, j]` · `a[.., j]`는 2026-12-21에 `Range`
   값으로 넘기게 했다(같은 문서 끝 절). 정수 인덱스는 numpy · Rust처럼 차원을 줄인다. rank 2에서 `(Range, int)` ·
   `(int, Range)`는 rank 1을, `(Range, Range)`는 rank 2를 돌려준다. rank가 커지면 조합이 2^N이다. 그래서 N차원으로
   일반화하려면 "정수 또는 범위" 하나를 받는 길이 필요하다(choice 타입 매개변수와 자동 감싸기, 또는 가변 인덱스). 1차
   범위를 rank 1 · 2로 두면 필요 없다.
4. 뷰: numpy · Arraymancer처럼 버퍼를 공유한다. `[]T`가 이미 참조 계수 버퍼(`buf ?^RawBuffer`)를 나누는 slice라서
   `NdArray{data []T, offset, shape, strides}`의 복사가 곧 뷰다. Rust식 borrow 뷰는 반환하거나 저장할 때 borrow
   규칙(F-221)에 걸린다. "대입은 공유, 복사는 `.copy()`"를 문서 규칙으로 둔다.
5. broadcast: 1차는 스칼라와 같은 rank끼리만 한다. rank가 타입에 있어 `m + v`(`Nd[2]` + `Nd[1]`)는 그대로는 'Can not
   apply `+` ...' 오류다. rank가 다른 broadcast는 Arraymancer처럼 명시 메서드(`m.add_rows(v)` 또는 `bc`)로 두는 쪽이
   Cyber의 명시성과 맞는다.
6. 원소별 비교: 비교 연산자 메서드가 `[]bool` 또는 `Nd[bool, N]`을 돌려줄 수 있다. `!=`는 2026-12-21 수정으로 사용자
   `!=`를 부른다(`docs/docs.md` 연산자 절). Arraymancer의 `.>` 같은 별도 연산자는 필요 없다.
7. 행렬곱: `@` 토큰은 다른 데 쓰인다. 그래서 메서드 `a.matmul(b)` · `a.dot(b)`(Rust)로 시작한다. Arraymancer의 `*`는
   원소별 `*`와 어긋나 택하지 않는다.
8. 융합 · 임시 배열: 1차는 제자리에서 고치는 복합 대입 메서드(`a += b`)와 `out` 없는 단순 연산이다. Rust `Zip`류는 뒤로
   미룬다.
9. BLAS · 병렬: 순수 Zig 커널(SIMD `@Vector`, 블록 행렬곱)을 권고한다. BLAS를 허용할지는 사용자가 정한다(0.6 이후). 큰
   연산에서 커널 안에 스레드를 쓰는 것은 측정한 뒤에 본다.
10. 성능 모델은 사용자가 원소 루프를 쓰지 않게 하는 것이다. vx처럼 루프를 빠르게 하는 길(JIT)은 `project_jit_gate.md`가
    막는다.

## 언어 준비 상태 (2026-12-21)

| 필요한 것 | 상태 |
| --- | --- |
| 다중 인덱스 `a[i, j]` · 대입 · `+=` | 됨 |
| rank별 메서드 | 됨(`#[cond]`) |
| 범위가 섞인 인덱스 · 열린 범위 | 됨(`Range` 값, `Range.within`) |
| 원소별 비교, `!=` | 됨(`!=` 내부 오류 수정) |
| 중첩 리터럴 `{{1.0, 2.0}, {3.0, 4.0}}` → 사용자 타입 | 됨(`@init_sequence(init [&][]float)`) |
| 공유 버퍼 뷰 | 됨(`[]T`) |
| `..=n`(시작 없는 포함 끝) | 파싱 안 됨(slice도 같음). 필요하면 별도 |
| step 인덱스 | 미룸(사용자, 0.6 이후). `(0..10).step_by(2)`는 `RangeStep` 값이라 일반 인자로는 넘어간다 |
| N차원 섞인 인덱스의 조합 폭증 | 1차 범위(rank 1 · 2) 밖 |

## 다음

모듈 설계 문서는 미룬 결정(용도 · 차원 · BLAS · 모듈 이름)이 정해진 뒤에 쓴다. 그 전에 언어 쪽에서 더 할 일은 없다.
