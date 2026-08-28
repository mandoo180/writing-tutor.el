;;; writing-tutor-quote-test.el --- Tests for quote handling  -*- lexical-binding: t; -*-

;;; Commentary:
;; 이 패키지의 신뢰가 전부 여기 걸려 있다.  다섯 개 중 하나만 환각이어도
;; 나머지 넷의 신뢰가 같이 죽는다.

;;; Code:

(require 'ert)
(require 'writing-tutor-quote)

(defun wt-test--note (quote &optional why)
  "QUOTE 와 WHY 로 노트 하나."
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
