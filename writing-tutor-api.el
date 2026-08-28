;;; writing-tutor-api.el --- OpenAI-compatible chat call  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; 순수한 부분(키 해석 · 요청 조립 · 응답 해석)과 부수효과(`url-retrieve')를
;; 갈라 둔다.  규칙은 전부 순수한 쪽에 있으므로 ERT 가 네트워크 없이 검증한다.
;;
;; 실패를 네 갈래로 나누는 이유는 사람에게 하는 말이 달라야 하기 때문이지,
;; 재시도 여부만 갈라서가 아니다.  "AI 가 지적할 게 없다고 했다"와 "호출이
;; 깨졌다"를 같은 화면으로 보여주면 사람이 자기 글을 잘못 판단한다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'url)
(require 'url-http)
(require 'url-parse)
(require 'auth-source)
(require 'writing-tutor-vars)

(define-error 'writing-tutor-error "writing-tutor")
(define-error 'writing-tutor-not-configured
  "AI가 설정되지 않았습니다" 'writing-tutor-error)
(define-error 'writing-tutor-call-failed
  "AI 호출에 실패했습니다" 'writing-tutor-error)
;; 다시 불러 볼 값어치가 있는 실패.  둘 다 **간헐적**이라는 것이 공통점이다.
;; 잘림은 모자란 게 아니라 폭주이고(정상 응답이 466 토큰인데 잘린 회차는 상한을
;; 다 썼다), 폭주는 다시 부르면 지나간다.
(define-error 'writing-tutor-retryable
  "다시 불러 볼 만한 실패" 'writing-tutor-error)
(define-error 'writing-tutor-truncated
  "응답이 잘렸습니다" 'writing-tutor-retryable)
(define-error 'writing-tutor-malformed
  "AI가 형식을 어겼습니다" 'writing-tutor-retryable)

(defconst writing-tutor-api--log-buffer "*writing-tutor-log*"
  "깨진 응답의 원문이 쌓이는 버퍼.")

(defun writing-tutor-api-log (format &rest args)
  "FORMAT/ARGS 를 진단용 버퍼에 한 줄 남긴다.

깨진 응답의 **원문 전체**가 여기 남는다.  사람 화면에는 무슨 일이 일어났는지만
말한다 -- 깨진 JSON 을 글 쓰는 사람 화면에 붙여 놓는 것은 정보가 아니라 소음이고,
원문 없이는 잘린 건지 모델이 어긴 건지 사후에 알 방법이 없다."
  (with-current-buffer (get-buffer-create writing-tutor-api--log-buffer)
    (goto-char (point-max))
    (insert (format-time-string "[%F %T] ") (apply #'format format args) "\n")))

(defun writing-tutor-api--host ()
  "`writing-tutor-base-url' 의 호스트."
  (url-host (url-generic-parse-url writing-tutor-base-url)))

(defun writing-tutor-api--from-auth-source ()
  "auth-source 에서 키를 찾는다.  없으면 nil."
  (let* ((host (writing-tutor-api--host))
         (found (or (car (auth-source-search :host host :user "apikey" :max 1))
                    (car (auth-source-search :host host :max 1))))
         (secret (plist-get found :secret)))
    (cond ((functionp secret) (funcall secret))
          ((stringp secret) secret))))

(defun writing-tutor-api-key ()
  "쓸 API 키.  못 찾으면 `writing-tutor-not-configured' 를 던진다."
  (let ((k (cond ((functionp writing-tutor-api-key)
                  (funcall writing-tutor-api-key))
                 ((and (stringp writing-tutor-api-key)
                       (not (string-empty-p writing-tutor-api-key)))
                  writing-tutor-api-key)
                 (t (or (writing-tutor-api--from-auth-source)
                        (getenv "GEMINI_API_KEY")
                        (getenv "WRITING_TUTOR_API_KEY"))))))
    (unless (and (stringp k) (not (string-empty-p k)))
      (signal 'writing-tutor-not-configured
              (list (format "%s 의 키를 찾지 못했습니다 -- writing-tutor-api-key 를 설정하거나 GEMINI_API_KEY 를 두세요"
                            (writing-tutor-api--host)))))
    k))

