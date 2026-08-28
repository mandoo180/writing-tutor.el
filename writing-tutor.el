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
;; 키는 auth-source 나 GEMINI_API_KEY 환경변수에서 읽는다.  `~/.authinfo' 에
;; 이렇게 넣으면 된다:
;;
;;   machine generativelanguage.googleapis.com login apikey password <KEY>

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
  (let* ((table (mapcar (lambda (m)
                          (cons (format "%s -- %s"
                                        (writing-tutor-prompt-label m)
                                        (writing-tutor-prompt-hint m))
                                m))
                        writing-tutor-prompt-modes))
         (default (car (rassq writing-tutor-default-mode table)))
         (answer (completing-read (format "모드 (기본 %s): "
                                          (writing-tutor-prompt-label
                                           writing-tutor-default-mode))
                                  table nil t nil nil default)))
    (or (cdr (assoc answer table)) (intern answer))))

(defun writing-tutor--start (kind arg)
  "KIND 대상을 잡아 패널을 연다.  ARG 가 있으면 모드를 물어 바로 부른다.

**그냥 열 때는 부르지 않는다.**  무엇을 받을지는 패널 안에서 고른다 --
여는 즉시 부르면 \"지금 뭘 받을지\" 를 정할 자리가 없고, 창만 보려던
사람도 값을 치른다.  세 모드는 서로 다른 조언이라 늘 같은 것을 원할 이유가
없다."
  (let ((target (writing-tutor-target-for kind)))
    (unless (bound-and-true-p writing-tutor-mode) (writing-tutor-mode 1))
    (writing-tutor-panel-open target)
    (when arg
      (writing-tutor-panel-run target (writing-tutor--read-mode)))))

;;;###autoload
(defun writing-tutor-region (&optional arg)
  "고른 리전으로 첨삭 창을 연다.  부르지는 않는다.
ARG 를 주면 모드를 물어 바로 부른다."
  (interactive "P")
  (writing-tutor--start 'region arg))

;;;###autoload
(defun writing-tutor-paragraph (&optional arg)
  "커서가 놓인 문단으로 첨삭 창을 연다.  부르지는 않는다.
ARG 를 주면 모드를 물어 바로 부른다."
  (interactive "P")
  (writing-tutor--start 'paragraph arg))

;;;###autoload
(defun writing-tutor-buffer (&optional arg)
  "버퍼 전체(미저장 편집 포함)로 첨삭 창을 연다.  부르지는 않는다.
ARG 를 주면 모드를 물어 바로 부른다."
  (interactive "P")
  (writing-tutor--start 'buffer arg))

;;;###autoload
(defun writing-tutor-file (&optional arg)
  "버퍼를 저장한 뒤 파일 내용으로 첨삭 창을 연다.  부르지는 않는다.
ARG 를 주면 모드를 물어 바로 부른다."
  (interactive "P")
  (writing-tutor--start 'file arg))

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
    (define-key prefix (kbd "s") #'writing-tutor-toggle-suggest)
    (define-key map (kbd "C-c w") prefix)
    map)
  "`writing-tutor-mode' 의 키맵.")

;;;###autoload
(define-minor-mode writing-tutor-mode
  "글을 쓰는 동안 Gemini 에게 첨삭을 받는다.

첨삭 창에서 항목을 고르면 본문이 그 자리로 가고, 본문에서 강조된 구간에
커서를 두면 첨삭 창이 그 항목으로 따라온다.  본문은 어느 쪽에서도
수정되지 않는다.

\\{writing-tutor-mode-map}"
  :lighter " 첨삭"
  :keymap writing-tutor-mode-map
  :group 'writing-tutor
  (if writing-tutor-mode
      (add-hook 'post-command-hook #'writing-tutor-panel-sync-from-source nil t)
    (remove-hook 'post-command-hook #'writing-tutor-panel-sync-from-source t)
    (writing-tutor-panel-clear-overlays (current-buffer))))

(defun writing-tutor--maybe-enable ()
  "`writing-tutor-modes' 에 해당하는 버퍼에서만 켠다."
  (when (apply #'derived-mode-p writing-tutor-modes)
    (writing-tutor-mode 1)))

;;;###autoload
(define-globalized-minor-mode writing-tutor-global-mode
  writing-tutor-mode writing-tutor--maybe-enable
  :group 'writing-tutor)

(provide 'writing-tutor)
;;; writing-tutor.el ends here
