;;; interop.el --- Passes each call to the engine  -*- lexical-binding: t; -*-

(defvar interop--replies nil)
(defvar interop--unread "")

;; A runner that sends its own events on the calls pipe adds a function here,
;; so its events are sent before each call.
(defvar interop-before-call-hook nil)

(defun interop--text (value)
  (cond ((stringp value) value)
        ((numberp value) (number-to-string value))
        ((null value) "false")
        ((eq value t) "true")
        (t (format "%s" value))))

(defun interop--stop (code)
  ;; With no hook, nothing in the program's code runs after this.
  (let (kill-emacs-hook)
    (kill-emacs code)))

(defun interop--read-line ()
  (let (end)
    (while (and (not (setq end (string-search "\n" interop--unread)))
                (process-live-p interop--replies))
      (accept-process-output interop--replies))
    (prog1 (substring interop--unread 0 end)
      (setq interop--unread (if end (substring interop--unread (1+ end)) "")))))

(defun interop--request (name line args)
  (run-hooks 'interop-before-call-hook)
  (let ((coding-system-for-write 'utf-8-unix)
        (write-region-inhibit-fsync t))
    (write-region (concat (mapconcat #'interop--text `(,name ,line ,@args) "\t") "\n")
                  nil (getenv "INTEROP_CALLS") t 'silent))
  (let* ((reply (interop--read-line))
         (tab (string-search "\t" reply))
         (status (substring reply 0 tab)))
    (cond ((equal status "ok") (if tab (substring reply (1+ tab)) ""))
          ((equal status "done") (interop--stop 0))
          (t (interop--stop 1)))))

;; Emacs can't read a named pipe one line at a time, so `cat' reads it.
;; The first call starts `cat' and sends program_started. A runner that sends
;; its own events calls this before the program starts, so they come after it.
(defun interop-connect ()
  (unless interop--replies
    (setq interop--replies
          (make-process :name "interop" :command (list "cat" (getenv "INTEROP_REPLIES"))
                        :connection-type 'pipe :coding 'utf-8-unix :noquery t
                        :sentinel #'ignore
                        :filter (lambda (_process text)
                                  (setq interop--unread (concat interop--unread text)))))
    (interop--request "program_started" 0 nil)))

(defun interop-exec (name line &rest args)
  (interop-connect)
  (interop--request name line args))

(defun interop-call (name line returns &rest args)
  (let ((reply (apply #'interop-exec name line args)))
    (pcase returns
      ('number (string-to-number reply))
      ('boolean (equal reply "true"))
      ('string reply))))

;; A function can't see the line of the code that called it. The byte compiler
;; reads each symbol with its position, so each of a world's functions has a
;; compiler macro that puts the line of the call into the compiled program.
(defun interop-line (form)
  (let ((name (car-safe form))
        (source (bound-and-true-p byte-compile-current-buffer)))
    (if (and (symbol-with-pos-p name) (buffer-live-p source))
        (with-current-buffer source
          (line-number-at-pos (symbol-with-pos-pos name) t))
      0)))

(defmacro interop-define-call (function name args &optional returns)
  `(progn
     (defun ,function ,args
       (interop-call ,name 0 ',returns ,@args))
     (put ',function 'compiler-macro
          (lambda (form &rest args)
            ;; A call the function itself would refuse is left for it to refuse,
            ;; and so is a call to a function of that name defined by the program.
            (if (and (= (length args) ,(length args))
                     (not (assq ',function (bound-and-true-p byte-compile-function-environment))))
                (append (list 'interop-call ,name (interop-line form) '',returns) args)
              form)))))

(provide 'interop)
