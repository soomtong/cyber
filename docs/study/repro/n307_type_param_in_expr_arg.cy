-- N-307: `bool`을 출력해야 한다. 템플릿의 타입 매개변수가 더 큰 인자 식 안에 있으면 'A compile-time value of the type `type`
-- cannot be expanded here.'다. 맞는 판이 없는 `h(T, 1)`도 타입 오류 대신 같은 문구다
fn tp(%T type, x int) -> str:
    return 'type'
fn tp(a bool, b ?int) -> str:
    return 'bool'
fn wrap(%T type) -> str:
    return tp(T == int, 1)
print(wrap(int))
