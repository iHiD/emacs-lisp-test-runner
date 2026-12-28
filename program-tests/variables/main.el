;;; main.el --- A program for bin/run-program-tests.sh  -*- lexical-binding: t; -*-

(require 'maze)

(defun walk (steps)
  (dotimes (_ steps)
    (move))
  steps)

(let ((walked (+ (walk 1) (walk 0)))
      (seen (make-hash-table)))
  (puthash 'walls 2 seen)
  (setq walked (* walked 10))
  (turn-left) (walk 1) (turn-left))
