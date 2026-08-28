;;; writing-tutor-core.el --- Orchestration  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; 호출 -> 파싱 -> 정형 -> 인용 검증 -> 절단 -> 캐시 기록.  이 순서가 규칙이다.
;;
;; 인용 검증이 절단보다 **먼저** 와야 한다: 나중에 자르면 환각 다섯 개가 진짜
;; 지적을 목록 밖으로 밀어내고, 검증은 남은 다섯 개를 전부 버려 빈 목록을 낸다.
;; 사람은 "지적할 게 없다"는 화면을 보게 되는데 실제로는 모델이 다섯 개를 냈다.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'writing-tutor-vars)
(require 'writing-tutor-quote)
(require 'writing-tutor-prompt)
(require 'writing-tutor-target)
(require 'writing-tutor-api)

(cl-defstruct (writing-tutor-section (:copier nil))
  "한 모드의 결과.
STATUS 는 idle/loading/error/done.  MESSAGE 는 error 일 때 사람이 읽을 문장,
NOTES 는 done 일 때의 노트, DROPPED 는 인용 검증에서 버린 개수.
SUGGEST 는 **이 결과를 받을 때의 대안 설정**이다 -- 그 뒤에 사람이 토글하면
화면이 그 사실을 말해 줄 수 있어야 한다.

TEXT 는 **이 구획이 실제로 읽은 본문**이다 -- 모드를 따로 부를 수 있으므로
구획마다 기준 본문이 다를 수 있고, 공유하면 줄 번호가 자기가 읽지 않은 본문
기준이 된다."
  (status 'idle) message notes (dropped 0) text suggest)

(defvar writing-tutor-core-chat-function #'writing-tutor-api-chat
  "실제 호출을 하는 함수.  (MESSAGES SCHEMA CALLBACK) 을 받는다.

주입 가능하게 두는 이유는 테스트다 -- ERT 가 가짜를 넣고 CI 는 API 를 안 때린다.")

(defvar writing-tutor-core--cache (make-hash-table :test #'equal)
  "(대상 · 모드 · 본문해시 · 프롬프트해시 · 모델) -> section.")

(defvar writing-tutor-core--inflight (make-hash-table :test #'equal)
  "지금 날아가는 중인 (대상 · 모드).")

(defun writing-tutor-core--cache-key (target mode)
  "TARGET·MODE 의 캐시 키.

모델이 키에 들어가야 한다.  빠지면 `writing-tutor-model' 을 갈아 끼워도 옛
모델의 지적이 그대로 나오고, 바꾼 사람은 새 모델을 보고 있다고 믿는다."
  (list (writing-tutor-target-id target)
        mode
        (secure-hash 'sha256 (writing-tutor-target-text target))
        (writing-tutor-prompt-hash mode)
        writing-tutor-model))

(defun writing-tutor-core-cached-p (target mode)
  "TARGET·MODE 의 결과가 캐시에 있는가."
  (and (gethash (writing-tutor-core--cache-key target mode)
                writing-tutor-core--cache)
       t))

(defun writing-tutor-core-clear-cache ()
  "캐시를 비운다.  지운 항목 수를 돌려준다."
  (let ((n (hash-table-count writing-tutor-core--cache)))
    (clrhash writing-tutor-core--cache)
    n))

(defun writing-tutor-core-items-from-text (text)
  "모델이 준 TEXT 에서 items 배열을 꺼낸다.  실패하면 `writing-tutor-malformed'."
  (let ((parsed
         (condition-case _
             (json-parse-string text :object-type 'alist :null-object nil)
           (error
            (writing-tutor-api-log "JSON 아님 · chars=%d\n%s" (length text) text)
            (signal 'writing-tutor-malformed
                    (list "AI가 JSON이 아닌 응답을 보냈습니다"))))))
    (let ((items (and (consp parsed) (alist-get 'items parsed))))
      ;; `json-parse-string' 은 배열을 항상 vector 로 준다.  `listp' 로 받으면
      ;; 키가 아예 없을 때의 nil 까지 통과해 빈 목록이 되고, 그러면 "AI 가
      ;; 지적할 게 없다고 했다"와 "응답이 깨졌다"가 같은 화면이 된다.
      (unless (vectorp items)
        (writing-tutor-api-log "items 없음 · chars=%d\n%s" (length text) text)
        (signal 'writing-tutor-malformed (list "AI 응답에 지적 목록이 없습니다")))
      items)))

(defun writing-tutor-core--section-from (target mode text)
  "모델 응답 TEXT 를 완성된 구획으로 만든다.  형식이 깨지면 signal."
  (let* ((raw (writing-tutor-core-items-from-text text))
         (shaped (writing-tutor-prompt-shape-notes raw mode))
         ;; 검증이 절단보다 먼저다 -- 순서가 뒤집히면 환각이 진짜 지적을 밀어낸다.
         (verified (writing-tutor-quote-verify
                    (plist-get shaped :notes) (writing-tutor-target-text target)))
         (kept (car verified))
         (extra (max 0 (- (length kept) writing-tutor-max-notes)))
         (oversized (plist-get shaped :oversized)))
    (when (> extra 0)
      ;; 자른 것은 환각이 아니므로 `dropped' 에 세지 않는다 -- 화면의
      ;; "N개는 원문에서 확인되지 않아 버렸습니다"가 거짓이 된다.
      (writing-tutor-api-log "상한 초과 %d개를 잘랐다 · mode=%s" extra mode))
    (when (> oversized 0)
      ;; 대안을 떼어낸 것도 항목을 버린 게 아니라 덤 하나를 뗀 것이라 `dropped'
      ;; 에 세지 않는다.  대신 로그에 남긴다 -- 조용히 사라지면 모델이 망가진
      ;; 것을 아무도 모른다.
      (writing-tutor-api-log
       "쓸 수 없는 대안 %d개를 뗐다 (인용보다 지나치게 길거나 같음) · mode=%s"
       oversized mode))
    (make-writing-tutor-section
     :status 'done
     :notes (seq-take kept writing-tutor-max-notes)
     :dropped (+ (cdr verified) (max 0 (plist-get shaped :malformed)))
     :text (writing-tutor-target-text target)
     :suggest (writing-tutor-prompt-effective-suggest mode))))

(defun writing-tutor-core--error-section (target message)
  "TARGET 에 대한 MESSAGE 오류 구획."
  (make-writing-tutor-section
   :status 'error :message message :text (writing-tutor-target-text target)))

(defun writing-tutor-core--messages (target mode)
  "TARGET·MODE 의 대화 메시지."
  `(((role . "system") (content . ,(writing-tutor-prompt-system mode)))
    ((role . "user")
     (content . ,(writing-tutor-prompt-user mode (writing-tutor-target-text target))))))

(defun writing-tutor-core--handle-reply
    (target mode settle attempt retries-left result err)
  "한 번의 응답 RESULT/ERR 를 구획으로 만들어 SETTLE 에 넘긴다.
재시도할 값어치가 있고 RETRIES-LEFT 가 남았으면 ATTEMPT 를 다시 부른다.
TARGET·MODE 는 만들 구획의 재료다."
  (condition-case e
      (if err
          (signal (car err) (cdr err))
        (funcall settle
                 (writing-tutor-core--section-from
                  target mode (plist-get result :text))))
    (writing-tutor-retryable
     (if (> retries-left 0)
         (progn
           (writing-tutor-api-log "%s -- 한 번 더 부른다 · mode=%s · %s"
                                  (car e) mode (writing-tutor-api-error-message e))
           (funcall attempt (1- retries-left)))
       ;; 두 번째도 실패하면 그대로 둔다.  세 번은 부르지 않는다 -- 그쯤이면
       ;; 간헐적 문제가 아니라 프롬프트나 스키마가 이 모델에 안 맞는 것이다.
       (funcall settle (writing-tutor-core--error-section
                        target (writing-tutor-api-error-message e)))))
    (writing-tutor-error
     (funcall settle (writing-tutor-core--error-section
                      target (writing-tutor-api-error-message e))))
    (error
     (funcall settle (writing-tutor-core--error-section
                      target (error-message-string e))))))

(defun writing-tutor-core-request (target mode callback &optional force)
  "TARGET 의 MODE 첨삭을 구해 CALLBACK 에 완성된 구획을 정확히 한 번 넘긴다.
FORCE 가 non-nil 이면 캐시를 건너뛴다."
  (let* ((key (writing-tutor-core--cache-key target mode))
         (flight (cons (writing-tutor-target-id target) mode))
         (cached (unless force (gethash key writing-tutor-core--cache))))
    (cond
     (cached (funcall callback cached))
     ;; 같은 조합을 두 번 보내면 캐시가 없는 상태라 둘 다 API 를 때린다.
     ;; 다른 모드는 막지 않는다 -- 버리기를 기다리는 동안 질문을 눌러도 된다.
     ((gethash flight writing-tutor-core--inflight)
      (funcall callback (writing-tutor-core--error-section
                         target "이미 요청이 진행 중입니다")))
     (t
      (puthash flight t writing-tutor-core--inflight)
      (let* ((messages (writing-tutor-core--messages target mode))
             (schema (writing-tutor-prompt-schema mode))
             (settled nil)
             (settle
              (lambda (section)
                ;; 한 번만 통한다.  호출 함수가 콜백을 부른 **뒤에** 던지면
                ;; 아래 두 겹의 `condition-case' 가 같은 요청을 두 번 넘길 수
                ;; 있고, 그러면 이미 그린 결과가 오류로 덮인다.
                (unless settled
                  (setq settled t)
                  (remhash flight writing-tutor-core--inflight)
                  ;; 실패는 캐시에 남기지 않는다 -- 다시 눌렀을 때 옛 오류가
                  ;; 그대로 나오면 사람은 다시 부른 줄도 모른다.
                  (when (eq (writing-tutor-section-status section) 'done)
                    (puthash key section writing-tutor-core--cache))
                  (funcall callback section))))
             (attempt nil))
        (setq attempt
              (lambda (retries-left)
                ;; 호출 함수는 **부르기도 전에** 던질 수 있다: 키가 없으면
                ;; `writing-tutor-api-chat' 이 url-retrieve 에 닿기 전에
                ;; signal 한다.  콜백 안쪽만 감싸면 그 흔한 실패가 구획이
                ;; 아니라 날 것의 Lisp 오류로 사용자에게 튄다 -- 진행 중
                ;; 표시도 안 풀려 그 모드가 세션 내내 막힌다.
                (condition-case outer
                    (funcall writing-tutor-core-chat-function messages schema
                             (lambda (result err)
                               (writing-tutor-core--handle-reply
                                target mode settle attempt retries-left
                                result err)))
                  (writing-tutor-error
                   (funcall settle
                            (writing-tutor-core--error-section
                             target (writing-tutor-api-error-message outer))))
                  (error
                   (funcall settle
                            (writing-tutor-core--error-section
                             target (error-message-string outer)))))))
        (funcall attempt 1))))
    nil))

(provide 'writing-tutor-core)
;;; writing-tutor-core.el ends here
