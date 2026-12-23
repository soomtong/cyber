# 에이전트 스킬 평가 기록

`docs/decisions/project_agent_skill.md`의 3단계(스파이크)와 8단계(평가) 결과를 적는다.

## 3단계 스파이크 (2026-12-23)

물은 것: 하네스가 `.claude/skills/cyber-lang/SKILL.md`를 스스로 찾아 쓰는가. 스킬이 있으면 덜 헤매는가.

### 설정

- 스킬: `docs/agent-skill.md`의 `{{guide}}`에 `agent-guide.md`의 머리말 · Running · Principles · Write this, not that을 넣어
  SKILL.md(135줄, 7.3KB)를 만들고, 나머지 `##` 절을 `references/`로 나눴다(트리 36KB). 손으로 만든 4단계 내보내기의 시제품이다.
- 과제 두 개. t1: `words.txt`에서 많이 나온 단어 3개를 `word count`로 찍는 `top_words.cy`를 처음부터 쓴다. t2: 디렉터리의
  `.txt` 이름을 소문자 · 대시로 바꿔 보여 주는 `rename.py`를 `rename.cy`로 옮긴다. 판정은 기대 출력과 바이트 비교.
- 조건: 스킬 없음(`cyber`만 PATH에 있음) / 스킬 설치(임시 프로젝트의 `.claude/skills/cyber-lang`). 과제 문구에는 스킬도
  `cyber doc`도 적지 않았다.
- 하네스와 모델: Claude Code `claude -p`(Haiku), opencode 2.6.7 `opencode run`(gemini-3.6-flash), omp 19.8.10 `omp -p`
  (gemini-3.6-flash). 하네스마다 1회씩, 모두 12회. Claude Code는 bash를 `cyber`로만 묶었다. opencode의 `permission.bash`는
  2.6.7의 `shell` 도구를 묶지 못해 `python3`도 돌았다. omp는 `--auto-approve`와 비용 한도 0.3달러로 돌렸다.
- opencode의 무료 모델(`opencode/*-free`, `opencode-go/*-free`)은 계정 키가 만료돼, OpenRouter의 `:free` 모델은 계정 오류로
  돌지 않았다. omp는 기본 모델(cerebras `zai-glm-4.7`)이 보관 처리돼 첫 4회가 바로 실패했고, 모델을 지정해 다시 돌렸다.

### 결과

| 실행 | 출력 | 스킬 진입 | 턴 · 단계 | 비용(USD, 하네스 보고) |
| --- | --- | --- | --- | --- |
| claude t1 없음 | 맞음 | - | 8 | 0.011 |
| claude t1 스킬 | 맞음 | Skill 도구 | 11 | 0.012 |
| claude t2 없음 | 맞음 | - | 13 | 0.022 |
| claude t2 스킬 | 맞음 | Skill 도구 | 12 | 0.013 |
| opencode t1 없음 | 맞음 | - | 23 | 0.20 |
| opencode t1 스킬 | 맞음 | skill 도구 | 28 | 0.23 |
| opencode t2 없음 | 맞음 | - | 43 | 0.43 |
| opencode t2 스킬 | 맞음 | skill 도구 | 24 | 0.12 |
| omp t1 없음 | 맞음 | - | 18 | 0.25 |
| omp t1 스킬 | 맞음 | `skill://cyber-lang` 읽기 | 22 | 0.24 |
| omp t2 없음 | 파일 없음 | - | 25 | 0.31(비용 한도 0.3) |
| omp t2 스킬 | 맞음 | `skill://cyber-lang` 읽기 | 34 | 0.30(비용 한도 0.3) |

- 자동 진입: 스킬을 둔 6회 모두 첫머리에 스킬을 불렀다. 세 하네스 모두 `.claude/skills/<name>/SKILL.md`를 찾는다. 설치 경로
  하나로 셋을 덮는다. description은 바꿀 필요가 없었다.
- 참조 파일: 진입한 뒤 `references/methods.md` · `modules.md`를 읽었고(opencode는 `recipes.md`도), 그다음은 `cyber doc --api os`로
  갔다. 다음에 읽을 곳 표가 의도대로 쓰였다.
- 스킬 없는 실행도 대부분 맞았다. 세 하네스 모두 `cyber --help`에서 `cyber doc --for-agents`를 찾아 읽었다. 같은 안내가 CLI에 이미
  있어서 1회짜리 비교로는 차이가 작다. opencode t1은 그 전에 웹 검색과 context7로 Cyber 문서를 찾다 실패했다(스킬이 있으면
  이 단계가 없다). 차이가 보인 곳은 t2(디렉터리 · 인자)다: opencode는 43단계 → 24단계, 비용 0.43 → 0.12,
  claude는 0.022 → 0.013, omp는 스킬 없을 때만 한도 안에 끝내지 못했다. 1회씩이라 경향으로만 읽는다.
- 첫 Claude 실행 묶음(SKILL.md에 아래 마찰이 반영되기 전)은 4회 모두 맞았고 결과는 위와 비슷했다.

### 에이전트가 걸린 곳과 고친 것

| 마찰 | 몇 번 | 고친 것 |
| --- | --- | --- |
| `cyber -e 'code'`로 한 줄 시험(`python -c` 습관) | 8회 중 6회(opencode · omp) | 전에는 코드를 파일 경로로 읽어 'Import path does not exist'. 이제 'error: Cyber has no `-e` option. ...'로 2. 안내에 "There is no `cyber -e`" |
| `fn main() !void:` (`->` 없음) | claude 1회 | 전에는 'Expected end of line or file. Got bang.'. 파서가 'A return type comes after `->`: write `-> !void:`.' |
| `fn main()`을 선언하고 `main()`을 부름 | claude 1회 | 'Body statement is not allowed when main function is declared.'가 고칠 길을 말하지 않아 Write this, not that에 한 줄 |
| Python식 `#` 주석, `bool`을 `none`과 비교 | opencode 1회씩 | 오류가 이미 고칠 길을 말한다. 그대로 |

### 다음

- 8단계 평가는 이 하네스 스크립트(`claude -p` · `opencode run` · `omp -p`)를 그대로 키운다. 과제마다 3회 이상 돌려야 조건 차이를
  읽을 수 있다.
- 스킬 없음 조건이 `--for-agents`를 스스로 찾으므로, 평가의 "스킬 없음"과 "`--for-agents`만 알려 줌"은 거의 같은 조건이다.
  둘을 합쳐 조건을 줄일 수 있다("결정할 것" 5).
