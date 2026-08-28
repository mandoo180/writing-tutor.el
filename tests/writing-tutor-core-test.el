;;; writing-tutor-core-test.el --- Tests for orchestration  -*- lexical-binding: t; -*-

;;; Commentary:
;; 가짜 호출 함수를 주입한다.  CI 는 API 를 때리지 않는다.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'writing-tutor-core)

(defvar wt-test--calls 0
  "가짜 호출이 몇 번 불렸는지.")

(defun wt-test--target (&optional text)
  "TEXT 를 담은 대상 하나."
  (let ((s (or text "긴 겨울 끝에 봄이 왔다. 나는 그것을 오래 기다렸다.")))
    (make-writing-tutor-target
     :kind 'buffer :text s :buffer (current-buffer)
     :beg 1 :end (1+ (length s)) :id "t:buffer:1-9")))

(defun wt-test--reply (items)
  "ITEMS(리스트 of alist) 를 담은 모델 응답 본문."
  (json-serialize (list :items (vconcat items))))

(defmacro wt-test--with-chat (fn &rest body)
  "가짜 호출 FN 을 끼우고 캐시와 진행 중 표시를 비운 채 BODY 를 돈다.

`--inflight' 도 비워야 한다: 콜백을 안 부르는 가짜를 쓴 테스트가 항목을 남기면,
모든 테스트가 같은 대상 ID 를 쓰므로 그 뒤 테스트는 전부 \"이미 요청이 진행
중입니다\" 를 받는다."
  (declare (indent 1))
  `(let ((writing-tutor-core-chat-function ,fn))
     (setq wt-test--calls 0)
     (writing-tutor-core-clear-cache)
     (clrhash writing-tutor-core--inflight)
     ,@body))

(defun wt-test--ok (text)
  "항상 TEXT 를 돌려주는 가짜 호출."
  (lambda (_m _s cb)
    (setq wt-test--calls (1+ wt-test--calls))
    (funcall cb (list :text text :model "m") nil)))

(ert-deftest writing-tutor-core-items-from-text/JSON-이-아니면-형식-오류 ()
  (should-error (writing-tutor-core-items-from-text "not json")
                :type 'writing-tutor-malformed))

(ert-deftest writing-tutor-core-items-from-text/items-가-없으면-형식-오류 ()
  (should-error (writing-tutor-core-items-from-text "{\"x\":1}")
                :type 'writing-tutor-malformed))

(ert-deftest writing-tutor-core-request/성공하면-done-구획을-준다 ()
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "군말")))))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (eq (writing-tutor-section-status got) 'done))
      (should (= (length (writing-tutor-section-notes got)) 1))
      (should (= (writing-tutor-section-dropped got) 0)))))

(ert-deftest writing-tutor-core-request/환각-인용을-버리고-센다 ()
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가"))
                                     ((quote . "지어낸 문장") (why . "나")))))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= (length (writing-tutor-section-notes got)) 1))
      (should (= (writing-tutor-section-dropped got) 1)))))

(ert-deftest writing-tutor-core-request/두-번째는-캐시에서-온다 ()
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'cut #'ignore)
      (should (= wt-test--calls 1))
      (should (writing-tutor-core-cached-p tg 'cut)))))

(ert-deftest writing-tutor-core-request/force-는-캐시를-건너뛴다 ()
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'cut #'ignore t)
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/모델이-바뀌면-캐시-미스다 ()
  ;; 모델이 키에서 빠지면 갈아 끼운 사람이 옛 모델의 지적을 보면서
  ;; 새 모델을 보고 있다고 믿는다.
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (let ((writing-tutor-model "다른-모델"))
        (writing-tutor-core-request tg 'cut #'ignore))
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/본문이-바뀌면-캐시-미스다 ()
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (writing-tutor-core-request (wt-test--target) 'cut #'ignore)
    (writing-tutor-core-request
     (wt-test--target "긴 겨울 끝에 봄이 왔다. 나는 오래 기다렸다. 정말로.")
     'cut #'ignore)
    (should (= wt-test--calls 2))))

