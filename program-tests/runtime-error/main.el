;;; main.el --- A program for bin/run-program-tests.sh  -*- lexical-binding: t; -*-

(require 'maze)

(defun inner (steps)
  (move)
  (car steps))

(defun outer ()
  (inner 5))

(outer)
