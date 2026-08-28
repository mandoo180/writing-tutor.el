;;; writing-tutor-panel.el --- The feedback window  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; 렌더는 순수 함수다.  줄 번호는 주입받은 LOCATE-FN 이 알려 주므로 이 함수는
;; 버퍼를 읽지 않고, 그래서 ERT 가 문자열을 직접 검사할 수 있다.
;;
;; 이 파일 어디에도 본문 버퍼를 고치는 코드가 없다.  하는 일은 overlay 와
;; `goto-char' 뿐이다 -- "고쳐주지 않고 고치게 한다"가 이 패키지의 전부다.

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
              ;; 사이드 윈도우는 `delete-other-windows' 가 죽이지 않는다 --
              ;; 첨삭을 보면서 본문 창을 정리할 수 있어야 한다.
              (window-parameters . ((no-delete-other-windows . t))))
            (if (eq side 'right)
                `((window-width . ,writing-tutor-side-window-width))
              `((window-height . ,writing-tutor-bottom-window-height))))))

;;;; 렌더

(defconst writing-tutor-panel--keys
  "c 버리기 · P 지적 · a 질문 · A 전부 · g 다시 · RET 이동 · n/p 항목 · q 닫기"
  "패널 머리에 늘 보이는 키 안내.")

(defun writing-tutor-panel--fill (text prefix)
  "TEXT 의 각 줄 앞에 PREFIX 를 붙인다."
  (mapconcat (lambda (l) (concat prefix l)) (split-string text "\n") "\n"))

(defun writing-tutor-panel--item (note mode index locate-fn)
  "NOTE 한 개를 그린다.  INDEX 는 구획을 넘어 이어지는 전체 순번.
MODE 와 인용은 텍스트 속성으로 심어 두어 이동이 그것만 읽으면 되게 한다.
LOCATE-FN 은 인용을 받아 줄 번호나 nil 을 돌려준다."
  (let* ((quote (writing-tutor-note-quote note))
         (line (funcall locate-fn quote))
         (label (if line (format "L%-4d" line) "찾을 수 없음"))
         (face (if line 'writing-tutor-quote-face 'writing-tutor-missing))
         (head (concat "  " label " " (propertize (format "%S" quote) 'face face)))
         (why (writing-tutor-panel--fill (writing-tutor-note-why note) "        "))
         (how (if-let* ((h (writing-tutor-note-how note)))
                  (concat "\n" (writing-tutor-panel--fill (concat "→ " h) "        "))
                "")))
    (propertize (concat head "\n" why how "\n")
                'writing-tutor-item (list :mode mode :quote quote :index index))))

(defun writing-tutor-panel--section (mode section index locate-fn)
  "MODE 의 SECTION 을 그린다.  INDEX 부터 순번을 매긴다.
문자열과 다음 INDEX 의 cons 를 돌려준다.  LOCATE-FN 은 줄 번호를 알려 준다."
  (let* ((notes (writing-tutor-section-notes section))
         (n index)
         (body
          (pcase (writing-tutor-section-status section)
            ('idle (format "  아직 부르지 않았습니다 -- %s\n"
                           (writing-tutor-prompt-hint mode)))
            ('loading "  부르는 중…\n")
            ('error (concat (writing-tutor-panel--fill
                             (or (writing-tutor-section-message section)
                                 "실패했습니다")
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
                  ""))))
            (_ "\n"))))
    (cons (concat (propertize (format "■ %s" (writing-tutor-prompt-label mode))
                              'face 'writing-tutor-heading)
                  (if (and (eq (writing-tutor-section-status section) 'done) notes)
                      (format " (%d)" (length notes))
                    "")
                  "\n" body "\n")
          n)))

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
            (propertize (format "%s · %s\n\n"
                                writing-tutor-model writing-tutor-panel--keys)
                        'face 'writing-tutor-missing)
            (apply #'concat (nreverse out)))))

(provide 'writing-tutor-panel)
;;; writing-tutor-panel.el ends here
