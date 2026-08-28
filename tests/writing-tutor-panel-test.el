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
  (make-writing-tutor-note :quote q :why w))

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
    (should (equal (plist-get (nth 0 props) :quote) "봄"))
    (should (= (plist-get (nth 0 props) :index) 0))
    (should (equal (plist-get (nth 1 props) :mode) 'ask))
    (should (= (plist-get (nth 1 props) :index) 1))))

(ert-deftest writing-tutor-panel-render/방향은-지적에서-나온다 ()
  (let ((note (make-writing-tutor-note :quote "가" :why "나" :how "주어를 하나로")))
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

(provide 'writing-tutor-panel-test)
;;; writing-tutor-panel-test.el ends here
