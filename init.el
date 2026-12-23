;;; init.el --- Emacs init file  -*- lexical-binding: t; -*-
;; NOTE: UI chrome (menu/tool/scroll bars), maximized frame, and GC/startup
;; tuning are set in early-init.el so they apply before the first frame draws.

(declare-function face-remap-remove-relative "face-remap")
(declare-function vterm-send-escape "vterm")
(declare-function vterm-send-start "vterm")
(defvar savehist-additional-variables)
(defvar recentf-max-saved-items)
(defvar recentf-exclude)

;; No splash screen please, show buffer directly
(setq inhibit-startup-message t)

;; Turn the default *scratch* buffer into a plain text file instead of leaving
;; it in `lisp-interaction-mode' (whose electric indent/completion feels like
;; "auto-correct").  Rather than create a new buffer and kill *scratch*, we
;; repurpose the one Emacs already made: back up any old file, then `write-file'
;; the *scratch* buffer to ~/.emacs.d/*scratch*.txt.  `write-file' visits the
;; .txt path, which re-runs `set-auto-mode' and switches the buffer to
;; `text-mode' -- no auto-correct, and the "*scratch*" name is gone.
(defconst my/scratch-file (expand-file-name "*scratch*.txt" user-emacs-directory)
  "File used as the persistent scratch buffer.")

(defun my/scratch-backup-name ()
  "Return the next unused ~/.emacs.d/*scratch*#N.txt backup path."
  (let ((n 1) name)
    (while (file-exists-p
            (setq name (expand-file-name
                        (format "*scratch*#%d.txt" n) user-emacs-directory)))
      (setq n (1+ n)))
    name))

(unless noninteractive
  (add-hook 'emacs-startup-hook
            (lambda ()
              (let ((buf (get-buffer "*scratch*")))
                (when buf
                  (with-current-buffer buf
                    ;; Start fresh: preserve any file left over from last session
                    ;; by backing it up (*scratch*#1.txt, #2, ...) instead of
                    ;; deleting it, then clear the buffer.  An empty leftover has
                    ;; nothing to preserve, so just delete it rather than piling
                    ;; up 0-byte backups.  Text that was never saved lives only
                    ;; in the auto-save file (#*scratch*.txt#), which this
                    ;; session's first auto-save would overwrite, so back that
                    ;; up the same way.
                    (dolist (file (list my/scratch-file
                                        (let ((buffer-file-name my/scratch-file))
                                          (make-auto-save-file-name))))
                      (when (file-exists-p file)
                        (if (zerop (file-attribute-size (file-attributes file)))
                            (delete-file file)
                          (rename-file file (my/scratch-backup-name)))))
                    (erase-buffer)
                    ;; Visit + save to the .txt path; this also switches the
                    ;; buffer to `text-mode' via `set-auto-mode'.
                    (write-file my/scratch-file)))))))

;; Don't pop up the *Warnings* buffer for native-compilation warnings coming
;; from third-party ELPA packages.  They're harmless and resolve fine at
;; runtime; still logged, just not surfaced.
(setq native-comp-async-report-warnings-errors 'silent)


;;;;; Set path to dependencies
(defconst site-lisp-dir
  (expand-file-name "site-lisp" user-emacs-directory)
  "Directory for manually-installed Lisp.")
(defconst settings-dir
  (expand-file-name "settings" user-emacs-directory)
  "Directory for personal settings files.")
;; Set up load path
(add-to-list 'load-path settings-dir)
(add-to-list 'load-path site-lisp-dir)

;;;;; Package archives (package.el)
(require 'package)
(add-to-list 'package-archives '("gnu"    . "https://elpa.gnu.org/packages/") t)
(add-to-list 'package-archives '("nongnu" . "https://elpa.nongnu.org/nongnu/") t)
(add-to-list 'package-archives '("melpa"  . "https://melpa.org/packages/") t)
(package-initialize)
;; Refresh archive contents on first run so package-install works
(unless package-archive-contents
  (package-refresh-contents))
;; use-package (built in since Emacs 29)
(require 'use-package)

;; Keep Emacs Customize UI output separate and gitignored so package installs
;; or M-x customize tweaks don't dirty git status.
(setq custom-file (expand-file-name "custom/custom-local.el" user-emacs-directory))
(when (file-exists-p custom-file)
  (load custom-file))

;; Theme, line numbers, tabbar, ibuffer, dired, and highlighting
(require 'my-ui)


;;;;; Write backup files to own directory
(setq backup-directory-alist
      `(("." . ,(expand-file-name
                 (concat user-emacs-directory "backups")))))

;; Don't back up version-controlled files: git (etc.) already tracks their
;; history, so extra backups just add churn.  Non-VC files still get backed up
;; into the backups/ directory above.
(setq vc-make-backup-files nil)

;; Deleting files from dired (D, x) or M-x delete-file moves them to the
;; OS Trash instead of removing them for good.
(setq delete-by-moving-to-trash t)

;; Reload file buffers that change on disk, e.g. task sheets that Claude
;; agents append to from vterm, instead of reverting by hand with <f5>.
;; Buffers with unsaved edits are left alone.
(global-auto-revert-mode 1)


;; Which platform are we on?
(defconst is-mac     (eq system-type 'darwin)
  "Non-nil when running on macOS.")
(defconst is-linux   (eq system-type 'gnu/linux)
  "Non-nil when running on Linux.")
(defconst is-windows (memq system-type '(windows-nt ms-dos))
  "Non-nil when running on Windows.")

;; Setup environment variables from the user's shell on macOS GUI frames.
(when is-mac
  (use-package exec-path-from-shell
    :ensure t
    :config
    (unless noninteractive
      (exec-path-from-shell-initialize))))

;; vterm (Mac + Linux; the C module doesn't build on Windows)
(when (or is-mac is-linux)
  (defcustom my/vterm-default-directory
    (let ((code-dir (expand-file-name "~/code/")))
      (when (file-directory-p code-dir) code-dir))
    "Default starting directory for new vterm buffers, or nil for current dir."
    :type '(choice (const :tag "Current buffer directory" nil) directory)
    :group 'vterm)

  (use-package vterm
    :ensure t
    :defer t
    :init
    (setq vterm-always-compile-module t))

  ;; Use MesloLGS NF in vterm when installed (Powerline / Nerd Font glyphs).
  (add-hook 'vterm-mode-hook
            (lambda ()
              (when (and (display-graphic-p)
                         (member "MesloLGS NF" (font-family-list)))
                (face-remap-add-relative 'default :family "MesloLGS NF" :height 120))))
  ;; Keep vterm's rendering-only ("fake") newlines in the buffer during
  ;; copy-mode.  Removing them (`t') changes the buffer's line count while
  ;; vterm still redraws by counting lines from the end, so any redraw during
  ;; copy-mode deletes the wrong lines: about a screenful of history vanishes
  ;; from the middle each time.  Copies still come out as one logical line,
  ;; since vterm's `filter-buffer-substring-function' strips fake newlines.
  ;; Only isearch across a wrap point is lost.
  (setq vterm-copy-mode-remove-fake-newlines nil)
  ;; Coalesce large output bursts (e.g. TUIs like Claude Code) into fewer
  ;; redraws.  Default 0.1s; a larger delay trades a little latency for far
  ;; fewer dropped/garbled characters under heavy output.
  (setq vterm-timer-delay 0.15)
  ;; Vterm scrollback (max allowed is 100000; raise SB_MAX in vterm-module.h to go higher)
  (setq vterm-max-scrollback 5000)

  ;; Give each new vterm a unique numbered buffer name (vterm#1, vterm#2, ...)
  ;; instead of reusing a single *vterm* buffer.  Prefix-arg behaviors of
  ;; `vterm' (numeric/string/other) are preserved.
  (defun my/vterm-next-name ()
    "Return the lowest-numbered unused vterm#N buffer name."
    (let ((n 1))
      (while (get-buffer (format "vterm#%d" n))
        (setq n (1+ n)))
      (format "vterm#%d" n)))
  (defun my/vterm-auto-name (orig-fun &optional arg)
    "Around advice: when ARG is nil, open a fresh numbered vterm buffer.
Also start the shell in `my/vterm-default-directory' (if set) so every entry
point (`M-x vterm', `vterm-other-window', `C-c t') gets a consistent cwd."
    (let ((default-directory (or my/vterm-default-directory default-directory)))
      (funcall orig-fun (or arg (my/vterm-next-name)))))
  (advice-add 'vterm :around #'my/vterm-auto-name)
  (advice-add 'vterm-other-window :around #'my/vterm-auto-name)

  ;; Interactive launcher: prompt for a name.  If given, use it (switching to
  ;; the buffer if it already exists); if blank, fall back to the next unused
  ;; vterm#N via `my/vterm-next-name'.
  (defun my/vterm-open (buffer-name)
    "Create a new vterm named BUFFER-NAME in `my/vterm-default-directory'.
Pass the name as vterm's string arg (its documented \"buffer name\"
behavior).  Passing it as the arg also means the `my/vterm-auto-name'
advice sees a non-nil arg and leaves it untouched, instead of injecting
a vterm#N name that would win over a let-bound `vterm-buffer-name'.
vterm reads `default-directory' at creation time for the shell cwd."
    (let ((default-directory (or my/vterm-default-directory default-directory)))
      (vterm buffer-name)))
  (defun my/vterm (&optional name)
    "Open a vterm.
If NAME is blank, create a new buffer named vterm#N using the next free N.
If NAME is given and free, create it.
If NAME already exists, ask whether to switch to that buffer or create a
new one (named NAME#N via `my/vterm-next-name'-style numbering)."
    (interactive "sVterm name (blank = auto vterm#N): ")
    (if (or (null name) (string-empty-p name))
        (my/vterm-open (my/vterm-next-name))
      (if (not (get-buffer name))
          (my/vterm-open name)
        ;; Name is taken: let the user choose.
        (if (y-or-n-p (format "Buffer %S exists.  Switch to it? (n = create new) " name))
            (switch-to-buffer name)
          ;; Create a new one with the next free NAME#N suffix.
          (let ((n 2))
            (while (get-buffer (format "%s#%d" name n))
              (setq n (1+ n)))
            (my/vterm-open (format "%s#%d" name n)))))))
  (global-set-key (kbd "C-c t") #'my/vterm)

  (defun my/vterm--always-restore-keymap (orig)
    "Around advice for `vterm--exit-copy-mode': always restore `vterm-mode-map'."
    (condition-case err
        (funcall orig)
      (error
       (use-local-map vterm-mode-map)
       (vterm-send-start)
       (message "vterm copy-mode exit error (keymap restored): %s"
                (error-message-string err)))))

  ;; Make ESC act as the Meta prefix inside vterm, so `ESC x' runs Emacs's
  ;; `execute-extended-command' (M-x) instead of being forwarded to the shell
  ;; (zsh's `execute:' widget).  By default vterm binds [escape] to
  ;; `vterm--self-insert', which sends ESC to the terminal and shadows Emacs's
  ;; normal Escape->Meta translation.  Removing that binding restores it;
  ;; vterm still routes the \e prefix through its meta map, so ESC-f / ESC-b /
  ;; ESC-d etc. keep reaching the shell for word movement.
  (with-eval-after-load 'vterm
    (define-key vterm-mode-map [escape] nil)
    ;; Trade-off: a lone ESC is now a prefix, so it no longer reaches terminal
    ;; programs (vim, less, ...).  Send a literal Escape to those with C-c C-e.
    (define-key vterm-mode-map (kbd "C-c C-e") #'vterm-send-escape)
    ;; Leaving copy mode must always give the buffer its keymap back.
    ;; `vterm--exit-copy-mode' restores `vterm-mode-map' only after
    ;; `vterm-reset-cursor-point', which can signal "End of buffer" when the
    ;; buffer and terminal disagree.  The error aborts the exit after the mode
    ;; is already off, leaving no local keymap: every key then hits the global
    ;; map ("Buffer is read-only") and C-c C-t is undefined.  Catch the error,
    ;; finish the exit ourselves, and log it so the cause stays visible.
    (advice-add 'vterm--exit-copy-mode :around #'my/vterm--always-restore-keymap)
    ;; Whole-frame redraws for Claude Code, Claude-friendly keys and alerts
    ;; from background agents: settings/my-vterm.el.
    (require 'my-vterm)))


;; shift + left, shift + right
(define-key input-decode-map "\e[1;2D" [S-left])
(define-key input-decode-map "\e[1;2C" [S-right])


;; Packages from ELPA/MELPA (auto-installed via use-package :ensure t)
;; -------------------------------------------------------------------
;; Multiple cursors
(use-package multiple-cursors
  :ensure t
  :bind (("C-S-c C-S-c" . mc/edit-lines)
         ("C->"         . mc/mark-next-like-this)
         ("C-<"         . mc/mark-previous-like-this)
         ("C-c C-<"     . mc/mark-all-like-this)))

;; Expand region (key binding is in settings/key-bindings.el)
(use-package expand-region
  :ensure t
  :config
  ;; Don't use expand-region fast keys; show the command used.
  (setq expand-region-fast-keys-enabled nil
        er--show-expansion-message t))

;; Markdown: syntax highlighting + structure for .md/.markdown files.
;; `gfm-mode' is the GitHub-Flavored variant (fenced code blocks, task lists).
;; C-c C-c v renders a live HTML preview in the browser (needs a converter on
;; PATH such as pandoc or cmark-gfm; without one it fails with "Markdown
;; command markdown is not found").
(use-package markdown-mode
  :ensure t
  :mode (("\\.md\\'"       . gfm-mode)
         ("\\.markdown\\'" . markdown-mode))
  :config
  ;; Fontify the contents of ```lang code blocks in their own language.
  (setq markdown-fontify-code-blocks-natively t))

;; YAML (Emacs 31+): Emacs maps .yaml/.yml to `yaml-ts-mode-maybe', which falls
;; back to `fundamental-mode' until the tree-sitter grammar is installed.
;; Enabling the mode here offers to build the grammar on first YAML open.
(when (boundp 'treesit-enabled-modes)
  (setopt treesit-enabled-modes '(yaml-ts-mode)))

;; ace-window: fast, predictable window switching.  With 2 windows it acts
;; like `other-window'; with more, each window gets a home-row label to jump
;; to.  Bound to C-o (overrides the low-value default `open-line').  Also
;; bound inside vterm-mode-map, since vterm otherwise sends C-o to the shell.
(use-package ace-window
  :ensure t
  :bind ("C-o" . ace-window)
  :config
  (setq aw-keys '(?a ?s ?d ?f ?g ?h ?j ?k ?l)))

(with-eval-after-load 'vterm
  (define-key vterm-mode-map (kbd "C-o") #'ace-window))

;; Magit: git inside Emacs.  C-x g shows the status of the file's repository
;; (magit's own key, also C-x M-g and C-c M-g); there s stages, c c commits:
;; the message is edited in this Emacs (with-editor, emacsclient), C-c C-c
;; ends it.
(use-package magit
  :ensure t)

;; org-tree-slide: present an Org file as slides right inside the buffer.
;; Each headline becomes a slide, so you can live-edit/run code while
;; presenting.  <f8> toggles presentation mode; C-> / C-< move between slides
;; once it's on.
(use-package org-tree-slide
  :ensure t
  :commands (org-tree-slide-mode)
  :config
  ;; * and ** headlines become slides; deeper levels stay inline on the slide.
  (setq org-tree-slide-skip-outline-level 3)
  ;; Bigger fonts + hide clutter for presenting.
  (org-tree-slide-presentation-profile)
  ;; ...but disable the slide-in animation: it repaints the slide in a loop
  ;; (content starts 10 blank lines down and animates up), which reads as the
  ;; slide flashing/rendering twice on text-heavy slides.
  (setq org-tree-slide-slide-in-effect nil)
  ;; Slide navigation, active only while presenting.
  (define-key org-tree-slide-mode-map (kbd "C->") #'org-tree-slide-move-next-tree)
  (define-key org-tree-slide-mode-map (kbd "C-<") #'org-tree-slide-move-previous-tree))

;; Bind <f8> to toggle the slideshow, but only once org-mode-map exists.
;; (Binding into another package's keymap via use-package :bind proved
;; unreliable here, so we set it explicitly after Org loads.)
(with-eval-after-load 'org
  (define-key org-mode-map (kbd "<f8>") #'org-tree-slide-mode))

;; Presentation polish — applied ONLY while org-tree-slide-mode is active, so
;; normal Org editing is untouched.  On start: org-modern (code cards, styled
;; tables/headings/bullets), centered content with margins, and a bigger font.
;; On stop: everything is reverted.
(use-package org-modern :ensure t :defer t)
(use-package visual-fill-column :ensure t :defer t)

;; Code-card faces for src blocks during a presentation.  deeper-blue leaves
;; `org-block' with no background, so YAML blocks look like floating text; we
;; give the body a raised panel and the begin/end lines a slightly darker bar
;; so each block reads as a distinct card.  Applied only while presenting.
(defface my/org-present-block
  '((t :background "#1b2436" :extend t))
  "Body background for source blocks while presenting."
  :group 'org-faces)
(defface my/org-present-block-delim
  '((t :background "#141b29" :foreground "#5b6b8c" :extend t))
  "Begin/end line background for source blocks while presenting."
  :group 'org-faces)

(defvar-local my/org-present--cookies nil
  "Face remaps to undo when the presentation stops.")
(defvar-local my/org-present--saved nil
  "Saved buffer and frame state to restore when the presentation stops.")

(defun my/org-present-start ()
  "Enable slide styling when a presentation begins."
  (require 'org-modern)
  (require 'visual-fill-column)
  (unless my/org-present--saved
    (setq my/org-present--saved
          `((frame      . ,(selected-frame))
            (fullscreen . ,(frame-parameter nil 'fullscreen))
            (org-modern . ,(bound-and-true-p org-modern-mode))
            (vfc-mode   . ,(bound-and-true-p visual-fill-column-mode))
            (vfc-width  . ,(if (local-variable-p 'visual-fill-column-width)
                               (cons t visual-fill-column-width)
                             (cons nil nil)))
            (vfc-center . ,(if (local-variable-p 'visual-fill-column-center-text)
                               (cons t visual-fill-column-center-text)
                             (cons nil nil)))
            (linum      . ,(bound-and-true-p linum-mode))
            (text-scale . ,(if (bound-and-true-p text-scale-mode)
                               text-scale-mode-amount
                             0)))))
  ;; Go true fullscreen so the OS hides the title bar during the show.
  (unless (memq (frame-parameter nil 'fullscreen) '(fullscreen fullboth))
    (set-frame-parameter nil 'fullscreen 'fullboth))
  (setq-local visual-fill-column-width 100
              visual-fill-column-center-text t)
  (visual-fill-column-mode 1)
  (org-modern-mode 1)
  ;; Hide the linum line-number gutter during the show.
  (when (bound-and-true-p linum-mode) (linum-mode -1))
  ;; Turn src blocks into visible code cards (buffer-local, reverted on stop).
  ;; Also drop the italic on code comments — slanted monospace reads poorly on
  ;; a projector — and dim them slightly so the code itself stands out.
  (mapc #'face-remap-remove-relative my/org-present--cookies)
  (setq my/org-present--cookies
        (list (face-remap-add-relative 'org-block 'my/org-present-block)
              (face-remap-add-relative 'org-block-begin-line 'my/org-present-block-delim)
              (face-remap-add-relative 'org-block-end-line 'my/org-present-block-delim)
              (face-remap-add-relative 'font-lock-comment-face
                                       :slant 'normal :foreground "#7f8ca8")
              (face-remap-add-relative 'font-lock-comment-delimiter-face
                                       :slant 'normal :foreground "#7f8ca8")))
  ;; Scale everything up ~1.6x for readability from the back of a room.
  (text-scale-set 3)
  ;; Recompute margins/centering in place without flickering.
  (when (fboundp 'visual-fill-column-adjust)
    (visual-fill-column-adjust)))

(defun my/org-present-stop ()
  "Revert slide styling when a presentation ends."
  (let ((saved my/org-present--saved))
    (setq my/org-present--saved nil)
    (org-modern-mode (if (alist-get 'org-modern saved) 1 -1))
    (let ((w (alist-get 'vfc-width saved))
          (c (alist-get 'vfc-center saved)))
      (if (car w)
          (setq-local visual-fill-column-width (cdr w))
        (kill-local-variable 'visual-fill-column-width))
      (if (car c)
          (setq-local visual-fill-column-center-text (cdr c))
        (kill-local-variable 'visual-fill-column-center-text)))
    (if (alist-get 'vfc-mode saved)
        (progn
          (visual-fill-column-mode 1)
          (when (fboundp 'visual-fill-column-adjust)
            (visual-fill-column-adjust)))
      (visual-fill-column-mode -1))
    (mapc #'face-remap-remove-relative my/org-present--cookies)
    (setq my/org-present--cookies nil)
    (when (fboundp 'linum-mode)
      (linum-mode (if (alist-get 'linum saved) 1 -1)))
    (text-scale-set (or (alist-get 'text-scale saved) 0))
    (let ((frame (alist-get 'frame saved)))
      (when (frame-live-p frame)
        (set-frame-parameter frame 'fullscreen (alist-get 'fullscreen saved))))))

(with-eval-after-load 'org-tree-slide
  (add-hook 'org-tree-slide-play-hook #'my/org-present-start)
  (add-hook 'org-tree-slide-stop-hook #'my/org-present-stop))

;; Soft-wrap long lines at word boundaries in Org buffers (no newlines
;; inserted) so prose/slides don't run off the right edge.
(add-hook 'org-mode-hook #'visual-line-mode)

;; Render inline emphasis "cleanly": hide the =verbatim=, *bold*, /italic/
;; delimiters so only the styled text shows (like a preview) instead of the
;; literal = * / markers.
(setq org-hide-emphasis-markers t)

;; Completion UI: vertico + orderless + marginalia
;; (replaces the old ido + smex stack; vertico is a vertical minibuffer,
;;  orderless gives fuzzy space-separated matching, marginalia adds annotations)
(use-package vertico
  :ensure t
  :demand t
  :config
  ;; Preselect the first candidate (instead of the prompt), so you can hit RET
  ;; to pick it right away without moving the cursor down.
  (setq vertico-preselect 'first)
  (vertico-mode 1)
  ;; ido-style path navigation: RET on a directory enters it instead of opening
  ;; dired; / and DEL walk the path.
  (require 'vertico-directory)
  (define-key vertico-map (kbd "RET")   #'vertico-directory-enter)
  (define-key vertico-map (kbd "DEL")   #'vertico-directory-delete-char)
  (define-key vertico-map (kbd "M-DEL") #'vertico-directory-delete-word)
  ;; Clean up the shadowed part of the path when typing ~/ or /.
  (add-hook 'rfn-eshadow-update-overlay-hook #'vertico-directory-tidy))

(use-package orderless
  :ensure t
  :demand t
  :config
  (setq completion-styles '(orderless basic)
        completion-category-overrides '((file (styles basic partial-completion)))))

(use-package marginalia
  :ensure t
  :demand t
  :config
  (marginalia-mode 1))

;; consult: search and navigation on top of vertico, with live preview.
;; consult-buffer lists buffers, recent files and bookmarks in one place;
;; consult-line searches the buffer (in vterm, enter copy-mode first).
;; consult-ripgrep needs `rg' (brew install ripgrep); consult-grep doesn't.
;; yank-pop is remapped rather than M-y rebound, so vterm keeps its own.
(use-package consult
  :ensure t
  :bind (("C-x b"   . consult-buffer)
         ("C-x 4 b" . consult-buffer-other-window)
         ("M-s l"   . consult-line)
         ("M-s r"   . consult-ripgrep)
         ("M-s g"   . consult-grep)
         ("M-g g"   . consult-goto-line)
         ("M-g o"   . consult-outline)
         ("M-g i"   . consult-imenu)
         ([remap yank-pop] . consult-yank-pop)))

;; which-key (built in since Emacs 30; auto-installed on Emacs 29):
;; after a prefix key such as C-x or C-c, show the keys that can follow it.
(if (fboundp 'which-key-mode)
    (which-key-mode 1)
  (use-package which-key
    :ensure t
    :demand t
    :config
    (which-key-mode 1)))

;; Allow a minibuffer command inside another (e.g. M-x or C-x C-f while a
;; prompt is open) instead of failing with "Command attempted to use
;; minibuffer while in minibuffer"; the depth indicator shows [2] when nested.
(setq enable-recursive-minibuffers t)
(minibuffer-depth-indicate-mode 1)

;; Save minibuffer history, recent files, and cursor positions across sessions
;; (skipped in --batch mode so bootstrap runs don't touch state files).
(unless noninteractive
  ;; Save minibuffer history so vertico can sort by recency.
  (setq history-length 1000
        history-delete-duplicates t
        savehist-additional-variables '(search-ring regexp-search-ring))
  (savehist-mode 1)

  ;; Remember recently-opened files (pairs well with vertico: M-x recentf-open)
  (require 'recentf)
  (setq recentf-max-saved-items 200)
  ;; Don't track package files, backups, or Emacs' own state files as "recent".
  ;; Match both expanded and `~'-abbreviated forms: `recentf-add-file'
  ;; abbreviates paths before checking `recentf-exclude'.
  (setq recentf-exclude
        (append
         (mapcan (lambda (sub)
                   (let ((full (expand-file-name sub user-emacs-directory)))
                     (list (concat "\\`" (regexp-quote full))
                           (concat "\\`" (regexp-quote (abbreviate-file-name full))))))
                 '("elpa/" "backups/" "recentf"))
         '("/tmp/" "COMMIT_EDITMSG\\'")))
  (recentf-mode 1)

  ;; Reopen files at the cursor position where they were last closed
  (save-place-mode 1)

  ;; Save recent files and places every 5 minutes (Emacs 31+); by default both
  ;; are written only on exit, so a crash loses the whole session.
  (when (boundp 'recentf-autosave-interval)
    (setopt recentf-autosave-interval 300
            recentf-show-messages nil))
  (when (boundp 'save-place-autosave-interval)
    (setopt save-place-autosave-interval 300)))


;; load setting dir
;; ----------------
(require 'key-bindings) ;; Setup key bindings
(require 'my-misc)      ;; Misc
(require 'my-tramp)     ;; Remote file access (TRAMP)


;; Emacs server - allow access from emacsclient
(unless noninteractive
  (require 'server)
  (unless (server-running-p)
    (server-start)))

;; Run at full power please
(put 'downcase-region 'disabled nil)
(put 'upcase-region 'disabled nil)
(put 'narrow-to-region 'disabled nil)

;; Subprocess I/O: disable adaptive read throttling so Emacs keeps up with
;; bursty output from vterm/Claude Code.  `read-process-output-max' stays at
;; its default (64 KB since Emacs 30): on macOS a pty read never returns more
;; than 1024 bytes and a pipe read no more than 64 KB, so raising it does
;; nothing here.
(setq process-adaptive-read-buffering nil)

;; Machine-local settings (gitignored; see custom/local.el.example).
(let ((local-file (expand-file-name "custom/local.el" user-emacs-directory)))
  (when (file-exists-p local-file)
    (load local-file)))

;; Demo C dynamic module (c-modules/mydemo.c).  Load it if the compiled
;; .dylib is present; run `make' in c-modules/ to (re)build it.  Provides
;; the `mydemo-hello' and `mydemo-add' Lisp functions implemented in C.
;; Disabled for now -- uncomment to enable.
;; (let ((mydemo (expand-file-name "c-modules/mydemo.dylib" user-emacs-directory)))
;;   (when (and (fboundp 'module-load) (file-exists-p mydemo))
;;     (module-load mydemo)))
