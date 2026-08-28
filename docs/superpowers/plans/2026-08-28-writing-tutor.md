# writing-tutor.el Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Emacs에서 글을 쓰는 동안 Gemini에게 버리기·지적·질문 세 종류의 첨삭을 받고, 인용을 눌러 본문의 그 자리로 오갈 수 있는 패키지를 만든다. AI는 본문을 절대 고치지 않는다.

**Architecture:** 8개 모듈. 규칙은 전부 순수 함수(인용 검증, 위치 탐색, 프롬프트/스키마, 대상 범위, 응답 파싱, 패널 렌더, 창 방향)로 표현하고, 부수효과(HTTP·버퍼·overlay)는 얇은 껍질로만 남긴다. 그래서 ERT가 네트워크 없이 전부를 검증한다.

**Tech Stack:** GNU Emacs 28.1+, 내장 `url` / `json-parse-string` / `json-serialize` / `cl-lib` / `ucs-normalize` / `auth-source`. 외부 의존성 없음. 테스트는 ERT.

**Spec:** `docs/superpowers/specs/2026-08-28-writing-tutor-design.md`

## Global Constraints

- 패키지 이름 접두사는 예외 없이 `writing-tutor-`. 내부 전용은 `writing-tutor--`.
- 모든 `.el` 파일 첫 줄에 `;;; -*- lexical-binding: t; -*-`.
- 외부 패키지 의존성 **0개**. `Package-Requires: ((emacs "28.1"))`.
- `make compile`이 **경고 하나 없이** 통과해야 한다. 경고가 남은 채로 커밋하지 않는다.
- 사용자에게 보이는 모든 문자열은 한국어.
- **AI는 본문 버퍼를 수정하지 않는다.** `insert`·`delete-region`·`replace-match`를 본문 버퍼에 쓰는 코드는 이 패키지에 존재하지 않는다.
- 기본값 고정: `base-url` = `"https://generativelanguage.googleapis.com/v1beta/openai"`, `model` = `"gemini-3.7-flash"`, `max-tokens` = 1500, `timeout` = 90, `max-notes` = 5, `min-chars` = 100, `side-window-ratio` = 1.3.
- 모드 심볼은 `cut` · `point` · `ask` 셋뿐이고 표시 순서도 이 순서다.
- ERT 테스트는 네트워크를 때리지 않는다. 호출은 `writing-tutor-core-chat-function` 주입으로만 가짜를 쓴다.

---

### Task 1: 뼈대 — 변수·얼굴 모듈과 테스트 러너

**Files:**
- Create: `writing-tutor-vars.el`
- Create: `Makefile`
- Create: `tests/.gitkeep`

**Interfaces:**
- Consumes: 없음
- Produces: `defgroup writing-tutor`; defcustom `writing-tutor-base-url` `writing-tutor-model` `writing-tutor-api-key` `writing-tutor-max-tokens` `writing-tutor-timeout` `writing-tutor-max-notes` `writing-tutor-min-chars` `writing-tutor-default-mode` `writing-tutor-modes` `writing-tutor-side-window-ratio` `writing-tutor-side-window-width` `writing-tutor-bottom-window-height`; defface `writing-tutor-highlight` `writing-tutor-highlight-current` `writing-tutor-heading` `writing-tutor-quote-face` `writing-tutor-missing`; `make compile` / `make test` 타깃

- [ ] **Step 1: `writing-tutor-vars.el` 작성**

```elisp
;;; writing-tutor-vars.el --- Customization for writing-tutor  -*- lexical-binding: t; -*-

;;; Commentary:
;; 설정값과 얼굴만 담은 잎 노드. 다른 모든 모듈이 이 파일을 require 한다.
;; defcustom 을 진입점(`writing-tutor.el')에 모으면 아래쪽 모듈이 전방 참조를
;; 하게 되어 바이트 컴파일이 경고를 뱉는다. 모듈마다 흩어 놓으면 `defgroup' 이
;; 어디 있어야 하는지가 애매해진다. 설정값만 모은 파일을 하나 두면 둘 다 사라진다.

;;; Code:

(defgroup writing-tutor nil
  "Gemini 로 글을 첨삭받는다.  AI 는 본문을 고치지 않는다."
  :group 'text
  :prefix "writing-tutor-")

;;;; 호출

(defcustom writing-tutor-base-url
  "https://generativelanguage.googleapis.com/v1beta/openai"
  "OpenAI 호환 엔드포인트의 뿌리.  끝에 슬래시를 붙이지 않는다.

이 값만 바꾸면 제공자를 갈아끼울 수 있다.  다만 제공자마다 같은 요청에 다르게
구므로 (구조화 출력을 무시하거나, 사고 토큰이 `writing-tutor-max-tokens' 를 다
먹거나) 바꾼 뒤에는 실제 프롬프트로 한 번 재 봐야 한다."
  :type 'string
  :group 'writing-tutor)

(defcustom writing-tutor-model "gemini-3.7-flash"
  "쓸 모델 이름.

`-latest' 같은 움직이는 별칭을 쓰지 않는다 — 제공자가 다른 모델로 바꾸는 날
프롬프트를 재 보지 않은 채로 갈아타게 된다.  이 값은 캐시 키의 일부이므로,
바꾸면 옛 지적이 자동으로 무효가 된다."
  :type 'string
  :group 'writing-tutor)

(defcustom writing-tutor-api-key nil
  "API 키.  문자열이거나, 키를 돌려주는 함수이거나, nil.

nil 이면 `writing-tutor-api-key' 함수가 auth-source → GEMINI_API_KEY →
WRITING_TUTOR_API_KEY 순으로 찾는다."
  :type '(choice (const :tag "auth-source·환경변수에서 찾는다" nil)
                 (string :tag "키 문자열")
                 (function :tag "키를 돌려주는 함수"))
  :group 'writing-tutor)

