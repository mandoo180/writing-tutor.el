;;; writing-tutor-quote.el --- Quote verification and location  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; 검증과 위치 탐색이 **한 파일에** 있는 것은 의도적이다.  둘의 관대함이
;; 갈라지면 "검증이 통과시킨 인용을 화면이 못 찾는" 상태가 조용히 생기고,
;; 그러면 "항목을 누르면 그 자리로" 라는 이 패키지의 유일한 약속이 깨진다.
;;
;; 검증이 필요한 이유: 하드룰이 "인용 필수"인데 모델이 지어낸 문장을 인용으로
;; 내놓으면, 사람은 원문에서 그 문장을 찾다가 자기 글을 의심하게 된다.
;; 다섯 개 중 하나만 환각이어도 나머지 넷의 신뢰가 같이 죽는다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ucs-normalize)
(require 'writing-tutor-vars)

(cl-defstruct (writing-tutor-note (:copier nil))
  "AI 지적 하나.
EXCERPT 는 원문에서 그대로 따온 구절, WHY 는 한 줄 이유(질문 모드에서는 질문
자체), HOW 는 무엇을 하면 되는지의 방향 -- 지적 모드에만 있고 그 밖에는 nil.
REWRITE 는 고쳐 쓴 문장 -- 지적 모드에서 `writing-tutor-suggest' 를 켰을 때만
있고, 그것도 쓸 만할 때만 있다.

슬롯 이름이 `excerpt' 인 것은 `quote' 를 쓸 수 없기 때문이다.  `cl-defstruct'
의 생성자는 인라인 함수라 슬롯 이름이 본문에 그대로 치환되는데, 본문에 있는
`(quote writing-tutor-note)' 까지 함께 치환되어 `(q writing-tutor-note)' 가
된다 -- Emacs 28·29 에서 모든 노트 생성이 `void-function q' 로 죽는다."
  excerpt why how rewrite)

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
      (let ((q (writing-tutor-quote-normalize (writing-tutor-note-excerpt n))))
        (cond
         ;; 빈 인용을 반드시 먼저 거른다 -- 빈 문자열은 모든 문자열에 포함되므로,
         ;; 하나라도 통과하는 순간 이 검증 전체가 무력해진다.
         ((string-empty-p q) (setq dropped (1+ dropped)))
         ((not (string-search q hay)) (setq dropped (1+ dropped)))
         ;; 중복은 버린 게 아니라 합친 것이므로 dropped 에 세지 않는다.
         ((gethash q seen) nil)
         (t (puthash q t seen) (push n kept)))))
    (cons (nreverse kept) dropped)))

(defun writing-tutor-quote-regexp (excerpt)
  "EXCERPT 를 버퍼에서 찾기 위한 정규식.  빈 인용이면 nil.

`writing-tutor-quote-verify' 와 **같은 관대함**을 가져야 한다: 낱말 사이의
공백은 개행을 포함해 어떤 공백으로도 벌어질 수 있다."
  (let ((words (split-string (ucs-normalize-NFC-string excerpt) "[[:space:]]+" t)))
    (when words
      (mapconcat #'regexp-quote words "[[:space:]]+"))))

(defun writing-tutor-quote-locate (excerpt beg end)
  "현재 버퍼의 BEG 와 END 사이에서 EXCERPT 를 찾는다.
찾으면 (START . END), 못 찾으면 nil.  point 는 건드리지 않는다.

nil 은 실패가 아니라 정상적인 상태다: 사람이 그 사이에 그 부분을 고쳤다는
뜻이고, 패널은 그 항목을 흐리게 표시한다."
  (let ((re (writing-tutor-quote-regexp excerpt)))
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
