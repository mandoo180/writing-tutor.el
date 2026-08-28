;;; writing-tutor-target-test.el --- Tests for targets  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'writing-tutor-target)

(defun wt-test--long (&optional prefix)
  "PREFIX 뒤에 최소 글자 수를 넘기는 본문을 붙인다."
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
          (b (progn (set-mark (+ (point-min) 2)) (goto-char (point-max))
                    (activate-mark) (writing-tutor-target-for 'region))))
      (should (string-search "글.md" (writing-tutor-target-id a)))
      (should-not (equal (writing-tutor-target-id a) (writing-tutor-target-id b))))))

(ert-deftest writing-tutor-target-for/파일에-안-붙은-버퍼는-파일-단위를-막는다 ()
  (with-temp-buffer
    (insert (wt-test--long))
    (should-error (writing-tutor-target-for 'file) :type 'user-error)))

(ert-deftest writing-tutor-target-kind-label/한국어다 ()
  (should (equal (writing-tutor-target-kind-label 'paragraph) "문단"))
  (should (equal (writing-tutor-target-kind-label 'file) "파일")))

(provide 'writing-tutor-target-test)
;;; writing-tutor-target-test.el ends here
