;;; csv-colour.el --- Subtle per-column colouring for CSV/TSV files -*- lexical-binding: t; -*-

;; Version: 0.1
;; Package-Requires: ((emacs "27.1"))
;; Keywords: data, convenience

;;; Commentary:

;; Makes delimited text files (CSV, TSV, semicolon- or pipe-separated)
;; easier to read by giving every column a faint, distinct tint.  The tints
;; are blended from your current theme's background, so they stay subtle
;; on both light and dark themes.
;;
;; Features:
;;   - Quote-aware parsing ("a,b" is one field; "" is an escaped quote).
;;   - Automatic separator detection (, ; TAB |), overridable.
;;   - Optional visual column alignment (display only, buffer text is
;;     never modified).
;;   - Header-line showing the current column number and its header name.
;;   - Field navigation commands.
;;   - Tints follow theme changes.
;;
;; Usage:
;;
;;   (require 'csv-colour)                       ; or use-package / load-file
;;   (add-to-list 'auto-mode-alist '("\\.[ct]sv\\'" . csv-colour-mode))
;;
;; `csv-colour-mode' is a standalone major mode.  If you prefer to keep
;; another mode (e.g. `csv-mode'), enable the minor mode instead:
;;
;;   (add-hook 'csv-mode-hook #'csv-colour-columns-mode)
;;
;; Keys (both modes):
;;   C-c C-f / C-c C-b   next / previous field
;;   C-c C-a             toggle visual alignment
;;   C-c C-s             set separator character
;;   C-c C-r             refresh (recompute colours and widths)
;;
;; Make it more or less subtle with `csv-colour-background-strength'
;; (default 0.10), or switch `csv-colour-style' to `foreground' or `both'.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'seq)
(require 'subr-x)

;;;; Customisation

(defgroup csv-colour nil
  "Subtle column colouring for CSV-like files."
  :group 'data
  :prefix "csv-colour-")

(defcustom csv-colour-style 'background
  "How columns are tinted."
  :type '(choice (const :tag "Background tint" background)
                 (const :tag "Foreground tint" foreground)
                 (const :tag "Both" both)))

(defcustom csv-colour-background-strength 0.10
  "How strongly column colours are blended into the background (0.0-1.0).
Small values (0.06-0.14) give a subtle result."
  :type 'float)

(defcustom csv-colour-foreground-strength 0.45
  "How strongly column colours are blended into the text colour (0.0-1.0).
Only used when `csv-colour-style' is `foreground' or `both'."
  :type 'float)

(defcustom csv-colour-palette-size 6
  "Number of distinct column colours before the pattern repeats.
Ignored when `csv-colour-palette' is set."
  :type 'integer)

(defcustom csv-colour-palette nil
  "Optional list of colour names/hex strings to use instead of auto hues."
  :type '(repeat color))

(defcustom csv-colour-header-bold t
  "Non-nil means render the first line in bold."
  :type 'boolean)

(defcustom csv-colour-header-info t
  "Non-nil means show the current column and its name in the header line."
  :type 'boolean)

(defcustom csv-colour-align nil
  "Non-nil means visually align columns (display only; text is unchanged)."
  :type 'boolean)

(defcustom csv-colour-align-padding 2
  "Spaces between columns when `csv-colour-align' is on."
  :type 'integer)

(defcustom csv-colour-align-max-width 60
  "Columns are never padded wider than this when aligning."
  :type 'integer)

(defcustom csv-colour-align-sample-rows 2000
  "Number of rows scanned from the top to measure column widths."
  :type 'integer)

(defface csv-colour-separator
  '((t :inherit shadow))
  "Face for the separator characters.")

(defface csv-colour-header
  '((t :weight bold))
  "Face added to the first (header) line.")

;;;; State

(defvar csv-colour--faces nil
  "Vector of anonymous face specs, one per palette slot.")

(defvar-local csv-colour-separator nil
  "Separator character for this buffer (nil means auto-detect).")

(defvar-local csv-colour--widths nil
  "Vector of column widths used for visual alignment.")

(defvar-local csv-colour--ppss nil
  "Non-nil if the buffer's syntax table treats double quotes as strings.")

(defvar-local csv-colour--old-header-line nil)

(defvar csv-colour--header-line '(:eval (csv-colour--header-info)))

(make-variable-buffer-local 'csv-colour-align)

;;;; Colour computation

(defun csv-colour--base-color (which)
  "Return the default background (WHICH = `background') or foreground colour."
  (let* ((c (if (eq which 'background)
                (face-background 'default nil t)
              (face-foreground 'default nil t)))
         (dark (eq (frame-parameter nil 'background-mode) 'dark)))
    (if (and (stringp c) (color-name-to-rgb c))
        c
      (if (eq (eq which 'background) dark) "#000000" "#ffffff"))))

(defun csv-colour--blend (base tint alpha)
  "Blend TINT into BASE by ALPHA (0-1); return a #rrggbb string."
  (apply #'color-rgb-to-hex
         (append (cl-mapcar (lambda (b tt) (+ (* (- 1 alpha) b) (* alpha tt)))
                            (color-name-to-rgb base)
                            (color-name-to-rgb tint))
                 '(2))))

;;;###autoload
(defun csv-colour-refresh-faces ()
  "Recompute column colours from the current theme and customisations."
  (interactive)
  (let* ((bg (csv-colour--base-color 'background))
         (fg (csv-colour--base-color 'foreground))
         (n (if csv-colour-palette
                (length csv-colour-palette)
              (max 2 csv-colour-palette-size)))
         (faces (make-vector n nil)))
    (dotimes (i n)
      (let ((tint (if csv-colour-palette
                      (nth i csv-colour-palette)
                    (apply #'color-rgb-to-hex
                           (append (color-hsl-to-rgb (/ (float i) n) 0.65 0.5)
                                   '(2))))))
        (aset faces i
              (append
               (when (memq csv-colour-style '(background both))
                 (list :background
                       (csv-colour--blend bg tint csv-colour-background-strength)))
               (when (memq csv-colour-style '(foreground both))
                 (list :foreground
                       (csv-colour--blend fg tint csv-colour-foreground-strength)))))))
    (setq csv-colour--faces faces)))

;;;; Parsing

(defun csv-colour--fields (bol eol sep)
  "Return a list of (BEG . END) field bounds between BOL and EOL.
SEP is the separator character.  Double quotes protect separators."
  (save-excursion
    (goto-char bol)
    (let ((out-set (concat "^\"\\" (string sep)))
          (beg bol)
          in-q fields)
      (while (progn (skip-chars-forward (if in-q "^\"" out-set) eol)
                    (< (point) eol))
        (if (eq (char-after) ?\")
            (setq in-q (not in-q))
          (push (cons beg (point)) fields)
          (setq beg (1+ (point))))
        (forward-char 1))
      (push (cons beg eol) fields)
      (nreverse fields))))

(defun csv-colour--guess-separator ()
  "Guess the separator from the first line of the buffer."
  (if (and buffer-file-name (string-match-p "\\.tsv\\'" buffer-file-name))
      ?\t
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (let ((bol (line-beginning-position))
              (eol (line-end-position))
              (best ?,) (best-n 1))
          (dolist (c '(?, ?\t ?\; ?|))
            (let ((n (length (csv-colour--fields bol eol c))))
              (when (> n best-n)
                (setq best c best-n n))))
          best)))))

(defun csv-colour--in-string-p (pos)
  "Non-nil if POS lies inside a multi-line quoted field."
  (and csv-colour--ppss (nth 3 (syntax-ppss pos))))

;;;; Alignment

(defun csv-colour--compute-widths ()
  "Measure column widths from the top of the buffer."
  (let ((sep csv-colour-separator)
        (widths nil)
        (rows 0))
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (while (and (not (eobp)) (< rows csv-colour-align-sample-rows))
          (let ((bol (line-beginning-position))
                (eol (line-end-position))
                (i 0))
            (unless (csv-colour--in-string-p bol)
              (dolist (f (csv-colour--fields bol eol sep))
                (let ((w (min csv-colour-align-max-width
                              (string-width
                               (buffer-substring-no-properties (car f) (cdr f))))))
                  (if (< i (length widths))
                      (setcar (nthcdr i widths) (max w (nth i widths)))
                    (setq widths (nconc widths (list w)))))
                (setq i (1+ i)))))
          (setq rows (1+ rows))
          (forward-line 1))))
    (setq csv-colour--widths (vconcat widths))))

;;;; Fontification

(defun csv-colour--fontify-line (bol eol)
  "Apply column faces to the line from BOL to EOL."
  (let* ((fields (csv-colour--fields bol eol csv-colour-separator))
         (faces csv-colour--faces)
         (n (length faces))
         (widths csv-colour--widths)
         (align (and csv-colour-align widths))
         (acc 0)
         (i 0))
    (dolist (f fields)
      (let ((end (cdr f)))
        (if (< end eol)
            (progn
              ;; Tint the field and its trailing separator so stripes are
              ;; continuous, even across empty fields.
              (add-face-text-property (car f) (1+ end) (aref faces (% i n)))
              (add-face-text-property end (1+ end) 'csv-colour-separator)
              (when align
                (setq acc (+ acc
                             (if (< i (length widths)) (aref widths i) 8)
                             csv-colour-align-padding))
                (put-text-property end (1+ end) 'display
                                   `(space :align-to ,acc))))
          (when (< (car f) end)
            (add-face-text-property (car f) end (aref faces (% i n))))))
      (setq i (1+ i)))
    (when (and csv-colour-header-bold (= bol (point-min)))
      (add-face-text-property bol eol 'csv-colour-header))))

(defun csv-colour--fontify (limit)
  "Font-lock matcher: colour every line from point to LIMIT.
Always returns nil; it applies faces directly."
  (unless csv-colour--faces (csv-colour-refresh-faces))
  (while (< (point) limit)
    (let ((bol (line-beginning-position))
          (eol (line-end-position)))
      (unless (csv-colour--in-string-p bol)
        (csv-colour--fontify-line bol eol)))
    (forward-line 1))
  nil)

(defvar csv-colour--keywords '((csv-colour--fontify)))

;;;; Header-line info

(defun csv-colour--column-name (i)
  "Return the header name of column I (0-based), or nil."
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (let ((f (nth i (csv-colour--fields (point) (line-end-position)
                                         csv-colour-separator))))
        (when f
          (string-trim (buffer-substring-no-properties (car f) (cdr f))
                       "[ \t\"]+" "[ \t\"]+"))))))

(defun csv-colour--header-info ()
  "Return a header-line string for the field at point."
  (condition-case nil
      (let* ((pt (point))
             (fields (csv-colour--fields (line-beginning-position)
                                        (line-end-position)
                                        csv-colour-separator))
             (i (or (cl-position-if (lambda (f) (<= (car f) pt (cdr f))) fields)
                    0))
             (name (csv-colour--column-name i))
             (faces csv-colour--faces))
        (concat
         (propertize (format " col %d/%d " (1+ i) (length fields))
                     'face (list (if faces (aref faces (% i (length faces))) 'default)
                                 'bold))
         (when (and name (not (string-empty-p name)))
           (concat " " name))))
    (error "")))

;;;; Commands

(defun csv-colour-forward-field (&optional n)
  "Move to the start of the next field, N times."
  (interactive "p")
  (setq n (or n 1))
  (if (< n 0)
      (csv-colour-backward-field (- n))
    (dotimes (_ n)
      (let ((next (seq-find (lambda (s) (> s (point)))
                            (mapcar #'car
                                    (csv-colour--fields (line-beginning-position)
                                                       (line-end-position)
                                                       csv-colour-separator)))))
        (if next (goto-char next) (forward-line 1))))))

(defun csv-colour-backward-field (&optional n)
  "Move to the start of the previous field, N times."
  (interactive "p")
  (setq n (or n 1))
  (if (< n 0)
      (csv-colour-forward-field (- n))
    (dotimes (_ n)
      (let ((prev (car (last (seq-filter
                              (lambda (s) (< s (point)))
                              (mapcar #'car
                                      (csv-colour--fields (line-beginning-position)
                                                         (line-end-position)
                                                         csv-colour-separator)))))))
        (if prev
            (goto-char prev)
          (when (zerop (forward-line -1))
            (goto-char (car (car (last (csv-colour--fields
                                        (line-beginning-position)
                                        (line-end-position)
                                        csv-colour-separator)))))))))))

(defun csv-colour-toggle-align ()
  "Toggle visual column alignment in this buffer."
  (interactive)
  (setq csv-colour-align (not csv-colour-align))
  (when csv-colour-align (csv-colour--compute-widths))
  (font-lock-flush)
  (message "Column alignment %s" (if csv-colour-align "on" "off")))

(defun csv-colour-set-separator (char)
  "Set the field separator to CHAR for this buffer."
  (interactive "cSeparator character (type TAB for tab): ")
  (setq csv-colour-separator char)
  (when csv-colour-align (csv-colour--compute-widths))
  (font-lock-flush))

(defun csv-colour-refresh ()
  "Recompute colours and column widths, then refontify."
  (interactive)
  (csv-colour-refresh-faces)
  (when csv-colour-align (csv-colour--compute-widths))
  (font-lock-flush))

;;;; Modes

(defvar csv-colour-columns-mode-map
  (let ((m (make-sparse-keymap)))
    (define-key m (kbd "C-c C-f") #'csv-colour-forward-field)
    (define-key m (kbd "C-c C-b") #'csv-colour-backward-field)
    (define-key m (kbd "C-c C-a") #'csv-colour-toggle-align)
    (define-key m (kbd "C-c C-s") #'csv-colour-set-separator)
    (define-key m (kbd "C-c C-r") #'csv-colour-refresh)
    m))

;;;###autoload
(define-minor-mode csv-colour-columns-mode
  "Tint each column of a delimited-text buffer a different subtle colour."
  :lighter " Col"
  :keymap csv-colour-columns-mode-map
  (if csv-colour-columns-mode
      (progn
        (unless csv-colour--faces (csv-colour-refresh-faces))
        (setq csv-colour-separator
              (or csv-colour-separator (csv-colour--guess-separator)))
        (setq csv-colour--ppss (eq (char-syntax ?\") ?\"))
        (setq-local font-lock-extra-managed-props
                    (cons 'display font-lock-extra-managed-props))
        (when csv-colour-align (csv-colour--compute-widths))
        (when csv-colour-header-info
          (setq csv-colour--old-header-line header-line-format)
          (setq-local header-line-format csv-colour--header-line))
        (font-lock-add-keywords nil csv-colour--keywords t)
        (unless font-lock-mode (font-lock-mode 1))
        (font-lock-flush))
    (font-lock-remove-keywords nil csv-colour--keywords)
    (when (equal header-line-format csv-colour--header-line)
      (setq-local header-line-format csv-colour--old-header-line))
    (font-lock-flush)))

(defvar csv-colour-mode-syntax-table
  (let ((st (make-syntax-table)))
    (modify-syntax-entry ?\" "\"" st)
    st)
  "Syntax table for `csv-colour-mode': double quotes delimit strings.")

;;;###autoload
(define-derived-mode csv-colour-mode fundamental-mode "CSV"
  "Major mode for CSV/TSV files with subtle per-column colouring.

\\{csv-colour-columns-mode-map}"
  (setq-local truncate-lines t)
  (setq-local font-lock-defaults '(nil t)) ; keywords-only: no string faces
  (csv-colour-columns-mode 1))

;;;; Theme changes

(defun csv-colour--theme-changed (&rest _)
  "Recompute colours after a theme change and refontify CSV buffers."
  (csv-colour-refresh-faces)
  (dolist (b (buffer-list))
    (with-current-buffer b
      (when csv-colour-columns-mode (font-lock-flush)))))

(add-hook 'enable-theme-functions #'csv-colour--theme-changed)
(add-hook 'disable-theme-functions #'csv-colour--theme-changed)

(provide 'csv-colour)
;;; csv-colour.el ends here
