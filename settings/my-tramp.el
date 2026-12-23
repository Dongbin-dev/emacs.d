;;; my-tramp.el --- remote file access via TRAMP  -*- lexical-binding: t; -*-
;;
;; Open remote files with C-x C-f using the "/ssh:HOST:/path" syntax, e.g.
;;   C-x C-f /ssh:my-server:/var/log/app.log
;; HOST can be any name from ~/.ssh/config (e.g., dev, staging, prod),
;; so all your ProxyJump / ForwardAgent / User settings there are reused.

(require 'tramp)

;; Default method: ssh (faster + more featureful than the "scp" default on
;; some builds).  You still write /ssh:host:/path.
(setq tramp-default-method "ssh")

;; --- Speed ------------------------------------------------------------------
;; Fewer round trips over ssh: reuse one connection, probe only Git, cache
;; file info, and skip lock files.

;; Reuse the OpenSSH ControlMaster connection so the 2nd..Nth file on the same
;; host is instant (no re-auth, no new SSH handshake).  Uses your ssh-agent.
(setq tramp-use-connection-share t)

;; Probe only Git for version control (the default tries 8 backends).  Each
;; remote file open still runs the Git check over ssh; this skips the other 7.
(setq vc-handled-backends '(Git))               ; only bother with Git...
(setq tramp-verbose 1)                          ; less logging = less overhead

;; Cache the remote host's directory listings / file properties for the session
;; instead of re-querying on every operation.
(setq remote-file-name-inhibit-cache 60)        ; seconds; nil = forever, t = never

;; Don't create lock files (.#name symlinks) next to remote files while they
;; have unsaved edits: on remote hosts they show up in `git status' and cost
;; an extra round trip, and with a single Emacs they protect nothing.
(setq remote-file-name-inhibit-locks t)

;; Remote-file backups already go to the local backups/ dir: with
;; `tramp-backup-directory-alist' left nil, TRAMP uses `backup-directory-alist'
;; as-is.  Copying that alist into it would put the backups on the remote host.

;; --- Convenience ------------------------------------------------------------
;; `C-c f' -> prompt for a host from your ssh config, then find-file there.
(defun my-tramp--ssh-config-hosts (&optional file)
  "Return concrete host aliases defined in SSH config FILE (default ~/.ssh/config)."
  (let ((config (or file "~/.ssh/config")))
    (when (file-exists-p config)
      (with-temp-buffer
        (insert-file-contents config)
        (let ((case-fold-search t)
              hosts)
          (goto-char (point-min))
          (while (re-search-forward
                  "^[ \t]*Host\\(?:[ \t]+\\|[ \t]*=[ \t]*\\)\\(.*\\)$" nil t)
            (dolist (token (split-string (match-string 1) "[ \t]+" t))
              (unless (string-match-p "[*?!]" token)
                (push token hosts))))
          (delete-dups (nreverse hosts)))))))

(defun my-tramp-find-file-on-host (host)
  "Prompt for HOST (completing over ~/.ssh/config) and open a file there."
  (interactive
   (list (completing-read "SSH host: " (my-tramp--ssh-config-hosts))))
  (find-file (read-file-name (format "Find file on %s: " host)
                             (format "/ssh:%s:" host))))

(global-set-key (kbd "C-c f") #'my-tramp-find-file-on-host)

(provide 'my-tramp)
;;; my-tramp.el ends here
