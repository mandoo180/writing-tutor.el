# writing-tutor.el

Emacs에서 글을 쓰는 동안 Gemini에게 첨삭을 받는다.

**AI는 본문을 한 글자도 고치지 않는다.** 인용해서 짚어 줄 뿐이고, 고치는 것은
사람이 한다. 대안 문장을 보여 주는 기능은 없고, 켤 수도 없다 — 모델이 고쳐 쓴
문장을 보여 주는 순간 그 문장이 정답이 되고 글이 모델의 것이 된다.

## 세 종류의 첨삭

각각 따로 부른다. 한 번에 다 주면 어느 것부터 손댈지 알 수 없다.

| | 무엇을 주는가 |
|---|---|
| **버리기** | 지워도 글이 상하지 않는 부분. 왜 지워도 되는지 한 줄 |
| **지적** | 문제가 되는 부분과, 무엇을 하면 되는지의 **방향**(결과물이 아니라) |
| **질문** | 인용한 부분에 대한 질문. 판단도 지시도 하지 않는다 |

기본은 버리기다. 무엇을 지울지는 바로 할 수 있지만 무엇을 고칠지는 판단이 더 든다.

## 화면

```
글: notes.md (문단 · 342자)
gemini-3.7-flash · c 버리기 · P 지적 · a 질문 · A 전부 · g 다시 · RET 이동 · n/p 항목 · q 닫기

■ 버리기 (2)
  L12   "그런데 사실은 말이죠,"
        군말이다. 지워도 뜻이 그대로다.
  L18   "정말로 매우 많은"
        겹말이다.
  1개는 원문에서 확인되지 않아 버렸습니다.

■ 지적  아직 부르지 않았습니다 -- 문제와 방향

■ 질문  부르는 중…
```

첨삭 창은 프레임 모양을 보고 붙는 자리를 정한다. 가로로 긴 프레임이면 오른쪽에
세로로, 세로로 긴 프레임이면 아래에 가로로 붙는다.

**본문과 오간다.** 항목에서 `RET`을 누르면 본문의 그 인용으로 커서가 가고 그
구간이 강조된다. 반대로 본문에서 강조된 구간에 커서를 두면 첨삭 창이 그 항목으로
따라온다. 지적된 곳을 이미 고쳤으면 그 항목은 흐려지고 "찾을 수 없음"이 된다 —
실패가 아니라 정상적인 상태다.

## 설치

```elisp
(use-package writing-tutor
  :vc (:url "https://github.com/mandoo180/writing-tutor.el" :rev :newest)
  :commands (writing-tutor-region writing-tutor-paragraph
             writing-tutor-buffer writing-tutor-file writing-tutor-panel)
  :hook ((markdown-mode org-mode text-mode) . writing-tutor-mode))
```

외부 의존성은 없다. Emacs 28.1 이상.

## API 키

`~/.authinfo`(또는 `.authinfo.gpg`)에 넣는 것이 가장 낫다.

```
machine generativelanguage.googleapis.com login apikey password <KEY>
```

없으면 `GEMINI_API_KEY` 환경변수, 그다음 `WRITING_TUTOR_API_KEY`를 본다.
`writing-tutor-api-key`에 문자열이나 키를 돌려주는 함수를 직접 넣어도 된다.

