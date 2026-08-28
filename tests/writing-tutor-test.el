;;; writing-tutor-test.el --- Tests for the entry point  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'writing-tutor)

(ert-deftest writing-tutor/명령이-전부-interactive-다 ()
  (dolist (cmd '(writing-tutor-region writing-tutor-paragraph writing-tutor-buffer
                 writing-tutor-file writing-tutor-panel writing-tutor-clear-cache
                 writing-tutor-mode))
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
          (should called)
          (should writing-tutor-mode)
          (with-current-buffer panel
            (should (eq (writing-tutor-section-status
                         (alist-get 'cut writing-tutor-panel--sections))
                        'done))
            ;; 나머지 두 모드는 부르지 않는다 -- 하나만 보고 싶은 사람이
            ;; 세 번 값을 치를 이유가 없다.
            (should (eq (writing-tutor-section-status
                         (alist-get 'ask writing-tutor-panel--sections))
                        'idle))))
      (when (buffer-live-p panel) (kill-buffer panel))
      (when (buffer-live-p source) (kill-buffer source)))))

(ert-deftest writing-tutor-buffer/접두-인자를-주면-모드를-묻는다 ()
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
                   (lambda (&rest _) (setq asked t) "ask")))
          (with-current-buffer source
            (text-mode)
            (insert (make-string 150 ?나))
            (writing-tutor-buffer t)
            (setq panel (get-buffer "*writing-tutor: 글-접두.md*"))
            (should asked)
            (with-current-buffer panel
              (should (eq (writing-tutor-section-status
                           (alist-get 'ask writing-tutor-panel--sections))
                          'done)))))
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
