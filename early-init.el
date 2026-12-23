;;; early-init.el --- Runs before the GUI frame is created  -*- lexical-binding: t; -*-

;; Disable UI chrome here (before the frame is drawn) to avoid a momentary
;; flash of the toolbar/menu-bar/scrollbar at startup.
(push '(menu-bar-lines . 0)   default-frame-alist)
(push '(tool-bar-lines . 0)   default-frame-alist)
(push '(vertical-scroll-bars) default-frame-alist)
(setq menu-bar-mode nil
      tool-bar-mode nil
      scroll-bar-mode nil)

;; Start maximized (also set here so it applies to the very first frame).
(push '(fullscreen . maximized) default-frame-alist)

;; macOS title bar: use light appearance so macOS draws a light-grey titlebar
;; (the dark theme bg made the strip read as too dark).  ns-appearance 'light
;; = light titlebar; ns-transparent-titlebar nil keeps macOS' own strip color
;; rather than mirroring the frame background.  (No-op on non-macOS builds.)
(push '(ns-appearance . light) default-frame-alist)
(push '(ns-transparent-titlebar . nil) default-frame-alist)

;; Speed up startup: raise the GC threshold during init, then restore a sane
;; value once startup finishes.  A huge threshold during load avoids dozens of
;; GC pauses; the after-init hook brings it back down so editing stays smooth.
(setq gc-cons-threshold most-positive-fixnum
      gc-cons-percentage 0.6)
(add-hook 'after-init-hook
          (lambda ()
            (setq gc-cons-threshold (* 32 1024 1024)  ; 32 MB
                  gc-cons-percentage 0.1)))

;; Avoid the file-name-handler cost during startup, restore afterwards.
;; Merge rather than overwrite on restore: handlers registered during init
;; (TRAMP's, since init.el requires it) must survive, or the first remote file
;; access goes through TRAMP's autoload handler, which re-loads tramp.el.
(defvar my--file-name-handler-alist file-name-handler-alist)
(setq file-name-handler-alist nil)
(add-hook 'after-init-hook
          (lambda ()
            (setq file-name-handler-alist
                  (delete-dups (append file-name-handler-alist
                                       my--file-name-handler-alist)))))

;; package.el is initialized explicitly in init.el; don't double-init.
(setq package-enable-at-startup nil)

;; Native compilation on macOS: pass the real macOS version to the gcc driver.
;; Emacs.app (emacs-app cask) bundles libgccjit from GCC 14.3, which guesses
;; the version as kernel-9 (kernel 27 -> 18.0); Apple's `as' rejects 17-25, so
;; every .eln fails with "error invoking gcc driver".  Workaround until
;; Emacs.app ships a newer libgccjit.  "-Wl,-w" keeps comp.el's Darwin default,
;; which setting the variable here would otherwise drop.
(when (eq system-type 'darwin)
  (let ((ver (ignore-errors (car (process-lines "sw_vers" "-productVersion")))))
    (when ver
      (setq native-comp-driver-options
            (list "-Wl,-w" (concat "-mmacosx-version-min=" ver))))))

;;; early-init.el ends here
