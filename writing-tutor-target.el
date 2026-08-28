;;; writing-tutor-target.el --- What to send  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; BEG/END 를 들고 다니는 이유: 리전·문단 첨삭에서 인용을 버퍼 전체에서 찾으면
;; 범위 밖의 같은 문구로 점프한다.  탐색은 항상 이 범위 안에서만 한다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'thingatpt)
(require 'writing-tutor-vars)

(cl-defstruct (writing-tutor-target (:copier nil))
  "첨삭할 대상.
KIND 는 region/paragraph/buffer/file, TEXT 는 보낼 본문, BUFFER·BEG·END 는
결과를 되짚어 갈 자리, ID 는 캐시와 중복 차단의 키다."
  kind text buffer beg end id)

(defconst writing-tutor-target--labels
  '((region . "리전") (paragraph . "문단") (buffer . "버퍼") (file . "파일"))
  "대상 단위의 한국어 이름.")

(defun writing-tutor-target-kind-label (kind)
  "KIND 의 한국어 이름."
  (or (alist-get kind writing-tutor-target--labels) (symbol-name kind)))

(defun writing-tutor-target-visible-chars (text)
  "TEXT 의 공백 제외 글자 수."
  (length (replace-regexp-in-string "[[:space:]]" "" text)))

(defun writing-tutor-target--paragraph-bounds ()
  "현재 문단의 (BEG . END).  빈 줄 위면 nil."
  (save-excursion
    (let ((line (thing-at-point 'line t)))
      (unless (or (null line) (string-blank-p line))
        (let* ((end (progn (forward-paragraph) (point)))
               (beg (progn (backward-paragraph) (point))))
          (cons (save-excursion
                  (goto-char beg)
                  (skip-chars-forward "[:space:]\n")
                  (point))
                end))))))

(defun writing-tutor-target--bounds (kind)
  "KIND 의 (BEG . END).  조건이 안 맞으면 `user-error'."
  (pcase kind
    ('region
     (unless (use-region-p) (user-error "리전이 없습니다 -- 먼저 범위를 잡아 주세요"))
     (cons (region-beginning) (region-end)))
    ('paragraph
     (or (writing-tutor-target--paragraph-bounds)
         (user-error "빈 줄입니다 -- 문단 안으로 커서를 옮겨 주세요")))
    ('buffer (cons (point-min) (point-max)))
    ('file
     (unless buffer-file-name
       (user-error "파일에 연결되지 않은 버퍼입니다 -- 버퍼 단위를 쓰세요"))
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
      (user-error "%d자 -- %d자를 넘긴 뒤에 첨삭할 수 있습니다"
                  n writing-tutor-min-chars))
    (make-writing-tutor-target
     :kind kind :text text :buffer (current-buffer) :beg beg :end end
     :id (format "%s:%s:%d-%d" (buffer-name) kind beg end))))

(provide 'writing-tutor-target)
;;; writing-tutor-target.el ends here
