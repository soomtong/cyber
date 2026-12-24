# `str.lower` · `str.upper`의 유니코드 대소문자 매핑 (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "전체 매핑"). 1.0 전이라 깨지는 변경을 받는다.

## 계기

역색인 예제(`examples/inverted_index.cy`, Data Structures)는 낱말을 소문자로 접어 색인한다. 그런데 `lower()` ·
`upper()`가 ASCII만 바꿔 `'NAÏVE'.lower()`가 `'naÏve'`가 되고 `'ÉÀ'.lower()`는 그대로였다. 그러면 `Café`와 `CAFÉ`가 다른
낱말이 된다.

## 비교

- Python `str.lower` · `upper`: 전체 매핑(SpecialCasing의 무조건 줄 포함, `'ß'.upper()`는 `'SS'`, `'İ'.lower()`는
  `'i̇'`)과 Final_Sigma(낱말 끝의 `Σ`는 `ς`)를 한다. 언어별 매핑(터키어 `I` → `ı` 등)은 하지 않는다. 비교용 접기는 따로
  `casefold()`가 있다.
- Rust `str::to_lowercase` · `to_uppercase`: Python과 같다(전체 매핑, Final_Sigma, 언어 무관). `char::to_lowercase`는
  반복자를 준다. ASCII만 바꿀 때는 `to_ascii_lowercase`를 쓴다.
- Go `strings.ToLower` · `ToUpper`: 단순 매핑이다(글자 하나가 하나로, `ß`는 그대로). Final_Sigma는 없다. 언어별 매핑은
  `ToLowerSpecial`이 한다.
- Zig `std.ascii.lowerString`: ASCII만 바꾼다. 유니코드 대소문자는 std에 없다.

## 결정

1. `lower()` · `upper()`는 Python · Rust와 같은 전체 매핑이다: UnicodeData의 단순 매핑에 SpecialCasing의 조건 없는
   줄(여러 글자로 바뀌는 103 + 1개)을 얹는다. `'Straße'.upper()`는 `'STRASSE'`이고, 글자 수와 바이트 수가 바뀔 수 있다.
2. Final_Sigma: `lower()`에서 `Σ`(U+03A3)는 앞에 Cased 글자가 있고 뒤에 Cased 글자가 없으면 `ς`, 아니면 `σ`다. 앞뒤를 볼
   때 모두 Case_Ignorable은 건너뛴다. Rust 표준 라이브러리의 판정과 같다.
3. 언어별 매핑(터키어 · 리투아니아어)은 하지 않는다. `casefold`는 더하지 않았다(필요가 드러나면 더한다).
4. UTF-8이 아닌 바이트는 그대로 둔다(문자열은 검증하지 않는다는 매뉴얼의 규칙).
5. ASCII 문자열은 전처럼 바이트별로 바꾼다. 비 ASCII 글자가 ASCII가 될 수 있어(켈빈 기호 `K` → `k`) 결과의 ASCII 표시는
   다시 판정한다.
6. 컴파일 타임 `const`의 `lower()`는 전부터 없다(`EvalStr`). 이번 범위가 아니다.

## 구현

- 표: `src/tools/gen_unicode_case.cy <ucd 폴더> <판> src/builtins/unicode_case.zig`가 UCD의 `UnicodeData.txt` ·
  `SpecialCasing.txt` · `DerivedCoreProperties.txt`에서 만든다. 판은 regex 표(`regex_unicode.zig`)와 같은 18.0.0이다.
  단순 매핑 소문자 1,508 · 대문자 1,525, 여러 글자 1 + 103, Cased · Case_Ignorable 범위가 들어 있다. 한 칸이
  8바이트(여러 글자는 16)라 약 33 kB다.
- `src/builtins/string.zig` `caseMap`: 이진 탐색으로 찾는다. 비 ASCII 경로는 `ArrayList`에 쓰고 `heap.init_str`로
  만든다.
- 테스트: `src/test/core/strings_utf8.cy`의 `lower()` · `upper()` 절.

## 확인

- 다른 구현과 견줬다. U+0080 ~ U+10FFFF(서로게이트 빼고) 1,111,937개를 한 줄에 하나씩 놓고 Python 3.15(UCD 17.0)의
  `lower()` · `upper()`와 비교했다. 다른 41줄은 모두 UCD 18.0에서 새로 생긴 글자에 걸린다(Python에서 `Cn`, 예: U+0277
  `ɷ`의 대문자 U+A7DD). Final_Sigma 문맥 13개(`ΑΣ`, `Α.Σ`, `ΑΣ.Α`, 결합 부호, `ǅΣ` 등)는 모두 같다.
