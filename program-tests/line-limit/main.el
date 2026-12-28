;;; main.el --- A program for bin/run-program-tests.sh  -*- lexical-binding: t; -*-

(require 'maze)

(let ((count 0))
  (while (< count 20000)
    (setq count (1+ count)))
  (move)
  (princ count))
