# writing-tutor.el 설계

- 날짜: 2026-08-28
- 상태: 승인됨
- 참고 구현: `~/Projects/100-days-challenges` (`src/lib/ai/*`, `src/lib/aiNotes.ts`, `src/app/write/NotesPanel.tsx`)

## 1. 무엇을 만드는가

Emacs에서 글을 쓰는 동안 Gemini에게 첨삭을 받는 패키지. 첨삭은 **지적**이지
**대필이 아니다** — AI는 본문을 한 글자도 고치지 않는다. 인용해서 짚어 주고,
고치는 것은 사람이 한다.

참고 레포가 웹에서 검증한 규칙 전부를 Emacs로 옮긴다. 새로 만드는 것은 창
배치와 버퍼 상호작용뿐이다.

### 대상 major mode

`markdown-mode` · `gfm-mode` · `org-mode` · `text-mode` · `fundamental-mode`.
`writing-tutor-mode`(minor mode)는 이 목록(`writing-tutor-modes`)에서만 켜진다.

### 하지 않는 것

- 본문 수정 (대안 문장 적용, 버리기 구간 삭제 모두 없음)
- 본문에 대안을 **넣어 주는** 기능. 대안(`rewrite`)을 보여주는 것은
  `writing-tutor-suggest`로 열 수 있지만(§4.6), 그 문장을 본문에 갈아 끼우는
  버튼은 없다. "고쳐주지 않고 고치게 한다"(참고 설계 §9.4)가 이 패키지의 전부다.
- 대화형 채팅, 스트리밍, 여러 턴
- 디스크 캐시 (프로세스 메모리에만 둔다)

## 2. 아키텍처

의존성 없음. 내장 `url` · `json-parse-string` · `cl-lib` · `seq`만 쓴다.
`(emacs "28.1")`.

| 파일 | 책임 | 다른 파일에 의존 |
|---|---|---|
| `writing-tutor-vars.el` | `defgroup`, 모든 `defcustom`, 모든 `defface` | 없음 |
| `writing-tutor-quote.el` | `writing-tutor-note` 구조체, 인용 정규화·검증, 버퍼 안 위치 탐색 | vars |
| `writing-tutor-prompt.el` | 3 모드 정의, system/user 프롬프트, JSON 스키마, `shape-notes`, prompt-hash | vars, quote |
| `writing-tutor-target.el` | 파일/버퍼/문단/리전 → 대상 구조체 | vars |
| `writing-tutor-api.el` | Gemini 호출(비동기), 키 해석, 에러 분류, 응답 파싱 | vars |
| `writing-tutor-core.el` | `writing-tutor-section` 구조체, 오케스트레이션: 캐시 조회 → 호출 → 검증 → 절단 → 캐시 기록. 중복 요청 차단 | vars, quote, prompt, target, api |
| `writing-tutor-panel.el` | 창 배치, 렌더, 양방향 상호작용, 패널 키맵 | vars, quote, prompt, target, core |
| `writing-tutor.el` | 진입점: autoload 명령, minor mode, 전역 키맵 | 전부 |

**`writing-tutor-vars.el`이 따로 있는 이유**: `defcustom`을 진입점에 모으면
아래쪽 모듈이 전방 참조를 하게 되고 바이트 컴파일이 경고를 뱉는다. 모듈마다
흩어 놓으면 `defgroup`이 어디 있어야 하는지가 애매해진다. 설정값만 담은 잎
노드를 하나 두면 둘 다 사라진다.

**`writing-tutor-note` 구조체가 `quote.el`에 있는 이유**: 이 구조체의 유일한
불변식이 "인용은 원문에 실재한다"이고, 그것을 지키는 코드가 `quote.el`이다.
`prompt.el`의 `shape-notes`가 노트를 만들지만, 검증을 통과하기 전까지는 후보일
뿐이다.

**왜 나누는가.** 이 규칙들은 대부분 순수 함수로 표현할 수 있고, 순수 함수라야
네트워크 없이 ERT로 검증된다. 참고 레포에서 사고가 났던 지점(인용 검증과 위치
탐색의 관대함이 갈라짐, 캐시 키에서 모델 누락, 프롬프트 지시만 믿기)이 전부
이 순수 함수들 안에 있다.

`writing-tutor-quote.el`이 검증과 위치 탐색을 **한 파일에** 담는 것은 의도적이다.
둘이 갈라지면 "서버가 통과시킨 인용을 화면이 못 찾는" 상태가 조용히 생긴다.

## 3. 데이터 모형

### 3.1 노트 (`writing-tutor-quote.el`)

```elisp
(cl-defstruct (writing-tutor-note (:copier nil))
  excerpt ; string. 원문에서 그대로 따온 구절
  why     ; string. 한 줄 이유(질문 모드에서는 질문 자체)
  how     ; string 또는 nil. point 모드에서만
  rewrite); string 또는 nil. point + suggest 이고, 쓸 만할 때만
```

