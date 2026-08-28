;;; writing-tutor-panel.el --- The feedback window  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Kyeongsoo

;; This file is part of writing-tutor.el.

;;; Commentary:

;; 렌더는 순수 함수다.  줄 번호는 주입받은 LOCATE-FN 이 알려 주므로 이 함수는
;; 버퍼를 읽지 않고, 그래서 ERT 가 문자열을 직접 검사할 수 있다.
;;
;; 이 파일 어디에도 본문 버퍼를 고치는 코드가 없다.  하는 일은 overlay 와
;; `goto-char' 뿐이다 -- "고쳐주지 않고 고치게 한다"가 이 패키지의 전부다.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'writing-tutor-vars)
(require 'writing-tutor-quote)
(require 'writing-tutor-prompt)
(require 'writing-tutor-target)
(require 'writing-tutor-core)

;;;; 창 방향

(defun writing-tutor-panel-side (&optional frame)
  "FRAME 의 모양을 보고 첨삭 창을 어디에 붙일지 정한다.

가로로 긴 프레임에서 아래에 붙이면 본문이 몇 줄 안 남고, 세로로 긴 프레임에서
오른쪽에 붙이면 양쪽 다 좁아 아무것도 못 읽는다."
  (let ((h (frame-pixel-height frame)))
    (if (and (> h 0)
             (>= (/ (float (frame-pixel-width frame)) h)
                 writing-tutor-side-window-ratio))
        'right
      'bottom)))

(defun writing-tutor-panel-display-alist ()
  "`display-buffer' 에 넘길 액션 alist."
  (let ((side (writing-tutor-panel-side)))
    (append `((side . ,side)
              (slot . 0)
              ;; 사이드 윈도우는 `delete-other-windows' 가 죽이지 않는다 --
              ;; 첨삭을 보면서 본문 창을 정리할 수 있어야 한다.
              (window-parameters . ((no-delete-other-windows . t))))
            (if (eq side 'right)
                `((window-width . ,writing-tutor-side-window-width))
              `((window-height . ,writing-tutor-bottom-window-height))))))

;;;; 렌더

(defconst writing-tutor-panel--keys
  "c 버리기 · P 지적 · a 질문 · A 전부 · g 다시 · s 대안 · RET 이동 · n/p 항목 · q 닫기"
  "패널 머리에 늘 보이는 키 안내.")

(defun writing-tutor-panel--suggest-label ()
  "대안 설정을 한 마디로."
  (if writing-tutor-suggest "대안 켬" "대안 끔"))

(defun writing-tutor-panel--fill (text prefix)
  "TEXT 의 각 줄 앞에 PREFIX 를 붙인다."
  (mapconcat (lambda (l) (concat prefix l)) (split-string text "\n") "\n"))

