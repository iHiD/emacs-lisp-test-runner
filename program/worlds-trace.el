;;; worlds-trace.el --- Sends each line of main.el as it runs  -*- lexical-binding: t; -*-

;; The build compiles main.el a second time with this file loaded:
;;   emacs -batch -L . -l worlds-trace -f worlds-trace-compile main.el
;; and the run loads the traced copy:
;;   emacs -batch -L . -l worlds-trace -f worlds-trace-run main-traced.elc
;;
;; The byte compiler reads every symbol with its position in the file. An
;; advice wraps each top-level form in `worlds--traced', a macro that expands
;; the form one macro at a time, so it still sees the position of each head
;; symbol, and puts a call in front of each form that tells the run its line.

;; The run loads only what it needs, so the program runs with the same
;; libraries loaded as without the tracer.
(eval-when-compile (require 'cl-lib))

(defconst worlds--line-limit 10000)

;;;; The run

;; Each function binds these again, so the caller's line comes back when the
;; function returns. Each frame is a function's name and the line it was called from.
(defvar worlds--line 0)
(defvar worlds--frames nil)

(defvar worlds--events nil)
(defvar worlds--lines-run 0)
(defvar worlds--tracing t)

(defun worlds--escape (text)
  (replace-regexp-in-string
   "[\t\n\r\\]" (lambda (c) (pcase c ("\t" "\\t") ("\n" "\\n") ("\r" "\\r") (_ "\\\\")))
   text t t))

(defun worlds--queue (fields)
  (push (concat (mapconcat (lambda (field) (worlds--escape (format "%s" field))) fields "\t") "\n")
        worlds--events))

(defun worlds--send (&rest fields)
  (worlds--flush-stdout)
  (worlds--queue fields))

;; The events wait in a list until the next call, or the end of the run.
(defun worlds--flush ()
  (worlds--flush-stdout)
  (when worlds--events
    (when (getenv "INTEROP_CALLS")
      (let ((coding-system-for-write 'utf-8-unix)
            (write-region-inhibit-fsync t))
        (write-region (apply #'concat (nreverse worlds--events)) nil
                      (getenv "INTEROP_CALLS") t 'silent)))
    (setq worlds--events nil)))

(defun worlds--value (value)
  (if (and (functionp value) (not (symbolp value)))
      "#<function>"
    (let ((print-length 50) (print-level 6))
      (prin1-to-string value))))

;; FIRST is true for the first form on the line, so each pass of a loop
;; announces the line again.
(defun worlds--at (line first)
  (when (and worlds--tracing (or first (not (eql line worlds--line))))
    (if (< worlds--lines-run worlds--line-limit)
        (progn (setq worlds--lines-run (1+ worlds--lines-run))
               (worlds--send "@line_started" line))
      (setq worlds--tracing nil)
      (worlds--send "@lines_stopped" line)))
  (setq worlds--line line))

(defun worlds--changed (line &rest names-and-values)
  (when worlds--tracing
    (while names-and-values
      (worlds--send "@variable_changed" line (pop names-and-values)
                    (worlds--value (pop names-and-values))))))

;; The run makes `standard-output' this function, so Emacs calls it with each
;; character that `princ', `print', `prin1', `terpri' and `pp' print. The
;; text waits until the line changes or another event is sent.
(defvar worlds--stdout nil)
(defvar worlds--stdout-line nil)

