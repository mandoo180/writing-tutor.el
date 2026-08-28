;;; writing-tutor-test.el --- Tests for the entry point  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'writing-tutor)

(ert-deftest writing-tutor/명령이-전부-interactive-다 ()
  (dolist (cmd '(writing-tutor-region writing-tutor-paragraph writing-tutor-buffer
                 writing-tutor-file writing-tutor-panel writing-tutor-clear-cache
                 writing-tutor-toggle-suggest writing-tutor-mode))
    (should (commandp cmd))))

(ert-deftest writing-tutor-mode-map/C-c-w-프리픽스를-쓴다 ()
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w r")) #'writing-tutor-region))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w p")) #'writing-tutor-paragraph))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w b")) #'writing-tutor-buffer))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w f")) #'writing-tutor-file))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w w")) #'writing-tutor-panel))
  (should (eq (lookup-key writing-tutor-mode-map (kbd "C-c w s"))
              #'writing-tutor-toggle-suggest)))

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

(ert-deftest writing-tutor-buffer/패널만-열고-부르지-않는다 ()
  ;; 여는 즉시 부르면 "지금 뭘 받을지" 를 정할 자리가 없고, 창만 보려던
  ;; 사람도 값을 치른다.
  (let* ((called nil)
         (writing-tutor-core-chat-function
          (lambda (_m _s cb)
            (setq called t)
            (funcall cb (list :text (json-serialize (list :items [])) :model "m") nil)))
         (source (generate-new-buffer "글-테스트.md"))
         (panel nil))
    (writing-tutor-core-clear-cache)
    (clrhash writing-tutor-core--inflight)
    (unwind-protect
        (with-current-buffer source
          (text-mode)
          (insert (make-string 150 ?가))
          (writing-tutor-buffer)
          (setq panel (get-buffer "*writing-tutor: 글-테스트.md*"))
          (should (buffer-live-p panel))
          (should-not called)
          (should writing-tutor-mode)
          (with-current-buffer panel
            (should writing-tutor-panel--target)
            (should (cl-every (lambda (c)
                                (eq (writing-tutor-section-status (cdr c)) 'idle))
                              writing-tutor-panel--sections))))
      (when (buffer-live-p panel) (kill-buffer panel))
      (when (buffer-live-p source) (kill-buffer source)))))

(ert-deftest writing-tutor-buffer/접두-인자를-주면-모드를-물어-바로-부른다 ()
  (let* ((asked nil)
         (writing-tutor-core-chat-function
          (lambda (_m _s cb)
            (funcall cb (list :text (json-serialize (list :items [])) :model "m") nil)))
         (source (generate-new-buffer "글-접두.md"))
         (panel nil))
    (writing-tutor-core-clear-cache)
    (clrhash writing-tutor-core--inflight)
    (unwind-protect
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (&rest _) (setq asked t) "질문 -- 답해 볼 것")))
          (with-current-buffer source
            (text-mode)
            (insert (make-string 150 ?나))
            (writing-tutor-buffer t)
            (setq panel (get-buffer "*writing-tutor: 글-접두.md*"))
            (should asked)
            (with-current-buffer panel
              (should (eq (writing-tutor-section-status
                           (alist-get 'ask writing-tutor-panel--sections))
                          'done))
              ;; 고르지 않은 모드는 그대로다.
              (should (eq (writing-tutor-section-status
                           (alist-get 'cut writing-tutor-panel--sections))
                          'idle)))))
      (when (buffer-live-p panel) (kill-buffer panel))
      (when (buffer-live-p source) (kill-buffer source)))))

(ert-deftest writing-tutor-clear-cache/문장을-돌려준다 ()
  (should (stringp (writing-tutor-clear-cache))))

(ert-deftest writing-tutor--maybe-enable/목록-밖-모드에서는-안-켠다 ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (writing-tutor--maybe-enable)
    (should-not (bound-and-true-p writing-tutor-mode)))
  (with-temp-buffer
    (text-mode)
    (writing-tutor--maybe-enable)
    (should (bound-and-true-p writing-tutor-mode))))

(provide 'writing-tutor-test)
;;; writing-tutor-test.el ends here