**슬롯이 `quote`가 아닌 이유**(구현 중 발견): `cl-defstruct`의 생성자는 인라인
함수이고, 슬롯 이름이 본문에 그대로 치환된다. 슬롯을 `quote`로 두면 본문의
`(quote writing-tutor-note)`까지 함께 치환되어 `(q writing-tutor-note)`가 되고,
Emacs 28·29에서 모든 노트 생성이 `void-function q`로 죽는다. Emacs 30 이상에서는
드러나지 않아 CI가 아니었으면 못 봤다. JSON 필드 이름은 `quote` 그대로다.

### 3.2 대상 (`wt-target`)

```elisp
(cl-defstruct writing-tutor-target
  kind      ; 'region | 'paragraph | 'buffer | 'file
  text      ; 첨삭할 본문 문자열
  buffer    ; 결과를 되짚어 갈 버퍼 (file 단위도 버퍼가 있으면 그 버퍼)
  beg end   ; buffer 안에서 text가 차지하는 범위 (marker 아님, 정수)
  id)       ; 캐시·중복차단 키의 일부. "<buffer-name>:<kind>:<beg>-<end>"
```

**`beg`/`end`가 있는 이유**: 리전·문단 첨삭에서 인용을 버퍼 전체에서 찾으면
범위 밖의 같은 문구로 점프한다. 탐색은 항상 `[beg, end)` 안에서만 한다.

`file` 단위는 버퍼를 먼저 저장(`save-buffer`)한 뒤 파일 내용을 읽는다. 파일과
버퍼가 같으므로 `beg`/`end`는 `point-min`/`point-max`가 된다. 버퍼 없이 파일만
읽는 경로는 만들지 않는다 — 되짚어 갈 곳이 없으면 이 패키지의 절반이 죽는다.

### 3.3 구획 상태 (`wt-section`)

모드마다 하나씩. 참고 레포의 `SectionState`와 같다.

```elisp
(cl-defstruct writing-tutor-section
  status   ; 'idle | 'loading | 'error | 'done
  message  ; status = error 일 때의 사람이 읽을 문장
  notes    ; status = done 일 때의 노트 리스트
  dropped  ; 인용 검증에서 버린 개수
  text     ; 이 구획이 실제로 읽은 본문 (줄 번호를 이 기준으로 센다)
  suggest) ; 이 결과를 받을 때의 대안 설정
```

`text`를 구획마다 따로 드는 이유: 모드를 따로 부를 수 있으므로, 버리기를 받고
글을 고친 뒤 질문을 부르면 두 구획의 기준 본문이 다르다. 공유하면 버리기의 줄
번호가 자기가 읽지 않은 본문 기준이 된다.

## 4. 프롬프트 (`writing-tutor-prompt.el`)

참고 레포 `revisePrompt.ts`를 그대로 옮긴다. 문구를 바꾸지 않는다 — 저 문장들은
전부 실패에서 나왔다.

### 4.1 공통 하드룰 (system)

```
너는 한국어 산문 퇴고 보조다. 아래 규칙을 어기면 실패다.

- 대안 문장을 절대 제시하지 않는다. 고쳐 쓴 문장을 보여주지 않는다.
- 지적은 최대 5개.
- 모든 지적은 원문에서 **그대로 따온** 인용(quote)을 포함해야 한다. 요약하거나 바꿔 쓰지 않는다.
- 칭찬하지 않는다. 잘한 점을 말하지 않는다.
- 이유(why)는 한 줄로 짧게.
- 반드시 주어진 JSON 스키마로만 답한다.
```

`writing-tutor-max-notes` (기본 5)가 이 문장에 삽입되고, **서버 응답도 이 수로
자른다** — 프롬프트 지시만 믿지 않는다.

### 4.2 모드별 지시 (user 프롬프트 앞머리)

| 모드 | 심볼 | 지시 | `how` |
|---|---|---|---|
| 버리기 | `cut` | 모드 C(버리기). 지워도 글이 상하지 않는 부분만 고른다. 왜 지워도 되는지 한 줄. | 없음 |
| 지적 | `point` | 모드 A(지적+제안). 문제가 되는 부분만 인용해 지적하고(why), 무엇을 하면 되는지 방향만 한 줄로 준다(how). | **있음** |
| 질문 | `ask` | 모드 B(질문). 인용한 부분에 대해 질문만 던진다. 판단이나 지시를 하지 않는다. | 없음 |

기본 모드는 `cut`이다(참고 설계 §9.4 — 원전의 "벼리고 벼리고 또 벼려라"에 가장
가깝고 초보자에게 가장 실행 가능하다).

user 프롬프트: `"<지시>\n\n---\n<본문>\n---"`

