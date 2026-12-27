;;; main.el --- A program for bin/run-program-tests.sh  -*- lexical-binding: t; -*-

(require 'maze)

(defun walk (steps)
  (dotimes (_ steps)
    (move)))

(walk 2)
(turn-left)
(when (can-move-p)
  (princ "The way is clear.\n")
  (move))