(ert-deftest writing-tutor-core-request/모드가-다르면-캐시-미스다 ()
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'ask #'ignore)
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/형식-오류는-한-번만-다시-부른다 ()
  (wt-test--with-chat
      (lambda (_m _s cb)
        (setq wt-test--calls (1+ wt-test--calls))
        (funcall cb (list :text (if (= wt-test--calls 1)
                                    "깨진 응답"
                                  (wt-test--reply
                                   '(((quote . "봄이 왔다") (why . "가")))))
                          :model "m")
                 nil))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= wt-test--calls 2))
      (should (eq (writing-tutor-section-status got) 'done)))))

(ert-deftest writing-tutor-core-request/두-번째도-실패하면-오류-구획이다 ()
  ;; 세 번은 부르지 않는다 -- 그쯤이면 간헐적 문제가 아니라 프롬프트나 스키마가
  ;; 이 모델에 안 맞는 것이다.
  (wt-test--with-chat (wt-test--ok "계속 깨진 응답")
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= wt-test--calls 2))
      (should (eq (writing-tutor-section-status got) 'error))
      (should (stringp (writing-tutor-section-message got))))))

(ert-deftest writing-tutor-core-request/실패는-캐시에-남지-않는다 ()
  (wt-test--with-chat (wt-test--ok "계속 깨진 응답")
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (should-not (writing-tutor-core-cached-p tg 'cut)))))

(ert-deftest writing-tutor-core-request/재시도-불가-오류는-한-번만-부른다 ()
  (wt-test--with-chat
      (lambda (_m _s cb)
        (setq wt-test--calls (1+ wt-test--calls))
        (funcall cb nil (list 'writing-tutor-call-failed "429 쿼터")))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (= wt-test--calls 1))
      (should (eq (writing-tutor-section-status got) 'error))
      (should (string-search "429" (writing-tutor-section-message got))))))

(ert-deftest writing-tutor-core-request/지적이-0개면-오류가-아니다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '()))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (eq (writing-tutor-section-status got) 'done))
      (should (null (writing-tutor-section-notes got))))))

(ert-deftest writing-tutor-core-request/같은-모드가-날아가는-중이면-막는다 ()
  (let ((pending nil))
    (wt-test--with-chat
        (lambda (_m _s cb)
          (setq wt-test--calls (1+ wt-test--calls))
          (setq pending cb))
      (let ((tg (wt-test--target)) (second nil))
        (writing-tutor-core-request tg 'cut #'ignore)
        (writing-tutor-core-request tg 'cut (lambda (s) (setq second s)))
        (should (= wt-test--calls 1))
        (should (eq (writing-tutor-section-status second) 'error))
        (should (string-search "진행 중" (writing-tutor-section-message second)))
        ;; 끝나면 다시 걸 수 있어야 한다.
        (funcall pending (list :text (wt-test--reply '()) :model "m") nil)
        (writing-tutor-core-request tg 'cut #'ignore t)
        (should (= wt-test--calls 2))))))

(ert-deftest writing-tutor-core-request/다른-모드는-막지-않는다 ()
  ;; 버리기를 기다리는 동안 질문을 눌러도 되어야 한다.
  (wt-test--with-chat
      (lambda (_m _s cb) (setq wt-test--calls (1+ wt-test--calls)) (ignore cb))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'ask #'ignore)
      (should (= wt-test--calls 2)))))

(ert-deftest writing-tutor-core-request/구획은-자기가-읽은-본문을-든다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '()))
    (let* ((tg (wt-test--target)) got)
      (writing-tutor-core-request tg 'cut (lambda (s) (setq got s)))
      (should (equal (writing-tutor-section-text got)
                     (writing-tutor-target-text tg))))))

(ert-deftest writing-tutor-core-request/검증이-절단보다-먼저다 ()
  ;; 절단이 먼저면 환각 다섯 개가 진짜 지적을 밀어낸 목록을 그대로 보게 된다.
  (let ((writing-tutor-max-notes 2))
    (wt-test--with-chat
        (wt-test--ok (wt-test--reply
                      '(((quote . "없는 인용 하나") (why . "가"))
                        ((quote . "없는 인용 둘") (why . "나"))
                        ((quote . "봄이 왔다") (why . "다")))))
      (let (got)
        (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
        ;; 검증이 먼저이므로 환각 둘이 빠지고 진짜 지적 하나가 살아남는다.
        ;; 절단이 먼저였다면 앞의 둘만 남아 검증이 그 둘을 버리고 빈 목록이 됐다.
        (should (= (length (writing-tutor-section-notes got)) 1))
        (should (equal (writing-tutor-note-excerpt
                        (car (writing-tutor-section-notes got)))
                       "봄이 왔다"))
        (should (= (writing-tutor-section-dropped got) 2))))))

(ert-deftest writing-tutor-core-request/검증-뒤에-최대-개수로-자른다 ()
  (let ((writing-tutor-max-notes 2))
    (wt-test--with-chat
        (wt-test--ok (wt-test--reply
                      '(((quote . "긴 겨울") (why . "가"))
                        ((quote . "봄이 왔다") (why . "나"))
                        ((quote . "오래 기다렸다") (why . "다")))))
      (let (got)
        (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
        (should (= (length (writing-tutor-section-notes got)) 2))
        ;; 자른 것은 환각이 아니므로 "확인되지 않아 버렸다"에 세지 않는다.
        (should (= (writing-tutor-section-dropped got) 0))))))

(ert-deftest writing-tutor-core-clear-cache/비운다 ()
  (wt-test--with-chat (wt-test--ok (wt-test--reply '()))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'cut #'ignore)
      (should (writing-tutor-core-cached-p tg 'cut))
      (writing-tutor-core-clear-cache)
      (should-not (writing-tutor-core-cached-p tg 'cut)))))

(ert-deftest writing-tutor-core-request/호출-함수가-동기로-던져도-구획이-된다 ()
  ;; 키가 없으면 `writing-tutor-api-chat' 은 url-retrieve 에 닿기도 전에
  ;; signal 한다.  신규 사용자가 가장 먼저 만나는 실패인데, 콜백 안쪽만
  ;; 감싸면 날 것의 Lisp 오류가 그대로 튄다.
  (wt-test--with-chat
      (lambda (_m _s _cb)
        (setq wt-test--calls (1+ wt-test--calls))
        (signal 'writing-tutor-not-configured (list "키를 찾지 못했습니다")))
    (let (got)
      (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
      (should (eq (writing-tutor-section-status got) 'error))
      (should (equal (writing-tutor-section-message got) "키를 찾지 못했습니다"))
      ;; 설정 오류는 다시 불러도 소용없다.
      (should (= wt-test--calls 1)))))

(ert-deftest writing-tutor-core-request/콜백은-한-번만-온다 ()
  ;; 동기 signal 과 콜백이 겹치면 구획이 두 번 갈아끼워질 수 있다.
  (wt-test--with-chat
      (lambda (_m _s cb)
        (setq wt-test--calls (1+ wt-test--calls))
        (funcall cb (list :text (wt-test--reply '()) :model "m") nil)
        (signal 'writing-tutor-call-failed (list "그 뒤에 터진 것")))
    (let ((n 0) (last nil))
      (writing-tutor-core-request (wt-test--target) 'cut
                                  (lambda (s) (setq n (1+ n)) (setq last s)))
      (should (= n 1))
      (should (eq (writing-tutor-section-status last) 'done)))))

(ert-deftest writing-tutor-core-request/동기로-던져도-진행중-표시가-풀린다 ()
  ;; 안 풀리면 그 모드는 세션이 끝날 때까지 영영 막힌다.
  (wt-test--with-chat
      (lambda (_m _s _cb) (signal 'writing-tutor-not-configured (list "키 없음")))
    (let ((tg (wt-test--target)) (second nil))
      (writing-tutor-core-request tg 'cut #'ignore)
      (writing-tutor-core-request tg 'cut (lambda (s) (setq second s)))
      (should-not (string-search "진행 중"
                                 (or (writing-tutor-section-message second) ""))))))

;;;; 대안 (rewrite)

(ert-deftest writing-tutor-core-request/대안이-노트까지-흐른다 ()
  (let ((writing-tutor-suggest t))
    (wt-test--with-chat
        (wt-test--ok (wt-test--reply
                      '(((quote . "봄이 왔다") (why . "가") (how . "나")
                         (rewrite . "봄이 왔습니다")))))
      (let (got)
        (writing-tutor-core-request (wt-test--target) 'point (lambda (s) (setq got s)))
        (should (equal (writing-tutor-note-rewrite (car (writing-tutor-section-notes got)))
                       "봄이 왔습니다"))
        (should (eq (writing-tutor-section-suggest got) t))))))

(ert-deftest writing-tutor-core-request/끄면-구획도-끔으로-기록된다 ()
  (let ((writing-tutor-suggest nil))
    (wt-test--with-chat
        (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가") (how . "나")))))
      (let (got)
        (writing-tutor-core-request (wt-test--target) 'point (lambda (s) (setq got s)))
        (should (null (writing-tutor-section-suggest got)))))))

(ert-deftest writing-tutor-core-request/버리기는-켜도-끔으로-기록된다 ()
  ;; 버리기에는 대안이 나올 수도 없다 -- 화면이 "설정이 다르다"고 말하면 안 된다.
  (let ((writing-tutor-suggest t))
    (wt-test--with-chat
        (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가")))))
      (let (got)
        (writing-tutor-core-request (wt-test--target) 'cut (lambda (s) (setq got s)))
        (should (null (writing-tutor-section-suggest got)))))))

(ert-deftest writing-tutor-core-request/토글은-지적의-캐시만-버린다 ()
  ;; 대안이 나올 수도 없는 두 모드에서 20초짜리 호출을 두 번 더 하게 두지 않는다.
  (wt-test--with-chat
      (wt-test--ok (wt-test--reply '(((quote . "봄이 왔다") (why . "가") (how . "나")))))
    (let ((tg (wt-test--target)))
      (writing-tutor-core-request tg 'point #'ignore)
      (writing-tutor-core-request tg 'cut #'ignore)
      (should (= wt-test--calls 2))
      (let ((writing-tutor-suggest t))
        (writing-tutor-core-request tg 'point #'ignore)   ; 캐시 미스
        (writing-tutor-core-request tg 'cut #'ignore))    ; 캐시 적중
      (should (= wt-test--calls 3)))))

(ert-deftest writing-tutor-core-request/쓸-수-없는-대안은-항목을-살리고-필드만-뗀다 ()
  (let ((writing-tutor-suggest t))
    (wt-test--with-chat
        (wt-test--ok (wt-test--reply
                      `(((quote . "봄이 왔다") (why . "가") (how . "나")
                         (rewrite . ,(make-string 300 ?다))))))
      (let (got)
        (writing-tutor-core-request (wt-test--target) 'point (lambda (s) (setq got s)))
        (should (= (length (writing-tutor-section-notes got)) 1))
        (should (null (writing-tutor-note-rewrite (car (writing-tutor-section-notes got)))))
        ;; 덤 하나를 뗀 것이지 항목을 버린 게 아니다.
        (should (= (writing-tutor-section-dropped got) 0))))))

(provide 'writing-tutor-core-test)
;;; writing-tutor-core-test.el ends here