### 4.3 대안 문장 (`writing-tutor-suggest`, 기본 꺼짐)

켜면 지적 모드가 `rewrite`(고쳐 쓴 문장)까지 낸다. 하드룰의 "대안 문장을 절대
제시하지 않는다" 한 줄이 아래 넷으로 바뀐다.

```
- rewrite 는 인용(quote)한 **그 부분만** 고쳐 쓴 것이다. 그 자리에 그대로 갈아 끼울 수 있어야 한다.
- rewrite 에 인용 앞뒤의 문장을 넣지 않는다. 글 전체나 문단을 다시 쓰지 않는다.
- rewrite 는 인용과 길이가 비슷해야 한다. 인용보다 두 배 넘게 길면 안 된다.
- 원문의 목소리를 바꾸지 않는 선에서 최소한으로만 고친다. 더 좋은 글로 다시 쓰지 않는다.
```

네 줄이 전부 실패에서 나왔다. 첫 판에는 "최소한으로만 고친다" 한 줄뿐이었고,
모델은 `rewrite`에 **글 전체를 다시 써서** 넣었다 — 무엇을 고쳐 쓰라는 것인지
범위를 한 번도 말하지 않았기 때문이다.

**지적 모드에만 붙는다** (`writing-tutor-prompt-effective-suggest`). 지우는 데
대안은 없고 질문은 질문이다. 이 구분이 필요한 이유는 캐시다: 시스템 프롬프트가
설정에 따라 갈리는데, 세 모드가 전부 그 갈림을 타면 토글 한 번이 **세 모드의
캐시를 다 버린다** — 대안이 나올 수도 없는 두 모드에서 20초짜리 호출을 두 번 더
하게 된다.

`writing-tutor-prompt-usable-rewrite-p`가 응답을 한 번 더 거른다. 빈 것, 인용과
같은 것(공백 차이는 같은 것으로 본다), `인용 길이 × 2 + 20자`를 넘는 것.
**항목은 버리지 않고 그 필드만 뗀다** — 지적과 방향이 이미 쓸모 있는데 덤이
이상하다고 본체를 버릴 이유가 없다. 뗀 개수는 `dropped`에 세지 않고(그 숫자는
"원문에서 확인되지 않아 버렸다"는 뜻이라 거짓이 된다) 로그에 남긴다.

토글은 저절로 다시 부르지 않는다. 구획이 자기가 받을 때의 설정(`suggest`)을
들고 있어서, 지금 설정과 다르면 패널이 한 줄로 알려 준다.

### 4.4 JSON 스키마

```json
{"type":"object",
 "properties":{"items":{"type":"array","maxItems":5,
   "items":{"type":"object",
     "properties":{"quote":{"type":"string"},"why":{"type":"string"}},
     "required":["quote","why"],
     "additionalProperties":false}}},
 "required":["items"],
 "additionalProperties":false}
```

`point` 모드만 `how`가 properties와 required에 추가되고, `writing-tutor-suggest`가
켜져 있으면 `rewrite`도 함께 붙는다. `additionalProperties:
false`와 함께 두면 모델이 그 필드를 낼 자리 자체가 사라진다.

### 4.5 `shape-notes`

모델이 준 항목을 이 모드가 **허용하는 모양으로만** 남긴다.

- `quote`/`why`가 문자열이 아닌 항목은 버린다 (`malformed`로 센다)
- `how`는 `point` 모드에서만 남긴다. 없어도 항목을 버리지 않는다 — 방향 없는
  지적도 지적이다
- 5개를 넘으면 자른다

### 4.6 `prompt-hash`

```elisp
(secure-hash 'sha256 (concat system-prompt mode-instruction schema-json))
```
앞 16자만 쓴다. 프롬프트나 스키마를 고치면 해시가 바뀌어 옛 캐시가 자동 무효가
된다.

## 5. 인용 (`writing-tutor-quote.el`)

### 5.1 정규화

```elisp
(defun writing-tutor-quote--normalize (s)
  (string-trim (replace-regexp-in-string "[[:space:]]+" " " (ucs-normalize-NFC-string s))))
```

`ucs-normalize-NFC-string`은 `ucs-normalize`(내장)에서 온다. `require`한다.

### 5.2 검증 `writing-tutor-quote-verify (notes text) → (kept . dropped)`

참고 레포 `verifyQuotes`와 같은 순서로 거른다. **순서가 중요하다.**

1. 빈 인용을 **먼저** 버린다 — 빈 문자열은 모든 문자열에 포함되므로, 하나라도
   통과하면 검증 전체가 무력해진다
2. 정규화한 본문에 정규화한 인용이 없으면 버린다 (`dropped++`)
3. 이미 본 인용이면 건너뛴다 — 합친 것이지 버린 게 아니므로 `dropped`에 세지
   않는다

