;;; main.el --- A program for bin/run-program-tests.sh  -*- lexical-binding: t; -*-

(require 'maze)

(move)
(defun walk (steps)
  (dotimes (_ steps)
    (move))

(walk 2)
