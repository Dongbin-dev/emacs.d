;;; my-misc.el --- miscellaneous settings  -*- lexical-binding: t; -*-

;; Whitespace-style
(setq whitespace-style '(trailing lines space-before-tab
                                  indentation space-after-tab)
      whitespace-line-column 100)

;; Add Urban Dictionary to webjump (C-x g)
(defvar webjump-sites)
(with-eval-after-load 'webjump
  (add-to-list 'webjump-sites
               '("Urban Dictionary" .
                 [simple-query
                  "www.urbandictionary.com"
                  "http://www.urbandictionary.com/define.php?term="
                  ""])))

;; Fix whitespace on save, but only if the file was clean
;(global-whitespace-cleanup-mode)

;; Use real tabs in makefiles (they require tab indentation)
(add-hook 'makefile-mode-hook (lambda () (setq indent-tabs-mode t)))

;; More neat bindings for C-x 8
(global-set-key (kbd "C-x 8 t m") (lambda () (interactive) (insert "™")))
(global-set-key (kbd "C-x 8 ( c )") (lambda () (interactive) (insert "©")))
(global-set-key (kbd "C-x 8 - >") (lambda () (interactive) (insert "→")))
(global-set-key (kbd "C-x 8 8") (lambda () (interactive) (insert "∞")))
(global-set-key (kbd "C-x 8 v") (lambda () (interactive) (insert "✓")))

;; Enable mouse support in terminal Emacs
(xterm-mouse-mode 1)


(provide 'my-misc)
