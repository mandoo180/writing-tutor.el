;;; writing-tutor-api-test.el --- Tests for the API layer  -*- lexical-binding: t; -*-

;;; Commentary:
;; 네트워크를 때리지 않는다.  순수한 부분(키 해석 · 요청 조립 · 응답 해석)만
;; 검사하고, 그 안에 규칙이 전부 들어 있다.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'writing-tutor-api)

(defun wt-test--body (content &optional finish)
  "CONTENT 와 FINISH 로 모델 응답 본문 JSON."
  (json-serialize
   (list :choices (vector (list :message (list :content content)
                                :finish_reason (or finish "stop")))
         :model "gemini-3.7-flash")))

(ert-deftest writing-tutor-api-key/문자열-설정을-그대로-쓴다 ()
  (let ((writing-tutor-api-key "sk-직접"))
    (should (equal (writing-tutor-api-key) "sk-직접"))))

(ert-deftest writing-tutor-api-key/함수-설정을-부른다 ()
  (let ((writing-tutor-api-key (lambda () "sk-함수")))
    (should (equal (writing-tutor-api-key) "sk-함수"))))

(ert-deftest writing-tutor-api-key/환경변수로-내려간다 ()
  (let ((writing-tutor-api-key nil)
        (process-environment (cons "GEMINI_API_KEY=sk-환경" process-environment)))
    (cl-letf (((symbol-function 'auth-source-search) (lambda (&rest _) nil)))
      (should (equal (writing-tutor-api-key) "sk-환경")))))

(ert-deftest writing-tutor-api-key/auth-source-가-환경변수보다-먼저다 ()
  (let ((writing-tutor-api-key nil)
        (process-environment (cons "GEMINI_API_KEY=sk-환경" process-environment)))
    (cl-letf (((symbol-function 'auth-source-search)
               (lambda (&rest _) (list (list :secret "sk-auth")))))
      (should (equal (writing-tutor-api-key) "sk-auth")))))

(ert-deftest writing-tutor-api-key/auth-source-의-함수-비밀도-푼다 ()
  (let ((writing-tutor-api-key nil))
    (cl-letf (((symbol-function 'auth-source-search)
               (lambda (&rest _) (list (list :secret (lambda () "sk-lazy"))))))
      (should (equal (writing-tutor-api-key) "sk-lazy")))))

(ert-deftest writing-tutor-api-key/없으면-설정-오류를-던진다 ()
  (let ((writing-tutor-api-key nil)
        (process-environment '()))
    (cl-letf (((symbol-function 'auth-source-search) (lambda (&rest _) nil)))
      (should-error (writing-tutor-api-key) :type 'writing-tutor-not-configured))))

(ert-deftest writing-tutor-api-payload/모델과-상한과-스키마를-담는다 ()
  (let* ((writing-tutor-model "m1") (writing-tutor-max-tokens 123)
         (json (writing-tutor-api-payload
                '(((role . "user") (content . "안녕"))) '(:type "object"))))
    (should (string-search "\"model\":\"m1\"" json))
    (should (string-search "\"max_tokens\":123" json))
    (should (string-search "\"json_schema\"" json))
    (should (string-search "\"strict\":true" json))))

(ert-deftest writing-tutor-api-interpret/정상-응답에서-본문을-꺼낸다 ()
  (let ((r (writing-tutor-api-interpret 200 (wt-test--body "{\"items\":[]}"))))
    (should (equal (plist-get r :text) "{\"items\":[]}"))
    (should (equal (plist-get r :finish-reason) "stop"))))

(ert-deftest writing-tutor-api-interpret/잘림을-여기서-끝낸다 ()
  ;; 아래로 흘려보내면 JSON 파싱이 던지고 "형식 오류"로 잘못 분류돼
  ;; 같은 길이 제한에 다시 걸린다.
  (should-error (writing-tutor-api-interpret 200 (wt-test--body "{\"item" "length"))
                :type 'writing-tutor-truncated))

(ert-deftest writing-tutor-api-interpret/비-2xx-는-본문을-메시지에-싣는다 ()
  (let ((err (should-error (writing-tutor-api-interpret 429 "쿼터를 넘었습니다")
                           :type 'writing-tutor-call-failed)))
    (should (string-search "429" (format "%s" err)))
    (should (string-search "쿼터를 넘었습니다" (format "%s" err)))))

(ert-deftest writing-tutor-api-interpret/본문이-없으면-호출-실패다 ()
  (should-error (writing-tutor-api-interpret 200 (json-serialize '(:choices [])))
                :type 'writing-tutor-call-failed))

(ert-deftest writing-tutor-api-interpret/JSON-이-아니면-호출-실패다 ()
  (should-error (writing-tutor-api-interpret 200 "<html>502</html>")
                :type 'writing-tutor-call-failed))

(ert-deftest writing-tutor-api-error/재시도-가능한-둘은-부모를-공유한다 ()
  (should (memq 'writing-tutor-retryable (get 'writing-tutor-truncated 'error-conditions)))
  (should (memq 'writing-tutor-retryable (get 'writing-tutor-malformed 'error-conditions)))
  (should-not (memq 'writing-tutor-retryable
                    (get 'writing-tutor-call-failed 'error-conditions))))

(ert-deftest writing-tutor-api-log/원문을-남긴다 ()
  (let ((buf (get-buffer "*writing-tutor-log*")))
    (when buf (kill-buffer buf)))
  (writing-tutor-api-log "깨진 응답 %d자\n%s" 5 "{\"ite")
  (with-current-buffer (get-buffer "*writing-tutor-log*")
    (should (string-search "{\"ite" (buffer-string)))
    (kill-buffer)))

(ert-deftest writing-tutor-api-headers/키가-multibyte-여도-헤더는-unibyte-다 ()
  ;; auth-source 는 ~/.authinfo 를 버퍼로 읽어 돌려주므로 순수 ASCII 키도
  ;; multibyte 플래그를 달고 온다.  그대로 헤더에 넣으면 url.el 이
  ;; "Multibyte text in HTTP request" 로 죽는다 (Bug#23750).
  (let* ((key (string-to-multibyte "sk-ascii-key"))
         (headers (writing-tutor-api-headers key)))
    (should (multibyte-string-p key))
    (dolist (h headers)
      (should-not (multibyte-string-p (cdr h))))
    (should (equal (cdr (assoc "Authorization" headers)) "Bearer sk-ascii-key"))))

(ert-deftest writing-tutor-api-payload/한글-본문은-unibyte-UTF-8-이다 ()
  ;; 바이트 길이와 문자 길이가 같아야 url.el 의 검사를 통과한다.
  (let ((json (writing-tutor-api-payload
               '(((role . "user") (content . "긴 겨울 끝에 봄이 왔다")))
               '(:type "object"))))
    (should-not (multibyte-string-p json))
    (should (= (length json) (string-bytes json)))))

(ert-deftest writing-tutor-api-on-timeout/치우기-전에-먼저-알린다 ()
  ;; `delete-process' 는 센티널을 동기로 부르고, url.el 은 그것을 "deleted"
  ;; 연결 오류로 콜백에 흘린다.  먼저 치우면 그 오류가 타임아웃 문장을 밀어내고
  ;; 사람은 peculiar error 만 보게 된다.
  (let* ((buf (generate-new-buffer " *wt-test*"))
         (alive-when-told nil)
         (told nil)
         (finish (lambda (_result err)
                   (setq alive-when-told (buffer-live-p buf))
                   (setq told err))))
    (unwind-protect
        (progn
          (writing-tutor-api-on-timeout finish buf 90)
          (should alive-when-told)
          (should-not (buffer-live-p buf))
          (should (eq (car told) 'writing-tutor-call-failed))
          (should (string-search "90초 안에" (cadr told))))
      (when (buffer-live-p buf) (kill-buffer buf)))))

(ert-deftest writing-tutor-api-on-timeout/이미-죽은-버퍼여도-알린다 ()
  (let ((buf (generate-new-buffer " *wt-test2*")) (told nil))
    (kill-buffer buf)
    (writing-tutor-api-on-timeout (lambda (_r e) (setq told e)) buf 5)
    (should (string-search "5초 안에" (cadr told)))))

(ert-deftest writing-tutor-api-error-message/완성된-문장은-그대로-보여준다 ()
  ;; 앞에 오류 심볼의 설명을 또 붙이면 같은 말을 두 번 하고 따옴표가 남는다.
  (should (equal (writing-tutor-api-error-message
                  '(writing-tutor-call-failed "90초 안에 응답이 오지 않았습니다"))
                 "90초 안에 응답이 오지 않았습니다"))
  (should (equal (writing-tutor-api-error-message
                  '(writing-tutor-malformed "AI가 JSON이 아닌 응답을 보냈습니다"))
                 "AI가 JSON이 아닌 응답을 보냈습니다")))

(ert-deftest writing-tutor-api-error-message/모양이-다르면-기본-표현으로 ()
  ;; 데이터가 문장 하나가 아니면 Emacs 의 기본 표현에 맡긴다.
  (should (equal (writing-tutor-api-error-message '(wrong-type-argument stringp 5))
                 "Wrong type argument: stringp, 5"))
  (should (string-search "429"
                         (writing-tutor-api-error-message
                          '(writing-tutor-call-failed "429" "쿼터")))))

(ert-deftest writing-tutor-api-chat/연결을-재사용하지-않는다 ()
  ;; 풀에 남은 연결을 서버가 이미 닫았으면 요청이 죽은 소켓으로 들어가고
  ;; 응답이 영영 오지 않는다.  오래 떠 있는 데몬에서만 생기는 실패다.
  (let ((seen 'unset)
        (writing-tutor-api-key "sk-x"))
    (cl-letf (((symbol-function 'url-retrieve)
               (lambda (&rest _) (setq seen url-http-attempt-keepalives) nil))
              ;; 타이머를 실제로 걸지 않는다 -- 테스트가 끝난 뒤에 남는다.
              ((symbol-function 'run-at-time) (lambda (&rest _) nil)))
      (writing-tutor-api-chat '() '(:type "object") #'ignore))
    (should (null seen))))

(ert-deftest writing-tutor-api-on-timeout/로그를-남긴다 ()
  ;; 남겨 두지 않으면 다음에 또 멈췄을 때 진단할 것이 아무것도 없다.
  (when (get-buffer "*writing-tutor-log*") (kill-buffer "*writing-tutor-log*"))
  (let ((buf (generate-new-buffer " *wt-test3*")))
    (writing-tutor-api-on-timeout #'ignore buf 90)
    (with-current-buffer "*writing-tutor-log*"
      (should (string-search "타임아웃 90초" (buffer-string)))
      (kill-buffer))))

(provide 'writing-tutor-api-test)
;;; writing-tutor-api-test.el ends here