`dropped`는 패널에 그대로 표시한다. 숨기면 목록이 짧아진 이유를 아무도 못 본다.

### 5.3 위치 탐색 `writing-tutor-quote-locate (quote beg end) → (start . end) 또는 nil`

검증과 **같은 관대함**을 가져야 한다. 정규식을 이렇게 만든다:

```elisp
(mapconcat #'regexp-quote
           (split-string (ucs-normalize-NFC-string (string-trim quote)) "[[:space:]]+" t)
           "[[:space:]]+")
```

현재 버퍼의 `[beg, end)` 안에서 `re-search-forward`. 못 찾으면 `nil`.

`nil`은 실패가 아니라 정상 상태다 — 사람이 그 사이에 그 부분을 고쳤다는 뜻이고,
패널은 그 항목을 흐리게 표시한다.

빈 인용은 `nil`을 돌려준다 (검증이 이미 버리지만 여기서도 막는다).

### 5.4 줄 번호

`writing-tutor-quote-line (pos)` — `(line-number-at-pos pos t)`. 패널이 `L12`로
보여준다.

## 6. 대상 (`writing-tutor-target.el`)

| 명령이 부르는 함수 | 범위 |
|---|---|
| `writing-tutor-target-region` | `(region-beginning)` ~ `(region-end)`. 리전 없으면 `user-error` |
| `writing-tutor-target-paragraph` | `backward-paragraph`/`forward-paragraph`로 잡은 현재 문단. 빈 줄 위에서는 `user-error` |
| `writing-tutor-target-buffer` | `point-min` ~ `point-max` (미저장 편집 포함) |
| `writing-tutor-target-file` | 버퍼가 수정됐으면 `save-buffer` 후 `point-min` ~ `point-max` |

공통 검사: 본문이 `writing-tutor-min-chars`(기본 100자, 공백 제외) 미만이면
`user-error`로 막는다. 짧은 글에 5개를 뽑으라고 하면 모델이 지어낸다.

`id`는 `"<buffer-name>:<kind>:<beg>-<end>"`. 캐시와 중복 차단이 이 값으로 갈린다.

## 7. API (`writing-tutor-api.el`)

### 7.1 엔드포인트

OpenAI 호환 경로를 쓴다. 참고 레포가 이 조합으로 검증했고, `writing-tutor-base-url`만
바꾸면 다른 제공자로 옮길 수 있다.

```
POST {writing-tutor-base-url}/chat/completions
Authorization: Bearer <key>
{"model": ..., "messages": [...], "max_tokens": 1500,
 "response_format": {"type":"json_schema",
                     "json_schema":{"name":"notes","strict":true,"schema":{...}}}}
```

기본값:
- `writing-tutor-base-url` = `"https://generativelanguage.googleapis.com/v1beta/openai"`
- `writing-tutor-model` = `"gemini-3.7-flash"` (움직이는 `-latest` 별칭을 쓰지 않는다)
- `writing-tutor-max-tokens` = 1500
- `writing-tutor-timeout` = 90 (초)

**연결을 재사용하지 않는다**(데몬 실사용에서 발견). url.el은 keep-alive 연결을
풀에 모아 두고 다음 요청에 다시 쓴다. 서버가 그 사이에 조용히 닫았으면 요청은
죽은 소켓으로 들어가고 응답이 영영 오지 않는다 — 사람은 90초를 기다린 뒤
타임아웃만 본다. **오래 떠 있는 데몬에서만** 생기는 실패라(매번 새로 뜨는
`--batch`에서는 풀이 빌 새가 없다) 눈에 잘 띄지도 않는다.
`url-http-attempt-keepalives`를 nil로 묶는다. 값은 TLS 악수 한 번(실측 0.5~0.8초)
이고, 호출 자체가 4~20초 걸리므로 묻힌다(4회 동시 호출 실측: 전체 7.4초).

타임아웃과 연결 실패는 `*writing-tutor-log*`에 남긴다 — 남겨 두지 않으면 다음에
또 멈췄을 때 진단할 것이 아무것도 없다.

