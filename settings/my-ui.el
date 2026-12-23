;;; my-ui.el --- theme, fonts, line numbers, tabs, dired, and buffer UI  -*- lexical-binding: t; -*-

;; Theme & general UI defaults (explicitly tracked here rather than in
;; `custom-file' so Emacs's Customize writes don't dirty git status).
(load-theme 'deeper-blue t)
(setq visible-bell t)
(add-to-list 'warning-suppress-types '(use-package))
(set-face-attribute 'default nil :height 130)

(with-eval-after-load 'term
  (set-face-attribute 'term-color-blue nil
                      :background "blue2" :foreground "dark cyan"))

;; Calendar faces.
(with-eval-after-load 'calendar
  (set-face-foreground 'diary "skyblue")
  (set-face-background 'holiday "slate blue")
  (set-face-foreground 'holiday "white"))

;; Line numbers: use vendored site-lisp/linum.el (not display-line-numbers)
;; because only linum's format string can zero-pad the number, e.g. "007".
;; The `linum' face gets a dark background band as a subtle gutter divider.
(require 'linum)
(setq linum-format "%03d")
(when (bound-and-true-p global-display-line-numbers-mode)
  (global-display-line-numbers-mode -1))
(global-linum-mode 1)
(set-face-attribute 'linum nil
                    :background "#12141f" :foreground "gray45")

;; hlinum: highlight the current line's number (linum has no current-line face).
(use-package hlinum
  :ensure t
  :config
  (hlinum-activate)
  (set-face-attribute 'linum-highlight-face nil
                      :background "#12141f" :foreground "gold" :weight 'bold))

;; Disambiguate identically named buffers with parent directory names.
(require 'uniquify)
(setq uniquify-buffer-name-style 'forward)

;; Grouped ibuffer (C-x C-b).
(require 'ibuf-ext)
(add-hook 'ibuffer-mode-hook
          (lambda ()
            (setq ibuffer-filter-groups
                  '(("vterm"    (mode . vterm-mode))
                    ("dired"    (mode . dired-mode))
                    ("*buffer*" (name . "\\*.*\\*"))
                    ("perl"     (or (mode . cperl-mode)
                                    (mode . sepia-mode)
                                    (mode . perl-mode)))
                    ("elisp"    (or (mode . emacs-lisp-mode)
                                    (mode . lisp-interaction-mode)))
                    ("prog"     (or (mode . c++-mode)
                                    (mode . c-mode)
                                    (mode . java-mode)))
                    ("tags"     (name . "^TAGS"))))))

(define-ibuffer-sorter file-name
  "Sort buffers by associated file name."
  (:description "file name")
  (apply #'string<
         (mapcar (lambda (buf)
                   (with-current-buffer (car buf)
                     (or buffer-file-name default-directory)))
                 (list a b))))
(define-key ibuffer-mode-map "sf" #'ibuffer-do-sort-by-file-name)

(defun ywb-ibuffer-rename-buffer ()
  "Rename the ibuffer entry at point."
  (interactive)
  (call-interactively #'ibuffer-update)
  (let* ((buf (ibuffer-current-buffer))
         (name (generate-new-buffer-name
                (read-from-minibuffer "Rename buffer(to new name): "
                                      (buffer-name buf)))))
    (with-current-buffer buf
      (rename-buffer name)))
  (call-interactively #'ibuffer-update))
(define-key ibuffer-mode-map "r" #'ywb-ibuffer-rename-buffer)
(global-set-key (kbd "C-x C-b") #'ibuffer)

;; Shell toggle (<C-f9>): switch to *shell* and cd to current file's directory.
;; Autoloaded by absolute path so custom/ is kept off `load-path'.
(let ((file (expand-file-name "custom/shell-toggle" user-emacs-directory)))
  (autoload 'shell-toggle file
    "Toggles between the *shell* buffer and whatever buffer you are editing." t)
  (autoload 'shell-toggle-cd file
    "Pops up a shell-buffer and insert a \"cd <file-dir>\" command." t))
(global-set-key (kbd "<C-f9>") #'shell-toggle-cd)

;; Tabs: vendored site-lisp/tabbar.el (already on load-path).
(require 'tabbar)
(tabbar-mode t)

;; Flat single-row bar ("All") showing all normal and *-starred buffers.
(setq tabbar-buffer-groups-function (lambda () (list "All")))
(setq tabbar-buffer-list-function #'tabbar-buffer-list)

;; Classic light-gray 3D-button tab bar; pin font family to default monospace.
(let ((mono-family (face-attribute 'default :family)))
  (apply #'set-face-attribute 'tabbar-default nil
         :background "gray80"
         :foreground "gray30"
         :height 1.0
         (when (stringp mono-family)
           (list :family mono-family))))
(set-face-attribute 'tabbar-button nil
                    :inherit 'tabbar-default
                    :box '(:line-width 1 :color "#4F5960")
                    :background "Grey")
(set-face-attribute 'tabbar-selected nil
                    :inherit 'tabbar-default
                    :box '(:line-width 1 :color "gray80" :style pressed-button)
                    :background "LightGoldenrod"
                    :foreground "DarkGreen"
                    :weight 'bold)
(set-face-attribute 'tabbar-unselected nil
                    :inherit 'tabbar-default
                    :box '(:line-width 1 :color "gray80" :style released-button)
                    :background "LightGrey"
                    :foreground "Black")

;; Tabbar key bindings.  Skip M-[ in terminal Emacs, where ESC [ is the CSI
;; prefix for arrow/function keys.
(when (display-graphic-p)
  (global-set-key (kbd "M-[") #'tabbar-backward-group))
(global-set-key (kbd "M-]") #'tabbar-forward-group)
(global-set-key (kbd "M-n") #'tabbar-forward-tab)
(global-set-key [?\M-p] #'tabbar-backward-tab)
(global-set-key [(control tab)] #'tabbar-forward-tab)
(global-set-key [(control shift tab)] #'tabbar-backward-tab)

;; Chinese font: bind CJK ranges to PingFang SC when available (macOS) and
;; rescale so CJK glyphs align cleanly with the Latin default font.
(when (and (display-graphic-p)
           (member "PingFang SC" (font-family-list)))
  (dolist (charset '(han cjk-misc bopomofo))
    (set-fontset-font t charset (font-spec :family "PingFang SC")))
  (setq face-font-rescale-alist '((".*PingFang.*" . 1.2))))

;; Dired: reuse a single *dired* buffer, isearch filenames only, omit dotfiles.
(add-to-list 'load-path (expand-file-name "custom/dired" user-emacs-directory))
(require 'dired-single)
(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "RET") #'joc-dired-single-buffer)
  (define-key dired-mode-map (kbd "<mouse-1>") #'joc-dired-single-buffer-mouse)
  (define-key dired-mode-map (kbd "^")
    (lambda ()
      (interactive)
      (joc-dired-single-buffer "..")))
  (setq joc-dired-use-magic-buffer t
        joc-dired-magic-buffer-name "*dired*"))

(global-set-key (kbd "C-x d") #'joc-dired-magic-buffer)
(global-set-key (kbd "C-x 4 d")
                (lambda (directory)
                  (interactive "D")
                  (let ((win-list (window-list)))
                    (when (null (cdr win-list))
                      (split-window-vertically))
                    (other-window 1)
                    (joc-dired-magic-buffer directory))))

(setq dired-isearch-filenames t)

(with-eval-after-load 'dired (require 'dired-x))
(autoload 'dired-omit-mode "dired-x")
(add-hook 'dired-mode-hook
          (lambda ()
            (setq dired-omit-files "^#\\|^\\..*")
            (dired-omit-mode 1)))

;; Highlighting: keep syntax foreground colors intact and auto-highlight the
;; symbol at point in GUI frames.
(set-face-foreground 'highlight nil)

(use-package highlight-symbol
  :ensure t
  :demand t
  :bind (([(control f3)] . highlight-symbol-at-point)
         ([f3]           . highlight-symbol-next)
         ([(shift f3)]   . highlight-symbol-prev))
  :config
  (setq highlight-symbol-idle-delay 0.5))

(declare-function highlight-symbol-mode "highlight-symbol")

(defun highlight-symbol-mode-on ()
  "Turn on `highlight-symbol-mode' in GUI frames."
  (when (display-graphic-p)
    (highlight-symbol-mode 1)))

(define-globalized-minor-mode global-highlight-symbol-mode
  highlight-symbol-mode highlight-symbol-mode-on
  :group 'highlight-symbol)
(global-highlight-symbol-mode 1)

(provide 'my-ui)
;;; my-ui.el ends here
