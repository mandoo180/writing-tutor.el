;;; writing-tutor-panel-test.el --- Tests for the panel  -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'writing-tutor-panel)

(defun wt-test--sec (status &rest kw)
  "STATUS 와 KW 로 구획 하나."
  (apply #'make-writing-tutor-section :status status kw))

(defun wt-test--note* (q w)
  "Q 인용과 W 이유로 노트 하나."
  (make-writing-tutor-note :excerpt q :why w))

(defun wt-test--item-props (s)
  "문자열 S 에 심긴 `writing-tutor-item' 속성들을 순서대로."
  (let (acc (i 0))
    (while (< i (length s))
      (let ((p (get-text-property i 'writing-tutor-item s)))
        (when (and p (not (member p acc))) (push p acc)))
      (setq i (1+ i)))
    (nreverse acc)))

;;;; 창 방향

(ert-deftest writing-tutor-panel-side/가로로-긴-프레임은-오른쪽 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1920))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1080)))
    (should (eq (writing-tutor-panel-side) 'right))))

(ert-deftest writing-tutor-panel-side/세로로-긴-프레임은-아래 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1080))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1920)))
    (should (eq (writing-tutor-panel-side) 'bottom))))

(ert-deftest writing-tutor-panel-side/정사각형은-아래 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1000))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1000)))
    (should (eq (writing-tutor-panel-side) 'bottom))))

(ert-deftest writing-tutor-panel-side/기준선을-설정에서-읽는다 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 1600))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 1000)))
    (should (eq (let ((writing-tutor-side-window-ratio 1.3))
                  (writing-tutor-panel-side))
                'right))
    (should (eq (let ((writing-tutor-side-window-ratio 2.0))
                  (writing-tutor-panel-side))
                'bottom))))

(ert-deftest writing-tutor-panel-side/높이가-0이어도-죽지-않는다 ()
  (cl-letf (((symbol-function 'frame-pixel-width) (lambda (&optional _) 100))
            ((symbol-function 'frame-pixel-height) (lambda (&optional _) 0)))
    (should (memq (writing-tutor-panel-side) '(right bottom)))))

(ert-deftest writing-tutor-panel-display-alist/방향에-맞는-크기를-쓴다 ()
  (cl-letf (((symbol-function 'writing-tutor-panel-side) (lambda (&optional _) 'right)))
    (let ((a (writing-tutor-panel-display-alist)))
      (should (eq (alist-get 'side a) 'right))
      (should (alist-get 'window-width a))
      (should-not (alist-get 'window-height a))))
  (cl-letf (((symbol-function 'writing-tutor-panel-side) (lambda (&optional _) 'bottom)))
    (let ((a (writing-tutor-panel-display-alist)))
      (should (eq (alist-get 'side a) 'bottom))
      (should (alist-get 'window-height a))
      (should-not (alist-get 'window-width a)))))

;;;; 렌더

(ert-deftest writing-tutor-panel-render/구획-순서는-버리기-지적-질문 ()
  (let* ((s (writing-tutor-panel-render
             "글.md" (list (cons 'cut (wt-test--sec 'idle))
                           (cons 'point (wt-test--sec 'idle))
                           (cons 'ask (wt-test--sec 'idle)))
             (lambda (_) nil))))
    (should (< (string-search "버리기" s) (string-search "지적" s)))
    (should (< (string-search "지적" s) (string-search "질문" s)))))

(ert-deftest writing-tutor-panel-render/오류는-메시지를-그대로-보여준다 ()
  ;; "AI 가 지적할 게 없다"와 "호출이 깨졌다"를 같은 화면으로 보여주면
  ;; 사람이 자기 글을 잘못 판단한다.
  (let ((s (writing-tutor-panel-render
            "글.md"
            (list (cons 'cut (wt-test--sec 'error :message "429 쿼터를 넘었습니다")))
            (lambda (_) nil))))
    (should (string-search "429 쿼터를 넘었습니다" s))))

(ert-deftest writing-tutor-panel-render/지적-0개는-오류가-아니다 ()
  (let ((s (writing-tutor-panel-render
            "글.md" (list (cons 'cut (wt-test--sec 'done :notes nil)))
            (lambda (_) nil))))
    (should (string-search "지적할 것이 없다" s))))

(ert-deftest writing-tutor-panel-render/버린-개수를-숨기지-않는다 ()
  (let ((s (writing-tutor-panel-render
            "글.md"
            (list (cons 'cut (wt-test--sec 'done
                                           :notes (list (wt-test--note* "가" "나"))
                                           :dropped 2)))
            (lambda (_) 3))))
    (should (string-search "2개는 원문에서 확인되지 않아 버렸습니다" s))))

(ert-deftest writing-tutor-panel-render/줄-번호를-붙인다 ()
  (let ((s (writing-tutor-panel-render
            "글.md"
            (list (cons 'cut (wt-test--sec 'done
                                           :notes (list (wt-test--note* "가" "나")))))
            (lambda (_) 12))))
    (should (string-search "L12" s))))

(ert-deftest writing-tutor-panel-render/못-찾은-항목은-흐리다 ()
  (let* ((s (writing-tutor-panel-render
             "글.md"
             (list (cons 'cut (wt-test--sec 'done
                                            :notes (list (wt-test--note* "가" "나")))))
             (lambda (_) nil)))
         (pos (string-search "\"가\"" s)))
    (should (string-search "찾을 수 없음" s))
    (should pos)
    (should (eq (get-text-property (1+ pos) 'face s) 'writing-tutor-missing))))

(ert-deftest writing-tutor-panel-render/항목에-속성을-심는다 ()
  (let ((props (wt-test--item-props
                (writing-tutor-panel-render
                 "글.md"
                 (list (cons 'cut (wt-test--sec 'done
                                                :notes (list (wt-test--note* "봄" "나"))))
                       (cons 'ask (wt-test--sec 'done
                                                :notes (list (wt-test--note* "겨울" "다")))))
                 (lambda (_) 1)))))
    (should (= (length props) 2))
    (should (equal (plist-get (nth 0 props) :excerpt) "봄"))
    (should (= (plist-get (nth 0 props) :index) 0))
    (should (equal (plist-get (nth 1 props) :mode) 'ask))
    (should (= (plist-get (nth 1 props) :index) 1))))

(ert-deftest writing-tutor-panel-render/방향은-지적에서-나온다 ()
  (let ((note (make-writing-tutor-note :excerpt "가" :why "나" :how "주어를 하나로")))
    (should (string-search "주어를 하나로"
                           (writing-tutor-panel-render
                            "글.md"
                            (list (cons 'point (wt-test--sec 'done :notes (list note))))
                            (lambda (_) 1))))))

(ert-deftest writing-tutor-panel-render/호출-중이면-그렇게-말한다 ()
  (should (string-search "부르는 중"
                         (writing-tutor-panel-render
                          "글.md" (list (cons 'cut (wt-test--sec 'loading)))
                          (lambda (_) nil)))))

(ert-deftest writing-tutor-panel-render/안-부른-구획은-어떻게-부르는지-알려준다 ()
  (let ((s (writing-tutor-panel-render
            "글.md" (list (cons 'cut (wt-test--sec 'idle))) (lambda (_) nil))))
    (should (string-search "아직 부르지 않았습니다" s))
    (should (string-search "지워도 글이 상하지 않는 곳" s))))

;;;; 버퍼·overlay·이동

(defmacro wt-test--with-source (&rest body)
  "본문 버퍼 하나와 그에 딸린 패널을 만들고 BODY 를 돈다."
  (declare (indent 0))
  `(let* ((source (generate-new-buffer "글.md"))
          (panel nil))
     (unwind-protect
         (with-current-buffer source
           (insert "첫 줄이다.\n긴 겨울 끝에 봄이 왔다.\n마지막 줄.")
           (setq panel (writing-tutor-panel-buffer source))
           ,@body)
       (when (buffer-live-p panel) (kill-buffer panel))
       (when (buffer-live-p source) (kill-buffer source)))))

(defun wt-test--whole-target (source)
  "SOURCE 전체를 가리키는 대상."
  (with-current-buffer source
    (make-writing-tutor-target
     :kind 'buffer :text (buffer-string) :buffer source
     :beg (point-min) :end (point-max) :id "글.md:buffer:whole")))

(defun wt-test--seed (panel target sections)
  "PANEL 에 TARGET 과 SECTIONS 를 심고 다시 그린다."
  (with-current-buffer panel
    (setq writing-tutor-panel--target target)
    (setq writing-tutor-panel--sections sections))
  (writing-tutor-panel-refresh panel))

(ert-deftest writing-tutor-panel-buffer/원본마다-하나를-만들고-재사용한다 ()
  (wt-test--with-source
    (should (buffer-live-p panel))
    (should (string-search "글.md" (buffer-name panel)))
    (should (eq panel (writing-tutor-panel-buffer source)))))

(ert-deftest writing-tutor-panel-buffer/양쪽이-서로를-안다 ()
  (wt-test--with-source
    (with-current-buffer panel
      (should (eq writing-tutor-panel--source source)))
    (with-current-buffer source
      (should (eq writing-tutor-panel--panel panel)))))

(ert-deftest writing-tutor-panel-buffer/세-구획을-순서대로-갖고-시작한다 ()
  (wt-test--with-source
    (with-current-buffer panel
      (should (equal (mapcar #'car writing-tutor-panel--sections)
                     writing-tutor-prompt-modes))
      (should (cl-every (lambda (c) (eq (writing-tutor-section-status (cdr c)) 'idle))
                        writing-tutor-panel--sections)))))

(ert-deftest writing-tutor-panel-mode/읽기-전용이다 ()
  (wt-test--with-source
    (with-current-buffer panel
      (should (eq major-mode 'writing-tutor-panel-mode))
      (should buffer-read-only))))

(ert-deftest writing-tutor-panel-refresh/줄-번호를-본문에서-읽는다 ()
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "봄이 왔다" "군말"))))))
    (with-current-buffer panel
      (should (string-search "L2" (buffer-string))))))

(ert-deftest writing-tutor-panel-goto/본문의-그-자리로-간다 ()
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "봄이 왔다" "군말"))))))
    (with-current-buffer panel
      (goto-char (point-min))
      (writing-tutor-panel-next))
    (with-current-buffer source
      (should (equal (buffer-substring-no-properties (point) (+ (point) 5)) "봄이 왔다"))
      (should (cl-some (lambda (o) (overlay-get o 'writing-tutor))
                       (overlays-at (point)))))))

(ert-deftest writing-tutor-panel-goto/본문을-고치지-않는다 ()
  ;; 이 패키지의 근본 규칙이다.
  (wt-test--with-source
    (let ((before (with-current-buffer source (buffer-string))))
      (wt-test--seed panel (wt-test--whole-target source)
                     (list (cons 'cut (wt-test--sec 'done
                                                    :notes (list (wt-test--note* "봄이 왔다" "군말"))))))
      (with-current-buffer panel
        (goto-char (point-min))
        (writing-tutor-panel-next))
      (should (equal (with-current-buffer source (buffer-string)) before)))))

(ert-deftest writing-tutor-panel-goto/못-찾으면-알려주고-넘어간다 ()
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "없는 인용" "군말"))))))
    (with-current-buffer panel
      (goto-char (point-min))
      (writing-tutor-panel-next)
      ;; 오류가 아니라 메시지다 -- 사람이 이미 고쳤다는 뜻이므로.
      (should (string-search "찾을 수 없음" (buffer-string))))))

(ert-deftest writing-tutor-panel-next/구획을-넘어-순회한다 ()
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "첫 줄" "가"))))
                         (cons 'ask (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "마지막 줄" "나"))))))
    (with-current-buffer panel
      (goto-char (point-min))
      (writing-tutor-panel-next)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 0))
      (writing-tutor-panel-next)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 1))
      (writing-tutor-panel-previous)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 0)))))

(ert-deftest writing-tutor-panel-next/끝에서-더-가지-않는다 ()
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "첫 줄" "가"))))))
    (with-current-buffer panel
      (goto-char (point-min))
      (writing-tutor-panel-next)
      (writing-tutor-panel-next)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 0))
      (writing-tutor-panel-previous)
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 0)))))

(ert-deftest writing-tutor-panel-clear-overlays/우리-것만-지운다 ()
  (wt-test--with-source
    (with-current-buffer source
      (let ((mine (make-overlay 1 3)) (theirs (make-overlay 4 6)))
        (overlay-put mine 'writing-tutor t)
        (writing-tutor-panel-clear-overlays source)
        (should-not (overlay-buffer mine))
        (should (overlay-buffer theirs))))))

(ert-deftest writing-tutor-panel-sync-from-source/커서가-인용에-들어오면-그-항목으로 ()
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "첫 줄" "가")
                                                               (wt-test--note* "마지막 줄" "나"))))))
    (with-current-buffer panel
      (goto-char (point-min))
      (writing-tutor-panel-next))
    (with-current-buffer source
      ;; "마지막 줄" 안쪽으로 커서를 옮긴다.
      (goto-char (point-max))
      (backward-char 2)
      (writing-tutor-panel-sync-from-source))
    (with-current-buffer panel
      (should (= (plist-get (get-text-property (point) 'writing-tutor-item) :index) 1)))))

(ert-deftest writing-tutor-panel-sync-from-source/인용-밖에서는-아무-일도-없다 ()
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "첫 줄" "가")
                                                               (wt-test--note* "마지막 줄" "나"))))))
    (with-current-buffer panel
      (goto-char (point-min))
      (writing-tutor-panel-next))
    (let ((before (with-current-buffer panel (point))))
      (with-current-buffer source
        (goto-char 8)
        (writing-tutor-panel-sync-from-source))
      (with-current-buffer panel (should (= (point) before))))))

(ert-deftest writing-tutor-panel-run/구획을-loading-으로-바꾸고-결과로-채운다 ()
  (wt-test--with-source
    (let* ((target (wt-test--whole-target source))
           (seen nil)
           (writing-tutor-core-chat-function
            (lambda (_m _s cb)
              (with-current-buffer panel
                (push (writing-tutor-section-status
                       (alist-get 'cut writing-tutor-panel--sections))
                      seen))
              (funcall cb (list :text (json-serialize
                                       (list :items (vector '((quote . "봄이 왔다")
                                                              (why . "군말")))))
                                :model "m")
                       nil))))
      (writing-tutor-core-clear-cache)
      (clrhash writing-tutor-core--inflight)
      (writing-tutor-panel-run target 'cut)
      (should (equal seen '(loading)))
      (with-current-buffer panel
        (should (eq (writing-tutor-section-status
                     (alist-get 'cut writing-tutor-panel--sections))
                    'done))
        (should (string-search "군말" (buffer-string)))))))

(ert-deftest writing-tutor-panel-again/안-부른-구획은-건드리지-않는다 ()
  (wt-test--with-source
    (let* ((target (wt-test--whole-target source))
           (asked nil)
           (writing-tutor-core-chat-function
            (lambda (_m _s cb)
              (funcall cb (list :text (json-serialize (list :items [])) :model "m") nil))))
      (writing-tutor-core-clear-cache)
      (clrhash writing-tutor-core--inflight)
      (writing-tutor-panel-run target 'cut)
      (cl-letf (((symbol-function 'writing-tutor-panel-run)
                 (lambda (_t mode &optional _f) (push mode asked))))
        (with-current-buffer panel (writing-tutor-panel-again)))
      (should (equal asked '(cut))))))

(ert-deftest writing-tutor-panel-index-at/겹치면-가장-좁은-것을-고른다 ()
  ;; 세 모드를 다 부르면 인용은 반드시 겹친다.  `overlays-at' 의 차례는 정해져
  ;; 있지 않으므로 첫 번째를 쓰면 커서를 같은 자리에 두어도 갈 때마다 다른
  ;; 항목으로 간다.
  (with-temp-buffer
    (insert "긴 겨울 끝에 봄이 왔다.")
    (let ((wide (make-overlay 1 12))
          (narrow (make-overlay 4 7)))
      (overlay-put wide 'writing-tutor t)
      (overlay-put wide 'writing-tutor-index 3)
      (overlay-put narrow 'writing-tutor t)
      (overlay-put narrow 'writing-tutor-index 9)
      (should (= (writing-tutor-panel-index-at 5) 9))
      ;; 좁은 것 밖에서는 넓은 것이 답이다.
      (should (= (writing-tutor-panel-index-at 10) 3)))))

(ert-deftest writing-tutor-panel-index-at/넓이가-같으면-앞선-항목 ()
  (with-temp-buffer
    (insert "긴 겨울 끝에 봄이 왔다.")
    (dolist (i '(7 2 5))
      (let ((o (make-overlay 3 8)))
        (overlay-put o 'writing-tutor t)
        (overlay-put o 'writing-tutor-index i)))
    (should (= (writing-tutor-panel-index-at 5) 2))))

(ert-deftest writing-tutor-panel-index-at/우리-것이-아닌-overlay-는-무시한다 ()
  (with-temp-buffer
    (insert "긴 겨울 끝에 봄이 왔다.")
    (make-overlay 1 12)
    (should (null (writing-tutor-panel-index-at 5)))))

(ert-deftest writing-tutor-panel-set-target/대상이-바뀌면-옛-결과를-버린다 ()
  ;; 남겨 두면 다른 문단의 지적이 지금 문단의 줄 번호를 달고 나타나고,
  ;; 눌러도 새 범위 안에 없는 인용을 찾다가 흐려진다 -- 사람은 그것을
  ;; "내가 이미 고쳤나?" 로 읽는다.
  (wt-test--with-source
    (wt-test--seed panel (wt-test--whole-target source)
                   (list (cons 'cut (wt-test--sec 'done
                                                  :notes (list (wt-test--note* "첫 줄" "가"))))))
    (with-current-buffer panel
      (goto-char (point-min))
      (writing-tutor-panel-next))
    (should (seq-some (lambda (o) (overlay-get o 'writing-tutor))
                      (with-current-buffer source
                        (overlays-in (point-min) (point-max)))))
    (let ((other (make-writing-tutor-target
                  :kind 'paragraph :text "다른 문단" :buffer source
                  :beg (point-min) :end (point-max) :id "글.md:paragraph:1-5")))
      (writing-tutor-panel-set-target panel other)
      (with-current-buffer panel
        (should (eq writing-tutor-panel--target other))
        (should (cl-every (lambda (c) (eq (writing-tutor-section-status (cdr c)) 'idle))
                          writing-tutor-panel--sections)))
      ;; 강조도 함께 걷는다.
      (should-not (seq-some (lambda (o) (overlay-get o 'writing-tutor))
                            (with-current-buffer source
                              (overlays-in (point-min) (point-max))))))))

(ert-deftest writing-tutor-panel-set-target/같은-대상이면-결과를-지키다 ()
  (wt-test--with-source
    (let ((target (wt-test--whole-target source)))
      (wt-test--seed panel target
                     (list (cons 'cut (wt-test--sec 'done
                                                    :notes (list (wt-test--note* "첫 줄" "가"))))))
      (writing-tutor-panel-set-target panel (wt-test--whole-target source))
      (with-current-buffer panel
        (should (eq (writing-tutor-section-status
                     (alist-get 'cut writing-tutor-panel--sections))
                    'done))))))

(ert-deftest writing-tutor-panel-open/부르지-않는다 ()
  (wt-test--with-source
    (let ((called nil)
          (writing-tutor-core-chat-function (lambda (&rest _) (setq called t))))
      (writing-tutor-panel-open (wt-test--whole-target source))
      (should-not called)
      (with-current-buffer panel
        (should (cl-every (lambda (c) (eq (writing-tutor-section-status (cdr c)) 'idle))
                          writing-tutor-panel--sections))))))

(ert-deftest writing-tutor-panel--overlay/현재-항목이-겹친-것-위에-온다 ()
  ;; 인용은 겹친다.  우선순위가 없으면 어느 쪽이 보일지 정해져 있지 않고,
  ;; 실측에서 12개 중 5개가 가려졌다 -- "눌렀는데 하이라이트가 안 된다".
  (with-temp-buffer
    (insert "긴 겨울 끝에 봄이 왔다. 나는 오래 기다렸다.")
    ;; 좁은 것을 먼저(겹침 없이 나중에 만든 쪽이 이기는 경우)
    (writing-tutor-panel--overlay 4 8 nil)
    (writing-tutor-panel--overlay 1 20 t)
    (should (eq (get-char-property 5 'face) 'writing-tutor-highlight-current))
    (should (eq (get-char-property 15 'face) 'writing-tutor-highlight-current))))

(ert-deftest writing-tutor-panel--overlay/만든-차례가-달라도-같다 ()
  (with-temp-buffer
    (insert "긴 겨울 끝에 봄이 왔다. 나는 오래 기다렸다.")
    ;; 현재를 먼저, 다른 것을 나중에
    (writing-tutor-panel--overlay 1 20 t)
    (writing-tutor-panel--overlay 4 8 nil)
    (should (eq (get-char-property 5 'face) 'writing-tutor-highlight-current))))

(ert-deftest writing-tutor-panel--overlay/똑같은-구간이-겹쳐도-현재가-이긴다 ()
  ;; 세 모드가 같은 문장을 짚으면 구간이 완전히 포개진다.
  (with-temp-buffer
    (insert "긴 겨울 끝에 봄이 왔다.")
    (writing-tutor-panel--overlay 1 8 nil)
    (writing-tutor-panel--overlay 1 8 t)
    (writing-tutor-panel--overlay 1 8 nil)
    (should (eq (get-char-property 3 'face) 'writing-tutor-highlight-current))))

;;;; 대안 (rewrite)

(ert-deftest writing-tutor-panel-render/대안은-지적과-방향-뒤에-온다 ()
  ;; 순서를 뒤집으면 사람이 대안부터 읽고 그대로 쓴다.
  (let* ((note (make-writing-tutor-note :excerpt "가" :why "군말입니다"
                                        :how "덜어내세요" :rewrite "고친 문장"))
         (s (writing-tutor-panel-render
             "글.md" (list (cons 'point (wt-test--sec 'done :notes (list note))))
             (lambda (_) 3))))
    (should (< (string-search "군말입니다" s) (string-search "덜어내세요" s)))
    (should (< (string-search "덜어내세요" s) (string-search "고친 문장" s)))))

(ert-deftest writing-tutor-panel-render/대안이-없으면-줄이-없다 ()
  (let ((s (writing-tutor-panel-render
            "글.md"
            (list (cons 'point (wt-test--sec 'done
                                             :notes (list (wt-test--note* "가" "나")))))
            (lambda (_) 3))))
    (should-not (string-search "≫" s))))

(ert-deftest writing-tutor-panel-render/대안은-다른-얼굴로-그린다 ()
  ;; 덤이라는 것이 눈에 보여야 한다.
  (let* ((note (make-writing-tutor-note :excerpt "가" :why "나" :rewrite "고친 문장"))
         (s (writing-tutor-panel-render
             "글.md" (list (cons 'point (wt-test--sec 'done :notes (list note))))
             (lambda (_) 3)))
         (pos (string-search "고친 문장" s)))
    (should (eq (get-text-property pos 'face s) 'writing-tutor-rewrite))))

(ert-deftest writing-tutor-panel-render/머리에-대안-설정을-보여준다 ()
  (let ((off (let ((writing-tutor-suggest nil))
               (writing-tutor-panel-render "글.md" nil (lambda (_) nil))))
        (on (let ((writing-tutor-suggest t))
              (writing-tutor-panel-render "글.md" nil (lambda (_) nil)))))
    (should (string-search "대안 끔" off))
    (should (string-search "대안 켬" on))
    (should (string-search "s 대안" on))))

(ert-deftest writing-tutor-panel-render/설정이-바뀐-결과는-그렇다고-말한다 ()
  ;; 토글해 놓고 옛 결과를 보면서 "왜 대안이 안 나오지" 하게 두지 않는다.
  (let* ((writing-tutor-suggest t)
         (stale (wt-test--sec 'done :notes (list (wt-test--note* "가" "나"))
                              :suggest nil))
         (s (writing-tutor-panel-render
             "글.md" (list (cons 'point stale)) (lambda (_) 3))))
    (should (string-search "대안 없이 받았습니다" s))))

(ert-deftest writing-tutor-panel-render/설정이-같으면-군말이-없다 ()
  (let* ((writing-tutor-suggest t)
         (fresh (wt-test--sec 'done :notes (list (wt-test--note* "가" "나"))
                              :suggest t))
         (s (writing-tutor-panel-render
             "글.md" (list (cons 'point fresh)) (lambda (_) 3))))
    (should-not (string-search "대안 없이 받았습니다" s))))

(ert-deftest writing-tutor-panel-render/버리기는-설정이-달라도-군말이-없다 ()
  ;; 버리기에는 대안이 나올 수도 없다.
  (let* ((writing-tutor-suggest t)
         (sec (wt-test--sec 'done :notes (list (wt-test--note* "가" "나"))
                            :suggest nil))
         (s (writing-tutor-panel-render
             "글.md" (list (cons 'cut sec)) (lambda (_) 3))))
    (should-not (string-search "대안 없이 받았습니다" s))))

(ert-deftest writing-tutor-panel-toggle-suggest/설정을-뒤집고-알린다 ()
  (let ((writing-tutor-suggest nil))
    (should (writing-tutor-toggle-suggest))
    (should writing-tutor-suggest)
    (should-not (writing-tutor-toggle-suggest))
    (should-not writing-tutor-suggest)))

(ert-deftest writing-tutor-panel-mode-map/s-가-대안을-토글한다 ()
  (should (eq (lookup-key writing-tutor-panel-mode-map (kbd "s"))
              #'writing-tutor-toggle-suggest)))

(provide 'writing-tutor-panel-test)
;;; writing-tutor-panel-test.el ends here
