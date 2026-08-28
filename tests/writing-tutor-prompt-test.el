;;; writing-tutor-prompt-test.el --- Tests for prompts  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'writing-tutor-prompt)

(ert-deftest writing-tutor-prompt-modes/버리기가-먼저다 ()
  (should (equal writing-tutor-prompt-modes '(cut point ask))))

(ert-deftest writing-tutor-prompt-system/하드룰을-담는다 ()
  (let ((s (writing-tutor-prompt-system 'cut)))
    (should (string-search "대안 문장을 절대 제시하지 않는다" s))
    (should (string-search "칭찬하지 않는다" s))
    (should (string-search (format "지적은 최대 %d개" writing-tutor-max-notes) s))))

(ert-deftest writing-tutor-prompt-system/최대-개수를-설정에서-읽는다 ()
  (let ((writing-tutor-max-notes 3))
    (should (string-search "지적은 최대 3개" (writing-tutor-prompt-system 'cut)))))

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
    (should (= (length (plist-get r :notes)) 1))
    (should (= (plist-get r :malformed) 3))))

(ert-deftest writing-tutor-prompt-shape-notes/how-는-지적-모드에서만-남는다 ()
  (let* ((raw (vector '((quote . "가") (why . "나") (how . "다"))))
         (point-r (plist-get (writing-tutor-prompt-shape-notes raw 'point) :notes))
         (cut-r (plist-get (writing-tutor-prompt-shape-notes raw 'cut) :notes)))
    (should (equal (writing-tutor-note-how (car point-r)) "다"))
    (should (null (writing-tutor-note-how (car cut-r))))))

(ert-deftest writing-tutor-prompt-shape-notes/how-가-없어도-항목을-버리지-않는다 ()
  ;; 방향 없는 지적도 지적이다.
  (let ((r (writing-tutor-prompt-shape-notes
            (vector '((quote . "가") (why . "나"))) 'point)))
    (should (= (length (plist-get r :notes)) 1))
    (should (= (plist-get r :malformed) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/여기서는-자르지-않는다 ()
  ;; 절단은 인용 검증 뒤에 온다.  먼저 자르면 환각이 진짜 지적을 밀어낸다.
  (let* ((writing-tutor-max-notes 2)
         (raw (vector '((quote . "1") (why . "a")) '((quote . "2") (why . "b"))
                      '((quote . "3") (why . "c"))))
         (r (writing-tutor-prompt-shape-notes raw 'cut)))
    (should (= (length (plist-get r :notes)) 3))
    (should (= (plist-get r :malformed) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/리스트도-받는다 ()
  (let ((r (writing-tutor-prompt-shape-notes
            (list '((quote . "가") (why . "나"))) 'cut)))
    (should (= (length (plist-get r :notes)) 1))))

(ert-deftest writing-tutor-prompt-label/한국어다 ()
  (should (equal (writing-tutor-prompt-label 'cut) "버리기"))
  (should (equal (writing-tutor-prompt-label 'point) "지적"))
  (should (equal (writing-tutor-prompt-label 'ask) "질문")))

;;;; 대안 (rewrite)

(ert-deftest writing-tutor-prompt-effective-suggest/지적-모드에만-붙는다 ()
  ;; 지우는 데 대안은 없고, 질문은 질문이다.
  (let ((writing-tutor-suggest t))
    (should (writing-tutor-prompt-effective-suggest 'point))
    (should-not (writing-tutor-prompt-effective-suggest 'cut))
    (should-not (writing-tutor-prompt-effective-suggest 'ask)))
  (let ((writing-tutor-suggest nil))
    (should-not (writing-tutor-prompt-effective-suggest 'point))))

(ert-deftest writing-tutor-prompt-system/끄면-대안을-금지한다 ()
  (let ((writing-tutor-suggest nil))
    (should (string-search "대안 문장을 절대 제시하지 않는다"
                           (writing-tutor-prompt-system 'point)))))

(ert-deftest writing-tutor-prompt-system/켜면-범위를-못박는다 ()
  ;; 첫 판에는 "최소한으로만 고친다" 한 줄뿐이었고, 모델은 rewrite 에 글 전체를
  ;; 다시 써서 넣었다 -- 무엇을 고쳐 쓰라는 것인지 범위를 말한 적이 없었다.
  (let* ((writing-tutor-suggest t)
         (sys (writing-tutor-prompt-system 'point)))
    (should-not (string-search "대안 문장을 절대 제시하지 않는다" sys))
    (should (string-search "그 부분만" sys))
    (should (string-search "앞뒤" sys))
    (should (string-search "길이가 비슷" sys))
    (should (string-search "목소리" sys))))

(ert-deftest writing-tutor-prompt-system/켜도-버리기에는-안-붙는다 ()
  (let ((writing-tutor-suggest t))
    (should (string-search "대안 문장을 절대 제시하지 않는다"
                           (writing-tutor-prompt-system 'cut)))))

(ert-deftest writing-tutor-prompt-schema/켜면-지적에-rewrite-가-붙는다 ()
  (let ((writing-tutor-suggest t))
    (should (string-search "\"rewrite\"" (json-serialize (writing-tutor-prompt-schema 'point))))
    (should-not (string-search "\"rewrite\"" (json-serialize (writing-tutor-prompt-schema 'cut))))))

(ert-deftest writing-tutor-prompt-schema/끄면-자리가-없다 ()
  (let ((writing-tutor-suggest nil))
    (should-not (string-search "\"rewrite\""
                               (json-serialize (writing-tutor-prompt-schema 'point))))))

(ert-deftest writing-tutor-prompt-hash/토글은-지적의-캐시만-버린다 ()
  ;; 세 모드가 전부 이 설정을 타면 토글 한 번이 대안이 나올 수도 없는 두 모드의
  ;; 캐시까지 버린다 -- 20초짜리 호출을 두 번 더 하게 된다.
  (let ((off (mapcar #'writing-tutor-prompt-hash writing-tutor-prompt-modes))
        (on (let ((writing-tutor-suggest t))
              (mapcar #'writing-tutor-prompt-hash writing-tutor-prompt-modes))))
    (should-not (equal (nth 1 off) (nth 1 on)))   ; point 는 갈린다
    (should (equal (nth 0 off) (nth 0 on)))       ; cut 는 그대로
    (should (equal (nth 2 off) (nth 2 on)))))     ; ask 도 그대로

(ert-deftest writing-tutor-prompt-usable-rewrite-p/빈-것과-같은-것을-거른다 ()
  (should-not (writing-tutor-prompt-usable-rewrite-p "봄이 왔다" ""))
  (should-not (writing-tutor-prompt-usable-rewrite-p "봄이 왔다" "   "))
  ;; 공백 차이는 같은 것으로 본다 -- "이렇게 고쳐라"가 원문 그대로면 조언이 아니다.
  (should-not (writing-tutor-prompt-usable-rewrite-p "봄이 왔다" "봄이  왔다")))

(ert-deftest writing-tutor-prompt-usable-rewrite-p/너무-긴-것을-거른다 ()
  ;; 모델이 rewrite 에 글 전체를 다시 써서 넣은 적이 있다.
  (let ((q "봄이 왔다"))                  ; 정규화 길이 5, 한계 2*5+20 = 30
    (should (writing-tutor-prompt-usable-rewrite-p q "봄이 왔습니다"))
    ;; 2배 + 20자 는 "주어를 넣어라" 같은 정당한 늘어남은 통과시킨다.
    (should (writing-tutor-prompt-usable-rewrite-p q (make-string 30 ?가)))
    (should-not (writing-tutor-prompt-usable-rewrite-p q (make-string 31 ?가)))
    ;; 문단·글 전체 복사는 확실히 막는다.
    (should-not (writing-tutor-prompt-usable-rewrite-p q (make-string 580 ?가)))))

(ert-deftest writing-tutor-prompt-shape-notes/쓸-수-없는-대안은-필드만-뗀다 ()
  ;; 지적과 방향이 이미 쓸모 있는데 덤이 이상하다고 본체를 버릴 이유가 없다.
  (let* ((writing-tutor-suggest t)
         (r (writing-tutor-prompt-shape-notes
             (vector `((quote . "봄이 왔다") (why . "가") (how . "나")
                       (rewrite . ,(make-string 200 ?다))))
             'point))
         (notes (plist-get r :notes)))
    (should (= (length notes) 1))
    (should (equal (writing-tutor-note-why (car notes)) "가"))
    (should (null (writing-tutor-note-rewrite (car notes))))
    (should (= (plist-get r :oversized) 1))
    (should (= (plist-get r :malformed) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/쓸-만한-대안은-남긴다 ()
  (let* ((writing-tutor-suggest t)
         (r (writing-tutor-prompt-shape-notes
             (vector '((quote . "봄이 왔다") (why . "가") (how . "나")
                       (rewrite . "봄이 왔습니다")))
             'point)))
    (should (equal (writing-tutor-note-rewrite (car (plist-get r :notes)))
                   "봄이 왔습니다"))
    (should (= (plist-get r :oversized) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/끈-사람에게는-새어-나가지-않는다 ()
  ;; 모델의 변덕 한 번으로, 명시적으로 끈 바로 그것을 보게 되면 안 된다.
  (let* ((writing-tutor-suggest nil)
         (r (writing-tutor-prompt-shape-notes
             (vector '((quote . "봄이 왔다") (why . "가") (how . "나")
                       (rewrite . "봄이 왔습니다")))
             'point)))
    (should (null (writing-tutor-note-rewrite (car (plist-get r :notes)))))
    (should (= (plist-get r :oversized) 0))))

(ert-deftest writing-tutor-prompt-shape-notes/버리기에는-켜도-안-붙는다 ()
  (let* ((writing-tutor-suggest t)
         (r (writing-tutor-prompt-shape-notes
             (vector '((quote . "봄이 왔다") (why . "가") (rewrite . "봄이 왔습니다")))
             'cut)))
    (should (null (writing-tutor-note-rewrite (car (plist-get r :notes)))))))

(provide 'writing-tutor-prompt-test)
;;; writing-tutor-prompt-test.el ends here