(defun writing-tutor-api-payload (messages schema)
  "MESSAGES 와 SCHEMA 로 요청 본문 JSON 을 만든다.  결과는 **unibyte** UTF-8 이다.

여기서 눕히는 이유: `json-serialize' 가 어떤 문자열을 주는지는 Emacs 판마다
다르다 (30 이상은 unibyte, 28·29 는 multibyte).  호출부에 맡기면 어느 판에서만
`Multibyte text in HTTP request' 로 죽는 코드가 된다."
  (encode-coding-string
   (json-serialize
    (list :model writing-tutor-model
          :messages (vconcat messages)
          :max_tokens writing-tutor-max-tokens
          :response_format
          (list :type "json_schema"
                :json_schema (list :name "notes" :strict t :schema schema))))
   'utf-8))

(defun writing-tutor-api-interpret (status body)
  "STATUS 와 BODY 를 해석한다.  성공이면 plist, 아니면 signal."
  (unless (and (>= status 200) (< status 300))
    ;; 응답 본문을 그대로 싣는다 -- 조용히 삼키면 왜 실패했는지 영영 모른다.
    (signal 'writing-tutor-call-failed
            (list (format "%d %s" status (truncate-string-to-width body 300)))))
  (let* ((parsed
          (condition-case _
              (json-parse-string body :object-type 'alist :null-object nil)
            (error
             (signal 'writing-tutor-call-failed
                     (list (format "응답이 JSON이 아닙니다 -- %s"
                                   (truncate-string-to-width body 300)))))))
         (choice (let ((cs (alist-get 'choices parsed)))
                   (and (vectorp cs) (> (length cs) 0) (aref cs 0))))
         (text (alist-get 'content (alist-get 'message choice)))
         (finish (alist-get 'finish_reason choice)))
    (unless (stringp text)
      (signal 'writing-tutor-call-failed (list "응답에 본문이 없습니다")))
    ;; 잘린 응답은 여기서 끝낸다.  아래로 흘려보내면 JSON 파싱이 던지고, 그러면
    ;; "형식을 어겼다"로 잘못 분류돼 한 번 더 부르게 된다 -- 같은 길이 제한에
    ;; 다시 걸릴 뿐이라 시간을 버리고 같은 실패를 반복한다.
    (when (equal finish "length")
      (writing-tutor-api-log "잘림 · model=%s chars=%d\n%s"
                             (alist-get 'model parsed) (length text) text)
      (signal 'writing-tutor-truncated
              (list (format "응답이 상한(%d 토큰)에 걸려 잘렸습니다 -- %d자까지 받았습니다"
                            writing-tutor-max-tokens (length text)))))
    (list :text text
          :finish-reason (and (stringp finish) finish)
          :model (alist-get 'model parsed))))

(defun writing-tutor-api--endpoint ()
  "호출할 전체 URL."
  (concat (string-remove-suffix "/" writing-tutor-base-url) "/chat/completions"))

(defun writing-tutor-api-headers (key)
  "KEY 로 요청 헤더를 만든다.  값은 전부 **unibyte** 다.

url.el 은 헤더와 본문을 `concat' 한 뒤 `(= (string-bytes REQ) (length REQ))' 를
검사하고, 어긋나면 \"Multibyte text in HTTP request\" 로 죽는다(Bug#23750).
본문은 `json-serialize' 가 이미 unibyte UTF-8 로 주지만, 헤더 값 하나라도
multibyte 면 concat 결과가 통째로 multibyte 가 되고 본문의 한글 바이트가
raw-byte 문자로 바뀌어 이 검사에 걸린다.

그리고 **키는 대개 multibyte 다**: auth-source 도 `~/.authinfo' 를 버퍼로 읽어
돌려주고, 그 문자열은 내용이 순수 ASCII 여도 multibyte 플래그를 달고 있다.
그래서 여기서 한 번 눕힌다."
  (list (cons "Content-Type" "application/json")
        (cons "Authorization"
              (encode-coding-string (concat "Bearer " key) 'utf-8))))

(defun writing-tutor-api-error-message (err)
  "ERR 를 사람에게 보여줄 한 문장으로.  ERR 는 (SYMBOL . DATA) 꼴.

이 패키지가 던지는 오류의 DATA 는 이미 **완성된 문장**이므로 그것만 보여준다.
`error-message-string' 을 그대로 쓰면 오류 심볼의 설명이 앞에 또 붙어
`AI 호출에 실패했습니다: \"2초 안에 응답이 오지 않았습니다\"' 가 된다 --
같은 말을 두 번 하고, 따옴표까지 화면에 남는다."
  (let ((data (cdr err)))
    (if (and (consp data) (stringp (car data)) (null (cdr data)))
        (car data)
      (error-message-string err))))

(defun writing-tutor-api-on-timeout (finish buf seconds)
  "시간이 다 됐을 때 FINISH 에 알리고 BUF 를 치운다.  SECONDS 는 기다린 시간.

**알리는 것이 먼저다.**  `delete-process' 는 센티널을 **동기로** 부르고, 그러면
url.el 이 `\"deleted\"' 연결 오류로 콜백을 먼저 불러 버린다.  FINISH 는 한 번만
통하므로 정작 준비해 둔 타임아웃 문장은 버려지고, 사람 화면에는
`peculiar error: \"deleted\", :host, …' 같은 알아볼 수 없는 말이 남는다."
  ;; 남겨 두지 않으면 다음에 또 멈췄을 때 진단할 것이 아무것도 없다.
  (writing-tutor-api-log "타임아웃 %d초 · model=%s" seconds writing-tutor-model)
  (funcall finish nil
           (list 'writing-tutor-call-failed
                 (format "%d초 안에 응답이 오지 않았습니다" seconds)))
  (when (buffer-live-p buf)
    (let ((p (get-buffer-process buf)))
      (when p (delete-process p)))
    (kill-buffer buf)))

(defun writing-tutor-api-chat (messages schema callback)
  "MESSAGES 와 SCHEMA 로 비동기 호출하고 CALLBACK 을 정확히 한 번 부른다.
CALLBACK 은 (RESULT ERR) 를 받는다 -- 둘 중 하나만 non-nil."
  (let* ((started (float-time))
         (done nil)
         (timer nil)
         (buf nil)
         (finish
          (lambda (result err)
            ;; 타임아웃과 응답이 겹칠 수 있다.  콜백이 두 번 불리면 구획 상태가
            ;; 뒤집힌다 -- 성공을 그린 뒤에 타임아웃 오류가 덮어쓰는 식으로.
            (unless done
              (setq done t)
              (when timer (cancel-timer timer))
              (funcall callback result err))))
         (url-request-method "POST")
         ;; 연결을 재사용하지 않는다.
         ;;
         ;; url.el 은 keep-alive 연결을 풀에 모아 두고 다음 요청에 다시 쓴다.
         ;; 서버가 그 사이에 조용히 닫았으면 요청은 죽은 소켓으로 들어가고
         ;; **응답이 영영 오지 않는다** -- 사람은 90초를 기다린 뒤 타임아웃만
         ;; 본다.  오래 떠 있는 데몬에서만 생기는 실패라(매번 새로 뜨는
         ;; --batch 에서는 풀이 빌 새가 없다) 눈에 잘 띄지도 않는다.
         ;;
         ;; 값은 TLS 악수 한 번(실측 0.5~0.8초)이다.  이 호출 자체가 4~20초
         ;; 걸리므로 그 정도는 묻힌다.
         (url-http-attempt-keepalives nil)
         (url-request-extra-headers (writing-tutor-api-headers (writing-tutor-api-key)))
         (url-request-data (writing-tutor-api-payload messages schema)))
    (setq buf
          (url-retrieve
           (writing-tutor-api--endpoint)
           (lambda (status)
             (let ((http-error (plist-get status :error)))
               (condition-case err
                   (if http-error
                       ;; url.el 의 연결 오류는 개발자용 문구다
                       ;; (peculiar error: "deleted", :host, …).  무슨 일인지는
                       ;; 사람 말로 앞에 붙이고, 원문은 진단을 위해 남긴다.
                       (progn
                         (writing-tutor-api-log "연결 실패 · %s"
                                                (error-message-string http-error))
                         (signal 'writing-tutor-call-failed
                                 (list (format "연결하지 못했습니다 -- %s"
                                               (error-message-string http-error)))))
                     (let* ((code (or (bound-and-true-p url-http-response-status) 0))
                            (start (if (bound-and-true-p url-http-end-of-headers)
                                       (min (1+ url-http-end-of-headers) (point-max))
                                     (point-min)))
                            (body (buffer-substring-no-properties start (point-max)))
                            (r (writing-tutor-api-interpret
                                code (decode-coding-string body 'utf-8))))
                       (funcall finish
                                (plist-put r :latency-ms
                                           (round (* 1000 (- (float-time) started))))
                                nil)))
                 (writing-tutor-error (funcall finish nil err))
                 (error (funcall finish nil
                                 (cons 'writing-tutor-call-failed
                                       (list (error-message-string err))))))))
           nil t t))
    (setq timer
          (run-at-time writing-tutor-timeout nil
                       #'writing-tutor-api-on-timeout
                       finish buf writing-tutor-timeout))
    nil))

(provide 'writing-tutor-api)
;;; writing-tutor-api.el ends here