**요청 본문은 unibyte UTF-8이어야 한다**(구현 중 발견). url.el은 헤더와 본문을
`concat`한 뒤 `(= (string-bytes REQ) (length REQ))`를 검사하고 어긋나면
`Multibyte text in HTTP request`로 죽는다(Bug#23750). 두 곳에서 걸린다.

- `json-serialize`가 돌려주는 문자열은 Emacs 판마다 다르다(30 이상 unibyte,
  28·29 multibyte). 그래서 `writing-tutor-api-payload`가 직접 눕힌다.
- **API 키는 대개 multibyte다.** auth-source도 `~/.authinfo`를 버퍼로 읽어
  돌려주고, 그 문자열은 내용이 순수 ASCII여도 multibyte 플래그를 달고 있다.
  헤더 값 하나가 multibyte면 `concat` 결과가 통째로 multibyte가 되고 본문의 한글
  바이트가 raw-byte 문자로 바뀐다. `writing-tutor-api-headers`가 눕힌다.

**`max-tokens`가 1500인 이유**(참고 레포 실측): 정상 응답의 완성 토큰은 135~466.
그런데 이 모델은 가끔 폭주해서 상한을 다 쓰고 잘린다(5회 중 1회). 상한을 높게
두면 그 한 번이 60초를 태운다. 낮게 두면 빨리 실패하고 빨리 다시 부른다.

### 7.2 API 키 `writing-tutor-api-key`

`defcustom`. 값이 문자열이면 그대로, 함수면 호출, `nil`이면 이 순서로 찾는다:

1. `auth-source-search`: `:host` = `writing-tutor-base-url`의 호스트,
   `:user` = `"apikey"` (없으면 host만으로 재시도)
2. 환경변수 `GEMINI_API_KEY`
3. 환경변수 `WRITING_TUTOR_API_KEY`

못 찾으면 `writing-tutor-not-configured` 에러.

### 7.3 비동기 호출 `writing-tutor-api-chat (messages schema callback)`

`url-retrieve`로 비동기 POST. `callback`은 `(lambda (result err) ...)` 꼴로 **정확히
한 번** 불린다. 둘 중 하나만 non-nil이다.

- `result` — plist `(:text STRING :model STRING :finish-reason STRING-또는-nil :latency-ms INT)`
- `err` — `(ERROR-SYMBOL . DATA)` 꼴. `signal`에 그대로 넘길 수 있다

- `url-request-extra-headers`에 `Content-Type`·`Authorization`
- 본문은 UTF-8 인코딩 (`encode-coding-string ... 'utf-8`) — 한글이 그대로 나가면
  `Content-Length`가 어긋난다
- 타임아웃은 `run-at-time`으로 걸고, 만료되면 `url` 프로세스를 죽이고 콜백을
  타임아웃 에러로 부른다. 콜백 중복 호출을 막는 플래그를 클로저에 둔다

### 7.4 에러 분류

| 심볼 | 조건 | 재시도 |
|---|---|---|
| `writing-tutor-not-configured` | 키·모델·base-url 없음 | 아니오 |
| `writing-tutor-truncated` | `finish_reason` = `"length"` | **예** |
| `writing-tutor-malformed` | JSON 파싱 실패 또는 `items`가 배열 아님 | **예** |
| `writing-tutor-call-failed` | HTTP 비-2xx, 연결 실패, 타임아웃 | 아니오 |

`define-error`로 정의하고, 재시도 가능한 둘은 `writing-tutor-retryable`을 부모로
둔다.

**잘림을 여기서 끝내는 이유**: 아래로 흘려보내면 `json-parse-string`이 던지고,
그러면 "형식을 어겼다"로 잘못 분류돼 같은 길이 제한에 다시 걸린다.

HTTP 에러 본문은 300자까지 에러 메시지에 그대로 싣는다. 조용히 삼키면 왜
실패했는지 영영 모른다.

### 7.5 깨진 응답 로그

형식 오류로 거절할 때 **원문 전체**를 `*writing-tutor-log*` 버퍼에 남긴다
(`mode` · `model` · `finish_reason` · 글자 수 + 원문). 사람 화면에는 "무슨 일이
일어났는지"만 말한다 — 깨진 JSON을 글 쓰는 사람 화면에 붙여 놓는 것은 소음이다.

## 8. 오케스트레이션 (`writing-tutor-core.el`)

### 8.1 `writing-tutor-core-request (target mode callback &optional force)`

`callback`은 완성된 `writing-tutor-section`(status = `done` 또는 `error`)을 받아
정확히 한 번 불린다. `force`가 non-nil이면 캐시를 건너뛴다(패널의 `g`).

```
캐시 조회 → 있으면 즉시 callback(section)
          → 없으면 API 호출
                    ├ 성공 → 파싱 → shape → 인용 검증 → 절단 → 캐시 기록 → callback
                    ├ 재시도 가능 에러 → 한 번 더 호출 (두 번째도 실패면 그대로)
                    └ 그 외 → callback(error section)
```

세 번은 부르지 않는다. 그쯤이면 간헐적 문제가 아니라 프롬프트나 스키마가 이
모델에 안 맞는 것이다.

### 8.2 캐시

`writing-tutor--cache` — `equal` 해시 테이블. 프로세스 메모리에만 있다.

키: `(list target-id mode (secure-hash 'sha256 text) prompt-hash model)`

**모델이 키에 들어가야 한다.** 빠지면 `writing-tutor-model`을 갈아 끼워도 옛
모델의 지적이 그대로 나오고, 바꾼 사람은 새 모델을 보고 있다고 믿는다.

`writing-tutor-clear-cache` 명령으로 통째로 비운다.

### 8.3 중복 요청 차단

`writing-tutor--inflight` — `(target-id . mode)` 집합. 이미 날아가는 중이면 두
번째 요청을 거절하고 "이미 요청이 진행 중입니다"를 보여준다. 다른 모드는 막지
않는다 — 버리기를 기다리는 동안 질문을 눌러도 되어야 한다.

### 8.4 주입 가능한 호출 함수

`writing-tutor-core-chat-function` (기본 `#'writing-tutor-api-chat`)을 통해
호출한다. 테스트가 가짜를 넣고, ERT는 네트워크를 때리지 않는다.

## 9. 패널 (`writing-tutor-panel.el`)

### 9.1 창 방향

```elisp
(defun writing-tutor-panel--side ()
  (if (>= (/ (float (frame-pixel-width)) (max 1 (frame-pixel-height)))
          writing-tutor-side-window-ratio)
      'right 'bottom))
```

`writing-tutor-side-window-ratio` 기본 1.3.
- 16:9 모니터(1.78) → 우측 세로 분할, 폭 `writing-tutor-side-window-width` (0.36)
- 세로 모니터(0.56) → 하단 가로 분할, 높이 `writing-tutor-bottom-window-height` (0.35)

`display-buffer-in-side-window`로 띄운다. 사이드 윈도우는 `delete-other-windows`에
살아남고 `C-x 1`이 죽이지 않는다 — 첨삭을 보면서 본문 창을 정리할 수 있어야 한다.

### 9.2 패널 버퍼

이름: `*writing-tutor: <원본 버퍼 이름>*`. 원본 버퍼마다 하나.

`writing-tutor-panel-mode` — `special-mode` 파생, read-only.

렌더는 순수 함수 `writing-tutor-panel-render (title sections locate-fn) → string`이
맡는다. 창이나 버퍼를 만들지 않는다 — 줄 번호는 주입받은 `locate-fn`
(`(lambda (QUOTE) → 줄번호 또는 nil)`)이 알려 준다. ERT가 가짜 `locate-fn`을
넣고 문자열을 직접 검사한다.

렌더 형식:

```
글: notes.md (문단 · 342자)          [모델 gemini-3.7-flash]

■ 버리기 (3)
  L12  "그런데 사실은 말이죠,"
       군말이다. 지워도 뜻이 그대로다.
  L18  "…"
       …
  1개는 원문에서 확인되지 않아 버렸습니다.

■ 지적  아직 부르지 않았습니다 — p

■ 질문  호출 중…

c 버리기 · p 지적 · a 질문 · A 전부 · g 다시 · TAB 접기 · RET 이동 · q 닫기
```

- 구획 순서는 **버리기 → 지적 → 질문**. 버리기가 먼저다
- `error` 구획은 메시지를 그대로 보여준다. "AI가 지적할 게 없다"와 "호출이
  깨졌다"를 같은 화면으로 보여주면 사람이 자기 글을 잘못 판단한다
- 인용을 본문에서 못 찾은 항목은 `shadow` face

### 9.3 패널 키맵

| 키 | 동작 |
|---|---|
| `n` / `p` | 다음/이전 항목 (구획을 넘어 순회) |
| `RET` / `mouse-1` | 그 인용으로 본문 이동 + 강조 |
| `TAB` | 구획 접기/펴기 |
| `c` / `P` / `a` | 버리기 / 지적 / 질문 호출 |
| `A` | 셋 동시 호출 |
| `g` | **이미 부른 적 있는 구획만** 캐시를 무시하고 다시 호출. 한 번도 안 부른 구획은 건드리지 않는다 |
| `q` | 패널 닫기 (overlay 정리) |

`p`가 "이전 항목"과 "지적 호출"로 겹치므로 지적 호출은 대문자 `P`에 둔다.

### 9.4 상호작용

**패널 → 본문**: `RET`이 `writing-tutor-quote-locate`로 위치를 찾아
`writing-tutor-highlight` face의 overlay를 씌우고, 그 창을 골라 `goto-char` +
`recenter`. 못 찾으면 미니버퍼에 "본문에서 찾지 못했습니다 — 이미 고치셨나요?"

**본문 → 패널**: `writing-tutor-mode`가 `post-command-hook`에 건 함수가, **이
버퍼에 overlay가 있을 때만** 커서 위치의 overlay를 보고 패널의 해당 항목으로
`point`를 옮긴다. overlay가 없으면 즉시 반환하므로 평소 타자에는 비용이 없다.

**본문은 절대 수정하지 않는다.** overlay와 `goto-char`뿐이다.

**겹친 인용에서 현재 항목이 위에 온다**(실사용에서 발견). 인용은 겹친다 — 세
모드가 같은 문장을 짚거나, 버리기가 짚은 두 낱말이 지적이 짚은 문장 안에 들어
있는 식이다. overlay에 `priority`가 없으면 겹친 자리에서 어느 쪽이 보일지 정해져
있지 않고, 실제 화면의 12개 중 **5개가 가려졌다** — 사람에게는 "눌렀는데
하이라이트가 안 된다"로 보인다. 현재 항목은 `writing-tutor-panel--priority + 1`,
나머지는 그 값이다.

얼굴은 `highlight`와 `isearch`를 물려받는다. `lazy-highlight`가 의미로는 더 맞아
보이지만(isearch에서 그것이 "찾긴 했지만 지금 것은 아닌" 자리다) 실측이 반대였다:
한 테마에서 `lazy-highlight`는 paleturquoise4, `isearch`는 #00C1C5로 둘 다 청록이라
구별이 흐렸고, `highlight`(#444050)가 훨씬 잘 갈렸다. **두 얼굴이 서로 잘 구별되는
것이 어느 얼굴을 물려받느냐보다 중요하다.**

### 9.5 overlay 수명

- 새 결과가 오면 그 버퍼의 이 패키지 overlay를 전부 지우고 다시 만든다
- `q`로 패널을 닫으면 지운다
- 버퍼가 죽으면 overlay도 같이 죽는다 (Emacs가 처리)
- overlay에 `evaporate` 속성을 준다 — 그 구간이 지워지면 overlay도 사라진다

## 10. 명령 (`writing-tutor.el`)

### 10.1 autoload 명령

| 명령 | 하는 일 |
|---|---|
| `writing-tutor-region` | 리전을 대상으로 패널을 열고 기본 모드 호출 |
| `writing-tutor-paragraph` | 현재 문단 |
| `writing-tutor-buffer` | 버퍼 전체 |
| `writing-tutor-file` | 저장 후 파일 전체 |
| `writing-tutor-panel` | **현재 버퍼의** 패널을 토글 (호출 없음). 결과가 없으면 빈 패널을 연다 |
| `writing-tutor-clear-cache` | 캐시 비우기 |
| `writing-tutor-mode` | minor mode |

네 개의 단위 명령은 대상을 잡고 패널을 **열기만 한다 — 부르지 않는다**
(참고 설계 §7.13). 무엇을 받을지는 패널 안에서 `c`/`P`/`a`/`A`로 고른다.

처음에는 기본 모드 하나를 자동으로 불렀는데, 실사용에서 곧바로 걸렸다: 창만
열려던 사람이 값을 치르고, "지금 뭘 받을지"를 정할 자리가 없다. 참고 구현이 웹에서
같은 이유로 이미 바꾼 것을 옮기면서 놓쳤다.

접두 인자(`C-u`)를 주면 모드를 `completing-read`로 물어 바로 부른다.
`writing-tutor-default-mode`는 그 물음의 미리 고른 값이 되고, 저절로 불리지는 않는다.

**대상이 바뀌면 옛 결과를 버린다.** 남겨 두면 다른 문단의 지적이 지금 문단의 줄
번호를 달고 나타나고, 눌러도 새 범위 안에 없는 인용을 찾다가 흐려진다 — 사람은
그것을 "내가 이미 고쳤나?"로 읽는다. `writing-tutor-panel-set-target`이 대상
ID가 달라질 때 구획을 idle로 되돌리고 강조도 걷는다.

### 10.2 키 바인딩

`writing-tutor-mode-map`에 `C-c w` 프리픽스:

| 키 | 명령 |
|---|---|
| `C-c w r` | `writing-tutor-region` |
| `C-c w p` | `writing-tutor-paragraph` |
| `C-c w b` | `writing-tutor-buffer` |
| `C-c w f` | `writing-tutor-file` |
| `C-c w w` | `writing-tutor-panel` |

### 10.3 minor mode 자동 활성

`writing-tutor-modes` (기본 `(markdown-mode gfm-mode org-mode text-mode
fundamental-mode)`)의 파생 모드에서 켜지는 `writing-tutor-global-mode`
(`define-globalized-minor-mode`)를 제공한다. 켜는 것은 사용자 몫이다.

## 11. 오류를 사람에게 보이는 방식

실패를 조용히 삼키지 않는다. 구획마다 문장이 다르다.

| 상황 | 문장 |
|---|---|
| 키 없음 | `AI가 설정되지 않았습니다 — writing-tutor-api-key 또는 GEMINI_API_KEY` |
| 이미 진행 중 | `이미 요청이 진행 중입니다.` |
| HTTP 실패 | 서버가 준 본문을 그대로 (앞에 군더더기를 붙이지 않는다) |
| 잘림 (2회) | `응답이 상한(1500 토큰)에 걸려 잘렸습니다 — N자까지 받았습니다` |
| 형식 오류 (2회) | `AI가 JSON이 아닌 응답을 보냈습니다` / `AI 응답에 지적 목록이 없습니다` |
| 타임아웃 | `90초 안에 응답이 오지 않았습니다` |
| 연결 실패 | `연결하지 못했습니다 — <url.el 원문>` |
| 지적 0개 | `지적할 것이 없다고 답했습니다.` — 에러가 아니다 |

**문장을 겹쳐 붙이지 않는다**(구현 중 발견). 이 패키지가 던지는 오류의 데이터는
이미 완성된 문장이라 `error-message-string`을 그대로 쓰면 오류 심볼의 설명이 앞에
또 붙는다: `AI 호출에 실패했습니다: "2초 안에 응답이 오지 않았습니다"`.
`writing-tutor-api-error-message`가 데이터가 문장 하나일 때 그것만 돌려준다.

**타임아웃은 프로세스를 지우기 전에 알린다**(구현 중 발견). `delete-process`는
센티널을 **동기로** 부르고, url.el은 그것을 `"deleted"` 연결 오류로 콜백에
흘린다. 콜백은 한 번만 통하므로 먼저 지우면 준비해 둔 타임아웃 문장이 밀려나고
`peculiar error: "deleted", :host, …`만 남는다.

**호출 함수는 부르기도 전에 던질 수 있다**(구현 중 발견). 키가 없으면
`writing-tutor-api-chat`이 `url-retrieve`에 닿기 전에 signal한다 — 신규 사용자가
가장 먼저 만나는 실패다. 콜백 안쪽만 감싸면 그것이 구획이 아니라 날 것의 Lisp
오류로 튀고, 중복 차단 표시도 안 풀려 그 모드가 세션 내내 막힌다.
`writing-tutor-core-request`가 호출 자체를 `condition-case`로 감싼다.

## 12. 테스트

`tests/` 아래 ERT. **네트워크를 때리지 않는다.**

| 파일 | 검증 |
|---|---|
| `writing-tutor-prompt-test.el` | 모드별 스키마 모양(`how` 유무), `shape-notes`가 버리는/남기는 것, 5개 절단, prompt-hash가 프롬프트·스키마 변경에 반응 |
| `writing-tutor-quote-test.el` | 빈 인용 거절, 공백 차이 통과, 중복 병합(`dropped`에 안 셈), 없는 인용 `dropped++`, 범위 밖 인용은 `locate`가 nil, 줄 번호 |
| `writing-tutor-target-test.el` | 각 단위의 `beg`/`end`, 최소 글자 수 거절, 리전 없을 때 `user-error` |
| `writing-tutor-api-test.el` | 에러 분류(잘림/형식/HTTP), 응답 파싱, 키 해석 순서(auth-source → env) |
| `writing-tutor-core-test.el` | 가짜 chat 함수 주입: 캐시 히트/미스, 모델이 바뀌면 캐시 미스, 재시도 1회 후 성공, 두 번째도 실패하면 에러, 중복 요청 차단 |
| `writing-tutor-panel-test.el` | 창 방향 판단(가로/세로/정사각), 렌더 문자열, 항목 순회 인덱스 |

실행:

```sh
emacs --batch -L . -L tests -l ert \
  $(for f in tests/*-test.el; do printf ' -l %s' "$f"; done) \
  -f ert-run-tests-batch-and-exit
```

`Makefile`에 `make test`와 `make compile`(경고 없이 바이트 컴파일)을 둔다.
GitHub Actions로 Emacs 28/29/30에서 돌린다.

## 13. 배포와 통합

1. `gh repo create mandoo180/writing-tutor.el --public`
2. 푸시
3. `~/Projects/emacs.light.d/init.el`에 추가:

```elisp
;; Writing feedback -- Gemini 첨삭, 본문은 고치지 않는다
(use-package writing-tutor
  :vc (:url "https://github.com/mandoo180/writing-tutor.el" :rev :newest)
  :commands (writing-tutor-region writing-tutor-paragraph
             writing-tutor-buffer writing-tutor-file writing-tutor-panel)
  :hook ((markdown-mode org-mode text-mode) . writing-tutor-mode))
```

4. 실제 키로 실동작 확인 (문단·리전·버퍼 각 1회, 세 모드 각 1회, 이동/하이라이트,
   가로·세로 프레임에서 창 방향)

`init.el`은 경고 없이 바이트 컴파일되어야 한다 (`emacs.light.d/CLAUDE.md`의 검증
절차).

## 14. 열어 둔 것

- 디스크 캐시 없음. 필요해지면 `writing-tutor--cache`를 파일로 직렬화하는 층만
  얹으면 된다 — 키 설계가 이미 그것을 견딘다
- 영어 산문용 프롬프트는 없다. `writing-tutor-system-prompt-function`으로
  바꿔 끼울 수 있게 열어 둔다