키는 [Google AI Studio](https://aistudio.google.com/apikey)에서 받는다.

## 명령

| 키 | 명령 | 무엇을 첨삭 창에 걸어 두는가 |
|---|---|---|
| `C-c w r` | `writing-tutor-region` | 고른 리전 |
| `C-c w p` | `writing-tutor-paragraph` | 커서가 놓인 문단 |
| `C-c w b` | `writing-tutor-buffer` | 버퍼 전체 (미저장 편집 포함) |
| `C-c w f` | `writing-tutor-file` | 저장한 뒤 파일 전체 |
| `C-c w w` | `writing-tutor-panel` | 첨삭 창만 토글 |

**이 명령들은 창을 열 뿐, 부르지 않는다.** 무엇을 받을지는 창 안에서 `c`(버리기)
`P`(지적) `a`(질문) `A`(전부)로 고른다. 여는 즉시 부르면 "지금 뭘 받을지"를 정할
자리가 없고, 창만 보려던 사람도 값을 치른다. 세 모드는 서로 다른 조언이라 늘 같은
것을 원할 이유가 없다.

`C-u`를 앞에 붙이면 모드를 물어 바로 부른다 — 한 번에 끝내고 싶을 때.

대상이 바뀌면(다른 문단으로 옮겨 다시 열면) 옛 결과는 버린다. 남겨 두면 다른
문단의 지적이 지금 문단의 줄 번호를 달고 나타난다.

리전·문단 첨삭에서 인용은 **그 범위 안에서만** 찾는다. 범위 밖의 같은 문구로
잘못 점프하지 않는다.

### 첨삭 창 안에서

| 키 | 하는 일 |
|---|---|
| `n` / `p` | 다음/이전 항목 (구획을 넘어 이어진다) |
| `RET`, `mouse-1` | 그 인용으로 본문 이동 + 강조 |
| `c` / `P` / `a` | 버리기 / 지적 / 질문 부르기 |
| `A` | 셋 동시에 |
| `g` | 이미 부른 구획만 캐시 무시하고 다시 |
| `q` | 닫기 (강조도 지운다) |

지적이 `P`인 것은 `p`가 이미 "이전 항목"이기 때문이다.

## 설정

| 변수 | 기본값 | |
|---|---|---|
| `writing-tutor-model` | `"gemini-3.7-flash"` | 캐시 키의 일부. 바꾸면 옛 지적이 자동 무효 |
| `writing-tutor-base-url` | Google AI Studio의 OpenAI 호환 경로 | 이것만 바꾸면 제공자 교체 |
| `writing-tutor-api-key` | `nil` | 문자열·함수·nil(자동 탐색) |
| `writing-tutor-max-notes` | `5` | 프롬프트에도 넣고 응답도 이 수로 자른다 |
| `writing-tutor-min-chars` | `100` | 공백 제외. 짧은 글에 다섯을 뽑으라면 모델이 지어낸다 |
| `writing-tutor-max-tokens` | `1500` | 이 모델은 가끔 폭주한다. 낮게 두어 빨리 실패시킨다 |
| `writing-tutor-timeout` | `90` | 초 |
| `writing-tutor-default-mode` | `cut` | 모드를 물을 때 미리 골라 두는 것. 저절로 불리지는 않는다 |
| `writing-tutor-side-window-ratio` | `1.3` | 가로/세로 비가 이 이상이면 오른쪽 |
| `writing-tutor-side-window-width` | `0.36` | |
| `writing-tutor-bottom-window-height` | `0.35` | |

`M-x writing-tutor-clear-cache`로 받아 둔 첨삭을 전부 버린다. 캐시는 프로세스
메모리에만 있고 `(대상, 모드, 본문 해시, 프롬프트 해시, 모델)`로 갈린다.

## 환각 인용을 버린다

하드룰이 "인용 필수"인데 모델이 지어낸 문장을 인용으로 내놓으면, 사람은 원문에서
그 문장을 찾다가 자기 글을 의심하게 된다. 다섯 개 중 하나만 환각이어도 나머지
넷의 신뢰가 같이 죽는다.

그래서 받은 지적을 전부 원문에 대조하고, 없는 것은 버린다. 판정은 느슨하다 —
모델이 공백을 줄이거나 개행을 공백으로 바꿔 인용하는 것은 환각이 아니다.
**버린 개수는 화면에 그대로 표시한다.** 숨기면 목록이 짧아진 이유를 아무도 못 본다.

검증은 개수 절단보다 **먼저** 온다. 뒤집으면 환각 다섯 개가 진짜 지적을 목록
밖으로 밀어내고, 검증이 남은 다섯을 다 버려 빈 목록이 된다.

## 실패를 조용히 삼키지 않는다

"AI가 지적할 게 없다고 했다"와 "호출이 깨졌다"를 같은 화면으로 보여주면 사람이
자기 글을 잘못 판단한다. 구획마다 무슨 일이 있었는지 그대로 말한다.

잘린 응답과 형식이 깨진 응답은 **한 번만** 다시 부른다 — 둘 다 간헐적이기
때문이다. 두 번째도 실패하면 그대로 보여준다. 깨진 응답의 원문 전체는
`*writing-tutor-log*` 버퍼에 남는다.

## 개발

```sh
make compile   # 경고 하나에 빌드가 죽는다
make test      # ERT. 네트워크를 때리지 않는다
```

## 감사

세 모드 프롬프트, 인용 환각 검증, 캐시 키 설계, 구획별 독립 상태는
[100-days-challenges](https://github.com/mandoo180/100-days-challenges)의 웹
구현에서 검증된 것을 그대로 옮겼다.

## 라이선스

GPL-3.0-or-later
