# 0.5.17 이후 변경 (미릴리스)

0.5.17(2026-12-27) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 성능

- 컴파일이 빨라졌다(성능 계획 3단계). 문자열 복사 쌍을 지우는 패스(`src/mir_pair.zig`)가 인라인된 매개변수의 별칭을 접을
  때마다 함수 몸 전체를 훑었다. 이제 지역 변수마다 그것을 쓰는 블록을 한 번 모아 두고 그 블록만 본다. 만들어지는
  바이트코드는 같다. `cyber compile`의 CPU 시간이 `examples/table_convert.cy` 7.8%, `examples/fmt.cy` 6.8%,
  `examples/word_count.cy` 2.9% 줄었다.
