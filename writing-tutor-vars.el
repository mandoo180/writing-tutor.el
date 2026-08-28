;;; writing-tutor-vars.el --- Customization for writing-tutor  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; 설정값과 얼굴만 담은 잎 노드.  다른 모든 모듈이 이 파일을 require 한다.
;;
;; `defcustom' 을 진입점(`writing-tutor.el')에 모으면 아래쪽 모듈이 전방 참조를
;; 하게 되어 바이트 컴파일이 경고를 뱉는다.  모듈마다 흩어 놓으면 `defgroup' 이
;; 어디 있어야 하는지가 애매해진다.  설정값만 모은 파일을 하나 두면 둘 다 사라진다.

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

`-latest' 같은 움직이는 별칭을 쓰지 않는다 -- 제공자가 다른 모델로 바꾸는 날
프롬프트를 재 보지 않은 채로 갈아타게 된다.  이 값은 캐시 키의 일부이므로,
바꾸면 옛 지적이 자동으로 무효가 된다."
  :type 'string
  :group 'writing-tutor)

(defcustom writing-tutor-api-key nil
  "API 키.  문자열이거나, 키를 돌려주는 함수이거나, nil.

nil 이면 `writing-tutor-api-key' 함수가 auth-source -> GEMINI_API_KEY ->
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

프롬프트에도 넣고 응답도 이 수로 자른다 -- 프롬프트 지시만 믿지 않는다."
  :type 'integer
  :group 'writing-tutor)

(defcustom writing-tutor-suggest nil
  "지적에 고쳐 쓴 문장(대안)까지 받을 것인가.

기본이 꺼짐인 것은 이 패키지의 근본 때문이다 -- 모델이 고쳐 쓴 문장을 보여주는
순간 그 문장이 정답이 되고 글이 모델의 것이 된다.  그래도 사람이 원할 때 열 수
있게 둔다.

켜져 있어도 **지적 모드에만** 붙는다.  지우는 데 대안은 없고, 질문은 질문이다.
이 구분은 캐시 때문이기도 하다: 세 모드가 전부 이 설정을 타면 토글 한 번이
캐시 셋을 다 버린다.

**본문에 넣어 주는 기능은 없다.**  보여줄 뿐이다."
  :type 'boolean
  :group 'writing-tutor)

(defcustom writing-tutor-min-chars 100
  "첨삭을 걸 수 있는 최소 글자 수(공백 제외).

짧은 글에 다섯 개를 뽑으라고 하면 모델이 지어낸다."
  :type 'integer
  :group 'writing-tutor)

(defcustom writing-tutor-default-mode 'cut
  "모드를 물을 때 미리 골라 두는 것.

기본이 버리기인 것은 그것이 가장 실행 가능한 조언이기 때문이다 -- 무엇을 지울지는
바로 할 수 있지만, 무엇을 고칠지는 판단이 더 든다.

이 값이 **저절로 불리지는 않는다.**  단위 명령은 패널을 열 뿐이고, 무엇을
받을지는 사람이 패널 안에서 고른다."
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
  "본문에서 인용된 구간.  지금 고른 것은 `writing-tutor-highlight-current'.

`lazy-highlight' 가 의미로는 더 맞아 보이지만(isearch 에서 그것이 \"찾긴 했지만
지금 것은 아닌\" 자리다) 실측이 반대였다: 한 테마에서 `lazy-highlight' 는
paleturquoise4, `isearch' 는 #00C1C5 로 둘 다 청록이라 구별이 흐렸고,
`highlight'(#444050, 어두운 회보라)가 훨씬 잘 갈렸다.  두 얼굴이 서로 잘
구별되는 것이 어느 얼굴을 물려받느냐보다 중요하다."
  :group 'writing-tutor)

(defface writing-tutor-highlight-current
  '((t :inherit isearch :extend nil))
  "본문에서 지금 고른 항목의 인용 구간.

`isearch' 를 물려받는다 -- 그것이 \"지금 보고 있는 자리\" 의 표준 얼굴이다."
  :group 'writing-tutor)

(defface writing-tutor-heading
  '((t :inherit font-lock-keyword-face :weight bold))
  "첨삭 창의 구획 제목."
  :group 'writing-tutor)

(defface writing-tutor-quote-face
  '((t :inherit font-lock-string-face))
  "첨삭 창에 인용된 구절."
  :group 'writing-tutor)

(defface writing-tutor-rewrite
  '((t :inherit font-lock-doc-face))
  "첨삭 창에 보이는 고쳐 쓴 문장(대안).

지적·방향과 다른 얼굴을 쓴다 -- 그것이 덤이라는 것이 눈에 보여야 한다."
  :group 'writing-tutor)

(defface writing-tutor-missing
  '((t :inherit shadow))
  "본문에서 더 이상 찾을 수 없는 항목.  사람이 이미 고쳤다는 뜻이다."
  :group 'writing-tutor)

(provide 'writing-tutor-vars)
;;; writing-tutor-vars.el ends here
