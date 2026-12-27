;;; main.el --- A program that does not compile  -*- lexical-binding: t; -*-

(princ "This line is fine.\n")
(let ((taken 0) . 2)
  (princ taken))