(defun worlds--flush-stdout ()
  (when worlds--stdout
    (worlds--queue (list "@stdout_written" worlds--stdout-line (apply #'string (nreverse worlds--stdout))))
    (setq worlds--stdout nil)))

(defun worlds--stdout-char (char)
  (unless (eql worlds--stdout-line worlds--line)
    (worlds--flush-stdout)
    (setq worlds--stdout-line worlds--line))
  (push char worlds--stdout))

(defun worlds--start ()
  (setq standard-output #'worlds--stdout-char)
  (when (and (getenv "INTEROP_CALLS") (require 'interop nil t))
    (if (boundp 'interop-before-call-hook)
        (add-hook 'interop-before-call-hook #'worlds--flush)
      (advice-add 'interop--request :before (lambda (&rest _) (worlds--flush))))
    (when (fboundp 'interop-connect)
      (interop-connect)))
  (add-hook 'kill-emacs-hook #'worlds--flush))

(defun worlds-trace-run ()
  (let ((file (expand-file-name (pop command-line-args-left))))
    (worlds--start)
    (unwind-protect
        (handler-bind ((error #'worlds--runtime-error))
          (load file nil t t))
      (worlds--flush))))

;;;; The build

(defun worlds--head (form)
  (let ((head (car-safe form)))
    (and (symbolp head) (bare-symbol head))))

;; The lines that already have a form that announces them. A top-level form
;; runs once, so a line with several of them, such as (turn-left) (walk 2),
;; is announced once.
(defvar worlds--lines-seen (make-hash-table))

(defun worlds--where (form)
  "The line of FORM's head symbol if it was read from the file, and whether
FORM is the first form on that line. The walk visits a form before the forms
inside it, so a call nested in another call on its line doesn't announce
it again."
  (let ((head (car-safe form)))
    (when (and (symbol-with-pos-p head) (buffer-live-p byte-compile-current-buffer))
      (let ((line (with-current-buffer byte-compile-current-buffer
                    (line-number-at-pos (symbol-with-pos-pos head) t))))
        (cons line (unless (gethash line worlds--lines-seen)
                     (puthash line t worlds--lines-seen)))))))

;; A symbol with a position was written by the student, so the temporary
;; variables that macros make are left out.
(defun worlds--student-var-p (var)
  (and (symbol-with-pos-p var)
       (not (string-prefix-p "_" (symbol-name (bare-symbol var))))))

(defun worlds--report (line vars)
  (let (names reported)
    (dolist (var vars)
      (when (and (worlds--student-var-p var) (not (memq (bare-symbol var) names)))
        (push (bare-symbol var) names)
        (push var reported)))
    (when reported
      `((worlds--changed ,line ,@(mapcan (lambda (var) (list (symbol-name (bare-symbol var)) var))
                                         (nreverse reported)))))))

(defun worlds--wrap (where walked)
  (if where
      `(progn (worlds--at ,(car where) ,(cdr where)) ,walked)
    walked))

(defun worlds--walk-body (body line)
  (mapcar (lambda (form) (worlds--walk form line)) body))

;; A variable on a line of its own in a body, such as a function's last line
;; that gives its value, runs as a line too.
(defun worlds--walk-progn (body line)
  (mapcar (lambda (form)
            (if (and (symbol-with-pos-p form) (not (memq (bare-symbol form) '(nil t)))
                     (not (keywordp (bare-symbol form))))
                (let ((where (worlds--where (list form))))
                  (if (cdr where) (worlds--wrap where form) form))
              (worlds--walk form line)))
          body))

(defun worlds--walk-lambda (lambda line name)
  "LAMBDA is (lambda ARGS [DOC] [DECLARE] [INTERACTIVE] . BODY).
A NAME gives it a frame."
  (let* ((args (nth 1 lambda))
         (rest (nthcdr 2 lambda))
         head)
    (while (and (cdr rest)
                (or (stringp (car rest))
                    (memq (worlds--head (car rest)) '(declare interactive))))
      (push (pop rest) head))
    `(,(car lambda) ,args ,@(nreverse head)
      ,@(if name
            `((let ((worlds--line worlds--line)
                    (worlds--frames (cons (cons ,name worlds--line) worlds--frames)))
                ,@(worlds--report line (seq-remove (lambda (arg) (memq (bare-symbol arg) '(&optional &rest))) args))
                ,@(worlds--walk-progn rest line)))
          (worlds--walk-progn rest line)))))

;; The place a `setf' or `push' changes, such as (gethash key table), belongs
;; to a variable. This is the argument that holds it, for each kind of place.
(defconst worlds--place-holders
  '((car . 1) (cdr . 1) (caar . 1) (cadr . 1) (cdar . 1) (cddr . 1) (car-safe . 1) (cdr-safe . 1)
    (aref . 1) (elt . 1) (plist-get . 1) (seq-elt . 1) (oref . 1) (slot-value . 1)
    (nth . 2) (nthcdr . 2) (gethash . 2) (alist-get . 2)))

(defun worlds--place-var (place)
  (while (and (consp place) (symbolp (car place))
              (assq (bare-symbol (car place)) worlds--place-holders))
    (setq place (nth (cdr (assq (bare-symbol (car place)) worlds--place-holders)) place)))
  (and (symbolp place) place))

(defun worlds--changed-places (head form)
  "The variables whose contents the macro call FORM changes through a place."
  (let ((places (pcase head
                  ((or 'setf 'cl-psetf)
                   (cl-loop for (place _value) on (cdr form) by #'cddr collect place))
                  ((or 'push 'cl-pushnew) (list (nth 2 form)))
                  ((or 'pop 'cl-incf 'cl-decf 'incf 'decf 'cl-callf 'setf-default) (list (nth 1 form))))))
    (delq nil (mapcar (lambda (place) (and (consp place) (worlds--place-var place))) places))))

;; These functions change what their first argument holds.
(defconst worlds--changing-functions '((puthash . 3) (aset . 1) (setcar . 1) (setcdr . 1)))

(defun worlds--walk-call (form line)
  (let* ((walked (cons (car form) (worlds--walk-body (cdr form) line)))
         (head (bare-symbol (car form)))
         (holder (cdr (assq head worlds--changing-functions)))
         (var (and holder (nth holder form)))
         (quoted (and (memq head '(set set-default))
                      (eq (worlds--head (nth 1 form)) 'quote)
                      (nth 1 (nth 1 form))))
         (report (worlds--report line (list (if (symbolp var) var quoted)))))
    (if report `(prog1 ,walked ,@report) walked)))

(defun worlds--sets-p (var form)
  "Whether FORM has a `setq' of VAR, which reports VAR itself."
  (and (consp form)
       (or (and (eq (worlds--head form) 'setq)
                (memq (bare-symbol var) (mapcar (lambda (x) (and (symbolp x) (bare-symbol x))) (cdr form))))
           (let (found)
             (while (and (consp form) (not found))
               (setq found (worlds--sets-p var (pop form))))
             found))))

(defun worlds--walk-macro (form head line where)
  (let ((expanded (macroexpand-1 form macroexpand-all-environment)))
    (if (eq expanded form)
        (worlds--walk-call form line)
      (let ((walked (worlds--walk expanded line))
            (report (and where
                         (worlds--report line (seq-remove (lambda (var) (worlds--sets-p var expanded))
                                                          (worlds--changed-places head form))))))
        (if report `(prog1 ,walked ,@report) walked)))))

(defun worlds--walk-let (form line where)
  ;; A macro's own `let', such as the one `cl-loop' makes, can bind a student's
  ;; variable to nil before its first value, so that binding isn't reported.
  (let* ((bindings (mapcar (lambda (binding)
                             (if (consp binding)
                                 (cons (car binding) (worlds--walk-body (cdr binding) line))
                               binding))
                           (nth 1 form)))
         (reported (seq-remove (lambda (binding)
                                   (and (not where) (or (symbolp binding) (null (cadr binding)))))
                                 bindings)))
    `(,(car form) ,bindings
      ,@(worlds--report line (mapcar (lambda (binding) (if (consp binding) (car binding) binding)) reported))
      ,@(worlds--walk-progn (nthcdr 2 form) line))))

(defun worlds--walk (form line)
  "Add line and variable calls to FORM. LINE is the line of the nearest form
around it that was read from the file."
  (if (not (and (consp form) (symbolp (car form))))
      form
    (let* ((where (worlds--where form))
           (line (if where (car where) line))
           (head (bare-symbol (car form))))
      (pcase head
        ((or 'quote 'interactive 'declare) form)
        ('function
         (if (eq (worlds--head (nth 1 form)) 'lambda)
             `(function ,(worlds--walk-lambda (nth 1 form) line nil))
           form))
        ('lambda
          (worlds--wrap where `(function ,(worlds--walk-lambda form line (and where "lambda")))))
        ('setq
         (let ((pairs (cdr form)) walked vars)
           (while pairs
             (push (pop pairs) vars)
             (push (car vars) walked)
             (push (worlds--walk (pop pairs) line) walked))
           (worlds--wrap where
                         (let ((result (make-symbol "result")))
                           `(let ((,result (setq ,@(nreverse walked))))
                              ,@(worlds--report line (nreverse vars))
                              ,result)))))
        ((or 'let 'let*) (worlds--wrap where (worlds--walk-let form line where)))
        ('cond
         (worlds--wrap where
                       `(cond ,@(mapcar (lambda (clause) (cons (worlds--walk (car clause) line) (worlds--walk-progn (cdr clause) line))) (cdr form)))))
        ('condition-case
            (worlds--wrap where
                          `(condition-case ,(nth 1 form) ,(worlds--walk (nth 2 form) line)
                             ,@(mapcar (lambda (handler) (cons (car handler) (worlds--walk-progn (cdr handler) line)))
                                       (nthcdr 3 form)))))
        ((or 'defvar 'defconst)
         ;; A progn keeps the definition at the top level, where the compiler
         ;; needs it to see that the variable is special.
         (worlds--wrap where
                       (if (cddr form)
                           `(progn (,(car form) ,(nth 1 form) ,(worlds--walk (nth 2 form) line) ,@(nthcdr 3 form))
                                   ,@(worlds--report line (list (nth 1 form)))
                                   ',(bare-symbol (nth 1 form)))
                         form)))
        ('defalias
          (let ((name (nth 1 form)) (definition (nth 2 form)))
            (worlds--wrap where
                          (if (and (eq (worlds--head definition) 'function)
                                   (eq (worlds--head (nth 1 definition)) 'lambda)
                                   (eq (worlds--head name) 'quote))
                              `(defalias ,name
                                 (function ,(worlds--walk-lambda (nth 1 definition) line
                                                                 (symbol-name (bare-symbol (nth 1 name)))))
                                 ,@(nthcdr 3 form))
                            form))))
        (_
         (cond
          ((eq head 'progn)
           (worlds--wrap where (cons (car form) (worlds--walk-progn (cdr form) line))))
          ((special-form-p head)
           ;; Every argument of the other special forms is code:
           ;; if, and, or, progn, prog1, while, catch, unwind-protect and save-*.
           (worlds--wrap where (cons (car form) (worlds--walk-body (cdr form) line))))
          ((or (macrop head) (assq head macroexpand-all-environment))
           (worlds--wrap where (worlds--walk-macro form head line where)))
          (where (worlds--wrap where (worlds--walk-call form line)))
          ;; A call made by a macro's expansion, such as the step of a `dolist',
          ;; runs on the macro's line.
          ((> line 0) `(progn (worlds--at ,line nil) ,(worlds--walk-call form line)))
          (t (worlds--walk-call form line))))))))

(defmacro worlds--traced (form)
  (worlds--walk form 0))

;; These keep their effect on the compiler by staying at the top level.
(defun worlds--wrap-toplevel (args)
  (if (memq (worlds--head (car args))
            '(require provide defmacro eval-when-compile eval-and-compile declare-function))
      args
    (cons `(worlds--traced ,(car args)) (cdr args))))

(defun worlds-trace-compile ()
  (require 'bytecomp)
  (let* ((file (pop command-line-args-left))
         (traced (concat (file-name-sans-extension file) "-traced.elc"))
         (byte-compile-dest-file-function (lambda (_) traced)))
    (advice-add 'byte-compile-toplevel-file-form :filter-args #'worlds--wrap-toplevel)
    (unless (eq (byte-compile-file file) t)
      (when (file-exists-p traced) (delete-file traced))
      (kill-emacs 1))))

;;;; Errors

(defun worlds--error-line (line)
  (if (and line (> line 0)) line ""))

;; Emacs prints the error after this, and stops. The events hold the lines,
;; so the backtrace of compiled code that Emacs would print is left out.
(defun worlds--runtime-error (err)
  (setq backtrace-on-error-noninteractive nil)
  (worlds--send "@error_raised" "runtime" (worlds--error-line worlds--line) (car err)
                (error-message-string err) "file" "main.el")
  ;; Each frame holds a function's name and the line it was called from.
  (let ((line worlds--line))
    (dolist (frame worlds--frames)
      (worlds--send "@error_frame_added" (worlds--error-line line) "main.el" (car frame))
      (setq line (cdr frame)))
    (worlds--send "@error_frame_added" (worlds--error-line line) "main.el" ""))
  (worlds--flush))

(defvar worlds--error-type nil)

(defun worlds--note-error-type (error-info &rest _)
  (setq worlds--error-type (if (consp error-info) (car error-info) 'error)))

;; The reader reports a missing bracket at the end of the file. The form that
;; it doesn't close is the first one that can't be read whole.
(defun worlds--unclosed-form ()
  (save-excursion
    (goto-char (point-min))
    (let ((done nil))
      (while (not done)
        (forward-comment (buffer-size))
        (condition-case nil
            (if (eobp) (setq done t) (forward-sexp))
          (error (setq done t))))
      (point))))

(defun worlds--compile-error (message position)
  (let* ((type worlds--error-type)
         ;; The reader names the compiler's buffer.
         (message (replace-regexp-in-string ":  \\*Compiler Input\\*\\'" "" message t t))
         (kind (if (memq type '(end-of-file invalid-read-syntax)) "syntax" "compile"))
         (file (if (stringp byte-compile-current-file) (file-name-nondirectory byte-compile-current-file) "main.el"))
         line column)
    (with-current-buffer byte-compile-current-buffer
      (save-excursion
        (goto-char (cond ((eq type 'end-of-file) (worlds--unclosed-form))
                         ((integer-or-marker-p position) (min (max position (point-min)) (point-max)))
                         (t (point-min))))
        (setq line (line-number-at-pos nil t)
              column (1+ (current-column)))))
    ;; An invalid read syntax names its own line and column.
    (when (and (eq type 'invalid-read-syntax)
               (string-match ", \\([0-9]+\\), \\([0-9]+\\)\\'" message))
      (setq line (string-to-number (match-string 1 message))
            column (string-to-number (match-string 2 message))))
    (when (getenv "INTEROP_CALLS")
      (worlds--send "@error_raised" kind line (or type "error") message "file" file
                    "start_column" column "raw" (format "%s:%d:%d: Error: %s" file line column message))
      (worlds--flush))
    (setq worlds--error-type nil)))

;; The build loads this file and calls this before it byte-compiles the
;; program, so each error the compiler shows is also sent as an event.
(defun worlds-trace-report-errors ()
  (require 'bytecomp)
  (advice-add 'byte-compile-report-error :before #'worlds--note-error-type)
  (let ((log byte-compile-log-warning-function))
    (setq byte-compile-log-warning-function
          (lambda (string position fill level)
            (funcall log string position fill level)
            (when (eq level :error)
              (worlds--compile-error string position))))))

(provide 'worlds-trace)