(defcustom writing-tutor-max-tokens 1500
  "응답 출력 상한(토큰).

참고 구현의 실측: 정상 응답의 완성 토큰은 135~466 이다.  그런데 이 모델은 가끔
폭주해서 상한을 통째로 쓰고 잘린다(5회 중 1회).  상한을 높게 두면 그 한 번이
1분을 태우고 실패한다.  낮게 두면 빨리 실패하고 빨리 다시 부른다."
  :type 'integer
  :group 'writing-tutor)

(defcustom writing-tutor-timeout 90
  "한 번의 호출을 기다리는 최대 시간(초).  실측 9~48초."
  :type 'integer
  :group 'writing-tutor)

;;;; 첨삭

(defcustom writing-tutor-max-notes 5
  "한 모드가 낼 수 있는 지적의 최대 개수.

프롬프트에도 넣고 응답도 이 수로 자른다 — 프롬프트 지시만 믿지 않는다."
  :type 'integer
  :group 'writing-tutor)

(defcustom writing-tutor-min-chars 100
  "첨삭을 걸 수 있는 최소 글자 수(공백 제외).

짧은 글에 다섯 개를 뽑으라고 하면 모델이 지어낸다."
  :type 'integer
  :group 'writing-tutor)

(defcustom writing-tutor-default-mode 'cut
  "단위 명령이 처음 부르는 모드.

기본이 버리기인 것은 그것이 가장 실행 가능한 조언이기 때문이다 — 무엇을 지울지는
바로 할 수 있지만, 무엇을 고칠지는 판단이 더 든다."
  :type '(choice (const :tag "버리기" cut)
                 (const :tag "지적" point)
                 (const :tag "질문" ask))
  :group 'writing-tutor)

(defcustom writing-tutor-modes
  '(markdown-mode gfm-mode org-mode text-mode fundamental-mode)
  "`writing-tutor-global-mode' 가 `writing-tutor-mode' 를 켜는 major mode 목록.

파생 모드도 켜진다 (`derived-mode-p')."
  :type '(repeat symbol)
  :group 'writing-tutor)

;;;; 창

(defcustom writing-tutor-side-window-ratio 1.3
  "프레임의 가로/세로 픽셀 비가 이 값 이상이면 첨삭 창을 오른쪽에 세로로 붙인다.

미만이면 아래에 가로로 붙인다.  16:9 모니터는 1.78, 세로로 세운 모니터는 0.56
이므로 1.3 은 둘을 확실히 가른다."
  :type 'number
  :group 'writing-tutor)

(defcustom writing-tutor-side-window-width 0.36
  "오른쪽 첨삭 창의 폭.  0 과 1 사이면 프레임 폭의 비율, 1 이상이면 칸 수."
  :type 'number
  :group 'writing-tutor)

(defcustom writing-tutor-bottom-window-height 0.35
  "아래쪽 첨삭 창의 높이.  0 과 1 사이면 프레임 높이의 비율, 1 이상이면 줄 수."
  :type 'number
  :group 'writing-tutor)

;;;; 얼굴

(defface writing-tutor-highlight
  '((t :inherit highlight :extend nil))
  "본문에서 인용된 구간."
  :group 'writing-tutor)

(defface writing-tutor-highlight-current
  '((t :inherit isearch :extend nil))
  "본문에서 지금 고른 항목의 인용 구간."
  :group 'writing-tutor)

(defface writing-tutor-heading
  '((t :inherit font-lock-keyword-face :weight bold))
  "첨삭 창의 구획 제목."
  :group 'writing-tutor)

(defface writing-tutor-quote-face
  '((t :inherit font-lock-string-face))
  "첨삭 창에 인용된 구절."
  :group 'writing-tutor)

(defface writing-tutor-missing
  '((t :inherit shadow))
  "본문에서 더 이상 찾을 수 없는 항목.  사람이 이미 고쳤다는 뜻이다."
  :group 'writing-tutor)

(provide 'writing-tutor-vars)
;;; writing-tutor-vars.el ends here
```

- [ ] **Step 2: `Makefile` 작성**

```makefile
EMACS ?= emacs
SRC   := $(wildcard writing-tutor*.el)
TESTS := $(wildcard tests/*-test.el)

.PHONY: all test compile clean

all: compile test

compile:
	@$(EMACS) -Q --batch -L . \
	  --eval '(setq byte-compile-error-on-warn t)' \
	  -f batch-byte-compile $(SRC)

test:
	@$(EMACS) -Q --batch -L . -L tests -l ert \
	  $(foreach f,$(TESTS),-l $(f)) \
	  -f ert-run-tests-batch-and-exit

clean:
	@rm -f *.elc tests/*.elc
```

`byte-compile-error-on-warn` 때문에 경고 하나에 빌드가 죽는다. 그게 목적이다.

- [ ] **Step 3: 컴파일이 통과하는지 확인**

```bash
touch tests/.gitkeep && make clean && make compile
```
Expected: 출력 없이 종료 코드 0. `.elc` 하나가 생긴다.

- [ ] **Step 4: 커밋**

```bash
git add writing-tutor-vars.el Makefile tests/.gitkeep && \
git commit -m "feat: 설정값·얼굴 모듈과 테스트 러너"
```

---

### Task 2: 인용 — 검증과 위치 탐색

이 패키지의 신뢰가 전부 여기 걸려 있다. 하드룰이 "인용 필수"인데 모델이 지어낸 문장을 인용으로 내놓으면, 사람은 원문에서 그 문장을 찾다가 자기 글을 의심하게 된다. 다섯 개 중 하나만 환각이어도 나머지 넷의 신뢰가 같이 죽는다.

**Files:**
- Create: `writing-tutor-quote.el`
- Test: `tests/writing-tutor-quote-test.el`

**Interfaces:**
- Consumes: `writing-tutor-vars` (require만)
- Produces:
  - `(cl-defstruct (writing-tutor-note (:copier nil)) quote why how)` → 접근자 `writing-tutor-note-quote` / `-why` / `-how`, 생성자 `make-writing-tutor-note`
  - `(writing-tutor-quote-normalize S)` → string
  - `(writing-tutor-quote-verify NOTES TEXT)` → `(KEPT-LIST . DROPPED-COUNT)`
  - `(writing-tutor-quote-regexp QUOTE)` → string 또는 nil
  - `(writing-tutor-quote-locate QUOTE BEG END)` → `(START . END)` 또는 nil. **현재 버퍼**에서 찾는다
  - `(writing-tutor-quote-line POS)` → integer

- [ ] **Step 1: 실패하는 테스트 작성**

`tests/writing-tutor-quote-test.el`:

```elisp
;;; writing-tutor-quote-test.el --- -*- lexical-binding: t; -*-
(require 'ert)
(require 'writing-tutor-quote)

(defun wt-test--note (quote &optional why)
  (make-writing-tutor-note :quote quote :why (or why "이유")))

(ert-deftest writing-tutor-quote-normalize/공백을-하나로-줄이고-앞뒤를-턴다 ()
  (should (equal (writing-tutor-quote-normalize "  가  나\n다\t라 ") "가 나 다 라")))

(ert-deftest writing-tutor-quote-verify/빈-인용을-먼저-버린다 ()
  ;; 빈 문자열은 모든 문자열에 포함되므로, 하나라도 통과하면 검증 전체가 무력해진다.
  (let ((r (writing-tutor-quote-verify (list (wt-test--note "") (wt-test--note "   "))
                                       "아무 본문")))
    (should (null (car r)))
    (should (= (cdr r) 2))))

(ert-deftest writing-tutor-quote-verify/공백-차이는-환각이-아니다 ()
  (let ((r (writing-tutor-quote-verify (list (wt-test--note "봄이  왔다"))
                                       "긴 겨울 끝에 봄이 왔다.")))
    (should (= (length (car r)) 1))
    (should (= (cdr r) 0))))

(ert-deftest writing-tutor-quote-verify/개행을-공백으로-바꾼-인용도-통과한다 ()
  (let ((r (writing-tutor-quote-verify (list (wt-test--note "봄이 왔다"))
                                       "긴 겨울 끝에 봄이\n왔다.")))
    (should (= (length (car r)) 1))))

(ert-deftest writing-tutor-quote-verify/본문에-없으면-버리고-센다 ()
  (let ((r (writing-tutor-quote-verify
            (list (wt-test--note "봄이 왔다") (wt-test--note "여름이 갔다"))
            "긴 겨울 끝에 봄이 왔다.")))
    (should (= (length (car r)) 1))
    (should (= (cdr r) 1))))

(ert-deftest writing-tutor-quote-verify/중복은-합친-것이지-버린-것이-아니다 ()
  (let ((r (writing-tutor-quote-verify
            (list (wt-test--note "봄이 왔다") (wt-test--note "봄이  왔다"))
            "봄이 왔다.")))
    (should (= (length (car r)) 1))
    (should (= (cdr r) 0))))

(ert-deftest writing-tutor-quote-verify/순서를-지킨다 ()
  (let* ((r (writing-tutor-quote-verify
             (list (wt-test--note "겨울") (wt-test--note "봄"))
             "겨울 끝에 봄"))
         (kept (car r)))
    (should (equal (mapcar #'writing-tutor-note-quote kept) '("겨울" "봄")))))

(ert-deftest writing-tutor-quote-regexp/빈-인용은-nil ()
  (should (null (writing-tutor-quote-regexp "   "))))

(ert-deftest writing-tutor-quote-regexp/정규식-메타문자를-막는다 ()
  (with-temp-buffer
    (insert "값은 a.c 이다")
    (should (writing-tutor-quote-locate "a.c" (point-min) (point-max)))
    (should-not (writing-tutor-quote-locate "abc" (point-min) (point-max)))))

(ert-deftest writing-tutor-quote-locate/공백-차이를-넘어-찾는다 ()
  (with-temp-buffer
    (insert "긴 겨울 끝에 봄이\n왔다.")
    (let ((loc (writing-tutor-quote-locate "봄이 왔다" (point-min) (point-max))))
      (should loc)
      (should (equal (buffer-substring-no-properties (car loc) (cdr loc)) "봄이\n왔다")))))

(ert-deftest writing-tutor-quote-locate/범위-밖은-찾지-않는다 ()
  ;; 리전·문단 첨삭에서 범위 밖의 같은 문구로 점프하는 것을 막는 검사다.
  (with-temp-buffer
    (insert "봄이 왔다.\n\n둘째 문단. 봄이 왔다.")
    (let ((beg (save-excursion (goto-char (point-min)) (forward-line 2) (point))))
      (should (writing-tutor-quote-locate "둘째 문단" beg (point-max)))
      (should-not (writing-tutor-quote-locate "봄이 왔다" beg (+ beg 5))))))

(ert-deftest writing-tutor-quote-locate/첫-번째-것을-준다 ()
  (with-temp-buffer
    (insert "봄. 봄.")
    (should (equal (writing-tutor-quote-locate "봄" (point-min) (point-max))
                   (cons 1 2)))))

(ert-deftest writing-tutor-quote-locate/못-찾으면-point-를-옮기지-않는다 ()
  (with-temp-buffer
    (insert "봄이 왔다.")
    (goto-char 3)
    (writing-tutor-quote-locate "없는 말" (point-min) (point-max))
    (should (= (point) 3))))

(ert-deftest writing-tutor-quote-line/1부터-센다 ()
  (with-temp-buffer
    (insert "한 줄\n두 줄\n세 줄")
    (should (= (writing-tutor-quote-line (point-min)) 1))
    (should (= (writing-tutor-quote-line (point-max)) 3))))

(provide 'writing-tutor-quote-test)
;;; writing-tutor-quote-test.el ends here
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `Cannot open load file: writing-tutor-quote`

- [ ] **Step 3: `writing-tutor-quote.el` 구현**

```elisp
;;; writing-tutor-quote.el --- Quote verification and location  -*- lexical-binding: t; -*-

;;; Commentary:
;; 검증과 위치 탐색이 **한 파일에** 있는 것은 의도적이다.  둘의 관대함이
;; 갈라지면 "검증이 통과시킨 인용을 화면이 못 찾는" 상태가 조용히 생기고,
;; 그러면 "항목을 누르면 그 자리로" 라는 이 패키지의 유일한 약속이 깨진다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ucs-normalize)
(require 'writing-tutor-vars)

(cl-defstruct (writing-tutor-note (:copier nil))
  "AI 지적 하나.
QUOTE 는 원문에서 그대로 따온 구절, WHY 는 한 줄 이유(질문 모드에서는 질문
자체), HOW 는 무엇을 하면 되는지의 방향 — 지적 모드에만 있고 그 밖에는 nil."
  quote why how)

(defun writing-tutor-quote-normalize (s)
  "S 를 비교용으로 정규화한다.  NFC + 연속 공백 축약 + 앞뒤 제거.

판정을 느슨하게 하는 이유: 모델이 공백을 줄이거나 개행을 공백으로 바꿔
인용하는 것은 환각이 아니다."
  (string-trim
   (replace-regexp-in-string "[[:space:]]+" " " (ucs-normalize-NFC-string s))))

(defun writing-tutor-quote-verify (notes text)
  "NOTES 의 인용이 TEXT 에 실재하는지 검사한다.
살아남은 노트 리스트와 버린 개수의 cons 를 돌려준다."
  (let ((hay (writing-tutor-quote-normalize text))
        (seen (make-hash-table :test #'equal))
        (kept nil) (dropped 0))
    (dolist (n notes)
      (let ((q (writing-tutor-quote-normalize (writing-tutor-note-quote n))))
        (cond
         ;; 빈 인용을 반드시 먼저 거른다 — 빈 문자열은 모든 문자열에 포함되므로,
         ;; 하나라도 통과하는 순간 이 검증 전체가 무력해진다.
         ((string-empty-p q) (setq dropped (1+ dropped)))
         ((not (string-search q hay)) (setq dropped (1+ dropped)))
         ;; 중복은 버린 게 아니라 합친 것이므로 dropped 에 세지 않는다.
         ((gethash q seen) nil)
         (t (puthash q t seen) (push n kept)))))
    (cons (nreverse kept) dropped)))

(defun writing-tutor-quote-regexp (quote)
  "QUOTE 를 버퍼에서 찾기 위한 정규식.  빈 인용이면 nil.

`writing-tutor-quote-verify' 와 **같은 관대함**을 가져야 한다: 낱말 사이의
공백은 개행을 포함해 어떤 공백으로도 벌어질 수 있다."
  (let ((words (split-string (ucs-normalize-NFC-string quote) "[[:space:]]+" t)))
    (when words
      (mapconcat #'regexp-quote words "[[:space:]]+"))))

(defun writing-tutor-quote-locate (quote beg end)
  "현재 버퍼의 BEG 와 END 사이에서 QUOTE 를 찾는다.
찾으면 (START . END), 못 찾으면 nil.  point 는 건드리지 않는다.

nil 은 실패가 아니라 정상적인 상태다: 사람이 그 사이에 그 부분을 고쳤다는
뜻이고, 패널은 그 항목을 흐리게 표시한다."
  (let ((re (writing-tutor-quote-regexp quote)))
    (when re
      (save-excursion
        (save-restriction
          (widen)
          (goto-char beg)
          (when (re-search-forward re end t)
            (cons (match-beginning 0) (match-end 0))))))))

(defun writing-tutor-quote-line (pos)
  "현재 버퍼에서 POS 의 줄 번호.  1 부터 센다."
  (line-number-at-pos pos t))

(provide 'writing-tutor-quote)
;;; writing-tutor-quote.el ends here
```

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 14 tests PASS, 컴파일 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor-quote.el tests/writing-tutor-quote-test.el && \
git commit -m "feat: 인용 검증과 위치 탐색"
```

---

### Task 3: 프롬프트 — 3 모드, 스키마, 응답 정형

**Files:**
- Create: `writing-tutor-prompt.el`
- Test: `tests/writing-tutor-prompt-test.el`

**Interfaces:**
- Consumes: `writing-tutor-quote` (`make-writing-tutor-note`, 접근자), `writing-tutor-vars` (`writing-tutor-max-notes`)
- Produces:
  - `writing-tutor-prompt-modes` → `'(cut point ask)` (표시 순서)
  - `(writing-tutor-prompt-label MODE)` → `"버리기"` / `"지적"` / `"질문"`
  - `(writing-tutor-prompt-hint MODE)` → 한 줄 설명 string
  - `(writing-tutor-prompt-has-direction-p MODE)` → boolean
  - `(writing-tutor-prompt-system)` → string
  - `(writing-tutor-prompt-user MODE TEXT)` → string
  - `(writing-tutor-prompt-schema MODE)` → plist (json-serialize 가능)
  - `(writing-tutor-prompt-hash MODE)` → 16자 string
  - `(writing-tutor-prompt-shape-notes RAW MODE)` → `(NOTES . MALFORMED-COUNT)`. RAW 는 vector 또는 list

- [ ] **Step 1: 실패하는 테스트 작성**

`tests/writing-tutor-prompt-test.el`:

```elisp
;;; writing-tutor-prompt-test.el --- -*- lexical-binding: t; -*-
(require 'ert)
(require 'writing-tutor-prompt)

(ert-deftest writing-tutor-prompt-modes/버리기가-먼저다 ()
  (should (equal writing-tutor-prompt-modes '(cut point ask))))

(ert-deftest writing-tutor-prompt-system/하드룰을-담는다 ()
  (let ((s (writing-tutor-prompt-system)))
    (should (string-search "대안 문장을 절대 제시하지 않는다" s))
    (should (string-search "칭찬하지 않는다" s))
    (should (string-search (format "지적은 최대 %d개" writing-tutor-max-notes) s))))

(ert-deftest writing-tutor-prompt-system/최대-개수를-설정에서-읽는다 ()
  (let ((writing-tutor-max-notes 3))
    (should (string-search "지적은 최대 3개" (writing-tutor-prompt-system)))))

(ert-deftest writing-tutor-prompt-user/지시와-본문을-구분자로-감싼다 ()
  (let ((u (writing-tutor-prompt-user 'cut "본문이다")))
    (should (string-search "모드 C(버리기)" u))
    (should (string-search "\n---\n본문이다\n---" u))))

(ert-deftest writing-tutor-prompt-has-direction-p/지적만-방향을-낸다 ()
  (should (writing-tutor-prompt-has-direction-p 'point))
  (should-not (writing-tutor-prompt-has-direction-p 'cut))
  (should-not (writing-tutor-prompt-has-direction-p 'ask)))

(ert-deftest writing-tutor-prompt-schema/버리기에는-how-자리가-없다 ()
  (let* ((json (json-serialize (writing-tutor-prompt-schema 'cut))))
    (should (string-search "\"quote\"" json))
    (should-not (string-search "\"how\"" json))
    (should (string-search "\"additionalProperties\":false" json))))

(ert-deftest writing-tutor-prompt-schema/지적에는-how-가-필수다 ()
  (let ((json (json-serialize (writing-tutor-prompt-schema 'point))))
    (should (string-search "\"how\"" json))))

(ert-deftest writing-tutor-prompt-schema/최대-개수를-담는다 ()
  (let* ((writing-tutor-max-notes 4)
         (json (json-serialize (writing-tutor-prompt-schema 'ask))))
    (should (string-search "\"maxItems\":4" json))))

(ert-deftest writing-tutor-prompt-hash/16자다 ()
  (should (= (length (writing-tutor-prompt-hash 'cut)) 16)))

(ert-deftest writing-tutor-prompt-hash/모드마다-다르다 ()
  (should-not (equal (writing-tutor-prompt-hash 'cut)
                     (writing-tutor-prompt-hash 'point))))

(ert-deftest writing-tutor-prompt-hash/최대-개수가-바뀌면-바뀐다 ()
  ;; 프롬프트와 스키마가 함께 바뀌므로 옛 캐시가 자동 무효가 되어야 한다.
  (let ((a (writing-tutor-prompt-hash 'cut))
        (b (let ((writing-tutor-max-notes 3)) (writing-tutor-prompt-hash 'cut))))
    (should-not (equal a b))))

(ert-deftest writing-tutor-prompt-shape-notes/quote-나-why-가-없으면-버린다 ()
  (let ((r (writing-tutor-prompt-shape-notes
            (vector '((quote . "가") (why . "나"))
                    '((why . "이유만"))
                    '((quote . "인용만"))
                    "문자열")
            'cut)))
    (should (= (length (car r)) 1))
    (should (= (cdr r) 3))))

(ert-deftest writing-tutor-prompt-shape-notes/how-는-지적-모드에서만-남는다 ()
  (let* ((raw (vector '((quote . "가") (why . "나") (how . "다"))))
         (point-r (car (writing-tutor-prompt-shape-notes raw 'point)))
         (cut-r (car (writing-tutor-prompt-shape-notes raw 'cut))))
    (should (equal (writing-tutor-note-how (car point-r)) "다"))
    (should (null (writing-tutor-note-how (car cut-r))))))

(ert-deftest writing-tutor-prompt-shape-notes/how-가-없어도-항목을-버리지-않는다 ()
  ;; 방향 없는 지적도 지적이다.
  (let ((r (writing-tutor-prompt-shape-notes
            (vector '((quote . "가") (why . "나"))) 'point)))
    (should (= (length (car r)) 1))
    (should (= (cdr r) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/최대-개수를-넘으면-자른다 ()
  ;; 프롬프트 지시만 믿지 않는다.
  (let* ((writing-tutor-max-notes 2)
         (raw (vector '((quote . "1") (why . "a")) '((quote . "2") (why . "b"))
                      '((quote . "3") (why . "c"))))
         (r (writing-tutor-prompt-shape-notes raw 'cut)))
    (should (= (length (car r)) 2))))

(ert-deftest writing-tutor-prompt-shape-notes/리스트도-받는다 ()
  (let ((r (writing-tutor-prompt-shape-notes
            (list '((quote . "가") (why . "나"))) 'cut)))
    (should (= (length (car r)) 1))))

(provide 'writing-tutor-prompt-test)
;;; writing-tutor-prompt-test.el ends here
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `Cannot open load file: writing-tutor-prompt`

- [ ] **Step 3: `writing-tutor-prompt.el` 구현**

`json-parse-string` 은 기본으로 객체를 alist(심볼 키)로 준다 — `shape-notes` 는 그 모양(`(quote . "…")`)을 받는다.

```elisp
;;; writing-tutor-prompt.el --- Prompts and schemas  -*- lexical-binding: t; -*-

;;; Commentary:
;; 이 문구들은 바꾸지 않는다.  참고 구현에서 하나하나 실패를 겪고 나온 문장들이다
;; (모델이 대안 문장을 지어내던 것, 칭찬으로 절반을 채우던 것, 요약한 인용을
;; 주던 것).

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'writing-tutor-vars)
(require 'writing-tutor-quote)

(defconst writing-tutor-prompt-modes '(cut point ask)
  "모드 심볼.  화면에 보이는 순서와 **같다**.

버리기가 먼저인 것은 그것이 가장 실행 가능한 조언이기 때문이다.")

(defconst writing-tutor-prompt--labels
  '((cut . "버리기") (point . "지적") (ask . "질문")))

(defconst writing-tutor-prompt--hints
  '((cut . "지워도 글이 상하지 않는 곳")
    (point . "문제와 방향")
    (ask . "답해 볼 것")))

(defconst writing-tutor-prompt--instructions
  '((cut . "모드 C(버리기). 지워도 글이 상하지 않는 부분만 고른다. 왜 지워도 되는지 한 줄.")
    (point . "모드 A(지적+제안). 문제가 되는 부분만 인용해 지적하고(why), 무엇을 하면 되는지 방향만 한 줄로 준다(how).")
    (ask . "모드 B(질문). 인용한 부분에 대해 질문만 던진다. 판단이나 지시를 하지 않는다.")))

(defun writing-tutor-prompt-label (mode)
  "MODE 의 한국어 이름."
  (or (alist-get mode writing-tutor-prompt--labels) (symbol-name mode)))

(defun writing-tutor-prompt-hint (mode)
  "MODE 가 무엇을 주는지 한 줄 설명."
  (or (alist-get mode writing-tutor-prompt--hints) ""))

(defun writing-tutor-prompt-has-direction-p (mode)
  "MODE 가 방향(how)을 내는가.  지금은 지적 모드뿐이다."
  (eq mode 'point))

(defun writing-tutor-prompt-system ()
  "공통 하드룰."
  (string-join
   (list "너는 한국어 산문 퇴고 보조다. 아래 규칙을 어기면 실패다."
         ""
         "- 대안 문장을 절대 제시하지 않는다. 고쳐 쓴 문장을 보여주지 않는다."
         (format "- 지적은 최대 %d개." writing-tutor-max-notes)
         "- 모든 지적은 원문에서 **그대로 따온** 인용(quote)을 포함해야 한다. 요약하거나 바꿔 쓰지 않는다."
         "- 칭찬하지 않는다. 잘한 점을 말하지 않는다."
         "- 이유(why)는 한 줄로 짧게."
         "- 반드시 주어진 JSON 스키마로만 답한다.")
   "\n"))

(defun writing-tutor-prompt-user (mode text)
  "MODE 지시와 TEXT 를 담은 사용자 프롬프트."
  (format "%s\n\n---\n%s\n---" (alist-get mode writing-tutor-prompt--instructions) text))

(defun writing-tutor-prompt-schema (mode)
  "MODE 의 구조화 출력 스키마.  `json-serialize' 에 그대로 넘길 수 있다.

`how' 자리는 지적 모드에만 만든다.  `additionalProperties: false' 와 함께 두면
모델이 그 필드를 낼 자리 자체가 사라진다 — 그래도 `writing-tutor-prompt-shape-notes'
가 한 번 더 벗긴다."
  (let* ((direction (writing-tutor-prompt-has-direction-p mode))
         (props (if direction
                    '(:quote (:type "string") :why (:type "string") :how (:type "string"))
                  '(:quote (:type "string") :why (:type "string"))))
         (required (if direction ["quote" "why" "how"] ["quote" "why"])))
    (list :type "object"
          :properties
          (list :items
                (list :type "array"
                      :maxItems writing-tutor-max-notes
                      :items (list :type "object"
                                   :properties props
                                   :required required
                                   :additionalProperties :false)))
          :required ["items"]
          :additionalProperties :false)))

(defun writing-tutor-prompt-hash (mode)
  "프롬프트 템플릿의 지문.  캐시 키의 일부다.

프롬프트나 스키마를 고치면 해시가 바뀌어 옛 응답이 자동으로 무효가 된다.
스키마도 함께 해시하는 이유: `writing-tutor-max-notes' 를 바꾸면 프롬프트 한
줄과 스키마가 같이 바뀌는데, 스키마를 빼면 두 설정이 같은 캐시를 나눠 쓴다."
  (substring
   (secure-hash 'sha256
                (concat (writing-tutor-prompt-system)
                        (alist-get mode writing-tutor-prompt--instructions)
                        (json-serialize (writing-tutor-prompt-schema mode))))
   0 16))

(defun writing-tutor-prompt--field (obj key)
  "OBJ(alist) 에서 KEY 의 값을 문자열일 때만 돌려준다."
  (let ((v (cdr (assq key obj))))
    (and (stringp v) v)))

(defun writing-tutor-prompt-shape-notes (raw mode)
  "RAW 항목을 MODE 가 허용하는 모양의 노트로만 남긴다.
노트 리스트와 버린 개수의 cons 를 돌려준다.

프롬프트 지시만 믿지 않는다.  여기서 벗기지 않으면 모델의 변덕 한 번이
버리기 항목에 방향(how)을 달아 버린다."
  (let ((items nil) (n 0))
    (catch 'full
      (mapc (lambda (r)
              (let ((quote (and (consp r) (writing-tutor-prompt--field r 'quote)))
                    (why (and (consp r) (writing-tutor-prompt--field r 'why))))
                (when (and quote why)
                  (push (make-writing-tutor-note
                         :quote quote :why why
                         :how (and (writing-tutor-prompt-has-direction-p mode)
                                   (writing-tutor-prompt--field r 'how)))
                        items)
                  (setq n (1+ n))
                  (when (>= n writing-tutor-max-notes) (throw 'full nil)))))
            raw))
    (cons (nreverse items) (- (length raw) n))))

(provide 'writing-tutor-prompt)
;;; writing-tutor-prompt.el ends here
```

주의: `(length raw)` 는 vector 와 list 모두에서 동작한다. 절단으로 남긴 항목도 `malformed` 에 세게 되는데, 절단은 5개 초과일 때만 일어나고 그때 화면에는 이미 5개가 차 있으므로 오해를 부르지 않는다.

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 전부 PASS, 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor-prompt.el tests/writing-tutor-prompt-test.el && \
git commit -m "feat: 3 모드 프롬프트·스키마·응답 정형"
```

---

### Task 4: 대상 — 파일·버퍼·문단·리전

**Files:**
- Create: `writing-tutor-target.el`
- Test: `tests/writing-tutor-target-test.el`

**Interfaces:**
- Consumes: `writing-tutor-vars` (`writing-tutor-min-chars`)
- Produces:
  - `(cl-defstruct (writing-tutor-target (:copier nil)) kind text buffer beg end id)`
  - `(writing-tutor-target-for KIND)` → target. KIND 는 `region`/`paragraph`/`buffer`/`file`. 조건이 안 맞으면 `user-error`
  - `(writing-tutor-target-kind-label KIND)` → `"리전"` / `"문단"` / `"버퍼"` / `"파일"`
  - `(writing-tutor-target-visible-chars TEXT)` → integer (공백 제외 글자 수)

- [ ] **Step 1: 실패하는 테스트 작성**

`tests/writing-tutor-target-test.el`:

```elisp
;;; writing-tutor-target-test.el --- -*- lexical-binding: t; -*-
(require 'ert)
(require 'writing-tutor-target)

(defun wt-test--long (&optional prefix)
  (concat (or prefix "") (make-string 150 ?가)))

(ert-deftest writing-tutor-target-visible-chars/공백을-세지-않는다 ()
  (should (= (writing-tutor-target-visible-chars " 가 나\n다\t") 3)))

(ert-deftest writing-tutor-target-for/버퍼는-전체를-잡는다 ()
  (with-temp-buffer
    (insert (wt-test--long))
    (let ((tg (writing-tutor-target-for 'buffer)))
      (should (eq (writing-tutor-target-kind tg) 'buffer))
      (should (= (writing-tutor-target-beg tg) (point-min)))
      (should (= (writing-tutor-target-end tg) (point-max)))
      (should (eq (writing-tutor-target-buffer tg) (current-buffer))))))

(ert-deftest writing-tutor-target-for/짧은-글은-막는다 ()
  (with-temp-buffer
    (insert "짧다")
    (should-error (writing-tutor-target-for 'buffer) :type 'user-error)))

(ert-deftest writing-tutor-target-for/리전이-없으면-막는다 ()
  (with-temp-buffer
    (insert (wt-test--long))
    (deactivate-mark)
    (should-error (writing-tutor-target-for 'region) :type 'user-error)))

(ert-deftest writing-tutor-target-for/리전은-그-범위만-잡는다 ()
  (with-temp-buffer
    (insert "머리말. ")
    (let ((beg (point)))
      (insert (wt-test--long))
      (set-mark beg)
      (goto-char (point-max))
      (activate-mark)
      (let ((tg (writing-tutor-target-for 'region)))
        (should (= (writing-tutor-target-beg tg) beg))
        (should-not (string-search "머리말" (writing-tutor-target-text tg)))))))

(ert-deftest writing-tutor-target-for/문단은-빈-줄-사이만-잡는다 ()
  (with-temp-buffer
    (insert "첫 문단.\n\n" (wt-test--long "둘째 문단. ") "\n\n셋째 문단.")
    (goto-char (point-min))
    (forward-line 2)
    (let ((tg (writing-tutor-target-for 'paragraph)))
      (should (string-search "둘째 문단" (writing-tutor-target-text tg)))
      (should-not (string-search "첫 문단" (writing-tutor-target-text tg)))
      (should-not (string-search "셋째 문단" (writing-tutor-target-text tg))))))

(ert-deftest writing-tutor-target-for/빈-줄-위에서는-문단을-못-잡는다 ()
  (with-temp-buffer
    (insert (wt-test--long "첫 문단. ") "\n\n\n" (wt-test--long "셋째. "))
    (goto-char (point-min))
    (forward-line 2)
    (should-error (writing-tutor-target-for 'paragraph) :type 'user-error)))

(ert-deftest writing-tutor-target-for/id-는-범위마다-다르다 ()
  (with-temp-buffer
    (rename-buffer "글.md" t)
    (insert (wt-test--long))
    (let ((a (writing-tutor-target-for 'buffer))
          (b (progn (set-mark (point-min)) (goto-char (point-max))
                    (activate-mark) (writing-tutor-target-for 'region))))
      (should (string-search "글.md" (writing-tutor-target-id a)))
      (should-not (equal (writing-tutor-target-id a) (writing-tutor-target-id b))))))

(ert-deftest writing-tutor-target-kind-label/한국어다 ()
  (should (equal (writing-tutor-target-kind-label 'paragraph) "문단"))
  (should (equal (writing-tutor-target-kind-label 'file) "파일")))

(provide 'writing-tutor-target-test)
;;; writing-tutor-target-test.el ends here
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `Cannot open load file: writing-tutor-target`

- [ ] **Step 3: `writing-tutor-target.el` 구현**

```elisp
;;; writing-tutor-target.el --- What to send  -*- lexical-binding: t; -*-

;;; Commentary:
;; BEG/END 를 들고 다니는 이유: 리전·문단 첨삭에서 인용을 버퍼 전체에서 찾으면
;; 범위 밖의 같은 문구로 점프한다.  탐색은 항상 이 범위 안에서만 한다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'writing-tutor-vars)

(cl-defstruct (writing-tutor-target (:copier nil))
  "첨삭할 대상.
KIND 는 region/paragraph/buffer/file, TEXT 는 보낼 본문, BUFFER·BEG·END 는
결과를 되짚어 갈 자리, ID 는 캐시와 중복 차단의 키다."
  kind text buffer beg end id)

(defconst writing-tutor-target--labels
  '((region . "리전") (paragraph . "문단") (buffer . "버퍼") (file . "파일")))

(defun writing-tutor-target-kind-label (kind)
  "KIND 의 한국어 이름."
  (or (alist-get kind writing-tutor-target--labels) (symbol-name kind)))

(defun writing-tutor-target-visible-chars (text)
  "TEXT 의 공백 제외 글자 수."
  (length (replace-regexp-in-string "[[:space:]]" "" text)))

(defun writing-tutor-target--paragraph-bounds ()
  "현재 문단의 (BEG . END).  빈 줄 위면 nil."
  (save-excursion
    (unless (string-blank-p (thing-at-point 'line t))
      (let ((end (progn (forward-paragraph) (point)))
            (beg (progn (backward-paragraph) (point))))
        (cons (save-excursion (goto-char beg) (skip-chars-forward "[:space:]\n") (point))
              end)))))

(defun writing-tutor-target--bounds (kind)
  "KIND 의 (BEG . END).  조건이 안 맞으면 `user-error'."
  (pcase kind
    ('region
     (unless (use-region-p) (user-error "리전이 없습니다 — 먼저 범위를 잡아 주세요"))
     (cons (region-beginning) (region-end)))
    ('paragraph
     (or (writing-tutor-target--paragraph-bounds)
         (user-error "빈 줄입니다 — 문단 안으로 커서를 옮겨 주세요")))
    ('buffer (cons (point-min) (point-max)))
    ('file
     (unless buffer-file-name
       (user-error "파일에 연결되지 않은 버퍼입니다 — 버퍼 단위(C-c w b)를 쓰세요"))
     ;; 저장한 뒤의 내용을 보낸다.  "파일 단위"라고 말해 놓고 미저장 편집을
     ;; 보내면 사람이 나중에 파일을 열어 보고 다른 글을 본다.
     (when (buffer-modified-p) (save-buffer))
     (cons (point-min) (point-max)))
    (_ (error "알 수 없는 대상 단위: %s" kind))))

(defun writing-tutor-target-for (kind)
  "현재 버퍼에서 KIND 대상을 만든다.  조건이 안 맞으면 `user-error'."
  (let* ((bounds (writing-tutor-target--bounds kind))
         (beg (car bounds)) (end (cdr bounds))
         (text (buffer-substring-no-properties beg end))
         (n (writing-tutor-target-visible-chars text)))
    (when (< n writing-tutor-min-chars)
      (user-error "%d자 — %d자를 넘긴 뒤에 첨삭할 수 있습니다"
                  n writing-tutor-min-chars))
    (make-writing-tutor-target
     :kind kind :text text :buffer (current-buffer) :beg beg :end end
     :id (format "%s:%s:%d-%d" (buffer-name) kind beg end))))

(provide 'writing-tutor-target)
;;; writing-tutor-target.el ends here
```

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 전부 PASS, 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor-target.el tests/writing-tutor-target-test.el && \
git commit -m "feat: 파일·버퍼·문단·리전 대상"
```

---

### Task 5: API — 키 해석, 요청 조립, 응답 해석, 비동기 호출

**Files:**
- Create: `writing-tutor-api.el`
- Test: `tests/writing-tutor-api-test.el`

**Interfaces:**
- Consumes: `writing-tutor-vars`
- Produces:
  - 에러 심볼 `writing-tutor-error` (뿌리) / `writing-tutor-not-configured` / `writing-tutor-call-failed` / `writing-tutor-retryable` / `writing-tutor-truncated` / `writing-tutor-malformed`
  - `(writing-tutor-api-key)` → string, 없으면 `writing-tutor-not-configured` signal
  - `(writing-tutor-api-payload MESSAGES SCHEMA)` → JSON string
  - `(writing-tutor-api-interpret STATUS BODY)` → plist `(:text S :finish-reason S-or-nil :model S-or-nil)`, 실패면 signal
  - `(writing-tutor-api-chat MESSAGES SCHEMA CALLBACK)` → nil. CALLBACK 은 `(RESULT ERR)` 로 **정확히 한 번** 불린다. RESULT 는 interpret 의 plist 에 `:latency-ms` 를 더한 것, ERR 는 `(SYMBOL . DATA)`
  - `(writing-tutor-api-log FORMAT &rest ARGS)` → `*writing-tutor-log*` 에 한 줄

- [ ] **Step 1: 실패하는 테스트 작성**

`tests/writing-tutor-api-test.el`:

```elisp
;;; writing-tutor-api-test.el --- -*- lexical-binding: t; -*-
(require 'ert)
(require 'writing-tutor-api)

(defun wt-test--body (content &optional finish)
  (json-serialize
   (list :choices (vector (list :message (list :content content)
                                :finish_reason (or finish "stop")))
         :model "gemini-3.7-flash")))

(ert-deftest writing-tutor-api-key/문자열-설정을-그대로-쓴다 ()
  (let ((writing-tutor-api-key "sk-직접"))
    (should (equal (writing-tutor-api-key) "sk-직접"))))

(ert-deftest writing-tutor-api-key/함수-설정을-부른다 ()
  (let ((writing-tutor-api-key (lambda () "sk-함수")))
    (should (equal (writing-tutor-api-key) "sk-함수"))))

(ert-deftest writing-tutor-api-key/환경변수로-내려간다 ()
  (let ((writing-tutor-api-key nil)
        (process-environment (cons "GEMINI_API_KEY=sk-환경" process-environment)))
    (cl-letf (((symbol-function 'auth-source-search) (lambda (&rest _) nil)))
      (should (equal (writing-tutor-api-key) "sk-환경")))))

(ert-deftest writing-tutor-api-key/auth-source-가-환경변수보다-먼저다 ()
  (let ((writing-tutor-api-key nil)
        (process-environment (cons "GEMINI_API_KEY=sk-환경" process-environment)))
    (cl-letf (((symbol-function 'auth-source-search)
               (lambda (&rest _) (list (list :secret "sk-auth")))))
      (should (equal (writing-tutor-api-key) "sk-auth")))))

(ert-deftest writing-tutor-api-key/없으면-설정-오류를-던진다 ()
  (let ((writing-tutor-api-key nil)
        (process-environment '()))
    (cl-letf (((symbol-function 'auth-source-search) (lambda (&rest _) nil)))
      (should-error (writing-tutor-api-key) :type 'writing-tutor-not-configured))))

(ert-deftest writing-tutor-api-payload/모델과-상한과-스키마를-담는다 ()
  (let* ((writing-tutor-model "m1") (writing-tutor-max-tokens 123)
         (json (writing-tutor-api-payload
                '(((role . "user") (content . "안녕"))) '(:type "object"))))
    (should (string-search "\"model\":\"m1\"" json))
    (should (string-search "\"max_tokens\":123" json))
    (should (string-search "\"json_schema\"" json))
    (should (string-search "\"strict\":true" json))))

(ert-deftest writing-tutor-api-interpret/정상-응답에서-본문을-꺼낸다 ()
  (let ((r (writing-tutor-api-interpret 200 (wt-test--body "{\"items\":[]}"))))
    (should (equal (plist-get r :text) "{\"items\":[]}"))
    (should (equal (plist-get r :finish-reason) "stop"))))

(ert-deftest writing-tutor-api-interpret/잘림을-여기서-끝낸다 ()
  ;; 아래로 흘려보내면 JSON 파싱이 던지고 "형식 오류"로 잘못 분류돼
  ;; 같은 길이 제한에 다시 걸린다.
  (should-error (writing-tutor-api-interpret 200 (wt-test--body "{\"item" "length"))
                :type 'writing-tutor-truncated))

(ert-deftest writing-tutor-api-interpret/비-2xx-는-본문을-메시지에-싣는다 ()
  (let ((err (should-error (writing-tutor-api-interpret 429 "쿼터를 넘었습니다")
                           :type 'writing-tutor-call-failed)))
    (should (string-search "429" (format "%s" err)))
    (should (string-search "쿼터를 넘었습니다" (format "%s" err)))))

(ert-deftest writing-tutor-api-interpret/본문이-없으면-호출-실패다 ()
  (should-error (writing-tutor-api-interpret 200 (json-serialize '(:choices [])))
                :type 'writing-tutor-call-failed))

(ert-deftest writing-tutor-api-interpret/JSON-이-아니면-호출-실패다 ()
  (should-error (writing-tutor-api-interpret 200 "<html>502</html>")
                :type 'writing-tutor-call-failed))

(ert-deftest writing-tutor-api-error/재시도-가능한-둘은-부모를-공유한다 ()
  (should (memq 'writing-tutor-retryable (get 'writing-tutor-truncated 'error-conditions)))
  (should (memq 'writing-tutor-retryable (get 'writing-tutor-malformed 'error-conditions)))
  (should-not (memq 'writing-tutor-retryable
                    (get 'writing-tutor-call-failed 'error-conditions))))

(provide 'writing-tutor-api-test)
;;; writing-tutor-api-test.el ends here
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `Cannot open load file: writing-tutor-api`

- [ ] **Step 3: `writing-tutor-api.el` 구현**

```elisp
;;; writing-tutor-api.el --- OpenAI-compatible chat call  -*- lexical-binding: t; -*-

;;; Commentary:
;; 순수한 부분(키 해석 · 요청 조립 · 응답 해석)과 부수효과(`url-retrieve')를
;; 갈라 둔다.  규칙은 전부 순수한 쪽에 있으므로 ERT 가 네트워크 없이 검증한다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'url)
(require 'url-http)
(require 'auth-source)
(require 'writing-tutor-vars)

(define-error 'writing-tutor-error "writing-tutor")
(define-error 'writing-tutor-not-configured
  "AI가 설정되지 않았습니다" 'writing-tutor-error)
(define-error 'writing-tutor-call-failed
  "AI 호출에 실패했습니다" 'writing-tutor-error)
;; 재시도할 값어치가 있는 실패.  둘 다 **간헐적**이라는 것이 공통점이다.
;; 잘림은 모자란 게 아니라 폭주이고, 폭주는 다시 부르면 지나간다.
(define-error 'writing-tutor-retryable
  "다시 불러 볼 만한 실패" 'writing-tutor-error)
(define-error 'writing-tutor-truncated
  "응답이 잘렸습니다" 'writing-tutor-retryable)
(define-error 'writing-tutor-malformed
  "AI가 형식을 어겼습니다" 'writing-tutor-retryable)

(defconst writing-tutor-api--log-buffer "*writing-tutor-log*")

(defun writing-tutor-api-log (format &rest args)
  "FORMAT/ARGS 를 진단용 버퍼에 한 줄 남긴다.

깨진 응답의 **원문 전체**가 여기 남는다.  사람 화면에는 무슨 일이 일어났는지만
말한다 — 깨진 JSON 을 글 쓰는 사람 화면에 붙여 놓는 것은 정보가 아니라 소음이고,
원문 없이는 잘린 건지 모델이 어긴 건지 사후에 알 방법이 없다."
  (with-current-buffer (get-buffer-create writing-tutor-api--log-buffer)
    (goto-char (point-max))
    (insert (format-time-string "[%F %T] ") (apply #'format format args) "\n")))

(defun writing-tutor-api--host ()
  "`writing-tutor-base-url' 의 호스트."
  (url-host (url-generic-parse-url writing-tutor-base-url)))

(defun writing-tutor-api--from-auth-source ()
  "auth-source 에서 키를 찾는다.  없으면 nil."
  (let* ((host (writing-tutor-api--host))
         (found (or (car (auth-source-search :host host :user "apikey" :max 1))
                    (car (auth-source-search :host host :max 1))))
         (secret (plist-get found :secret)))
    (cond ((functionp secret) (funcall secret))
          ((stringp secret) secret))))

(defun writing-tutor-api-key ()
  "쓸 API 키.  못 찾으면 `writing-tutor-not-configured' 를 던진다."
  (let ((k (cond ((functionp writing-tutor-api-key) (funcall writing-tutor-api-key))
                 ((and (stringp writing-tutor-api-key)
                       (not (string-empty-p writing-tutor-api-key)))
                  writing-tutor-api-key)
                 (t (or (writing-tutor-api--from-auth-source)
                        (getenv "GEMINI_API_KEY")
                        (getenv "WRITING_TUTOR_API_KEY"))))))
    (unless (and (stringp k) (not (string-empty-p k)))
      (signal 'writing-tutor-not-configured
              (list (format "%s 의 키를 찾지 못했습니다 — writing-tutor-api-key 를 설정하거나 GEMINI_API_KEY 를 두세요"
                            (writing-tutor-api--host)))))
    k))

(defun writing-tutor-api-payload (messages schema)
  "MESSAGES 와 SCHEMA 로 요청 본문 JSON 을 만든다."
  (json-serialize
   (list :model writing-tutor-model
         :messages (vconcat messages)
         :max_tokens writing-tutor-max-tokens
         :response_format
         (list :type "json_schema"
               :json_schema (list :name "notes" :strict t :schema schema)))))

(defun writing-tutor-api-interpret (status body)
  "STATUS 와 BODY 를 해석한다.  성공이면 plist, 아니면 signal."
  (unless (and (>= status 200) (< status 300))
    ;; 응답 본문을 그대로 싣는다 — 조용히 삼키면 왜 실패했는지 영영 모른다.
    (signal 'writing-tutor-call-failed
            (list (format "%d %s" status (truncate-string-to-width body 300)))))
  (let* ((parsed (condition-case _
                     (json-parse-string body :object-type 'alist :null-object nil)
                   (error (signal 'writing-tutor-call-failed
                                  (list (format "응답이 JSON이 아닙니다 — %s"
                                                (truncate-string-to-width body 300)))))))
         (choice (let ((cs (alist-get 'choices parsed)))
                   (and (vectorp cs) (> (length cs) 0) (aref cs 0))))
         (text (alist-get 'content (alist-get 'message choice)))
         (finish (alist-get 'finish_reason choice)))
    (unless (stringp text)
      (signal 'writing-tutor-call-failed (list "응답에 본문이 없습니다")))
    ;; 잘린 응답은 여기서 끝낸다.  아래로 흘려보내면 JSON 파싱이 던지고, 그러면
    ;; "형식을 어겼다"로 잘못 분류돼 한 번 더 부르게 된다 — 같은 길이 제한에
    ;; 다시 걸릴 뿐이라 시간을 버리고 같은 실패를 반복한다.
    (when (equal finish "length")
      (writing-tutor-api-log "잘림 · model=%s chars=%d\n%s"
                             (alist-get 'model parsed) (length text) text)
      (signal 'writing-tutor-truncated
              (list (format "응답이 상한(%d 토큰)에 걸려 잘렸습니다 — %d자까지 받았습니다"
                            writing-tutor-max-tokens (length text)))))
    (list :text text
          :finish-reason (and (stringp finish) finish)
          :model (alist-get 'model parsed))))

(defun writing-tutor-api-chat (messages schema callback)
  "MESSAGES 와 SCHEMA 로 비동기 호출하고 CALLBACK 을 정확히 한 번 부른다.
CALLBACK 은 (RESULT ERR) 를 받는다 — 둘 중 하나만 non-nil."
  (let* ((started (float-time))
         (done nil)
         (timer nil)
         (buf nil)
         (finish
          (lambda (result err)
            ;; 타임아웃과 응답이 겹칠 수 있다.  콜백이 두 번 불리면 구획 상태가
            ;; 뒤집힌다 — 성공을 그린 뒤에 타임아웃 오류가 덮어쓰는 식으로.
            (unless done
              (setq done t)
              (when timer (cancel-timer timer))
              (funcall callback result err))))
         (url-request-method "POST")
         (url-request-extra-headers
          `(("Content-Type" . "application/json")
            ("Authorization" . ,(concat "Bearer " (writing-tutor-api-key)))))
         ;; 한글이 그대로 나가면 Content-Length 가 바이트 수와 어긋난다.
         (url-request-data (encode-coding-string
                            (writing-tutor-api-payload messages schema) 'utf-8)))
    (setq buf
          (url-retrieve
           (concat (string-remove-suffix "/" writing-tutor-base-url) "/chat/completions")
           (lambda (status)
             (let ((http-error (plist-get status :error)))
               (condition-case err
                   (if http-error
                       (signal 'writing-tutor-call-failed
                               (list (error-message-string http-error)))
                     (let* ((code url-http-response-status)
                            (body (buffer-substring-no-properties
                                   (min (1+ url-http-end-of-headers) (point-max))
                                   (point-max)))
                            (r (writing-tutor-api-interpret
                                code (decode-coding-string body 'utf-8))))
                       (funcall finish
                                (plist-put r :latency-ms
                                           (round (* 1000 (- (float-time) started))))
                                nil)))
                 (writing-tutor-error (funcall finish nil err))
                 (error (funcall finish nil (cons 'writing-tutor-call-failed
                                                  (list (error-message-string err))))))))
           nil t t))
    (setq timer
          (run-at-time
           writing-tutor-timeout nil
           (lambda ()
             (when (buffer-live-p buf)
               (let ((p (get-buffer-process buf)))
                 (when p (delete-process p)))
               (kill-buffer buf))
             (funcall finish nil
                      (list 'writing-tutor-call-failed
                            (format "%d초 안에 응답이 오지 않았습니다"
                                    writing-tutor-timeout))))))
    nil))

(provide 'writing-tutor-api)
;;; writing-tutor-api.el ends here
```

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 전부 PASS, 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor-api.el tests/writing-tutor-api-test.el && \
git commit -m "feat: Gemini 비동기 호출과 에러 분류"
```

---

### Task 6: 코어 — 캐시, 중복 차단, 재시도, 검증 파이프라인

**Files:**
- Create: `writing-tutor-core.el`
- Test: `tests/writing-tutor-core-test.el`

**Interfaces:**
- Consumes: quote(`writing-tutor-quote-verify`), prompt(전부), target(접근자), api(에러 심볼, `writing-tutor-api-chat`, `writing-tutor-api-log`)
- Produces:
  - `(cl-defstruct (writing-tutor-section (:copier nil)) status message notes dropped text)` — status 는 `idle`/`loading`/`error`/`done`
  - `writing-tutor-core-chat-function` (defvar, 기본 `#'writing-tutor-api-chat`) — 테스트가 가짜를 넣는 자리
  - `(writing-tutor-core-items-from-text TEXT)` → vector, 실패면 `writing-tutor-malformed` signal
  - `(writing-tutor-core-request TARGET MODE CALLBACK &optional FORCE)` → nil. CALLBACK 은 완성된 section 을 정확히 한 번 받는다
  - `(writing-tutor-core-clear-cache)` → 지운 항목 수
  - `(writing-tutor-core-cached-p TARGET MODE)` → boolean

- [ ] **Step 1: 실패하는 테스트 작성**

`tests/writing-tutor-core-test.el`:

```elisp
;;; writing-tutor-core-test.el --- -*- lexical-binding: t; -*-
(require 'ert)
(require 'writing-tutor-core)

(defvar wt-test--calls 0)

(defun wt-test--target (&optional text)
  (let ((s (or text "긴 겨울 끝에 봄이 왔다. 나는 그것을 오래 기다렸다.")))
    (make-writing-tutor-target
     :kind 'buffer :text s :buffer (current-buffer)
     :beg 1 :end (1+ (length s)) :id "t:buffer:1-9")))

(defun wt-test--reply (items)
  "ITEMS(리스트 of alist) 를 담은 모델 응답 본문."
  (json-serialize (list :items (vconcat items))))

(defmacro wt-test--with-chat (fn &rest body)
  "가짜 호출 FN 을 끼우고 캐시를 비운 채 BODY 를 돈다."
  (declare (indent 1))
  `(let ((writing-tutor-core-chat-function ,fn))
     (setq wt-test--calls 0)
     (writing-tutor-core-clear-cache)
     ,@body))

(defun wt-test--ok (text)
  "항상 TEXT 를 돌려주는 가짜 호출."
  (lambda (_m _s cb)
    (setq wt-test--calls (1+ wt-test--calls))
    (funcall cb (list :text text :model "m") nil)))

(ert-deftest writing-tutor-core-items-from-text/JSON-이-아니면-형식-오류 ()
  (should-error (writing-tutor-core-items-from-text "not json")
                :type 'writing-tutor-malformed))

(ert-deftest writing-tutor-core-items-from-text/items-가-없으면-형식-오류 ()
  (should-error (writing-tutor-core-items-from-text "{\"x\":1}")
                :type 'writing-tutor-malformed))

(ert-deftest writing-tutor-core-request/성공하면-done-구획을-준다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "군말")))))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (eq (writing-tutor-section-status got) 'done))
      (should (= (length (writing-tutor-section-notes got)) 1))
      (should (= (writing-tutor-section-dropped got) 0)))))

(ert-deftest writing-tutor-core-request/환각-인용을-버리고-센다 ()
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가"))
                                     ((quote . "지어낸 문장") (why . "나")))))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= (length (writing-tutor-section-notes got)) 1))
      (should (= (writing-tutor-section-dropped got) 1)))))

(ert-deftest writing-tutor-core-request/두-번째는-캐시에서-온다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'cut #'ignore)
      (should (= wt-test--calls 1))
      (should (writing-tutor-core-cached-p tg 'cut)))))

(ert-deftest writing-tutor-core-request/force-는-캐시를-건너뛴다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'cut #'ignore t)
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/모델이-바뀌면-캐시-미스다 ()
  ;; 모델이 키에서 빠지면 갈아 끼운 사람이 옛 모델의 지적을 보면서
  ;; 새 모델을 보고 있다고 믿는다.
  (wt-test--with-chat (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (let ((writing-tutor-model "다른-모델"))
        (writing-tutor-core-request tg 'cut #'ignore))
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/본문이-바뀌면-캐시-미스다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (writing-tutor-core-request (wt-test--target) 'cut #'ignore)
    (writing-tutor-core-request
     (wt-test--target "긴 겨울 끝에 봄이 왔다. 나는 오래 기다렸다. 정말로.") 'cut #'ignore)
    (should (= wt-test--calls 2))))

(ert-deftest writing-tutor-core-request/모드가-다르면-캐시-미스다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'ask #'ignore)
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/형식-오류는-한-번만-다시-부른다 ()
  (wt-test--with-chat
      (lambda (_m _s cb)
        (setq wt-test--calls (1+ wt-test--calls))
        (funcall cb (list :text (if (= wt-test--calls 1)
                                    "깨진 응답"
                                  (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
                          :model "m")
                 nil))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= wt-test--calls 2))
      (should (eq (writing-tutor-section-status got) 'done)))))

(ert-deftest writing-tutor-core-request/두-번째도-실패하면-오류-구획이다 ()
  ;; 세 번은 부르지 않는다 — 그쯤이면 간헐적 문제가 아니라 프롬프트나 스키마가
  ;; 이 모델에 안 맞는 것이다.
  (wt-test--with-chat (wt-test--ok "계속 깨진 응답")
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= wt-test--calls 2))
      (should (eq (writing-tutor-section-status got) 'error))
      (should (stringp (writing-tutor-section-message got))))))

(ert-deftest writing-tutor-core-request/재시도-불가-오류는-한-번만-부른다 ()
  (wt-test--with-chat
      (lambda (_m _s cb)
        (setq wt-test--calls (1+ wt-test--calls))
        (funcall cb nil (list 'writing-tutor-call-failed "429 쿼터")))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= wt-test--calls 1))
      (should (eq (writing-tutor-section-status got) 'error))
      (should (string-search "429" (writing-tutor-section-message got))))))

(ert-deftest writing-tutor-core-request/지적이-0개면-오류가-아니다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '()))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (eq (writing-tutor-section-status got) 'done))
      (should (null (writing-tutor-section-notes got))))))

(ert-deftest writing-tutor-core-request/같은-모드가-날아가는-중이면-막는다 ()
  (let ((pending nil))
    (wt-test--with-chat
        (lambda (_m _s cb) (setq wt-test--calls (1+ wt-test--calls))
          (setq pending cb))
      (let ((tg (wt-test--target)) (second nil))
        (writing-tutor-core-request tg 'cut #'ignore)
        (writing-tutor-core-request tg 'cut (lambda (s) (setq second s)))
        (should (= wt-test--calls 1))
        (should (eq (writing-tutor-section-status second) 'error))
        (should (string-search "진행 중" (writing-tutor-section-message second)))
        ;; 끝나면 다시 걸 수 있어야 한다.
        (funcall pending (list :text (wt-test--reply '()) :model "m") nil)
        (writing-tutor-core-request tg 'cut #'ignore t)
        (should (= wt-test--calls 2))))))

(ert-deftest writing-tutor-core-request/다른-모드는-막지-않는다 ()
  ;; 버리기를 기다리는 동안 질문을 눌러도 되어야 한다.
  (wt-test--with-chat
      (lambda (_m _s cb) (setq wt-test--calls (1+ wt-test--calls)) (ignore cb))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'ask #'ignore)
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/구획은-자기가-읽은-본문을-든다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '()))
    (let* ((tg (wt-test--target)) got)
      (writing-tutor-core-request tg 'cut (lambda (s) (setq got s)))
      (should (equal (writing-tutor-section-text got) (writing-tutor-target-text tg))))))

(ert-deftest writing-tutor-core-clear-cache/비운다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '()))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (should (writing-tutor-core-cached-p tg 'cut))
      (writing-tutor-core-clear-cache)
      (should-not (writing-tutor-core-cached-p tg 'cut)))))

(provide 'writing-tutor-core-test)
;;; writing-tutor-core-test.el ends here
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `Cannot open load file: writing-tutor-core`

- [ ] **Step 3: `writing-tutor-core.el` 구현**

```elisp
;;; writing-tutor-core.el --- Orchestration  -*- lexical-binding: t; -*-

;;; Commentary:
;; 호출 → 파싱 → 정형 → 인용 검증 → 캐시 기록.  이 순서가 규칙이다.
;; 인용 검증이 절단보다 **먼저** 와야 한다: 나중에 자르면 환각 다섯 개가 진짜
;; 지적을 밀어낸 목록을 그대로 보게 된다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'writing-tutor-vars)
(require 'writing-tutor-quote)
(require 'writing-tutor-prompt)
(require 'writing-tutor-target)
(require 'writing-tutor-api)

(cl-defstruct (writing-tutor-section (:copier nil))
  "한 모드의 결과.
STATUS 는 idle/loading/error/done.  TEXT 는 **이 구획이 실제로 읽은 본문**이다 —
모드를 따로 부를 수 있으므로 구획마다 기준 본문이 다를 수 있고, 공유하면 줄
번호가 자기가 읽지 않은 본문 기준이 된다."
  (status 'idle) message notes (dropped 0) text)

(defvar writing-tutor-core-chat-function #'writing-tutor-api-chat
  "실제 호출을 하는 함수.  (MESSAGES SCHEMA CALLBACK) 을 받는다.

주입 가능하게 두는 이유는 테스트다 — ERT 가 가짜를 넣고 CI 는 API 를 안 때린다.")

(defvar writing-tutor-core--cache (make-hash-table :test #'equal)
  "(대상 · 모드 · 본문해시 · 프롬프트해시 · 모델) → section.")

(defvar writing-tutor-core--inflight (make-hash-table :test #'equal)
  "지금 날아가는 중인 (대상 · 모드).")

(defun writing-tutor-core--cache-key (target mode)
  "TARGET·MODE 의 캐시 키.

모델이 키에 들어가야 한다.  빠지면 `writing-tutor-model' 을 갈아 끼워도 옛
모델의 지적이 그대로 나오고, 바꾼 사람은 새 모델을 보고 있다고 믿는다."
  (list (writing-tutor-target-id target)
        mode
        (secure-hash 'sha256 (writing-tutor-target-text target))
        (writing-tutor-prompt-hash mode)
        writing-tutor-model))

(defun writing-tutor-core-cached-p (target mode)
  "TARGET·MODE 의 결과가 캐시에 있는가."
  (and (gethash (writing-tutor-core--cache-key target mode)
                writing-tutor-core--cache)
       t))

(defun writing-tutor-core-clear-cache ()
  "캐시를 비운다.  지운 항목 수를 돌려준다."
  (let ((n (hash-table-count writing-tutor-core--cache)))
    (clrhash writing-tutor-core--cache)
    n))

(defun writing-tutor-core-items-from-text (text)
  "모델이 준 TEXT 에서 items 배열을 꺼낸다.  실패하면 `writing-tutor-malformed'."
  (let ((parsed (condition-case _
                    (json-parse-string text :object-type 'alist :null-object nil)
                  (error
                   (writing-tutor-api-log "JSON 아님 · chars=%d\n%s" (length text) text)
                   (signal 'writing-tutor-malformed
                           (list "AI가 JSON이 아닌 응답을 보냈습니다"))))))
    (let ((items (and (consp parsed) (alist-get 'items parsed))))
      (unless (or (vectorp items) (listp items))
        (writing-tutor-api-log "items 없음 · chars=%d\n%s" (length text) text)
        (signal 'writing-tutor-malformed (list "AI 응답에 지적 목록이 없습니다")))
      (or items []))))

(defun writing-tutor-core--section-from (target mode text)
  "모델 응답 TEXT 를 완성된 구획으로 만든다.  형식이 깨지면 signal."
  (let* ((raw (writing-tutor-core-items-from-text text))
         (shaped (writing-tutor-prompt-shape-notes raw mode))
         ;; 검증이 절단보다 먼저다 — 순서가 뒤집히면 환각이 진짜 지적을 밀어낸다.
         (verified (writing-tutor-quote-verify
                    (car shaped) (writing-tutor-target-text target))))
    (make-writing-tutor-section
     :status 'done
     :notes (car verified)
     :dropped (+ (cdr verified) (max 0 (cdr shaped)))
     :text (writing-tutor-target-text target))))

(defun writing-tutor-core--error-section (target message)
  (make-writing-tutor-section
   :status 'error :message message :text (writing-tutor-target-text target)))

(defun writing-tutor-core--messages (target mode)
  `(((role . "system") (content . ,(writing-tutor-prompt-system)))
    ((role . "user")
     (content . ,(writing-tutor-prompt-user mode (writing-tutor-target-text target))))))

(defun writing-tutor-core-request (target mode callback &optional force)
  "TARGET 의 MODE 첨삭을 구해 CALLBACK 에 완성된 구획을 정확히 한 번 넘긴다.
FORCE 가 non-nil 이면 캐시를 건너뛴다."
  (let* ((key (writing-tutor-core--cache-key target mode))
         (flight (cons (writing-tutor-target-id target) mode))
         (cached (unless force (gethash key writing-tutor-core--cache))))
    (cond
     (cached (funcall callback cached))
     ;; 같은 조합을 두 번 보내면 캐시가 없는 상태라 둘 다 API 를 때린다.
     ;; 다른 모드는 막지 않는다 — 버리기를 기다리는 동안 질문을 눌러도 된다.
     ((gethash flight writing-tutor-core--inflight)
      (funcall callback (writing-tutor-core--error-section
                         target "이미 요청이 진행 중입니다")))
     (t
      (puthash flight t writing-tutor-core--inflight)
      (let* ((messages (writing-tutor-core--messages target mode))
             (schema (writing-tutor-prompt-schema mode))
             (settle
              (lambda (section)
                (remhash flight writing-tutor-core--inflight)
                (when (eq (writing-tutor-section-status section) 'done)
                  (puthash key section writing-tutor-core--cache))
                (funcall callback section)))
             (attempt nil))
        (setq attempt
              (lambda (retries-left)
                (funcall
                 writing-tutor-core-chat-function messages schema
                 (lambda (result err)
                   (condition-case e
                       (if err
                           (signal (car err) (cdr err))
                         (funcall settle
                                  (writing-tutor-core--section-from
                                   target mode (plist-get result :text))))
                     (writing-tutor-retryable
                      (if (> retries-left 0)
                          (progn
                            (writing-tutor-api-log
                             "%s — 한 번 더 부른다 · mode=%s · %s"
                             (car e) mode (error-message-string e))
                            (funcall attempt (1- retries-left)))
                        (funcall settle (writing-tutor-core--error-section
                                         target (error-message-string e)))))
                     (writing-tutor-error
                      (funcall settle (writing-tutor-core--error-section
                                       target (error-message-string e))))
                     (error
                      (funcall settle (writing-tutor-core--error-section
                                       target (error-message-string e)))))))))
        ;; 두 번째도 실패하면 그대로 둔다.  세 번은 부르지 않는다.
        (funcall attempt 1))))
    nil))

(provide 'writing-tutor-core)
;;; writing-tutor-core.el ends here
```

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 전부 PASS, 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor-core.el tests/writing-tutor-core-test.el && \
git commit -m "feat: 캐시·중복차단·재시도·검증 파이프라인"
```

---

### Task 7: 패널 1부 — 창 방향과 렌더

**Files:**
- Create: `writing-tutor-panel.el`
- Test: `tests/writing-tutor-panel-test.el`

**Interfaces:**
- Consumes: vars, quote, prompt, target, core
- Produces (이 태스크 몫):
  - `(writing-tutor-panel-side &optional FRAME)` → `right` / `bottom`
  - `(writing-tutor-panel-display-alist)` → `display-buffer` 액션 alist
  - `(writing-tutor-panel-render TITLE SECTIONS LOCATE-FN)` → string. SECTIONS 는 `((cut . SECTION) …)`, LOCATE-FN 은 `(lambda (QUOTE) → 줄번호 또는 nil)`
  - 렌더된 항목 줄에는 텍스트 속성 `writing-tutor-item` = plist `(:mode M :quote Q :index N)`

- [ ] **Step 1: 실패하는 테스트 작성**

`tests/writing-tutor-panel-test.el`:

```elisp
;;; writing-tutor-panel-test.el --- -*- lexical-binding: t; -*-
(require 'ert)
(require 'writing-tutor-panel)

(defun wt-test--sec (status &rest kw)
  (apply #'make-writing-tutor-section :status status kw))

(defun wt-test--note* (q w) (make-writing-tutor-note :quote q :why w))

(ert-deftest writing-tutor-panel-side/가로로-긴-프레임은-오른쪽 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1920))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1080)))
    (should (eq (writing-tutor-panel-side) 'right))))

(ert-deftest writing-tutor-panel-side/세로로-긴-프레임은-아래 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1080))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1920)))
    (should (eq (writing-tutor-panel-side) 'bottom))))

(ert-deftest writing-tutor-panel-side/정사각형은-아래 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1000))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1000)))
    (should (eq (writing-tutor-panel-side) 'bottom))))

(ert-deftest writing-tutor-panel-side/기준선을-설정에서-읽는다 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1600))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1000)))
    (should (eq (let ((writing-tutor-side-window-ratio 1.3)) (writing-tutor-panel-side))
                'right))
    (should (eq (let ((writing-tutor-side-window-ratio 2.0)) (writing-tutor-panel-side))
                'bottom))))

(ert-deftest writing-tutor-panel-side/높이가-0이어도-죽지-않는다 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 100))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 0)))
    (should (memq (writing-tutor-panel-side) '(right bottom)))))

(ert-deftest writing-tutor-panel-display-alist/방향에-맞는-크기를-쓴다 ()
  (cl-letf (((symbol-function 'writing-tutor-panel-side) (lambda (&optional _) 'right)))
    (let ((a (writing-tutor-panel-display-alist)))
      (should (eq (alist-get 'side a) 'right))
      (should (alist-get 'window-width a))
      (should-not (alist-get 'window-height a))))
  (cl-letf (((symbol-function 'writing-tutor-panel-side) (lambda (&optional _) 'bottom)))
    (let ((a (writing-tutor-panel-display-alist)))
      (should (eq (alist-get 'side a) 'bottom))
      (should (alist-get 'window-height a))
      (should-not (alist-get 'window-width a)))))

(ert-deftest writing-tutor-panel-render/구획-순서는-버리기-지적-질문 ()
  (let* ((s (writing-tutor-panel-render
             "글.md" (list (cons 'cut (wt-test--sec 'idle))
                           (cons 'point (wt-test--sec 'idle))
                           (cons 'ask (wt-test--sec 'idle)))
             (lambda (_) nil))))
    (should (< (string-search "버리기" s) (string-search "지적" s)))
    (should (< (string-search "지적" s) (string-search "질문" s)))))

(ert-deftest writing-tutor-panel-render/오류는-메시지를-그대로-보여준다 ()
  ;; "AI 가 지적할 게 없다"와 "호출이 깨졌다"를 같은 화면으로 보여주면
  ;; 사람이 자기 글을 잘못 판단한다.
  (let ((s (writing-tutor-panel-render
            "글.md" (list (cons 'cut (wt-test--sec 'error :message "429 쿼터를 넘었습니다")))
            (lambda (_) nil))))
    (should (string-search "429 쿼터를 넘었습니다" s))))

(ert-deftest writing-tutor-panel-render/지적-0개는-오류가-아니다 ()
  (let ((s (writing-tutor-panel-render
            "글.md" (list (cons 'cut (wt-test--sec 'done :notes nil))) (lambda (_) nil))))
    (should (string-search "지적할 것이 없다" s))))

(ert-deftest writing-tutor-panel-render/버린-개수를-숨기지-않는다 ()
  (let ((s (writing-tutor-panel-render
            "글.md"
            (list (cons 'cut (wt-test--sec 'done :notes (list (wt-test--note* "가" "나"))
                                           :dropped 2)))
            (lambda (_) 3))))
    (should (string-search "2개는 원문에서 확인되지 않아 버렸습니다" s))))

(ert-deftest writing-tutor-panel-render/줄-번호를-붙인다 ()
  (let ((s (writing-tutor-panel-render
            "글.md"
            (list (cons 'cut (wt-test--sec 'done :notes (list (wt-test--note* "가" "나")))))
            (lambda (_) 12))))
    (should (string-search "L12" s))))

(ert-deftest writing-tutor-panel-render/못-찾은-항목은-흐리다 ()
  (let* ((s (writing-tutor-panel-render
             "글.md"
             (list (cons 'cut (wt-test--sec 'done :notes (list (wt-test--note* "가" "나")))))
             (lambda (_) nil)))
         (pos (string-search "가" s)))
    (should (string-search "찾을 수 없음" s))
    (should (eq (get-text-property pos 'face s) 'writing-tutor-missing))))

(ert-deftest writing-tutor-panel-render/항목에-속성을-심는다 ()
  (let* ((s (writing-tutor-panel-render
             "글.md"
             (list (cons 'cut (wt-test--sec 'done :notes (list (wt-test--note* "봄" "나"))))
                   (cons 'ask (wt-test--sec 'done :notes (list (wt-test--note* "겨울" "다")))))
             (lambda (_) 1)))
         (props (let (acc (i 0))
                  (while (< i (length s))
                    (let ((p (get-text-property i 'writing-tutor-item s)))
                      (when (and p (not (member p acc))) (push p acc)))
                    (setq i (1+ i)))
                  (nreverse acc))))
    (should (= (length props) 2))
    (should (equal (plist-get (nth 0 props) :quote) "봄"))
    (should (= (plist-get (nth 0 props) :index) 0))
    (should (equal (plist-get (nth 1 props) :mode) 'ask))
    (should (= (plist-get (nth 1 props) :index) 1))))

(ert-deftest writing-tutor-panel-render/방향은-지적에만-나온다 ()
  (let ((note (make-writing-tutor-note :quote "가" :why "나" :how "다")))
    (should (string-search "다" (writing-tutor-panel-render
                                 "글.md" (list (cons 'point (wt-test--sec 'done :notes (list note))))
                                 (lambda (_) 1))))))

(ert-deftest writing-tutor-panel-render/호출-중이면-그렇게-말한다 ()
  (should (string-search "부르는 중"
                         (writing-tutor-panel-render
                          "글.md" (list (cons 'cut (wt-test--sec 'loading)))
                          (lambda (_) nil)))))

(provide 'writing-tutor-panel-test)
;;; writing-tutor-panel-test.el ends here
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `Cannot open load file: writing-tutor-panel`

- [ ] **Step 3: `writing-tutor-panel.el` 의 렌더·창 방향 부분 구현**

```elisp
;;; writing-tutor-panel.el --- The feedback window  -*- lexical-binding: t; -*-

;;; Commentary:
;; 렌더는 순수 함수다.  줄 번호는 주입받은 LOCATE-FN 이 알려 주므로 이 함수는
;; 버퍼를 읽지 않고, 그래서 ERT 가 문자열을 직접 검사할 수 있다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'writing-tutor-vars)
(require 'writing-tutor-quote)
(require 'writing-tutor-prompt)
(require 'writing-tutor-target)
(require 'writing-tutor-core)

;;;; 창 방향

(defun writing-tutor-panel-side (&optional frame)
  "FRAME 의 모양을 보고 첨삭 창을 어디에 붙일지 정한다.

가로로 긴 프레임에서 아래에 붙이면 본문이 몇 줄 안 남고, 세로로 긴 프레임에서
오른쪽에 붙이면 양쪽 다 좁아 아무것도 못 읽는다."
  (let ((h (frame-pixel-height frame)))
    (if (and (> h 0)
             (>= (/ (float (frame-pixel-width frame)) h)
                 writing-tutor-side-window-ratio))
        'right
      'bottom)))

(defun writing-tutor-panel-display-alist ()
  "`display-buffer' 에 넘길 액션 alist."
  (let ((side (writing-tutor-panel-side)))
    (append `((side . ,side)
              (slot . 0)
              ;; 사이드 윈도우는 `delete-other-windows' 가 죽이지 않는다 —
              ;; 첨삭을 보면서 본문 창을 정리할 수 있어야 한다.
              (window-parameters . ((no-delete-other-windows . t))))
            (if (eq side 'right)
                `((window-width . ,writing-tutor-side-window-width))
              `((window-height . ,writing-tutor-bottom-window-height))))))

;;;; 렌더

(defun writing-tutor-panel--fill (text prefix)
  "TEXT 를 PREFIX 로 들여쓴 여러 줄로."
  (mapconcat (lambda (l) (concat prefix l)) (split-string text "\n") "\n"))

(defun writing-tutor-panel--item (note mode index locate-fn)
  "NOTE 한 개를 그린다.  INDEX 는 구획을 넘어 이어지는 전체 순번."
  (let* ((quote (writing-tutor-note-quote note))
         (line (funcall locate-fn quote))
         (label (if line (format "L%-4d" line) "찾을 수 없음 "))
         (face (if line 'writing-tutor-quote-face 'writing-tutor-missing))
         (head (concat "  " label " "
                       (propertize (format "%S" quote) 'face face)))
         (body (concat "\n" (writing-tutor-panel--fill
                             (writing-tutor-note-why note) "        ")
                       (if-let* ((how (writing-tutor-note-how note)))
                           (concat "\n" (writing-tutor-panel--fill
                                         (concat "→ " how) "        "))
                         ""))))
    (propertize (concat head body "\n")
                'writing-tutor-item (list :mode mode :quote quote :index index))))

(defun writing-tutor-panel--section (mode section index locate-fn)
  "한 구획을 그린다.  (문자열 . 다음-INDEX) 를 돌려준다."
  (let* ((notes (writing-tutor-section-notes section))
         (head (propertize (format "■ %s" (writing-tutor-prompt-label mode))
                           'face 'writing-tutor-heading))
         (n index)
         (body
          (pcase (writing-tutor-section-status section)
            ('idle (format "  아직 부르지 않았습니다 — %s\n"
                           (writing-tutor-prompt-hint mode)))
            ('loading "  부르는 중…\n")
            ('error (concat (writing-tutor-panel--fill
                             (or (writing-tutor-section-message section) "실패했습니다")
                             "  ")
                            "\n"))
            ('done
             (if (null notes)
                 "  지적할 것이 없다고 답했습니다.\n"
               (concat
                (mapconcat (lambda (note)
                             (prog1 (writing-tutor-panel--item note mode n locate-fn)
                               (setq n (1+ n))))
                           notes "")
                ;; 버린 개수를 숨기면 목록이 짧아진 이유를 아무도 못 본다.
                (if (> (writing-tutor-section-dropped section) 0)
                    (propertize
                     (format "  %d개는 원문에서 확인되지 않아 버렸습니다.\n"
                             (writing-tutor-section-dropped section))
                     'face 'writing-tutor-missing)
                  "")))))))
    (cons (concat head
                  (if (and (eq (writing-tutor-section-status section) 'done) notes)
                      (format " (%d)" (length notes)) "")
                  "\n" body "\n")
          n)))

(defconst writing-tutor-panel--keys
  "c 버리기 · P 지적 · a 질문 · A 전부 · g 다시 · RET 이동 · n/p 항목 · q 닫기")

(defun writing-tutor-panel-render (title sections locate-fn)
  "TITLE 과 SECTIONS 로 첨삭 창 내용을 그린다.
SECTIONS 는 ((MODE . SECTION) …) 이고 그 순서대로 그린다.
LOCATE-FN 은 인용을 받아 줄 번호나 nil 을 돌려준다."
  (let ((index 0) (out nil))
    (dolist (cell sections)
      (let ((r (writing-tutor-panel--section (car cell) (cdr cell) index locate-fn)))
        (push (car r) out)
        (setq index (cdr r))))
    (concat (propertize (concat title "\n") 'face 'bold)
            (propertize (format "%s · %s\n\n" writing-tutor-model
                                writing-tutor-panel--keys)
                        'face 'writing-tutor-missing)
            (apply #'concat (nreverse out)))))

(provide 'writing-tutor-panel)
;;; writing-tutor-panel.el ends here
```

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 전부 PASS, 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor-panel.el tests/writing-tutor-panel-test.el && \
git commit -m "feat: 첨삭 창 방향 판단과 렌더"
```

---

### Task 8: 패널 2부 — 버퍼, overlay, 양방향 이동

**Files:**
- Modify: `writing-tutor-panel.el` (Task 7 의 `(provide …)` 앞에 이어 붙인다)
- Modify: `tests/writing-tutor-panel-test.el` (`(provide …)` 앞에 이어 붙인다)

**Interfaces:**
- Consumes: Task 7 의 `writing-tutor-panel-render` / `writing-tutor-panel-display-alist`
- Produces:
  - 버퍼 지역 변수 `writing-tutor-panel--source` (패널 → 본문 버퍼), `writing-tutor-panel--target`, `writing-tutor-panel--sections`
  - 본문 버퍼 지역 변수 `writing-tutor-panel--panel` (본문 → 패널 버퍼)
  - `writing-tutor-panel-mode` (major mode, `special-mode` 파생)
  - `(writing-tutor-panel-buffer SOURCE)` → 패널 버퍼 (없으면 만든다)
  - `(writing-tutor-panel-open TARGET)` → 패널 버퍼를 띄우고 돌려준다
  - `(writing-tutor-panel-run TARGET MODE)` → 호출 시작, 창 갱신
  - `(writing-tutor-panel-refresh PANEL)` → 내용 다시 그리기
  - `(writing-tutor-panel-goto)` — RET
  - `(writing-tutor-panel-next)` / `(writing-tutor-panel-previous)` — n/p
  - `(writing-tutor-panel-quit)` — q
  - `(writing-tutor-panel-sync-from-source)` — 본문 `post-command-hook` 이 부른다
  - `(writing-tutor-panel-clear-overlays BUFFER)`

- [ ] **Step 1: 실패하는 테스트 작성 (기존 파일의 `(provide …)` 앞에 삽입)**

```elisp
;;;; 버퍼·overlay·이동

(defmacro wt-test--with-source (&rest body)
  "본문 버퍼 하나와 그에 딸린 패널을 만들고 BODY 를 돈다."
  (declare (indent 0))
  `(let* ((source (generate-new-buffer "글.md"))
          (panel nil))
     (unwind-protect
         (with-current-buffer source
           (insert "첫 줄이다.\n긴 겨울 끝에 봄이 왔다.\n마지막 줄.")
           (setq panel (writing-tutor-panel-buffer source))
           ,@body)
       (when (buffer-live-p panel) (kill-buffer panel))
       (when (buffer-live-p source) (kill-buffer source)))))

(ert-deftest writing-tutor-panel-buffer/원본마다-하나를-만들고-재사용한다 ()
  (wt-test--with-source
    (should (buffer-live-p panel))
    (should (string-search "글.md" (buffer-name panel)))
    (should (eq panel (writing-tutor-panel-buffer source)))))

(ert-deftest writing-tutor-panel-buffer/양쪽이-서로를-안다 ()
  (wt-test--with-source
    (with-current-buffer panel
      (should (eq writing-tutor-panel--source source)))
    (with-current-buffer source
      (should (eq writing-tutor-panel--panel panel)))))

(ert-deftest writing-tutor-panel-mode/읽기-전용이다 ()
  (wt-test--with-source
    (with-current-buffer panel
      (should (eq major-mode 'writing-tutor-panel-mode))
      (should buffer-read-only))))

(ert-deftest writing-tutor-panel-refresh/줄-번호를-본문에서-읽는다 ()
  (wt-test--with-source
    (let ((tg (make-writing-tutor-target
               :kind 'buffer :text (buffer-string) :buffer source
               :beg (point-min) :end (point-max) :id "글.md:buffer:1-40")))
      (with-current-buffer panel
        (setq writing-tutor-panel--target tg)
        (setq writing-tutor-panel--sections
              (list (cons 'cut (make-writing-tutor-section
                                :status 'done
                                :notes (list (make-writing-tutor-note
                                              :quote "봄이 왔다" :why "군말"))))))
        (writing-tutor-panel-refresh panel)
        (should (string-search "L2" (buffer-string)))))))

(ert-deftest writing-tutor-panel-goto/본문의-그-자리로-간다 ()
  (wt-test--with-source
    (let ((tg (make-writing-tutor-target
               :kind 'buffer :text (buffer-string) :buffer source
               :beg (point-min) :end (point-max) :id "글.md:buffer:1-40")))
      (with-current-buffer panel
        (setq writing-tutor-panel--target tg)
        (setq writing-tutor-panel--sections
              (list (cons 'cut (make-writing-tutor-section
                                :status 'done
                                :notes (list (make-writing-tutor-note
                                              :quote "봄이 왔다" :why "군말"))))))
        (writing-tutor-panel-refresh panel)
        (goto-char (point-min))
        (writing-tutor-panel-next)
        (writing-tutor-panel-goto))
      (with-current-buffer source
        (should (string-search "봄이" (buffer-substring-no-properties
                                       (point) (min (point-max) (+ (point) 6)))))
        (should (cl-some (lambda (o) (overlay-get o 'writing-tutor))
                         (overlays-at (point))))))))

(ert-deftest writing-tutor-panel-goto/본문을-고치지-않는다 ()
  ;; 이 패키지의 근본 규칙이다.
  (wt-test--with-source
    (let ((before (with-current-buffer source (buffer-string)))
          (tg (make-writing-tutor-target
               :kind 'buffer :text (buffer-string) :buffer source
               :beg (point-min) :end (point-max) :id "글.md:buffer:1-40")))
      (with-current-buffer panel
        (setq writing-tutor-panel--target tg)
        (setq writing-tutor-panel--sections
              (list (cons 'cut (make-writing-tutor-section
                                :status 'done
                                :notes (list (make-writing-tutor-note
                                              :quote "봄이 왔다" :why "군말"))))))
        (writing-tutor-panel-refresh panel)
        (goto-char (point-min))
        (writing-tutor-panel-next)
        (writing-tutor-panel-goto))
      (should (equal (with-current-buffer source (buffer-string)) before)))))

(ert-deftest writing-tutor-panel-next/구획을-넘어-순회한다 ()
  (wt-test--with-source
    (with-current-buffer panel
      (setq writing-tutor-panel--target
            (make-writing-tutor-target
             :kind 'buffer :text (with-current-buffer source (buffer-string))
             :buffer source :beg 1 :end 40 :id "글.md:buffer:1-40"))
      (setq writing-tutor-panel--sections
            (list (cons 'cut (make-writing-tutor-section
                              :status 'done
                              :notes (list (make-writing-tutor-note :quote "첫 줄" :why "가"))))
                  (cons 'ask (make-writing-tutor-section
                              :status 'done
                              :notes (list (make-writing-tutor-note :quote "마지막 줄" :why "나"))))))
      (writing-tutor-panel-refresh panel)
      (goto-char (point-min))
      (writing-tutor-panel-next)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 0))
      (writing-tutor-panel-next)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 1))
      (writing-tutor-panel-previous)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 0)))))

(ert-deftest writing-tutor-panel-clear-overlays/우리-것만-지운다 ()
  (wt-test--with-source
    (with-current-buffer source
      (let ((mine (make-overlay 1 3)) (theirs (make-overlay 4 6)))
        (overlay-put mine 'writing-tutor t)
        (writing-tutor-panel-clear-overlays source)
        (should-not (overlay-buffer mine))
        (should (overlay-buffer theirs))))))

(ert-deftest writing-tutor-panel-sync-from-source/커서가-인용에-들어오면-그-항목으로 ()
  (wt-test--with-source
    (let ((tg (make-writing-tutor-target
               :kind 'buffer :text (buffer-string) :buffer source
               :beg (point-min) :end (point-max) :id "글.md:buffer:1-40")))
      (with-current-buffer panel
        (setq writing-tutor-panel--target tg)
        (setq writing-tutor-panel--sections
              (list (cons 'cut (make-writing-tutor-section
                                :status 'done
                                :notes (list (make-writing-tutor-note :quote "첫 줄" :why "가")
                                             (make-writing-tutor-note :quote "마지막 줄" :why "나"))))))
        (writing-tutor-panel-refresh panel)
        (goto-char (point-min))
        (writing-tutor-panel-next)
        (writing-tutor-panel-goto))
      (with-current-buffer source
        (goto-char (point-max))
        (backward-char 2)
        (writing-tutor-panel-sync-from-source))
      (with-current-buffer panel
        (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 1))))))

(ert-deftest writing-tutor-panel-run/구획을-loading-으로-바꾸고-결과로-채운다 ()
  (wt-test--with-source
    (let* ((tg (make-writing-tutor-target
                :kind 'buffer :text (buffer-string) :buffer source
                :beg (point-min) :end (point-max) :id "글.md:buffer:1-40"))
           (seen nil)
           (writing-tutor-core-chat-function
            (lambda (_m _s cb)
              (with-current-buffer panel
                (push (writing-tutor-section-status
                       (alist-get 'cut writing-tutor-panel--sections))
                      seen))
              (funcall cb (list :text (json-serialize
                                       (list :items (vector '((quote . "봄이 왔다")
                                                              (why . "군말")))))
                                :model "m")
                       nil))))
      (writing-tutor-core-clear-cache)
      (with-current-buffer panel (setq writing-tutor-panel--target tg))
      (writing-tutor-panel-run tg 'cut)
      (should (equal seen '(loading)))
      (with-current-buffer panel
        (should (eq (writing-tutor-section-status
                     (alist-get 'cut writing-tutor-panel--sections))
                    'done))
        (should (string-search "군말" (buffer-string)))))))
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `writing-tutor-panel-buffer` 등이 void

- [ ] **Step 3: `writing-tutor-panel.el` 에 이어 붙여 구현**

`(provide 'writing-tutor-panel)` **앞에** 넣는다.

```elisp
;;;; 상태

(defvar-local writing-tutor-panel--source nil
  "패널 버퍼에서, 이 패널이 보는 본문 버퍼.")
(defvar-local writing-tutor-panel--target nil
  "패널 버퍼에서, 마지막으로 첨삭한 대상.")
(defvar-local writing-tutor-panel--sections nil
  "패널 버퍼에서, ((MODE . SECTION) …).  `writing-tutor-prompt-modes' 순서.")
(defvar-local writing-tutor-panel--panel nil
  "본문 버퍼에서, 이 버퍼에 딸린 패널 버퍼.")

;;;; overlay

(defun writing-tutor-panel-clear-overlays (buffer)
  "BUFFER 에서 이 패키지가 만든 overlay 만 지운다."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (dolist (o (overlays-in (point-min) (point-max)))
        (when (overlay-get o 'writing-tutor) (delete-overlay o))))))

(defun writing-tutor-panel--overlay (beg end current)
  "BEG~END 에 강조 overlay 를 만든다."
  (let ((o (make-overlay beg end nil t nil)))
    (overlay-put o 'writing-tutor t)
    (overlay-put o 'face (if current 'writing-tutor-highlight-current
                           'writing-tutor-highlight))
    ;; 그 구간이 지워지면 overlay 도 사라진다 — 사람이 고친 자리를 붙들지 않는다.
    (overlay-put o 'evaporate t)
    o))

;;;; 패널 버퍼

(defvar writing-tutor-panel-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "n") #'writing-tutor-panel-next)
    (define-key map (kbd "p") #'writing-tutor-panel-previous)
    (define-key map (kbd "RET") #'writing-tutor-panel-goto)
    (define-key map [mouse-1] #'writing-tutor-panel-goto-mouse)
    (define-key map (kbd "c") (lambda () (interactive) (writing-tutor-panel-ask 'cut)))
    ;; 지적이 대문자인 것은 `p' 가 이미 "이전 항목"이기 때문이다.
    (define-key map (kbd "P") (lambda () (interactive) (writing-tutor-panel-ask 'point)))
    (define-key map (kbd "a") (lambda () (interactive) (writing-tutor-panel-ask 'ask)))
    (define-key map (kbd "A") #'writing-tutor-panel-ask-all)
    (define-key map (kbd "g") #'writing-tutor-panel-again)
    (define-key map (kbd "q") #'writing-tutor-panel-quit)
    map)
  "`writing-tutor-panel-mode' 의 키맵.")

(define-derived-mode writing-tutor-panel-mode special-mode "첨삭"
  "첨삭 결과를 보는 모드.  본문은 여기서 절대 고쳐지지 않는다."
  (setq-local truncate-lines nil)
  (setq-local cursor-type 'box))

(defun writing-tutor-panel-buffer (source)
  "SOURCE 에 딸린 패널 버퍼.  없으면 만든다."
  (with-current-buffer source
    (unless (buffer-live-p writing-tutor-panel--panel)
      (let ((panel (get-buffer-create (format "*writing-tutor: %s*" (buffer-name source))))
            (src source))
        (with-current-buffer panel
          (unless (eq major-mode 'writing-tutor-panel-mode)
            (writing-tutor-panel-mode))
          (setq writing-tutor-panel--source src)
          (setq writing-tutor-panel--sections
                (mapcar (lambda (m) (cons m (make-writing-tutor-section))) 
                        writing-tutor-prompt-modes)))
        (setq writing-tutor-panel--panel panel)))
    writing-tutor-panel--panel))

;;;; 렌더 배선

(defun writing-tutor-panel--locate-fn (target)
  "TARGET 범위 안에서 인용의 줄 번호를 알려 주는 함수."
  (lambda (quote)
    (let ((buf (writing-tutor-target-buffer target)))
      (when (buffer-live-p buf)
        (with-current-buffer buf
          (when-let* ((loc (writing-tutor-quote-locate
                            quote
                            (min (writing-tutor-target-beg target) (point-max))
                            (min (writing-tutor-target-end target) (point-max)))))
            (writing-tutor-quote-line (car loc))))))))

(defun writing-tutor-panel--title (target)
  (if target
      (format "글: %s (%s · %d자)"
              (buffer-name (writing-tutor-target-buffer target))
              (writing-tutor-target-kind-label (writing-tutor-target-kind target))
              (writing-tutor-target-visible-chars (writing-tutor-target-text target)))
    "글: —"))

(defun writing-tutor-panel-refresh (panel)
  "PANEL 을 다시 그린다.  point 가 있던 항목을 그대로 붙든다."
  (when (buffer-live-p panel)
    (with-current-buffer panel
      (let* ((keep (plist-get (get-text-property (point) 'writing-tutor-item) :index))
             (target writing-tutor-panel--target)
             (inhibit-read-only t))
        (erase-buffer)
        (insert (writing-tutor-panel-render
                 (writing-tutor-panel--title target)
                 writing-tutor-panel--sections
                 (if target (writing-tutor-panel--locate-fn target) (lambda (_) nil))))
        (goto-char (point-min))
        (when keep (writing-tutor-panel--goto-index keep))
        (set-buffer-modified-p nil)))))

(defun writing-tutor-panel-open (target)
  "TARGET 의 패널을 띄우고 돌려준다."
  (let ((panel (writing-tutor-panel-buffer (writing-tutor-target-buffer target))))
    (with-current-buffer panel (setq writing-tutor-panel--target target))
    (writing-tutor-panel-refresh panel)
    (display-buffer panel (cons #'display-buffer-in-side-window
                                (writing-tutor-panel-display-alist)))
    panel))

;;;; 호출

(defun writing-tutor-panel--set-section (panel mode section)
  (when (buffer-live-p panel)
    (with-current-buffer panel
      (setf (alist-get mode writing-tutor-panel--sections) section))
    (writing-tutor-panel-refresh panel)))

(defun writing-tutor-panel-run (target mode &optional force)
  "TARGET 의 MODE 첨삭을 부르고 패널을 갱신한다."
  (let ((panel (writing-tutor-panel-buffer (writing-tutor-target-buffer target))))
    (with-current-buffer panel (setq writing-tutor-panel--target target))
    (writing-tutor-panel--set-section
     panel mode (make-writing-tutor-section :status 'loading))
    (writing-tutor-core-request
     target mode
     (lambda (section) (writing-tutor-panel--set-section panel mode section))
     force)))

(defun writing-tutor-panel--current-target ()
  (or writing-tutor-panel--target (user-error "먼저 첨삭할 대상을 정해 주세요")))

(defun writing-tutor-panel-ask (mode)
  "이 패널의 대상에 MODE 를 건다."
  (interactive (list (intern (completing-read "모드: " writing-tutor-prompt-modes nil t))))
  (writing-tutor-panel-run (writing-tutor-panel--current-target) mode))

(defun writing-tutor-panel-ask-all ()
  "세 모드를 동시에 건다."
  (interactive)
  (let ((target (writing-tutor-panel--current-target)))
    (dolist (mode writing-tutor-prompt-modes)
      (writing-tutor-panel-run target mode))))

(defun writing-tutor-panel-again ()
  "이미 부른 적 있는 구획만 캐시를 무시하고 다시 부른다."
  (interactive)
  (let ((target (writing-tutor-panel--current-target)))
    (dolist (cell writing-tutor-panel--sections)
      (unless (eq (writing-tutor-section-status (cdr cell)) 'idle)
        (writing-tutor-panel-run target (car cell) t)))))

;;;; 이동

(defun writing-tutor-panel--goto-index (index)
  "패널에서 INDEX 항목의 첫 자리로 point 를 옮긴다.  찾으면 non-nil."
  (let ((pos (point-min)) (found nil))
    (while (and (not found) (< pos (point-max)))
      (let ((p (get-text-property pos 'writing-tutor-item)))
        (if (and p (= (plist-get p :index) index))
            (setq found pos)
          (setq pos (or (next-single-property-change pos 'writing-tutor-item)
                        (point-max))))))
    (when found (goto-char found) t)))

(defun writing-tutor-panel--step (delta)
  (let* ((cur (plist-get (get-text-property (point) 'writing-tutor-item) :index))
         (next (if cur (+ cur delta) 0)))
    (when (>= next 0)
      (when (writing-tutor-panel--goto-index next)
        (writing-tutor-panel-goto)))))

(defun writing-tutor-panel-next ()
  "다음 항목으로.  구획을 넘어 이어진다."
  (interactive)
  (writing-tutor-panel--step 1))

(defun writing-tutor-panel-previous ()
  "이전 항목으로."
  (interactive)
  (writing-tutor-panel--step -1))

(defun writing-tutor-panel-goto ()
  "point 가 놓인 항목의 인용으로 본문을 옮긴다.

**본문을 고치지 않는다.**  여기서 하는 일은 overlay 와 `goto-char' 뿐이다."
  (interactive)
  (let* ((item (get-text-property (point) 'writing-tutor-item))
         (target writing-tutor-panel--target))
    (unless item (user-error "항목 위가 아닙니다"))
    (unless target (user-error "대상이 없습니다"))
    (let* ((buf (writing-tutor-target-buffer target))
           (quote (plist-get item :quote)))
      (unless (buffer-live-p buf) (user-error "본문 버퍼가 사라졌습니다"))
      (let ((loc (with-current-buffer buf
                   (writing-tutor-quote-locate
                    quote
                    (min (writing-tutor-target-beg target) (point-max))
                    (min (writing-tutor-target-end target) (point-max))))))
        (if (null loc)
            (message "본문에서 찾지 못했습니다 — 이미 고치셨나요?")
          (writing-tutor-panel--paint buf target (plist-get item :index))
          (let ((win (get-buffer-window buf)))
            (if win
                (with-selected-window win
                  (goto-char (car loc))
                  (recenter))
              (with-current-buffer buf (goto-char (car loc))))))))))

(defun writing-tutor-panel-goto-mouse (event)
  "마우스로 항목을 고른다."
  (interactive "e")
  (mouse-set-point event)
  (writing-tutor-panel-goto))

(defun writing-tutor-panel--paint (buffer target current-index)
  "BUFFER 에 모든 인용의 overlay 를 다시 그린다."
  (writing-tutor-panel-clear-overlays buffer)
  (let ((panel (current-buffer)))
    (with-current-buffer buffer
      (let ((i 0))
        (dolist (cell (buffer-local-value 'writing-tutor-panel--sections panel))
          (dolist (note (writing-tutor-section-notes (cdr cell)))
            (when-let* ((loc (writing-tutor-quote-locate
                              (writing-tutor-note-quote note)
                              (min (writing-tutor-target-beg target) (point-max))
                              (min (writing-tutor-target-end target) (point-max)))))
              (let ((o (writing-tutor-panel--overlay
                        (car loc) (cdr loc) (eql i current-index))))
                (overlay-put o 'writing-tutor-index i)))
            (setq i (1+ i))))))))

(defun writing-tutor-panel-sync-from-source ()
  "본문의 커서가 인용 안에 있으면 패널의 그 항목으로 point 를 옮긴다.

overlay 가 없으면 즉시 돌아간다 — 평소 타자에는 비용이 없다."
  (let ((panel writing-tutor-panel--panel))
    (when (and (buffer-live-p panel) (get-buffer-window panel))
      (let ((idx (cl-loop for o in (overlays-at (point))
                          for i = (overlay-get o 'writing-tutor-index)
                          when i return i)))
        (when idx
          (with-current-buffer panel
            (when (writing-tutor-panel--goto-index idx)
              (when-let* ((win (get-buffer-window panel)))
                (set-window-point win (point))))))))))

(defun writing-tutor-panel-quit ()
  "패널을 닫고 본문의 강조를 지운다."
  (interactive)
  (let ((source writing-tutor-panel--source))
    (writing-tutor-panel-clear-overlays source)
    (quit-window)))
```

주의: `writing-tutor-panel--paint` 는 패널 버퍼에서 불린다 (`writing-tutor-panel-goto` 안). `current-buffer` 가 패널이라는 전제가 거기에 있다.

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 전부 PASS, 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor-panel.el tests/writing-tutor-panel-test.el && \
git commit -m "feat: 패널 버퍼·overlay·양방향 이동"
```

---

### Task 9: 진입점 — 명령, minor mode, 키맵

**Files:**
- Create: `writing-tutor.el`
- Test: `tests/writing-tutor-test.el`

**Interfaces:**
- Consumes: 전부
- Produces:
  - `writing-tutor-region` / `-paragraph` / `-buffer` / `-file` (autoload, interactive). 접두 인자를 주면 모드를 고른다
  - `writing-tutor-panel` (autoload, interactive) — 현재 버퍼의 패널 토글
  - `writing-tutor-clear-cache` (autoload, interactive)
  - `writing-tutor-mode` (minor mode), `writing-tutor-global-mode`
  - `writing-tutor-mode-map` — `C-c w` 프리픽스

- [ ] **Step 1: 실패하는 테스트 작성**

`tests/writing-tutor-test.el`:

```elisp
;;; writing-tutor-test.el --- -*- lexical-binding: t; -*-
(require 'ert)
(require 'writing-tutor)

(ert-deftest writing-tutor/명령이-전부-interactive-다 ()
  (dolist (cmd '(writing-tutor-region writing-tutor-paragraph writing-tutor-buffer
                 writing-tutor-file writing-tutor-panel writing-tutor-clear-cache))
    (should (commandp cmd))))

(ert-deftest writing-tutor-mode-map/C-c-w-프리픽스를-쓴다 ()
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w r")) #'writing-tutor-region))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w p")) #'writing-tutor-paragraph))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w b")) #'writing-tutor-buffer))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w f")) #'writing-tutor-file))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w w")) #'writing-tutor-panel)))

(ert-deftest writing-tutor-mode/켜면-post-command-hook-에-붙는다 ()
  (with-temp-buffer
    (text-mode)
    (writing-tutor-mode 1)
    (should (memq #'writing-tutor-panel-sync-from-source post-command-hook))
    (writing-tutor-mode -1)
    (should-not (memq #'writing-tutor-panel-sync-from-source post-command-hook))))

(ert-deftest writing-tutor-mode/끄면-강조를-지운다 ()
  (with-temp-buffer
    (text-mode)
    (insert "봄이 왔다.")
    (writing-tutor-mode 1)
    (let ((o (make-overlay 1 3)))
      (overlay-put o 'writing-tutor t)
      (writing-tutor-mode -1)
      (should-not (overlay-buffer o)))))

(ert-deftest writing-tutor-buffer/짧은-글에서는-user-error-다 ()
  (with-temp-buffer
    (text-mode)
    (insert "짧다")
    (should-error (writing-tutor-buffer) :type 'user-error)))

(ert-deftest writing-tutor-buffer/패널을-열고-기본-모드를-부른다 ()
  (let* ((called nil)
         (writing-tutor-default-mode 'cut)
         (writing-tutor-core-chat-function
          (lambda (_m _s cb)
            (setq called t)
            (funcall cb (list :text (json-serialize (list :items [])) :model "m") nil))))
    (writing-tutor-core-clear-cache)
    (with-temp-buffer
      (text-mode)
      (rename-buffer "글-테스트.md" t)
      (insert (make-string 150 ?가))
      (writing-tutor-buffer)
      (let ((panel (get-buffer (format "*writing-tutor: %s*" (buffer-name)))))
        (unwind-protect
            (progn
              (should (buffer-live-p panel))
              (should called)
              (with-current-buffer panel
                (should (eq (writing-tutor-section-status
                             (alist-get 'cut writing-tutor-panel--sections))
                            'done))))
          (when (buffer-live-p panel) (kill-buffer panel)))))))

(ert-deftest writing-tutor-clear-cache/메시지를-낸다 ()
  (should (stringp (writing-tutor-clear-cache))))

(provide 'writing-tutor-test)
;;; writing-tutor-test.el ends here
```

- [ ] **Step 2: 실패를 확인**

Run: `make test`
Expected: FAIL — `Cannot open load file: writing-tutor`

- [ ] **Step 3: `writing-tutor.el` 구현**

```elisp
;;; writing-tutor.el --- Writing feedback from Gemini  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; Author: Kyeongsoo <mandoo180@gmail.com>
;; URL: https://github.com/mandoo180/writing-tutor.el
;; Version: 0.1.0
;; Package-Requires: ((emacs "28.1"))
;; Keywords: wp, convenience

;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; 글을 쓰는 동안 Gemini 에게 첨삭을 받는다.  세 종류를 따로 부를 수 있다.
;;
;;   버리기  지워도 글이 상하지 않는 곳
;;   지적    문제와 그것을 어떻게 하면 되는지의 방향
;;   질문    답해 볼 것
;;
;; AI 는 본문을 **한 글자도 고치지 않는다.**  인용해서 짚어 줄 뿐이고, 고치는
;; 것은 사람이 한다.
;;
;;   (use-package writing-tutor
;;     :vc (:url "https://github.com/mandoo180/writing-tutor.el" :rev :newest)
;;     :hook ((markdown-mode org-mode text-mode) . writing-tutor-mode))
;;
;; 키는 auth-source (`machine generativelanguage.googleapis.com login apikey
;; password …') 나 GEMINI_API_KEY 환경변수에서 읽는다.

;;; Code:

(require 'writing-tutor-vars)
(require 'writing-tutor-quote)
(require 'writing-tutor-prompt)
(require 'writing-tutor-target)
(require 'writing-tutor-api)
(require 'writing-tutor-core)
(require 'writing-tutor-panel)

(defun writing-tutor--read-mode ()
  "모드를 고르게 한다."
  (intern (completing-read
           "모드: "
           (mapcar (lambda (m) (cons (format "%s — %s"
                                             (writing-tutor-prompt-label m)
                                             (writing-tutor-prompt-hint m))
                                     m))
                   writing-tutor-prompt-modes)
           nil t nil nil (symbol-name writing-tutor-default-mode))))

(defun writing-tutor--start (kind mode)
  "KIND 대상을 잡아 패널을 열고 MODE 를 부른다."
  (let ((target (writing-tutor-target-for kind)))
    (unless (bound-and-true-p writing-tutor-mode) (writing-tutor-mode 1))
    (writing-tutor-panel-open target)
    (writing-tutor-panel-run target mode)))

(defun writing-tutor--mode-arg (arg)
  "접두 인자 ARG 가 있으면 모드를 묻고, 없으면 기본 모드."
  (if arg (writing-tutor--read-mode) writing-tutor-default-mode))

;;;###autoload
(defun writing-tutor-region (&optional arg)
  "고른 리전을 첨삭한다.  ARG 를 주면 모드를 고른다."
  (interactive "P")
  (writing-tutor--start 'region (writing-tutor--mode-arg arg)))

;;;###autoload
(defun writing-tutor-paragraph (&optional arg)
  "커서가 놓인 문단을 첨삭한다.  ARG 를 주면 모드를 고른다."
  (interactive "P")
  (writing-tutor--start 'paragraph (writing-tutor--mode-arg arg)))

;;;###autoload
(defun writing-tutor-buffer (&optional arg)
  "버퍼 전체(미저장 편집 포함)를 첨삭한다.  ARG 를 주면 모드를 고른다."
  (interactive "P")
  (writing-tutor--start 'buffer (writing-tutor--mode-arg arg)))

;;;###autoload
(defun writing-tutor-file (&optional arg)
  "버퍼를 저장한 뒤 파일 내용을 첨삭한다.  ARG 를 주면 모드를 고른다."
  (interactive "P")
  (writing-tutor--start 'file (writing-tutor--mode-arg arg)))

;;;###autoload
(defun writing-tutor-panel ()
  "이 버퍼의 첨삭 창을 열거나 닫는다.  부르지는 않는다."
  (interactive)
  (let* ((panel (writing-tutor-panel-buffer (current-buffer)))
         (win (get-buffer-window panel)))
    (if win
        (progn (writing-tutor-panel-clear-overlays (current-buffer))
               (delete-window win))
      (writing-tutor-panel-refresh panel)
      (display-buffer panel (cons #'display-buffer-in-side-window
                                  (writing-tutor-panel-display-alist))))))

;;;###autoload
(defun writing-tutor-clear-cache ()
  "받아 둔 첨삭을 전부 버린다."
  (interactive)
  (message "첨삭 캐시 %d개를 지웠습니다" (writing-tutor-core-clear-cache)))

(defvar writing-tutor-mode-map
  (let ((map (make-sparse-keymap))
        (prefix (make-sparse-keymap)))
    (define-key prefix (kbd "r") #'writing-tutor-region)
    (define-key prefix (kbd "p") #'writing-tutor-paragraph)
    (define-key prefix (kbd "b") #'writing-tutor-buffer)
    (define-key prefix (kbd "f") #'writing-tutor-file)
    (define-key prefix (kbd "w") #'writing-tutor-panel)
    (define-key map (kbd "C-c w") prefix)
    map)
  "`writing-tutor-mode' 의 키맵.")

;;;###autoload
(define-minor-mode writing-tutor-mode
  "글을 쓰는 동안 Gemini 에게 첨삭을 받는다.

\\{writing-tutor-mode-map}"
  :lighter " 첨삭"
  :keymap writing-tutor-mode-map
  :group 'writing-tutor
  (if writing-tutor-mode
      (add-hook 'post-command-hook #'writing-tutor-panel-sync-from-source nil t)
    (remove-hook 'post-command-hook #'writing-tutor-panel-sync-from-source t)
    (writing-tutor-panel-clear-overlays (current-buffer))))

(defun writing-tutor--maybe-enable ()
  "`writing-tutor-modes' 에 해당하면 켠다."
  (when (apply #'derived-mode-p writing-tutor-modes)
    (writing-tutor-mode 1)))

;;;###autoload
(define-globalized-minor-mode writing-tutor-global-mode
  writing-tutor-mode writing-tutor--maybe-enable
  :group 'writing-tutor)

(provide 'writing-tutor)
;;; writing-tutor.el ends here
```

- [ ] **Step 4: 테스트 통과 확인**

Run: `make test && make compile`
Expected: 전부 PASS, 경고 없음

- [ ] **Step 5: 커밋**

```bash
git add writing-tutor.el tests/writing-tutor-test.el && \
git commit -m "feat: 명령·minor mode·키맵"
```

---

### Task 10: README · LICENSE · CI

**Files:**
- Create: `README.md`
- Create: `LICENSE` (GPL-3.0)
- Create: `.github/workflows/test.yml`

**Interfaces:**
- Consumes: `make compile` / `make test`
- Produces: CI 워크플로

- [ ] **Step 1: `README.md` 작성**

무엇을 하는지 · 무엇을 하지 않는지 · 설치 · 키 설정 · 명령표 · 설정값 표. 첫 문단에 **AI는 본문을 고치지 않는다**를 명시한다.

- [ ] **Step 2: `LICENSE` 작성**

```bash
curl -fsSL https://www.gnu.org/licenses/gpl-3.0.txt -o LICENSE
```
받아지지 않으면 `~/Projects/emacs.light.d/LICENSE`(같은 GPL-3.0)를 복사한다.

- [ ] **Step 3: CI 워크플로 작성**

`.github/workflows/test.yml`:

```yaml
name: test
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        emacs_version: ['28.2', '29.4', '30.1']
    steps:
      - uses: actions/checkout@v4
      - uses: purcell/setup-emacs@master
        with:
          version: ${{ matrix.emacs_version }}
      - run: make compile
      - run: make test
```

- [ ] **Step 4: 전체 검증**

Run: `make clean && make compile && make test`
Expected: 컴파일 경고 0, 모든 테스트 PASS

- [ ] **Step 5: 커밋**

```bash
git add README.md LICENSE .github && git commit -m "docs: README·LICENSE·CI"
```

---

### Task 11: GitHub 공개 저장소 생성과 푸시

**Files:** 없음 (저장소 작업)

**Interfaces:**
- Consumes: `gh` CLI (mandoo180 로 인증됨)
- Produces: `https://github.com/mandoo180/writing-tutor.el`

- [ ] **Step 1: 푸시 전 마지막 검증**

Run: `make clean && make compile && make test && git status --short`
Expected: 컴파일 경고 0, 테스트 전부 PASS, 작업 트리 깨끗

- [ ] **Step 2: 저장소 생성과 푸시**

```bash
gh repo create mandoo180/writing-tutor.el --public \
  --description "Gemini 로 글을 첨삭받는 Emacs 패키지 — 지적할 뿐 고쳐 쓰지 않는다" \
  --source=. --remote=origin --push
```

- [ ] **Step 3: 확인**

```bash
gh repo view mandoo180/writing-tutor.el --json url,visibility,defaultBranchRef
git log --oneline origin/main | head -3
```
Expected: `"visibility": "PUBLIC"`, 원격이 로컬 `main` 과 같은 커밋

- [ ] **Step 4: CI 결과 확인**

```bash
gh run list --limit 3
```
빨간 줄이 있으면 로그를 보고 고친 뒤 다시 푸시한다.

---

### Task 12: `emacs.light.d` 통합과 실제 호출 검증

**Files:**
- Modify: `~/Projects/emacs.light.d/init.el` (markdown-mode `use-package` 블록 근처)

**Interfaces:**
- Consumes: 푸시된 저장소
- Produces: 동작하는 설치

- [ ] **Step 1: `init.el` 에 `use-package` 블록 추가**

`mote` 블록과 같은 `:vc` 방식을 쓴다. markdown-mode 블록 바로 앞에 넣는다.

```elisp
;; Writing feedback -- Gemini 첨삭. AI 는 본문을 고치지 않는다
(use-package writing-tutor
  :vc (:url "https://github.com/mandoo180/writing-tutor.el" :rev :newest)
  :commands (writing-tutor-region writing-tutor-paragraph
             writing-tutor-buffer writing-tutor-file writing-tutor-panel)
  :hook ((markdown-mode org-mode text-mode) . writing-tutor-mode))
```

- [ ] **Step 2: 설정이 경고 없이 컴파일되는지 확인**

```bash
cd ~/Projects/emacs.light.d && \
emacs --batch -f batch-byte-compile early-init.el fu-platform.el init.el
```
Expected: 경고 없음

- [ ] **Step 3: 설치와 로드 확인**

```bash
cd ~/Projects/emacs.light.d && \
emacs --batch --init-directory=. --eval \
  "(progn (package-activate-all) (require 'writing-tutor) (message \"OK %s\" (commandp 'writing-tutor-buffer)))"
```
Expected: `OK t`

- [ ] **Step 4: 키를 넣고 실제 호출 검증**

키를 `~/.authinfo` 에 넣는다 (사용자가 직접):

```
machine generativelanguage.googleapis.com login apikey password <KEY>
```

그리고 배치로 실제 한 번 부른다 — 세 모드 각각:

```bash
cd ~/Projects/elisp/writing-tutor.el && emacs --batch -L . --eval '
(progn
  (require (quote writing-tutor))
  (with-temp-buffer
    (insert "나는 사실 그런데 어제 도서관에 갔다. 도서관에는 정말로 매우 많은 책들이 있었다. 그 책들 중에서 나는 한 권을 골라서 읽기 시작했는데 그 책은 상당히 재미있었다고 말할 수 있을 것 같다. 시간이 꽤 많이 흘렀고 결국 나는 도서관을 나왔다.")
    (let* ((tg (writing-tutor-target-for (quote buffer))) (left 3))
      (dolist (m writing-tutor-prompt-modes)
        (writing-tutor-core-request
         tg m (lambda (s)
                (message "[%s] %s notes=%d dropped=%d %s"
                         m (writing-tutor-section-status s)
                         (length (writing-tutor-section-notes s))
                         (writing-tutor-section-dropped s)
                         (or (writing-tutor-section-message s) ""))
                (dolist (n (writing-tutor-section-notes s))
                  (message "   %S — %s" (writing-tutor-note-quote n)
                           (writing-tutor-note-why n)))
                (setq left (1- left)))))
      (while (> left 0) (accept-process-output nil 0.2)))))'
```

Expected: 세 모드 모두 `done`, 각 지적의 인용이 위 본문에 실제로 있는 구절

- [ ] **Step 5: 대화형 확인 (사용자가 직접)**

GUI Emacs 에서:
1. `.md` 파일을 열고 100자 넘게 쓴다
2. `C-c w p` (문단) → 오른쪽/아래에 창이 뜨는지, 방향이 프레임 모양과 맞는지
3. 패널에서 `n`/`p` 로 항목 이동 → 본문이 따라 움직이고 강조되는지
4. 본문에서 강조 구간으로 커서를 옮김 → 패널 항목이 따라오는지
5. `P`(지적)·`a`(질문) 각각 눌러 따로 호출되는지
6. 프레임을 세로로 길게 만든 뒤 `q` → `C-c w p` → 창이 아래로 붙는지
7. 지적된 부분을 고친 뒤 그 항목에 `RET` → "이미 고치셨나요?" 가 뜨는지
8. `C-c w b`(버퍼) · `C-c w f`(파일) · 리전 잡고 `C-c w r`

- [ ] **Step 6: `emacs.light.d` 커밋**

```bash
cd ~/Projects/emacs.light.d && git add init.el && \
git commit -m "feat: writing-tutor.el 첨삭 패키지 추가"
```

---

## Self-Review

**1. 스펙 커버리지**

| 스펙 절 | 태스크 |
|---|---|
| §2 아키텍처(8 모듈) | 1·2·3·4·5·6·7·8·9 |
| §3.1 노트 | 2 |
| §3.2 대상 | 4 |
| §3.3 구획 | 6 |
| §4 프롬프트·스키마·shape·hash | 3 |
| §5 인용 검증·위치·줄 번호 | 2 |
| §6 네 단위·최소 글자 | 4 |
| §7 엔드포인트·키·비동기·에러·로그 | 5 |
| §8 캐시·중복차단·재시도·주입 | 6 |
| §9.1 창 방향 / §9.2 패널 버퍼·렌더 | 7 |
| §9.3 키맵 / §9.4 상호작용 / §9.5 overlay | 8 |
| §10 명령·바인딩·globalized | 9 |
| §11 오류 문장 | 5(분류)·6(구획)·7(표시) |
| §12 테스트·Makefile·CI | 1·10 |
| §13 배포·통합 | 11·12 |

**2. 자리표시자**: 없음. 모든 코드 블록이 실제 내용이다. Task 10 의 README 는 담을 항목을 열거했고 문구는 실행자가 쓴다 — 산문이라 그 편이 낫다.

**3. 타입 일관성 확인**
- `writing-tutor-note` 접근자: `-quote` `-why` `-how` — Task 2 정의, 3·6·7·8 사용. 일치
- `writing-tutor-target` 접근자: `-kind` `-text` `-buffer` `-beg` `-end` `-id` — Task 4 정의, 6·7·8·9 사용. 일치
- `writing-tutor-section` 접근자: `-status` `-message` `-notes` `-dropped` `-text` — Task 6 정의, 7·8·9 사용. 일치
- `writing-tutor-prompt-shape-notes` 는 `(NOTES . MALFORMED)`, `writing-tutor-quote-verify` 는 `(KEPT . DROPPED)` — 둘 다 cons, Task 6 이 둘을 더해 `dropped` 로 쓴다. 일치
- `writing-tutor-core-chat-function` 시그니처 `(MESSAGES SCHEMA CALLBACK)` — Task 5 의 `writing-tutor-api-chat` 과 Task 6 의 가짜가 같다. 일치
- 텍스트 속성 이름 `writing-tutor-item`, 값 `(:mode :quote :index)` — Task 7 이 심고 8 이 읽는다. 일치
- overlay 속성 `writing-tutor` (우리 것 표시), `writing-tutor-index` (순번) — Task 8 안에서만. 일치
