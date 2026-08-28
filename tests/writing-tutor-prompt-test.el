;;; writing-tutor-prompt-test.el --- Tests for prompts  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'writing-tutor-prompt)

(ert-deftest writing-tutor-prompt-modes/버리기가-먼저다 ()
  (should (equal writing-tutor-prompt-modes '(cut point ask))))

(ert-deftest writing-tutor-prompt-system/하드룰을-담는다 ()
  (let ((s (writing-tutor-prompt-system)))
    (should (string-search "대안 문장을 절대 제시하지 않는다" s))
    (should (string-search "칭찬하지 않는다" s))
    (should (string-search (format "지적은 최대 %d개" writing-tutor-max-notes) s))))

(ert-deftest writing-tutor-prompt-system/최대-개수를-설정에서-읽는다 ()
  (let ((writing-tutor-max-notes 3))
    (should (string-search "지적은 최대 3개" (writing-tutor-prompt-system)))))

(ert-deftest writing-tutor-prompt-user/지시와-본문을-구분자로-감싼다 ()
  (let ((u (writing-tutor-prompt-user 'cut "본문이다")))
    (should (string-search "모드 C(버리기)" u))
    (should (string-search "\n---\n본문이다\n---" u))))

(ert-deftest writing-tutor-prompt-has-direction-p/지적만-방향을-낸다 ()
  (should (writing-tutor-prompt-has-direction-p 'point))
  (should-not (writing-tutor-prompt-has-direction-p 'cut))
  (should-not (writing-tutor-prompt-has-direction-p 'ask)))

(ert-deftest writing-tutor-prompt-schema/버리기에는-how-자리가-없다 ()
  (let* ((json (json-serialize (writing-tutor-prompt-schema 'cut))))
    (should (string-search "\"quote\"" json))
    (should-not (string-search "\"how\"" json))
    (should (string-search "\"additionalProperties\":false" json))))

(ert-deftest writing-tutor-prompt-schema/지적에는-how-가-필수다 ()
  (let ((json (json-serialize (writing-tutor-prompt-schema 'point))))
    (should (string-search "\"how\"" json))))

(ert-deftest writing-tutor-prompt-schema/최대-개수를-담는다 ()
  (let* ((writing-tutor-max-notes 4)
         (json (json-serialize (writing-tutor-prompt-schema 'ask))))
    (should (string-search "\"maxItems\":4" json))))

(ert-deftest writing-tutor-prompt-hash/16자다 ()
  (should (= (length (writing-tutor-prompt-hash 'cut)) 16)))

(ert-deftest writing-tutor-prompt-hash/모드마다-다르다 ()
  (should-not (equal (writing-tutor-prompt-hash 'cut)
                     (writing-tutor-prompt-hash 'point))))

(ert-deftest writing-tutor-prompt-hash/최대-개수가-바뀌면-바뀐다 ()
  ;; 프롬프트와 스키마가 함께 바뀌므로 옛 캐시가 자동 무효가 되어야 한다.
  (let ((a (writing-tutor-prompt-hash 'cut))
        (b (let ((writing-tutor-max-notes 3)) (writing-tutor-prompt-hash 'cut))))
    (should-not (equal a b))))

(ert-deftest writing-tutor-prompt-shape-notes/quote-나-why-가-없으면-버린다 ()
  (let ((r (writing-tutor-prompt-shape-notes
            (vector '((quote . "가") (why . "나"))
                    '((why . "이유만"))
                    '((quote . "인용만"))
                    "문자열")
            'cut)))
    (should (= (length (car r)) 1))
    (should (= (cdr r) 3))))

(ert-deftest writing-tutor-prompt-shape-notes/how-는-지적-모드에서만-남는다 ()
  (let* ((raw (vector '((quote . "가") (why . "나") (how . "다"))))
         (point-r (car (writing-tutor-prompt-shape-notes raw 'point)))
         (cut-r (car (writing-tutor-prompt-shape-notes raw 'cut))))
    (should (equal (writing-tutor-note-how (car point-r)) "다"))
    (should (null (writing-tutor-note-how (car cut-r))))))

(ert-deftest writing-tutor-prompt-shape-notes/how-가-없어도-항목을-버리지-않는다 ()
  ;; 방향 없는 지적도 지적이다.
  (let ((r (writing-tutor-prompt-shape-notes
            (vector '((quote . "가") (why . "나"))) 'point)))
    (should (= (length (car r)) 1))
    (should (= (cdr r) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/여기서는-자르지-않는다 ()
  ;; 절단은 인용 검증 뒤에 온다.  먼저 자르면 환각이 진짜 지적을 밀어낸다.
  (let* ((writing-tutor-max-notes 2)
         (raw (vector '((quote . "1") (why . "a")) '((quote . "2") (why . "b"))
                      '((quote . "3") (why . "c"))))
         (r (writing-tutor-prompt-shape-notes raw 'cut)))
    (should (= (length (car r)) 3))
    (should (= (cdr r) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/리스트도-받는다 ()
  (let ((r (writing-tutor-prompt-shape-notes
            (list '((quote . "가") (why . "나"))) 'cut)))
    (should (= (length (car r)) 1))))

(ert-deftest writing-tutor-prompt-label/한국어다 ()
  (should (equal (writing-tutor-prompt-label 'cut) "버리기"))
  (should (equal (writing-tutor-prompt-label 'point) "지적"))
  (should (equal (writing-tutor-prompt-label 'ask) "질문")))

(provide 'writing-tutor-prompt-test)
;;; writing-tutor-prompt-test.el ends here
