# 컬렉션 식(comprehension)은 넣지 않는다 (2026-11-25)

상태: 기각. `map` · `filter` 메서드도 넣지 않고 `for` 루프로 쓴다. 이 기록은 원래 학습 가이드 11장(설계 원칙 검토, Julia
절 3.4 D와 3.7)에만 있었다. 0.5.10 기준으로 그 장을 다시 쓰면서 결정 근거가 사라지지 않게 여기로 옮겼다. 옛 본문은
`git show c2e4dbd0:docs/study/11-design-principles-review.md`의 3.4 D, 3.7에 있다.

## 제안

컬렉션을 만드는 식을 클로저 호출이 아니라 `for` 루프와 `append`로 낮춘다. Julia의 문법 차원 융합에서 가져온 생각이다.
본문이 바깥 블록의 문장이 되므로 지역 변수를 그대로 읽는다. 캡처도 중간 slice도 없다는 것이 문법으로 정해진다.

```cy
-- 제안 모양(가상)
limit := 3
big := []int{x * 2 from xs |x| if x > limit}

-- 낮춘 결과
big := []int{}
for xs |x|:
    if x > limit:
        big += x * 2
```

2026-11-24 사용자 결정으로 꼴까지 정했다.

- 원소가 먼저 온다(Python · Julia 순서). 처음 초안 `{for xs |x| if x > limit: x * 2}`는 중괄호 안이 블록으로 읽히고,
  블록을 여는 `:`가 한 줄 식 안에 들어온다. 원소가 먼저면 보통 리터럴 `[]int{a * 2, b}`와 같은 모양이라 "중괄호 안쪽은
  붙여 쓴다"는 포매터 규칙(`project_fmt_brace_style.md`)이 그대로 맞는다. 대가는 `x`가 선언(`|x|`)보다 먼저 나온다는
  것이다.
- 절을 여는 낱말은 `from`(문맥 키워드)이다. `for`는 줄 맨 앞에서 블록을 여는 문장 키워드이고, `for xs |x|`는 반복 대상이
  먼저라 영어 문장으로 읽히지 않는다. `from`은 destructure import와 뜻이 같고 SQL · LINQ 계보다. `json.from` 함수와 지역
  변수 `from`이 있어 예약어로 만들 수는 없다.
- 거르는 절은 `if`다. 고르지 않은 후보는 `for`, `each`, `loop`, `where`다.

## 결정 (2026-11-25, 사용자)

컬렉션 식도 `map` · `filter` 메서드도 넣지 않는다. `for` 루프로 쓴다.

근거:

- 문법이 늘고 포매터, tree-sitter, LSP가 따라가야 한다.
- 낮춘 루프의 비용은 손으로 쓴 루프와 같다(`xs = xs.appended(v)` 꼴의 제자리 재사용, `project_last_use.md`). 표현력의
  이득은 있지만 성능의 이득은 없다.
- 그때 `map` · `filter`의 걸림돌은 람다가 `^T` · `&T` 지역 변수만 캡처한다는 것이었다(`|x| x > limit` 불가).
- `|>` 연산자는 가져오지 않는다. 메서드 연결이 같은 일을 하고 `|`는 캡처 절이 쓴다.

## 그 뒤

- 2026-11-27: 람다가 바깥 지역 변수를 값으로 복사해 캡처하게 됐다(`project_closure_copy_capture.md`, 0.5.0). `map` ·
  `filter`의 걸림돌은 사라졌다. 넣을지는 사용자 결정으로 남았다(`project_generator_take.md`).
- 2026-11-27: generator에는 `take`만 넣고 `reduce`는 넣지 않았다(`project_generator_take.md`).
- 0.5.10 현재: 컬렉션 식과 `map` · `filter` 메서드는 없다(`src/builtins/core.cy`). 학습 가이드 11장 4절이 이 결정을
  "기각"으로 적는다.