(defun writing-tutor-panel--item (note mode index locate-fn)
  "NOTE 한 개를 그린다.  INDEX 는 구획을 넘어 이어지는 전체 순번.
MODE 와 인용은 텍스트 속성으로 심어 두어 이동이 그것만 읽으면 되게 한다.
LOCATE-FN 은 인용을 받아 줄 번호나 nil 을 돌려준다."
  (let* ((excerpt (writing-tutor-note-excerpt note))
         (line (funcall locate-fn excerpt))
         (label (if line (format "L%-4d" line) "찾을 수 없음"))
         (face (if line 'writing-tutor-quote-face 'writing-tutor-missing))
         (head (concat "  " label " " (propertize (format "%S" excerpt) 'face face)))
         (why (writing-tutor-panel--fill (writing-tutor-note-why note) "        "))
         (how (if-let* ((h (writing-tutor-note-how note)))
                  (concat "\n" (writing-tutor-panel--fill (concat "→ " h) "        "))
                ""))
         ;; 대안은 **맨 뒤에 덤으로** 온다.  순서를 뒤집으면 사람이 대안부터
         ;; 읽고 그대로 쓴다 -- 그러면 글이 모델의 것이 된다.
         (alt (if-let* ((r (writing-tutor-note-rewrite note)))
                  (concat "\n" (propertize
                                (writing-tutor-panel--fill (concat "≫ " r) "        ")
                                'face 'writing-tutor-rewrite))
                "")))
    (propertize (concat head "\n" why how alt "\n")
                'writing-tutor-item (list :mode mode :excerpt excerpt :index index))))

(defun writing-tutor-panel--section (mode section index locate-fn)
  "MODE 의 SECTION 을 그린다.  INDEX 부터 순번을 매긴다.
문자열과 다음 INDEX 의 cons 를 돌려준다.  LOCATE-FN 은 줄 번호를 알려 준다."
  (let* ((notes (writing-tutor-section-notes section))
         (n index)
         (body
          (pcase (writing-tutor-section-status section)
            ('idle (format "  아직 부르지 않았습니다 -- %s\n"
                           (writing-tutor-prompt-hint mode)))
            ('loading "  부르는 중…\n")
            ('error (concat (writing-tutor-panel--fill
                             (or (writing-tutor-section-message section)
                                 "실패했습니다")
                             "  ")
                            "\n"))
            ('done
             (if (null notes)
                 "  지적할 것이 없다고 답했습니다.\n"
               (concat
                (mapconcat (lambda (note)
                             (prog1 (writing-tutor-panel--item note mode n locate-fn)
                               (setq n (1+ n))))
                           notes "")
                ;; 버린 개수를 숨기면 목록이 짧아진 이유를 아무도 못 본다.
                (if (> (writing-tutor-section-dropped section) 0)
                    (propertize
                     (format "  %d개는 원문에서 확인되지 않아 버렸습니다.\n"
                             (writing-tutor-section-dropped section))
                     'face 'writing-tutor-missing)
                  "")
                ;; 받은 뒤에 사람이 토글했으면 그렇다고 말한다 -- 안 그러면
                ;; "왜 대안이 안 나오지" 하며 옛 결과를 들여다보게 된다.
                (if (eq (writing-tutor-section-suggest section)
                        (writing-tutor-prompt-effective-suggest mode))
                    ""
                  (propertize
                   (format "  이 결과는 %s 받았습니다 -- %s 로 다시 부르세요.\n"
                           (if (writing-tutor-section-suggest section)
                               "대안까지" "대안 없이")
                           (if (eq mode 'point) "P" "g"))
                   'face 'writing-tutor-missing)))))
            (_ "\n"))))
    (cons (concat (propertize (format "■ %s" (writing-tutor-prompt-label mode))
                              'face 'writing-tutor-heading)
                  (if (and (eq (writing-tutor-section-status section) 'done) notes)
                      (format " (%d)" (length notes))
                    "")
                  "\n" body "\n")
          n)))

(defun writing-tutor-panel-render (title sections locate-fn)
  "TITLE 과 SECTIONS 로 첨삭 창 내용을 그린다.
SECTIONS 는 ((MODE . SECTION) …) 이고 그 순서대로 그린다.
LOCATE-FN 은 인용을 받아 줄 번호나 nil 을 돌려준다."
  (let ((index 0) (out nil))
    (dolist (cell sections)
      (let ((r (writing-tutor-panel--section (car cell) (cdr cell) index locate-fn)))
        (push (car r) out)
        (setq index (cdr r))))
    (concat (propertize (concat title "\n") 'face 'bold)
            (propertize (format "%s · %s · %s\n\n"
                                writing-tutor-model
                                (writing-tutor-panel--suggest-label)
                                writing-tutor-panel--keys)
                        'face 'writing-tutor-missing)
            (apply #'concat (nreverse out)))))

;;;; 상태

(defvar-local writing-tutor-panel--source nil
  "패널 버퍼에서, 이 패널이 보는 본문 버퍼.")

(defvar-local writing-tutor-panel--target nil
  "패널 버퍼에서, 마지막으로 첨삭한 대상.")

(defvar-local writing-tutor-panel--sections nil
  "패널 버퍼에서, ((MODE . SECTION) …).  `writing-tutor-prompt-modes' 순서.")

(defvar-local writing-tutor-panel--panel nil
  "본문 버퍼에서, 이 버퍼에 딸린 패널 버퍼.")

;;;; overlay

(defun writing-tutor-panel-clear-overlays (buffer)
  "BUFFER 에서 이 패키지가 만든 overlay 만 지운다."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (dolist (o (overlays-in (point-min) (point-max)))
        (when (overlay-get o 'writing-tutor) (delete-overlay o))))))

(defconst writing-tutor-panel--priority 100
  "인용 강조의 우선순위.  지금 고른 항목은 이보다 위다.

**우선순위가 없으면 지금 고른 항목의 강조가 다른 항목 밑에 깔린다.**  인용은
겹친다 -- 세 모드가 같은 문장을 짚거나, 버리기가 짚은 두 낱말이 지적이 짚은
문장 안에 들어 있는 식이다.  겹친 자리에서 우선순위가 같으면 어느 쪽이 보일지는
정해져 있지 않고, 실측에서 12개 중 5개가 가려졌다 -- 사람에게는 \"눌렀는데
하이라이트가 안 된다\" 로 보인다.")

(defun writing-tutor-panel--overlay (beg end current)
  "BEG 와 END 사이에 강조 overlay 를 만든다.  CURRENT 면 더 진하게."
  (let ((o (make-overlay beg end nil t nil)))
    (overlay-put o 'writing-tutor t)
    (overlay-put o 'face (if current 'writing-tutor-highlight-current
                           'writing-tutor-highlight))
    (overlay-put o 'priority (if current (1+ writing-tutor-panel--priority)
                               writing-tutor-panel--priority))
    ;; 그 구간이 지워지면 overlay 도 사라진다 -- 사람이 고친 자리를 붙들지 않는다.
    (overlay-put o 'evaporate t)
    o))

;;;; 패널 버퍼

(defvar writing-tutor-panel-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "n") #'writing-tutor-panel-next)
    (define-key map (kbd "p") #'writing-tutor-panel-previous)
    (define-key map (kbd "RET") #'writing-tutor-panel-goto)
    (define-key map [mouse-1] #'writing-tutor-panel-goto-mouse)
    (define-key map (kbd "c") #'writing-tutor-panel-ask-cut)
    ;; 지적이 대문자인 것은 `p' 가 이미 "이전 항목"이기 때문이다.
    (define-key map (kbd "P") #'writing-tutor-panel-ask-point)
    (define-key map (kbd "a") #'writing-tutor-panel-ask-question)
    (define-key map (kbd "A") #'writing-tutor-panel-ask-all)
    (define-key map (kbd "g") #'writing-tutor-panel-again)
    (define-key map (kbd "s") #'writing-tutor-toggle-suggest)
    (define-key map (kbd "q") #'writing-tutor-panel-quit)
    map)
  "`writing-tutor-panel-mode' 의 키맵.")

(define-derived-mode writing-tutor-panel-mode special-mode "첨삭"
  "첨삭 결과를 보는 모드.  본문은 여기서 절대 고쳐지지 않는다.

\\{writing-tutor-panel-mode-map}"
  (setq-local truncate-lines nil))

(defun writing-tutor-panel-buffer (source)
  "SOURCE 에 딸린 패널 버퍼.  없으면 만든다."
  (with-current-buffer source
    (unless (buffer-live-p writing-tutor-panel--panel)
      (let ((panel (get-buffer-create
                    (format "*writing-tutor: %s*" (buffer-name source))))
            (src source))
        (with-current-buffer panel
          (unless (eq major-mode 'writing-tutor-panel-mode)
            (writing-tutor-panel-mode))
          (setq writing-tutor-panel--source src)
          (setq writing-tutor-panel--sections
                (mapcar (lambda (m) (cons m (make-writing-tutor-section)))
                        writing-tutor-prompt-modes)))
        (setq writing-tutor-panel--panel panel)))
    writing-tutor-panel--panel))

;;;; 렌더 배선

(defun writing-tutor-panel--range (target)
  "TARGET 의 (BEG . END) 를 지금 버퍼 크기에 맞춰 자른 것.

본문이 짧아졌을 수 있다 -- 잡아 둔 END 를 그대로 쓰면 `re-search-forward' 가
범위 오류로 죽는다."
  (cons (min (writing-tutor-target-beg target) (point-max))
        (min (writing-tutor-target-end target) (point-max))))

(defun writing-tutor-panel--locate (target excerpt)
  "TARGET 범위 안에서 EXCERPT 를 찾는다.  (START . END) 또는 nil."
  (let ((buf (writing-tutor-target-buffer target)))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (let ((r (writing-tutor-panel--range target)))
          (writing-tutor-quote-locate excerpt (car r) (cdr r)))))))

(defun writing-tutor-panel--locate-fn (target)
  "TARGET 범위 안에서 인용의 줄 번호를 알려 주는 함수."
  (lambda (excerpt)
    (when-let* ((loc (writing-tutor-panel--locate target excerpt)))
      (with-current-buffer (writing-tutor-target-buffer target)
        (writing-tutor-quote-line (car loc))))))

(defun writing-tutor-panel--title (target)
  "TARGET 을 한 줄로 소개한다."
  (if target
      (format "글: %s (%s · %d자)"
              (buffer-name (writing-tutor-target-buffer target))
              (writing-tutor-target-kind-label (writing-tutor-target-kind target))
              (writing-tutor-target-visible-chars (writing-tutor-target-text target)))
    "글: --"))

(defun writing-tutor-panel-refresh (panel)
  "PANEL 을 다시 그린다.  보고 있던 항목을 그대로 붙든다."
  (when (buffer-live-p panel)
    (with-current-buffer panel
      (let* ((keep (plist-get (get-text-property (point) 'writing-tutor-item) :index))
             (target writing-tutor-panel--target)
             (inhibit-read-only t))
        (erase-buffer)
        (insert (writing-tutor-panel-render
                 (writing-tutor-panel--title target)
                 writing-tutor-panel--sections
                 (if target (writing-tutor-panel--locate-fn target) (lambda (_) nil))))
        (goto-char (point-min))
        (when keep (writing-tutor-panel--goto-index keep))
        (set-buffer-modified-p nil)))))

(defun writing-tutor-panel--reset-sections ()
  "구획을 전부 idle 로 되돌린다.  패널 버퍼에서 부른다."
  (setq writing-tutor-panel--sections
        (mapcar (lambda (m) (cons m (make-writing-tutor-section)))
                writing-tutor-prompt-modes)))

(defun writing-tutor-panel-set-target (panel target)
  "PANEL 이 볼 대상을 TARGET 으로 바꾼다.

대상이 달라지면 옛 결과를 버린다.  남겨 두면 다른 문단의 지적이 지금 문단의
줄 번호를 달고 나타나고, 눌러도 새 범위 안에 없는 인용을 찾다가 흐려진다 --
사람은 그것을 \"내가 이미 고쳤나?\" 로 읽는다."
  (when (buffer-live-p panel)
    (with-current-buffer panel
      (let ((old writing-tutor-panel--target))
        (unless (and old (equal (writing-tutor-target-id old)
                                (writing-tutor-target-id target)))
          (writing-tutor-panel-clear-overlays (writing-tutor-target-buffer target))
          (when old
            (writing-tutor-panel-clear-overlays (writing-tutor-target-buffer old)))
          (writing-tutor-panel--reset-sections)))
      (setq writing-tutor-panel--target target))))

(defun writing-tutor-panel-open (target)
  "TARGET 의 패널을 띄우고 돌려준다.  **부르지 않는다.**

무엇을 받을지는 패널 안에서 고른다.  여는 즉시 부르면 \"지금 뭘 받을지\" 를
정할 자리가 없고, 창만 보려던 사람도 값을 치른다."
  (let ((panel (writing-tutor-panel-buffer (writing-tutor-target-buffer target))))
    (writing-tutor-panel-set-target panel target)
    (writing-tutor-panel-refresh panel)
    (display-buffer panel (cons #'display-buffer-in-side-window
                                (writing-tutor-panel-display-alist)))
    panel))

;;;; 호출

(defun writing-tutor-panel--set-section (panel mode section)
  "PANEL 의 MODE 구획을 SECTION 으로 바꾸고 다시 그린다."
  (when (buffer-live-p panel)
    (with-current-buffer panel
      (setf (alist-get mode writing-tutor-panel--sections) section))
    (writing-tutor-panel-refresh panel)))

(defun writing-tutor-panel-run (target mode &optional force)
  "TARGET 의 MODE 첨삭을 부르고 패널을 갱신한다.  FORCE 면 캐시를 건너뛴다."
  (let ((panel (writing-tutor-panel-buffer (writing-tutor-target-buffer target))))
    (writing-tutor-panel-set-target panel target)
    (writing-tutor-panel--set-section
     panel mode (make-writing-tutor-section :status 'loading))
    (writing-tutor-core-request
     target mode
     (lambda (section) (writing-tutor-panel--set-section panel mode section))
     force)))

(defun writing-tutor-panel--current-target ()
  "이 패널이 보고 있는 대상.  없으면 `user-error'."
  (or writing-tutor-panel--target (user-error "먼저 첨삭할 대상을 정해 주세요")))

(defun writing-tutor-panel-ask (mode)
  "이 패널의 대상에 MODE 를 건다."
  (interactive (list (intern (completing-read "모드: " writing-tutor-prompt-modes
                                              nil t))))
  (writing-tutor-panel-run (writing-tutor-panel--current-target) mode))

(defun writing-tutor-panel-ask-cut ()
  "버리기를 건다."
  (interactive)
  (writing-tutor-panel-ask 'cut))

(defun writing-tutor-panel-ask-point ()
  "지적을 건다."
  (interactive)
  (writing-tutor-panel-ask 'point))

(defun writing-tutor-panel-ask-question ()
  "질문을 건다."
  (interactive)
  (writing-tutor-panel-ask 'ask))

(defun writing-tutor-panel-ask-all ()
  "세 모드를 동시에 건다."
  (interactive)
  (let ((target (writing-tutor-panel--current-target)))
    (dolist (mode writing-tutor-prompt-modes)
      (writing-tutor-panel-run target mode))))

;;;###autoload
(defun writing-tutor-toggle-suggest ()
  "지적에 고쳐 쓴 문장(대안)까지 받을지 뒤집는다.  새 설정을 돌려준다.

**저절로 다시 부르지 않는다** -- 값을 치르는 일이다.  이미 받아 둔 구획은
어떤 설정으로 받았는지 화면이 말해 준다."
  (interactive)
  (setq writing-tutor-suggest (not writing-tutor-suggest))
  (dolist (b (buffer-list))
    (when (eq (buffer-local-value 'major-mode b) 'writing-tutor-panel-mode)
      (writing-tutor-panel-refresh b)))
  (message "%s -- 지적을 다시 부르면 반영됩니다 (P)"
           (writing-tutor-panel--suggest-label))
  writing-tutor-suggest)

(defun writing-tutor-panel-again ()
  "이미 부른 적 있는 구획만 캐시를 무시하고 다시 부른다."
  (interactive)
  (let ((target (writing-tutor-panel--current-target))
        (modes (mapcar #'car (seq-remove
                              (lambda (c) (eq (writing-tutor-section-status (cdr c))
                                              'idle))
                              writing-tutor-panel--sections))))
    (dolist (mode modes)
      (writing-tutor-panel-run target mode t))))

;;;; 이동

(defun writing-tutor-panel--goto-index (index)
  "패널에서 INDEX 항목의 첫 자리로 point 를 옮긴다.  찾으면 non-nil."
  (let ((pos (point-min)) (found nil))
    (while (and (not found) pos (< pos (point-max)))
      (let ((p (get-text-property pos 'writing-tutor-item)))
        (if (and p (= (plist-get p :index) index))
            (setq found pos)
          (setq pos (next-single-property-change pos 'writing-tutor-item)))))
    (when found (goto-char found) t)))

(defun writing-tutor-panel--step (delta)
  "DELTA 만큼 떨어진 항목으로 옮기고 본문도 따라 옮긴다."
  (let* ((cur (plist-get (get-text-property (point) 'writing-tutor-item) :index))
         (next (if cur (+ cur delta) 0)))
    (when (and (>= next 0) (writing-tutor-panel--goto-index next))
      (writing-tutor-panel-goto))))

(defun writing-tutor-panel-next ()
  "다음 항목으로.  구획을 넘어 이어진다."
  (interactive)
  (writing-tutor-panel--step 1))

(defun writing-tutor-panel-previous ()
  "이전 항목으로."
  (interactive)
  (writing-tutor-panel--step -1))

(defun writing-tutor-panel--paint (buffer target current-index)
  "BUFFER 에 모든 인용의 overlay 를 다시 그린다.
CURRENT-INDEX 항목만 진하게.  패널 버퍼에서 부른다."
  (let ((sections writing-tutor-panel--sections))
    (writing-tutor-panel-clear-overlays buffer)
    (with-current-buffer buffer
      (let ((i 0))
        (dolist (cell sections)
          (dolist (note (writing-tutor-section-notes (cdr cell)))
            (when-let* ((loc (writing-tutor-panel--locate
                              target (writing-tutor-note-excerpt note))))
              (let ((o (writing-tutor-panel--overlay
                        (car loc) (cdr loc) (eql i current-index))))
                (overlay-put o 'writing-tutor-index i)))
            (setq i (1+ i))))))))

(defun writing-tutor-panel-goto ()
  "point 가 놓인 항목의 인용으로 본문을 옮긴다.

**본문을 고치지 않는다.**  여기서 하는 일은 overlay 와 `goto-char' 뿐이다."
  (interactive)
  (let* ((item (get-text-property (point) 'writing-tutor-item))
         (target writing-tutor-panel--target))
    (unless item (user-error "항목 위가 아닙니다"))
    (unless target (user-error "대상이 없습니다"))
    (let ((buf (writing-tutor-target-buffer target))
          (excerpt (plist-get item :excerpt)))
      (unless (buffer-live-p buf) (user-error "본문 버퍼가 사라졌습니다"))
      (let ((loc (writing-tutor-panel--locate target excerpt)))
        (if (null loc)
            ;; 오류가 아니다 -- 사람이 그 사이에 그 부분을 고쳤다는 뜻이다.
            (message "본문에서 찾지 못했습니다 -- 이미 고치셨나요?")
          (writing-tutor-panel--paint buf target (plist-get item :index))
          (let ((win (get-buffer-window buf)))
            (if win
                (with-selected-window win
                  (goto-char (car loc))
                  (recenter))
              (with-current-buffer buf (goto-char (car loc))))))))))

(defun writing-tutor-panel-goto-mouse (event)
  "마우스 EVENT 로 항목을 고른다."
  (interactive "e")
  (mouse-set-point event)
  (writing-tutor-panel-goto))

(defun writing-tutor-panel-index-at (pos)
  "POS 를 덮는 인용 중 **가장 좁은** 것의 순번.  없으면 nil.

인용은 겹친다 -- 버리기가 짚은 두 낱말이 지적이 짚은 문장 안에 들어 있는 식이고,
세 모드를 다 부르면 흔한 일이다.  `overlays-at' 의 차례는 정해져 있지 않으므로
첫 번째를 그냥 쓰면 커서를 같은 자리에 두어도 갈 때마다 다른 항목으로 간다.

가장 좁은 것이 그 자리를 가장 정확히 가리키는 항목이다.  넓이가 같으면 목록에서
앞선 것을 고른다 -- 무엇을 고르든 **늘 같은 것**을 골라야 한다."
  (let ((best nil) (best-width nil))
    (dolist (o (overlays-at pos))
      (let ((i (overlay-get o 'writing-tutor-index)))
        (when i
          (let ((w (- (overlay-end o) (overlay-start o))))
            (when (or (null best-width)
                      (< w best-width)
                      (and (= w best-width) (< i best)))
              (setq best i best-width w))))))
    best))

(defun writing-tutor-panel-sync-from-source ()
  "본문의 커서가 인용 안에 있으면 패널의 그 항목으로 point 를 옮긴다.

overlay 가 없으면 즉시 돌아간다 -- 평소 타자에는 비용이 없다."
  (let ((panel writing-tutor-panel--panel))
    (when (buffer-live-p panel)
      (let ((idx (writing-tutor-panel-index-at (point))))
        (when idx
          (with-current-buffer panel
            (when (writing-tutor-panel--goto-index idx)
              (when-let* ((win (get-buffer-window panel)))
                (set-window-point win (point))))))))))

(defun writing-tutor-panel-quit ()
  "패널을 닫고 본문의 강조를 지운다."
  (interactive)
  (let ((source writing-tutor-panel--source))
    (writing-tutor-panel-clear-overlays source)
    (quit-window)))

(provide 'writing-tutor-panel)
;;; writing-tutor-panel.el ends here
