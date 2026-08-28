;;; writing-tutor-prompt.el --- Prompts and schemas  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; 이 문구들은 바꾸지 않는다.  참고 구현에서 하나하나 실패를 겪고 나온 문장들이다
;; (모델이 대안 문장을 지어내던 것, 칭찬으로 절반을 채우던 것, 요약한 인용을
;; 주던 것).
;;
;; 세 모드가 나뉜 이유는 조언의 종류가 다르기 때문이다.  버리기는 바로 실행할 수
;; 있고, 지적은 판단이 들며, 질문은 답을 사람이 만든다.  한 번에 다 주면 어느
;; 것부터 손댈지 알 수 없다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'writing-tutor-vars)
(require 'writing-tutor-quote)

(defconst writing-tutor-prompt-modes '(cut point ask)
  "모드 심볼.  화면에 보이는 순서와 **같다**.

버리기가 먼저인 것은 그것이 가장 실행 가능한 조언이기 때문이다.")

(defconst writing-tutor-prompt--labels
  '((cut . "버리기") (point . "지적") (ask . "질문"))
  "모드의 한국어 이름.")

(defconst writing-tutor-prompt--hints
  '((cut . "지워도 글이 상하지 않는 곳")
    (point . "문제와 방향")
    (ask . "답해 볼 것"))
  "모드가 무엇을 주는지 한 줄 설명.")

(defconst writing-tutor-prompt--instructions
  '((cut . "모드 C(버리기). 지워도 글이 상하지 않는 부분만 고른다. 왜 지워도 되는지 한 줄.")
    (point . "모드 A(지적+제안). 문제가 되는 부분만 인용해 지적하고(why), 무엇을 하면 되는지 방향만 한 줄로 준다(how).")
    (ask . "모드 B(질문). 인용한 부분에 대해 질문만 던진다. 판단이나 지시를 하지 않는다."))
  "사용자 프롬프트 앞머리에 붙는 모드 지시.")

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
  (format "%s\n\n---\n%s\n---"
          (alist-get mode writing-tutor-prompt--instructions) text))

(defun writing-tutor-prompt-schema (mode)
  "MODE 의 구조화 출력 스키마.  `json-serialize' 에 그대로 넘길 수 있다.

`how' 자리는 지적 모드에만 만든다.  `additionalProperties: false' 와 함께 두면
모델이 그 필드를 낼 자리 자체가 사라진다 -- 그래도
`writing-tutor-prompt-shape-notes' 가 한 번 더 벗긴다."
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
  "MODE 프롬프트 템플릿의 지문.  캐시 키의 일부다.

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
노트 리스트와 모양이 깨져 버린 개수의 cons 를 돌려준다.  RAW 는 vector 나 list.

프롬프트 지시만 믿지 않는다.  여기서 벗기지 않으면 모델의 변덕 한 번이
버리기 항목에 방향(how)을 달아 버린다.

**여기서 개수를 자르지 않는다.**  절단은 인용 검증 **뒤에** 와야 한다 --
먼저 자르면 환각 다섯 개가 진짜 지적을 목록 밖으로 밀어내고, 검증은 남은
다섯 개를 전부 버려 빈 목록을 낸다.  자르는 것은 `writing-tutor-core-request'
가 검증을 마친 뒤에 한다."
  (let ((items nil) (n 0))
    (mapc (lambda (r)
            ;; JSON 필드 이름은 `quote' 이지만 지역 변수로는 쓰지 않는다 --
            ;; Lisp 특수형식과 같은 이름은 인라인 치환에서 사고를 낸다.
            (let ((excerpt (and (consp r) (writing-tutor-prompt--field r 'quote)))
                  (why (and (consp r) (writing-tutor-prompt--field r 'why))))
              (when (and excerpt why)
                (push (make-writing-tutor-note
                       :excerpt excerpt :why why
                       :how (and (writing-tutor-prompt-has-direction-p mode)
                                 (writing-tutor-prompt--field r 'how)))
                      items)
                (setq n (1+ n)))))
          raw)
    (cons (nreverse items) (- (length raw) n))))

(provide 'writing-tutor-prompt)
;;; writing-tutor-prompt.el ends here
