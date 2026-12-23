;;; key-bindings.el --- custom key bindings  -*- lexical-binding: t; -*-
;;
;; custom.el : define yourself configuration
;;

(global-unset-key (kbd "C-SPC"))  ; 用 win+space 为 set-mark 键，
                                  ; 留出 ctrl+space 热键作为输入法
(global-set-key (kbd "S-SPC") 'set-mark-command)

(global-set-key "\C-w" 'backward-kill-word)
(global-set-key "\C-x\C-k" 'kill-region)

;; Refresh buffer
(defun wl-revert-buffer (&optional arg)
  (interactive "P")
  (revert-buffer t t arg))
(global-set-key (kbd "<f5>") 'wl-revert-buffer)

;; Open use other progams
(defun prelude-open-with ()
  "Simple function that allows us to open the underlying
file of a buffer in an external program."
  (interactive)
  (when buffer-file-name
    (shell-command (concat
                    (if (eq system-type 'darwin)
                        "open"
                      (read-shell-command "Open current file with: "))
                    " "
                    (shell-quote-argument buffer-file-name)))))
(global-set-key (kbd "C-c o") 'prelude-open-with)

;; expand-region is loaded and configured in init.el; this is its binding
;; from the old key-bindings.el.  C-x C-y used to open browse-kill-ring;
;; consult's kill-ring browser (also on M-y) replaces it.
(global-set-key (if is-mac (kbd "C-@") (kbd "C-'")) 'er/expand-region)
(global-set-key (kbd "C-x C-y") #'consult-yank-pop)

;; NOTE: shell-toggle, tabbar, and dired (dired-single/dired-isearch) bindings
;; live in settings/my-ui.el alongside their package setup, to avoid duplication.

(provide 'key-bindings)




