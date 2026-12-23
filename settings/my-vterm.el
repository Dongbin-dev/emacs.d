;;; my-vterm.el --- vterm tuned for Claude Code: whole frames, resizes, keys, alerts  -*- lexical-binding: t; -*-
;;
;; Loaded from init.el after the rest of the vterm setup.  Tested against
;; vterm-20260730.1414 and Claude Code 2.1.

(require 'cl-lib)
(require 'vterm)

;; --- Synchronized output -----------------------------------------------------
;; Programs that support it bracket each frame with ESC[?2026h ... ESC[?2026l
;; so the terminal can show the frame all at once.  libvterm ignores that
;; mode, so vterm redraws whenever its timer fires or a key was just sent,
;; often halfway through a frame: Claude's screen briefly shows a mix of the
;; old and new frame.  Track the brackets here and hold redraws until the
;; frame is complete.

(defvar my/vterm-sync-timeout 0.3
  "Seconds to wait for the end of a synchronized frame before redrawing anyway.")

(defvar-local my/vterm--sync-frame nil
  "Non-nil while the program is between ESC[?2026h and ESC[?2026l.")
(defvar-local my/vterm--sync-tail ""
  "Last bytes of the previous output chunk, to catch markers split across reads.")
(defvar-local my/vterm--sync-pending nil
  "Non-nil when a redraw was held back until the frame ends.")
(defvar-local my/vterm--sync-timer nil
  "Timer that forces a redraw if a frame never ends.")
(defvar-local my/vterm--sync-seen nil
  "Non-nil once the program has sent a synchronized frame.")
(defvar-local my/vterm--repaint nil
  "Non-nil while Claude is repainted after a resize; see Resizes below.")

(defun my/vterm--last-index (needle haystack)
  "Return the start of the last occurrence of NEEDLE in HAYSTACK, or nil."
  (let ((pos nil) (from 0) found)
    (while (setq found (string-search needle haystack from))
      (setq pos found from (1+ found)))
    pos))

(defun my/vterm--sync-filter (orig process input)
  "Around advice for `vterm--filter': note whether output ends inside a frame."
  (let ((buf (process-buffer process)))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (let* ((s (concat my/vterm--sync-tail input))
               (begin (my/vterm--last-index "\e[?2026h" s))
               (end (my/vterm--last-index "\e[?2026l" s)))
          (setq my/vterm--sync-tail (substring s (max 0 (- (length s) 7))))
          (when begin (setq my/vterm--sync-seen t))
          (cond ((and begin (or (null end) (> begin end)))
                 (setq my/vterm--sync-frame t))
                (end (setq my/vterm--sync-frame nil))))))
    (funcall orig process input)
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (when (and my/vterm--sync-pending (not my/vterm--sync-frame)
                   (not my/vterm--repaint))
          (my/vterm--sync-release buf))))))

(defun my/vterm--sync-release (buf)
  "Draw the held-back redraw in BUF now that its frame is complete.
Also drop any redraw timer still scheduled, so this redraw replaces it
instead of adding to it."
  (with-current-buffer buf
    (setq my/vterm--sync-pending nil)
    (when (timerp my/vterm--sync-timer) (cancel-timer my/vterm--sync-timer))
    (setq my/vterm--sync-timer nil)
    (when (timerp vterm--redraw-timer) (cancel-timer vterm--redraw-timer))
    (setq vterm--redraw-timer nil))
  (vterm--delayed-redraw buf))

(defun my/vterm--sync-expire (buf)
  "A frame in BUF never ended: stop waiting and redraw.
In copy mode the program's output is paused, so keep waiting instead.
During a full repaint, its own timeout does the redraw."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (setq my/vterm--sync-timer nil)
      (cond
       (vterm-copy-mode
        (setq my/vterm--sync-timer
              (run-with-timer my/vterm-sync-timeout nil #'my/vterm--sync-expire buf)))
       (my/vterm--repaint)
       (t
        (setq my/vterm--sync-frame nil)
        (when my/vterm--sync-pending
          (my/vterm--sync-release buf)))))))

(defun my/vterm--sync-hold (orig buffer)
  "Around advice for `vterm--delayed-redraw': wait for the frame to end.
Also wait while Claude repaints in full after a resize."
  (if (and (buffer-live-p buffer)
           (or (buffer-local-value 'my/vterm--sync-frame buffer)
               (buffer-local-value 'my/vterm--repaint buffer)))
      (with-current-buffer buffer
        ;; Leave `vterm--redraw-timer' as is: while it is non-nil, more
        ;; output in this frame won't schedule further redraws.  The
        ;; release at the end of the frame clears it.
        (setq my/vterm--sync-pending t)
        (unless (or my/vterm--sync-timer my/vterm--repaint)
          (setq my/vterm--sync-timer
                (run-with-timer my/vterm-sync-timeout nil
                                #'my/vterm--sync-expire buffer))))
    (funcall orig buffer)))

(advice-add 'vterm--filter :around #'my/vterm--sync-filter)
(advice-add 'vterm--delayed-redraw :around #'my/vterm--sync-hold)

;; Claude Code doesn't recognize vterm, so it only brackets frames when told
;; to.  (Takes effect for Claude sessions started in new vterm buffers.)
(add-to-list 'vterm-environment "CLAUDE_CODE_FORCE_SYNC_OUTPUT=1")

;; --- Resizes -----------------------------------------------------------------
;; On a resize, Claude Code repaints only what fits on the screen; the rows
;; already in the scrollback keep the old layout.  So a width change left the
;; last few screens in the scrollback twice (the old copy cut off on the right
;; by libvterm), and a height change lost the line where the scrollback meets
;; the screen.  After SIGCONT, the signal that resumes a suspended program,
;; Claude forgets what it drew and draws the whole conversation again from
;; the cursor.  So when Claude's resize repaint has filled the screen, send it
;; SIGCONT and erase vterm's screen and scrollback just before its next frame.
;; The terminal scrolls the new rows into the scrollback, which then holds the
;; conversation once, at the new size.  What the shell printed before Claude
;; started is written back above it first, as plain text.
;;
;; The erase waits until a complete synchronized frame (ESC[?2026h ...
;; ESC[?2026l) shows that Claude drew everything: it must start with Claude's
;; banner and cover the conversation rows below the buffer's last banner.
;; Incomplete/interrupted frames and redraws that leave rows out get no erase,
;; so the old scrollback stays, and the redraw then shows below it.  When
;; Claude draws everything again by itself, as when the conversation gets
;; shorter than the screen, its old rows stay above the new banner; the text
;; written back above Claude leaves out such a copy when all its rows come
;; again below the banner.

(defvar my/vterm-resize-delay 0.3
  "Seconds a new size must last before it reaches Claude.
Changes that end sooner, such as a buffer preview, are skipped.")

(defvar my/vterm-repaint-max-bytes (* 4 1024 1024)
  "Maximum bytes to buffer for a single SIGCONT redraw frame.
If a frame exceeds this before ending, feed it without erasing scrollback.")

(defvar-local my/vterm--size nil
  "Terminal size (COLS . ROWS) last set for this vterm.")
(defvar-local my/vterm--wanted nil
  "Size (COLS . ROWS) the windows asked for while it was held back.")
(defvar-local my/vterm--resize-timer nil
  "Timer that applies the held-back size once it has lasted.")
(defvar-local my/vterm--repaint-timer nil
  "Timer that gives up on the current step of a repaint.")
(defvar-local my/vterm--repaint-lines nil
  "Newlines so far in the frame being watched, or nil before it starts.")
(defvar-local my/vterm--repaint-seq 0
  "Count of full repaints started; skips stale deferred offscreen repaints.")
(defvar-local my/vterm--repaint-pre nil
  "Output from before Claude started, to write back after the erase.
`:keep' erases only the screen and keeps the scrollback.")
(defvar-local my/vterm--repaint-tail ""
  "Last bytes of the previous output chunk, for sequences split across reads.
Long enough for a word with color changes inside, such as \"Compacting\".")
(defvar-local my/vterm--repaint-held nil
  "Reversed list of output chunks held back until a redraw frame completes.")
(defvar-local my/vterm--repaint-held-bytes 0
  "Total bytes currently stored in `my/vterm--repaint-held'.")
(defvar-local my/vterm--repaint-holding-banner nil
  "Non-nil while `my/vterm--repaint-held' buffers a banner frame.")
(defvar-local my/vterm--repaint-held-tail ""
  "Last 7 bytes of `my/vterm--repaint-held', to spot split ESC[?2026l markers.")
(defvar-local my/vterm--repaint-hold-timer nil
  "Timer that feeds `my/vterm--repaint-held' if no more output comes.")
(defvar-local my/vterm--repaint-orig nil
  "(ORIG . PROCESS) that feeds held output to the terminal.")
(defvar-local my/vterm--alt-screen nil
  "Non-nil while the program shows the alternate screen.")
(defvar-local my/vterm--claude-job nil
  "(PGID . PID) for the foreground job checked last; PID is Claude's, or nil.")

(defvar my/vterm--apply-now nil
  "Buffer whose held-back size the next adjustment applies.")

;; Used by Compaction below, and by `my/vterm--repaint-step'.
(defconst my/vterm--erase-start "\e[H\e[2K\e[1B"
  "How Claude starts erasing the whole screen.")

(defun my/vterm--styled-regexp (text)
  "Regexp for TEXT as Claude writes it: colors may change between letters.
Claude's spinner shimmer does that: Compa ESC[38;5;153m cti ESC[38;5;147m ng."
  (mapconcat (lambda (c) (regexp-quote (string c))) text "\\(?:\e\\[[0-9;:]*m\\)*"))

(defconst my/vterm--styled-gap
  "\\(?:\e\\[[0-9;:]*m\\)*\\(?: \\|\e\\[[0-9]+G\\)\\(?:\e\\[[0-9;:]*m\\)*"
  "Regexp for the space between two words as Claude writes it.
Claude may move the cursor over a space instead of writing it.")

(defconst my/vterm--compacting-regexp
  (concat (my/vterm--styled-regexp "Compacting") my/vterm--styled-gap
          (my/vterm--styled-regexp "conversation"))
  "Claude's spinner while it compacts.")

(defconst my/vterm--compacted-regexp
  (concat (my/vterm--styled-regexp "Conversation") my/vterm--styled-gap
          (my/vterm--styled-regexp "compacted"))
  "Claude's note after a compaction.")

(defconst my/vterm--compacted-note-regexp
  (concat "[Cc]" (substring (my/vterm--styled-regexp "compacted") 1))
  "\"Compacted\" or \"compacted\", in any colors.")

(defvar-local my/vterm--compacting nil
  "Time Claude last showed \"Compacting\", or nil.")
(defvar-local my/vterm--compact-held nil
  "Output held back from the terminal while a compaction is watched.")
(defvar-local my/vterm--compact-erase nil
  "Non-nil when `my/vterm--compact-held' starts with Claude's erase.")
(defvar-local my/vterm--compact-timer nil
  "Timer that feeds the held output if no more comes.")
(defvar-local my/vterm--compact-orig nil
  "(ORIG . PROCESS) that feeds held output to the terminal.")
(defvar my/vterm--compact-no-repaint nil
  "Non-nil while a repaint is starting anyway, so a compaction starts none.")
(defvar my/vterm--offscreen-frame)

(defun my/vterm--claude-pid ()
  "PID of Claude Code if it runs in the foreground here, on the main screen.
Looks for a process named claude in the foreground process group, which
also finds it under sandbox/wrapper processes."
  (and (not my/vterm--alt-screen)
       (process-live-p vterm--process)
       (let* ((child (process-running-child-p vterm--process))
              (pgid (if (integerp child) child (process-id vterm--process))))
         ;; Never cache a nil PID: wrapper processes own the foreground
         ;; pgrp briefly before spawning claude.  Re-check if the cached PID
         ;; has exited.
         (unless (and (eql pgid (car my/vterm--claude-job))
                      (cdr my/vterm--claude-job)
                      (process-attributes (cdr my/vterm--claude-job)))
           (let ((pid (if (integerp child)
                          (cl-some
                           (lambda (p)
                             (let ((attrs (process-attributes p)))
                               (and (eql (alist-get 'pgrp attrs) pgid)
                                    (equal (alist-get 'comm attrs) "claude")
                                    p)))
                           (list-system-processes))
                        (let ((attrs (process-attributes pgid)))
                          (and (equal (alist-get 'comm attrs) "claude") pgid)))))
             (setq my/vterm--claude-job (and pid (cons pgid pid)))))
         (cdr my/vterm--claude-job))))

(defconst my/vterm--banner-regexp "^.\\{0,20\\}Claude Code v[0-9]+\\.[0-9]"
  "Claude's banner row in the buffer.")

(defconst my/vterm--redraw-start-regexp
  (concat "\\`\e\\[\\?2026h\\(?:[^\e\n]\\|\e\\[[0-9;:?]*[mGhl]\\)\\{0,80\\}"
          (my/vterm--styled-regexp "Claude") my/vterm--styled-gap
          (my/vterm--styled-regexp "Code") my/vterm--styled-gap "v[0-9]")
  "How a frame starts that draws everything from the top: with Claude's
banner, and no cursor moves before it other than to a column.")

(defconst my/vterm--box-rule-regexp "[─━═]\\{4,\\}"
  "Horizontal rule runs whose length changes when the terminal width changes.")

(defconst my/vterm--box-only-regexp "\\`[╭╮╰╯├┤┬┴┼─━═│┃]+\\'"
  "Pure box-drawing border rows with no conversation text.")

(defconst my/vterm--collapse-row-regexp
  "\\`…\\+\\([0-9]+\\)lines\\(?:([^)]*)\\)?\\'"
  "Bare row showing a collapsed tool or command output block.")

(defconst my/vterm--collapse-at-regexp
  "…\\+\\([0-9]+\\)lines\\(?:([^)]*)\\)?"
  "Collapsed output marker inside concatenated bare conversation text.")

(defconst my/vterm--truncated-row-regexp "\\`\\.\\.\\.[0-9]+rowsarenotshown"
  "Claude's marker when a redraw omits rows (>128M cells).")

(defun my/vterm--bare (text)
  "TEXT without spaces, to compare rows that Claude spaced differently."
  (replace-regexp-in-string "[ \t\r\u00a0]+" "" text))

(defun my/vterm--norm-row (row)
  "Normalize bare ROW by removing width-dependent box rules."
  (let ((s (replace-regexp-in-string my/vterm--box-rule-regexp "" row)))
    (if (string-match-p my/vterm--box-only-regexp s) "" s)))

(defun my/vterm--strip-chrome (lines)
  "Return LINES without Claude's trailing spinner, tip, and prompt box.
Only searches the bottom viewport so rules earlier in the conversation are
not mistaken for the prompt box."
  (let* ((rows (or (and my/vterm--size (cdr my/vterm--size)) 50))
         (n (length lines))
         (offset (max 0 (- n rows)))
         (tail (nthcdr offset lines))
         (chrome (my/vterm--chrome-start tail)))
    (if chrome
        (cl-subseq lines 0 (+ offset chrome))
      lines)))

(defun my/vterm--extract-conv-rows (lines)
  "Extract normalized non-empty bare conversation rows from LINES.
LINES start at Claude's banner row; banner rows and trailing prompt chrome
are dropped."
  (let ((bare (mapcar #'my/vterm--bare (my/vterm--strip-chrome lines))))
    (while (and bare (not (string-empty-p (car bare)))) (pop bare))
    (while (and bare (string-empty-p (car bare))) (pop bare))
    (let (out)
      (dolist (r bare)
        (let ((nr (my/vterm--norm-row r)))
          (unless (string-empty-p nr)
            (push nr out))))
      (nreverse out))))

(defun my/vterm--buffer-conv-rows ()
  "Conversation rows below Claude's last banner in the current buffer.
Returns `no-banner' if no banner remains in the buffer (e.g. scrolled past
`vterm-max-scrollback'), or a list of normalized bare rows (possibly nil)."
  (save-excursion
    (goto-char (point-max))
    (if (not (re-search-backward my/vterm--banner-regexp nil t))
        'no-banner
      (let* ((end (if (and (> (point-max) (point))
                           (eq (char-before (point-max)) ?\n))
                      (1- (point-max))
                    (point-max)))
             (lines (split-string (buffer-substring-no-properties (point) end)
                                  "\n")))
        (my/vterm--extract-conv-rows lines)))))

(defun my/vterm--frame-conv-rows (frame)
  "Extract normalized non-empty bare conversation rows from raw FRAME."
  (let* ((decoded (if (multibyte-string-p frame)
                      frame
                    (decode-coding-string frame 'utf-8-unix t)))
         (plain (replace-regexp-in-string
                 "\e\\(?:\\][^\a\e]*\\(?:\a\\|\e\\\\\\)?\\|\\[[0-9;:?<=>]*[ -/]*[@-~]\\|[^][]\\)"
                 "" decoded)))
    (my/vterm--extract-conv-rows (split-string plain "\n"))))

(defun my/vterm--same-row (a b)
  "Non-nil if bare rows A and B start the same: up to the shorter one, or 30
characters, as rows wrap and get cut at other places after a width change."
  (let ((n (min 30 (length a) (length b))))
    (and (> n 0) (string= (substring a 0 n) (substring b 0 n)))))

(defun my/vterm--collapse-at (text pos)
  "If TEXT at POS starts with a Claude collapse marker, return (COUNT . END)."
  (when (and (< pos (length text))
             (string-match my/vterm--collapse-at-regexp text pos)
             (= (match-beginning 0) pos))
    (cons (string-to-number (match-string 1 text)) (match-end 0))))

(defun my/vterm--prefix-before-collapse (row text pos)
  "If TEXT at POS matches a prefix of ROW right before a collapse marker,
return (COUNT . MARKER-END).
Narrowing the terminal can wrap the last preview row of a collapsed output
so its tail moves into \"… +N lines\"."
  (when (and (< pos (length text))
             (string-match my/vterm--collapse-at-regexp text pos))
    (let* ((col-beg (match-beginning 0))
           (prefix-len (- col-beg pos)))
      (when (and (> prefix-len 0)
                 (< prefix-len (length row))
                 (string= (substring row 0 prefix-len)
                          (substring text pos col-beg)))
        (cons (string-to-number (match-string 1 text))
              (match-end 0))))))

(defun my/vterm--redraw-covers-p (old-rows new-rows)
  "Non-nil if NEW-ROWS preserves all conversation rows in OLD-ROWS.
Accounts for line re-wrapping across width changes, a single pre-SIGCONT
viewport overlap seam, and tool/command blocks collapsed into
\"… +N lines (ctrl+o to expand)\"."
  (cond
   ((cl-some (lambda (r) (string-match-p my/vterm--truncated-row-regexp r))
             new-rows)
    nil)
   ((null old-rows) t)
   ((null new-rows) nil)
   ((and (not (string-match-p my/vterm--collapse-row-regexp (car old-rows)))
         (not (my/vterm--same-row (car old-rows) (car new-rows))))
    nil)
   (t
    (let ((new-text (mapconcat #'identity new-rows ""))
          (pos 0)
          (rewinds 0)
          (collapse-left 0)
          (collapse-end nil)
          (ok t))
      (dolist (r old-rows)
        (when ok
          (cond
           ;; A collapse-count row in OLD ("…+17lines") may change count on
           ;; width resize ("…+18lines") or be expanded in NEW.
           ((string-match-p my/vterm--collapse-row-regexp r)
            (let ((end (or collapse-end
                           (cdr (my/vterm--collapse-at new-text pos)))))
              (setq collapse-left 0
                    collapse-end nil)
              (when end (setq pos end))))
           ;; Currently skipping rows absorbed by a collapse marker in NEW;
           ;; never swallow top-level turn/command boundaries.
           ((and (> collapse-left 0)
                 (not (string-match-p "\\`[❯⏺✻!]" r))
                 (not (eql (string-search r new-text collapse-end) collapse-end)))
            (setq collapse-left (1- collapse-left)))
           (t
            (when collapse-end
              (setq pos collapse-end
                    collapse-left 0
                    collapse-end nil))
            (let ((found (string-search r new-text pos)))
              (cond
               (found
                (setq pos (+ found (length r))))
               ;; NEW collapsed an expanded block (or wrapped the tail of its
               ;; last preview row into a collapse marker) right at POS.
               ((and (not (string-match-p "\\`[❯⏺✻!]" r))
                     (let ((col (or (my/vterm--collapse-at new-text pos)
                                    (my/vterm--prefix-before-collapse
                                     r new-text pos))))
                       (when col
                         (setq collapse-left (1- (max 1 (* 2 (car col))))
                               collapse-end (cdr col))
                         t))))
               ;; At most one backward seam rewind for pre-SIGCONT viewport
               ;; duplication (SIGWINCH redrew the bottom screen before SIGCONT).
               ((and (< rewinds 1)
                     (let ((back (string-search r new-text 0)))
                       (when (and back (< back pos))
                         (cl-incf rewinds)
                         (setq pos (+ back (length r)))
                         t))))
               (t
                (setq ok nil))))))))
      ok))))

(defun my/vterm--set-pty-size (size)
  "Give the terminal and its pty SIZE, (COLS . ROWS)."
  (let ((inhibit-read-only t))
    (vterm--set-size vterm--term (cdr size) (car size)))
  (set-process-window-size vterm--process (cdr size) (car size))
  (setq my/vterm--size size))

(defun my/vterm--cancel-resize ()
  "Drop the held-back size, if any."
  (when (timerp my/vterm--resize-timer)
    (cancel-timer my/vterm--resize-timer))
  (setq my/vterm--resize-timer nil
        my/vterm--wanted nil))

(defun my/vterm--adjust-size (orig process windows)
  "Around advice for `vterm--window-adjust-process-window-size'.
While Claude runs, hold a new size back until it has lasted
`my/vterm-resize-delay' seconds, then resize and repaint Claude."
  (let ((size (cl-letf (((symbol-function 'vterm--set-size) #'ignore))
                (funcall orig process windows))))
    (cond
     ;; Copy mode, or no live process: vterm leaves the size alone.
     ((null size) nil)
     ;; Mid-repaint: the end of the repaint applies it.
     (my/vterm--repaint
      (setq my/vterm--wanted size)
      nil)
     ;; Unchanged, or back where it was before the held-back change.
     ((equal size my/vterm--size)
      (my/vterm--cancel-resize)
      size)
     ;; The repaint needs Claude's frames delimited by synchronized output.
     ((and my/vterm--size my/vterm--sync-seen (my/vterm--claude-pid))
      (cond
       ((eq my/vterm--apply-now (current-buffer))
        (my/vterm--cancel-resize)
        (setq my/vterm--repaint-pre nil)
        (my/vterm--repaint-step 'resized 2)
        (my/vterm--set-pty-size size))
       ((not (equal size my/vterm--wanted))
        (my/vterm--cancel-resize)
        (setq my/vterm--wanted size
              my/vterm--resize-timer
              (run-with-timer my/vterm-resize-delay nil
                              #'my/vterm--resize-now (current-buffer)))))
      nil)
     (t
      (my/vterm--cancel-resize)
      (let ((inhibit-read-only t))
        (vterm--set-size vterm--term (cdr size) (car size)))
      (setq my/vterm--size size)))))

(defun my/vterm--resize-now (buf)
  "The size held back in BUF has lasted: apply it, if its windows still want it.
If BUF isn't shown or is in copy mode now, nothing is applied; forget the
size, so the next adjustment holds it back again."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (setq my/vterm--resize-timer nil
            my/vterm--wanted nil))
    (let ((my/vterm--apply-now buf))
      (window--adjust-process-windows))))

(defun my/vterm--repaint-clear-held ()
  "Reset the held-frame accumulator for the current buffer."
  (when (timerp my/vterm--repaint-hold-timer)
    (cancel-timer my/vterm--repaint-hold-timer))
  (setq my/vterm--repaint-held nil
        my/vterm--repaint-held-bytes 0
        my/vterm--repaint-holding-banner nil
        my/vterm--repaint-held-tail ""
        my/vterm--repaint-hold-timer nil))

(defun my/vterm--repaint-step (state secs)
  "Move the repaint to STATE, and give up on it after SECS.
States: `resized' while Claude repaints for the new size, `resumed'
once it has SIGCONT."
  ;; Output held for a compaction or earlier repaint step goes first.
  (when my/vterm--compact-held
    (let ((my/vterm--compact-no-repaint t))
      (my/vterm--compact-release (current-buffer))))
  (when my/vterm--repaint-held
    (my/vterm--repaint-flush (current-buffer)))
  (when (timerp my/vterm--repaint-timer)
    (cancel-timer my/vterm--repaint-timer))
  (setq my/vterm--repaint state
        my/vterm--repaint-lines nil
        my/vterm--offscreen-frame nil
        my/vterm--repaint-timer
        (run-with-timer secs nil #'my/vterm--repaint-done (current-buffer))))

(defun my/vterm--repaint-filter (orig process input)
  "Around advice for `vterm--filter': track the alternate screen, and drive
the repaint after a resize."
  (let ((buf (process-buffer process)))
    (if (not (buffer-live-p buf))
        (funcall orig process input)
      (with-current-buffer buf
        (let* ((tail-len (length my/vterm--repaint-tail))
               (s (concat my/vterm--repaint-tail input))
               (alt-on (my/vterm--last-index "\e[?1049h" s))
               (alt-off (my/vterm--last-index "\e[?1049l" s)))
          (setq my/vterm--repaint-tail (substring s (max 0 (- (length s) 512))))
          (cond ((and alt-on (or (null alt-off) (> alt-on alt-off)))
                 (setq my/vterm--alt-screen t
                       my/vterm--offscreen-frame nil))
                (alt-off
                 (setq my/vterm--alt-screen nil
                       my/vterm--offscreen-frame nil)))
          (pcase my/vterm--repaint
            ('nil
             (let ((compacting my/vterm--compacting))
               (my/vterm--compact-feed orig process input s)
               ;; A compaction's own erase is left to Compaction below.
               (unless (or my/vterm--compact-held
                           (and compacting (null my/vterm--compacting)))
                 (my/vterm--offscreen-check s tail-len))))
            ('resumed
             (my/vterm--repaint-resumed orig process input))
            (_ (funcall orig process input)
               (my/vterm--repaint-watch buf s tail-len))))))))

(defun my/vterm--write-chunks (str)
  "Write STR to `vterm--term' in 16 KB chunks so C's stack VLA never overflows."
  (let ((len (length str)) (i 0))
    (while (< i len)
      (let ((end (min len (+ i 16384))))
        (vterm--write-input vterm--term (substring str i end))
        (setq i end)))))

(defun my/vterm--feed-chunks (orig process str)
  "Feed STR to ORIG/PROCESS in 16 KB chunks so C's stack VLA never overflows."
  (let ((len (length str)) (i 0))
    (while (< i len)
      (let ((end (min len (+ i 16384))))
        (funcall orig process (substring str i end))
        (setq i end)))))

(defun my/vterm--repaint-resumed (orig process input)
  "Feed INPUT with ORIG while waiting for Claude to draw everything again.
Buffer an identified banner frame until its closing ESC[?2026l arrives, and
erase scrollback only once the complete frame is verified to cover the
existing conversation rows."
  (when (timerp my/vterm--repaint-hold-timer)
    (cancel-timer my/vterm--repaint-hold-timer))
  (setq my/vterm--repaint-hold-timer nil
        my/vterm--repaint-orig (cons orig process))
  (let ((data nil))
    (if my/vterm--repaint-holding-banner
        ;; Fast O(len(input)) path while accumulating a banner frame.
        (let ((probe (concat my/vterm--repaint-held-tail input)))
          (push input my/vterm--repaint-held)
          (cl-incf my/vterm--repaint-held-bytes (length input))
          (setq my/vterm--repaint-held-tail
                (substring probe (max 0 (- (length probe) 7))))
          (if (and (not (string-search "\e[?2026l" probe))
                   (not (string-search "\e[?2026h" probe))
                   (<= my/vterm--repaint-held-bytes my/vterm-repaint-max-bytes))
              (setq my/vterm--repaint-hold-timer
                    (run-with-timer 1.0 nil #'my/vterm--repaint-hold-timeout
                                    (current-buffer)))
            (setq data (apply #'concat (nreverse my/vterm--repaint-held)))
            (my/vterm--repaint-clear-held)))
      (setq data (if my/vterm--repaint-held
                     (apply #'concat (nreverse (cons input my/vterm--repaint-held)))
                   input))
      (my/vterm--repaint-clear-held))
    (when data
      (let ((fed 0) (pos 0) hold hold-banner begin)
        (while (and pos (setq begin (string-search "\e[?2026h" data pos)))
          ;; Feed what comes before the frame, so the buffer is up to date.
          (when (< fed begin)
            (my/vterm--feed-chunks orig process (substring data fed begin))
            (setq fed begin))
          (let ((verdict (my/vterm--redraw-verdict data begin)))
            (pcase verdict
              ('wait-prefix (setq hold begin hold-banner nil pos nil))
              ('wait-frame  (setq hold begin hold-banner t pos nil))
              ('no          (setq pos (1+ begin)))
              ('yes
               ;; Clear any buffered partial escape/UTF-8 sequence from before
               ;; the erase, and reset SGR + scroll region before writing
               ;; pre-text.  The complete frame is already in DATA.
               (setq vterm--undecoded-bytes nil)
               (if (eq my/vterm--repaint-pre :keep)
                   (vterm--write-input vterm--term "\e[0m\e[r\e[H\e[2J")
                 (vterm--write-input vterm--term "\e[0m\e[r\e[H\e[2J\e[3J")
                 (my/vterm--write-chunks my/vterm--repaint-pre))
               (cl-incf my/vterm--repaint-seq)
               (my/vterm--feed-chunks orig process (substring data begin))
               (my/vterm--repaint-done (current-buffer))
               (setq fed (length data) pos nil))
              ((or 'partial 'no-banner 'too-large)
               ;; Erasing would risk losing rows (redraw left rows out, exceeded
               ;; buffer cap, or banner scrolled past `vterm-max-scrollback'):
               ;; let it draw below without wiping scrollback.
               (when (memq verdict '(partial too-large))
                 (message "vterm: Claude's redraw left rows out; kept the old text"))
               (my/vterm--feed-chunks orig process (substring data begin))
               (my/vterm--repaint-done (current-buffer))
               (setq fed (length data) pos nil)))))
        (when pos
          ;; An end that may be the start of a frame.
          (setq hold (max fed (- (length data)
                                 (my/vterm--prefix-length data "\e[?2026h")))))
        (when (< fed (or hold (length data)))
          (my/vterm--feed-chunks orig process (substring data fed hold)))
        (when (and hold (< hold (length data)))
          (let ((tail (substring data hold)))
            (setq my/vterm--repaint-held (list tail)
                  my/vterm--repaint-held-bytes (length tail)
                  my/vterm--repaint-holding-banner hold-banner
                  my/vterm--repaint-held-tail
                  (if hold-banner
                      (substring tail (max 0 (- (length tail) 7)))
                    ""))
            (when hold-banner
              ;; Give a large banner frame up to 5s total to finish.
              (when (timerp my/vterm--repaint-timer)
                (cancel-timer my/vterm--repaint-timer))
              (setq my/vterm--repaint-timer
                    (run-with-timer 5 nil #'my/vterm--repaint-done
                                    (current-buffer))))
            (setq my/vterm--repaint-hold-timer
                  (run-with-timer (if hold-banner 1.0 0.2) nil
                                  #'my/vterm--repaint-hold-timeout
                                  (current-buffer)))))))))

(defun my/vterm--redraw-verdict (data begin)
  "Whether the frame at BEGIN in DATA safely replaces Claude's scrollback.
`yes' if it is a complete synchronized frame (closed by ESC[?2026l), starts
with Claude's banner, and covers all conversation rows below the buffer's
last banner; this also sets `my/vterm--repaint-pre'.  `no-banner' if no
banner remains in the buffer.  `partial' if a complete banner frame omits
rows.  `too-large' if an unclosed banner frame exceeds
`my/vterm-repaint-max-bytes'.  `no' if it does not start with the banner or
was superseded by another ESC[?2026h before closing.  `wait-prefix' or
`wait-frame' if more output is needed."
  (let* ((stop (string-search "\e[?2026l" data begin))
         (next-begin (string-search "\e[?2026h" data (1+ begin)))
         (head-end (min (or stop (length data)) (+ begin 1024)))
         (head (substring data begin head-end)))
    (cond
     ;; Unclosed frame superseded by a new synchronized frame start.
     ((and next-begin (or (null stop) (< next-begin stop)))
      'no)
     ((not (string-match-p my/vterm--redraw-start-regexp head))
      (if (or stop (string-search "\n" head) (>= (length head) 1024))
          'no
        'wait-prefix))
     ;; Matched banner start: never erase until ESC[?2026l arrives.
     ((and (null stop) (> (- (length data) begin) my/vterm-repaint-max-bytes))
      'too-large)
     ((null stop)
      'wait-frame)
     ;; Only the screen gets erased (tall compaction): frame is complete.
     ((eq my/vterm--repaint-pre :keep) 'yes)
     (t
      ;; Redraw first so the buffer reflects everything fed before BEGIN.
      (let ((inhibit-read-only t))
        (vterm--redraw vterm--term))
      (let ((old-rows (my/vterm--buffer-conv-rows)))
        (cond
         ((eq old-rows 'no-banner) 'no-banner)
         ((my/vterm--redraw-covers-p
           old-rows
           (my/vterm--frame-conv-rows (substring data begin stop)))
          (setq my/vterm--repaint-pre (my/vterm--pre-claude-output))
          'yes)
         (t 'partial)))))))

(defun my/vterm--repaint-flush (buf)
  "Feed the output held back in BUF's repaint as it is, without erasing."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (let ((chunks (nreverse my/vterm--repaint-held))
            (orig (car my/vterm--repaint-orig))
            (process (cdr my/vterm--repaint-orig)))
        (my/vterm--repaint-clear-held)
        (when (and chunks (process-live-p process))
          (dolist (chunk chunks)
            (my/vterm--feed-chunks orig process chunk)))))))

(defun my/vterm--repaint-hold-timeout (buf)
  "Handle idle timeout on held repaint output in BUF without erasing."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (let ((was-banner my/vterm--repaint-holding-banner))
        (my/vterm--repaint-flush buf)
        (when was-banner
          (my/vterm--repaint-done buf))))))

(defun my/vterm--bare-rows (beg end)
  "The rows from BEG to END that aren't blank, bare (see `my/vterm--bare')."
  (save-excursion
    (goto-char beg)
    (let (rows)
      (while (< (point) end)
        (let ((row (my/vterm--bare (buffer-substring-no-properties
                                    (point) (min end (line-end-position))))))
          (unless (string-empty-p row) (push row rows)))
        (forward-line 1))
      (nreverse rows))))

(defun my/vterm--shown-again (rows shown)
  "Non-nil if ROWS all come, in order, in the vector SHOWN."
  (let ((i 0) (n (length shown)))
    (while (and rows (< i n))
      (when (equal (car rows) (aref shown i))
        (pop rows))
      (cl-incf i))
    (null rows)))

(defun my/vterm--pre-claude-output ()
  "The buffer text above Claude's banner, as terminal output; \"\" if none.
Claude draws its banner (\"Claude Code vX.Y\") first, so the text above
the last one came from the shell, or from before a compaction or /clear.
When Claude draws everything again by itself, the rows it drew before stay
above its new banner; leave out such a copy if all its rows come again
below the last banner, as Claude draws those again."
  (save-excursion
    (goto-char (point-max))
    (if (re-search-backward my/vterm--banner-regexp nil t)
        (let* ((start (point))
               (shown (vconcat (my/vterm--bare-rows start (point-max))))
               pre)
          (while (and (re-search-backward my/vterm--banner-regexp nil t)
                      (my/vterm--shown-again (my/vterm--bare-rows (point) start)
                                             shown))
            (setq start (point)))
          (setq pre (filter-buffer-substring (point-min) start))
          ;; The banner's row can be marked as wrapped from the row above,
          ;; and the filter then drops that newline; Claude must still
          ;; start on a row of its own.
          (string-replace "\n" "\r\n"
                          (if (or (string-empty-p pre) (string-suffix-p "\n" pre))
                              pre
                            (concat pre "\n"))))
      "")))

(defun my/vterm--repaint-watch (buf s from)
  "Follow Claude's frame in output S of BUF, new from index FROM."
  (with-current-buffer buf
    (let ((rows (cdr my/vterm--size))
          clear end)
      (when (and (eq my/vterm--repaint 'resized) (null my/vterm--repaint-lines))
        ;; Claude's resize repaint clears the screen a row at a time
        ;; (ESC[2K ESC[1B per row), then draws what fits.
        (when (setq clear (string-search "\e[2K\e[1B\e[2K\e[1B" s (max 0 (- from 15))))
          (setq my/vterm--repaint-lines 0
                from clear)))
      (when my/vterm--repaint-lines
        ;; Start a little early to catch a marker split across reads.
        (setq end (string-search "\e[?2026l" s (max 0 (- from 7))))
        (cl-incf my/vterm--repaint-lines
                 (cl-count ?\n s :start from :end (or end (length s))))
        (when end
          ;; If Claude drew less than a screen, nothing went to scrollback.
          (if (< my/vterm--repaint-lines (- rows 2))
              (my/vterm--repaint-done buf)
            (my/vterm--repaint-step 'resumed 2)
            (signal-process (cdr my/vterm--claude-job) 'SIGCONT)))))))

(defun my/vterm--repaint-done (buf)
  "End the repaint in BUF and show the result."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (when my/vterm--repaint
        (when (timerp my/vterm--repaint-timer)
          (cancel-timer my/vterm--repaint-timer))
        (when my/vterm--repaint-held
          (my/vterm--repaint-flush buf))
        (if vterm-copy-mode
            ;; Output is paused in copy mode, so finish after it.
            (setq my/vterm--repaint-timer
                  (run-with-timer 0.5 nil #'my/vterm--repaint-done buf))
          (setq my/vterm--repaint nil
                my/vterm--repaint-timer nil
                my/vterm--repaint-pre nil)
          (when my/vterm--sync-pending
            (my/vterm--sync-release buf))
          ;; The windows asked for another size meanwhile.
          (when my/vterm--wanted
            (setq my/vterm--wanted nil)
            (run-at-time 0 nil #'window--adjust-process-windows)))))))

(defun my/vterm--init-size ()
  "Record the size `vterm-mode' gave the new terminal."
  (setq my/vterm--size
        (cons (max (- (window-max-chars-per-line) (vterm--get-margin-width))
                   vterm-min-window-width)
              (window-body-height))))

;; Depth -90: run before init.el's font remap, as `vterm-mode' sized the
;; terminal with the font it had then.
(add-hook 'vterm-mode-hook #'my/vterm--init-size -90)
(advice-add 'vterm--window-adjust-process-window-size :around #'my/vterm--adjust-size)
(advice-add 'vterm--filter :around #'my/vterm--repaint-filter)

;; --- Compaction --------------------------------------------------------------
;; When Claude compacts the conversation, it erases the screen a row at a
;; time (ESC[H, then ESC[2K ESC[1B per row) and draws its banner,
;; "Conversation compacted" and the reply it keeps.  Erased rows never reach
;; the scrollback, so what was on the screen, the end of the conversation
;; before the compaction, is lost.  So once Claude has shown "Compacting",
;; hold its output from the next such erase until the frame ends.  If the
;; frame says "compacted", first scroll the rows above Claude's spinner and
;; prompt box into the scrollback.  When the new conversation is taller than
;; the screen, Claude draws only its end, without the banner; then also have
;; it draw everything again below the scrollback, so later resizes find the
;; banner (see Resizes).  What Claude keeps from before then shows twice.

(defun my/vterm--prefix-length (s seq)
  "Length of the longest end of S that starts SEQ, short of all of SEQ."
  (let ((n (min (1- (length seq)) (length s))))
    (while (and (> n 0) (not (string-suffix-p (substring seq 0 n) s)))
      (setq n (1- n)))
    n))

(defun my/vterm--compact-feed (orig process input s)
  "Feed INPUT with ORIG, keeping the rows a compaction erases.
S is INPUT with the end of the previous chunk in front of it."
  (when (string-match-p my/vterm--compacting-regexp s)
    (setq my/vterm--compacting (float-time)))
  (if (not (or my/vterm--compact-held
               (and my/vterm--compacting (not my/vterm--alt-screen)
                    (< (- (float-time) my/vterm--compacting) 1800))))
      (funcall orig process input)
    (let ((held (concat my/vterm--compact-held input)))
      (when (timerp my/vterm--compact-timer)
        (cancel-timer my/vterm--compact-timer))
      (setq my/vterm--compact-held nil
            my/vterm--compact-timer nil
            my/vterm--compact-orig (cons orig process))
      (unless my/vterm--compact-erase
        (let ((i (string-search my/vterm--erase-start held)))
          (if i
              (progn (funcall orig process (substring held 0 i))
                     (setq held (substring held i)
                           my/vterm--compact-erase t))
            ;; Hold back an end that may be the start of the erase.
            (let ((k (my/vterm--prefix-length held my/vterm--erase-start)))
              (funcall orig process (substring held 0 (- (length held) k)))
              (setq held (and (> k 0) (substring held (- k))))))))
      (when held
        (setq my/vterm--compact-held held)
        (if (and my/vterm--compact-erase
                 (or (string-match-p my/vterm--compacted-regexp held)
                     (string-search "\e[?2026l" held)
                     (> (length held) 262144)))
            (my/vterm--compact-release (current-buffer))
          (setq my/vterm--compact-timer
                (run-with-timer (if my/vterm--compact-erase 1 0.2) nil
                                #'my/vterm--compact-release (current-buffer))))))))

(defun my/vterm--compact-release (buf)
  "Feed the output held in BUF, keeping the screen first if Claude compacted."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (when (timerp my/vterm--compact-timer)
        (cancel-timer my/vterm--compact-timer))
      (let ((held my/vterm--compact-held)
            (orig (car my/vterm--compact-orig))
            (process (cdr my/vterm--compact-orig))
            tall)
        (setq my/vterm--compact-timer nil
              my/vterm--compact-held nil)
        (when (and held my/vterm--compact-erase)
          (setq my/vterm--compact-erase nil)
          (let* ((end (or (string-search "\e[?2026l" held) (length held)))
                 (header (string-match my/vterm--compacted-regexp held))
                 (note (string-match my/vterm--compacted-note-regexp held))
                 (rows (and my/vterm--size (cdr my/vterm--size)))
                 ;; When the post-compaction view is taller than the screen,
                 ;; Claude draws only the bottom viewport, so both "Conversation
                 ;; compacted" and "Compacted" can sit above the viewport.
                 (full-screen (and rows
                                   (>= (cl-count ?\n held :end end) (- rows 2)))))
            (when (or (and note (< note end)) full-screen)
              (setq my/vterm--compacting nil)
              (my/vterm--keep-screen)
              (unless (and header (< header end))
                (setq tall t)))))
        (when (and held (process-live-p process))
          (my/vterm--feed-chunks orig process held))
        ;; Claude drew only the end of its new conversation, so its banner
        ;; isn't in the buffer, and the next resize would erase everything
        ;; from before the compaction.  Have Claude draw it all now, below
        ;; the scrollback.
        (when (and tall (null my/vterm--repaint) (not my/vterm--compact-no-repaint)
                   (my/vterm--claude-pid))
          (setq my/vterm--repaint-pre :keep)
          (my/vterm--repaint-step 'resumed 2)
          (signal-process (cdr my/vterm--claude-job) 'SIGCONT))))))

(defun my/vterm--chrome-start (lines)
  "Index in LINES where Claude's spinner, tip and prompt box start, or nil.
The prompt box is two rules of ─ around the ❯ input; above it can be
the spinner line and a tip.  Claude writes a no-break space after some glyphs."
  (let ((rules (cl-loop for l in lines for i from 0
                        when (string-match-p "\\`─\\{20,\\}" l) collect i)))
    (when (and (>= (length rules) 2)
               (string-match-p "\\`[ \t]*❯" (nth (1+ (car (last rules 2))) lines)))
      (let ((i (car (last rules 2))))
        (while (and (> i 0)
                    (string-match-p
                     "\\`\\(?:[ \t]*\\|[·✢✳✶✻✽*][ \u00a0].*\\|[ \t]*⎿.\\{1,4\\}Tip:.*\\)\\'"
                     (nth (1- i) lines)))
          (setq i (1- i)))
        ;; Keep one blank row after the conversation.
        (if (string-match-p "\\`[ \t]*\\'" (nth i lines)) (1+ i) i)))))

(defun my/vterm--keep-screen ()
  "Scroll the screen rows above Claude's prompt box into the scrollback.
Without a prompt box, scroll up to the last row that isn't blank."
  (let ((inhibit-read-only t))
    (vterm--redraw vterm--term))
  (let* ((rows (or (cdr my/vterm--size) (window-body-height)))
         (lines (save-excursion
                  ;; Every vterm row ends with \n, so (point-max) sits on an
                  ;; empty trailing line after the last visible row.  Step
                  ;; back past that \n so `forward-line' lands on row 1.
                  (let ((end (if (and (> (point-max) (point-min))
                                      (eq (char-before (point-max)) ?\n))
                                 (1- (point-max))
                               (point-max))))
                    (goto-char end)
                    (forward-line (- 1 rows))
                    (split-string (buffer-substring-no-properties
                                   (line-beginning-position) end)
                                  "\n"))))
         (n (or (my/vterm--chrome-start lines)
                (1+ (or (cl-position-if (lambda (l) (string-match-p "[^ \t]" l))
                                        lines :from-end t)
                        -1)))))
    (when (> n 0)
      (vterm--write-input vterm--term
                          (concat "\e[0m\e[r"
                                  (format "\e[%d;1H" rows)
                                  (make-string n ?\n))))))

;; --- Changes above the screen ------------------------------------------------
;; Claude shows the output of the newest `!' command in full and shrinks the
;; one before it to a few lines.  When the conversation is taller than the
;; screen, that change is above the screen, where Claude can't redraw.  So it
;; redraws only the screen: from its top row after scrolling a few rows, or
;; after erasing it when the conversation got shorter.  The end of the
;; previous output, the replies after it, and the new command with the start
;; of its output then never reach the scrollback.  Outside a compaction or a
;; resize, Claude moves the cursor up to the top row, or erases the screen
;; and fills it again, only for changes like this.  So after such a frame
;; have it draw everything again, as after a resize (see Resizes).  An erase
;; that leaves the screen part empty, as /clear does, drew all there was.

(defvar my/vterm-offscreen-interval 2
  "Fewest seconds between two repaints for changes above the screen.")

(defvar-local my/vterm--offscreen-frame nil
  "State of the frame coming in: t if it moved the cursor up to the top row,
the newlines so far if it started with Claude's erase, else nil.")
(defvar-local my/vterm--offscreen-timer nil
  "Timer that starts the repaint for a change above the screen.")
(defvar-local my/vterm--offscreen-last 0
  "Time the last repaint for a change above the screen started.")
(defvar-local my/vterm--offscreen-seq nil
  "`my/vterm--repaint-seq' when `my/vterm--offscreen-timer' was scheduled.")

(defun my/vterm--offscreen-check (s from)
  "Watch output S, new from index FROM, for frames that redraw the whole screen.
Once such a frame ends, schedule a repaint."
  (when (and my/vterm--sync-seen (not my/vterm--alt-screen) my/vterm--size)
    (let ((rows (cdr my/vterm--size))
          ;; Start a little early to catch a sequence split across reads.
          (pos (max 0 (- from 10)))
          (more t))
      (while more
        (if (null my/vterm--offscreen-frame)
            ;; Cursor up by a screen, or Claude's erase (`my/vterm--erase-start').
            (if (not (string-match "\e\\[\\(?:\\([0-9]+\\)A\\|H\e\\[2K\e\\[1B\\)" s pos))
                (setq more nil)
              (setq pos (match-end 0))
              (when (> pos from)
                (cond ((null (match-beginning 1))
                       (setq my/vterm--offscreen-frame 0))
                      ((>= (string-to-number (match-string 1 s)) (1- rows))
                       (setq my/vterm--offscreen-frame t)))))
          (let* ((end (string-search "\e[?2026l" s (max pos (- from 7))))
                 (count-from (max pos from))
                 (count-to (or end (length s))))
            (when (and (numberp my/vterm--offscreen-frame) (< count-from count-to))
              (cl-incf my/vterm--offscreen-frame
                       (cl-count ?\n s :start count-from :end count-to)))
            (if (null end)
                (setq more nil)
              (setq pos (+ end 8))
              (when (and (or (eq my/vterm--offscreen-frame t)
                             (>= my/vterm--offscreen-frame (- rows 2)))
                         (null my/vterm--offscreen-timer))
                (setq my/vterm--offscreen-seq my/vterm--repaint-seq
                      my/vterm--offscreen-timer
                      (run-with-timer (max 0 (- (+ my/vterm--offscreen-last
                                                   my/vterm-offscreen-interval)
                                                (float-time)))
                                      nil #'my/vterm--offscreen-repaint
                                      (current-buffer))))
              (setq my/vterm--offscreen-frame nil))))))))

(defun my/vterm--offscreen-repaint (buf)
  "Have Claude in BUF draw everything again.
Output is paused in copy mode, so wait for it to end.  Skip if a full
repaint has already run since this timer was scheduled."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (setq my/vterm--offscreen-timer nil)
      (cond
       ((and my/vterm--offscreen-seq
             (/= my/vterm--offscreen-seq my/vterm--repaint-seq))
        (setq my/vterm--offscreen-seq nil))
       ((or vterm-copy-mode (eq my/vterm--repaint 'resized))
        (setq my/vterm--offscreen-timer
              (run-with-timer 0.5 nil #'my/vterm--offscreen-repaint buf)))
       ;; A repaint that is under way draws everything anyway.
       ((and (null my/vterm--repaint) (my/vterm--claude-pid))
        (setq my/vterm--offscreen-seq nil
              my/vterm--offscreen-last (float-time)
              my/vterm--repaint-pre nil)
        (my/vterm--repaint-step 'resumed 2)
        (signal-process (cdr my/vterm--claude-job) 'SIGCONT))))))

;; --- Keys --------------------------------------------------------------------
(defun my/vterm-send-meta-return ()
  "Send ESC CR, which Claude Code reads as a newline in its prompt.
Claude's own /terminal-setup binds Shift+Enter to this sequence.  Written
straight to the process, like `vterm-send-return' does, because the
module's key names have no Return."
  (interactive)
  (deactivate-mark)
  (when vterm--term
    (process-send-string vterm--process "\e\r")))

(defun my/vterm-search ()
  "Search the vterm scrollback with `consult-line', in copy mode.
Quitting the search leaves copy mode again."
  (interactive)
  (unless vterm-copy-mode (vterm-copy-mode 1))
  (condition-case nil
      (consult-line)
    (quit (vterm-copy-mode -1))))

;; Shift+Enter / Option+Enter: newline in Claude's prompt.  By default
;; Shift+Enter sends a plain RET (submits) and Option+Enter sends nothing.
(define-key vterm-mode-map [S-return] #'my/vterm-send-meta-return)
(define-key vterm-mode-map [M-return] #'my/vterm-send-meta-return)
;; Esc Esc: one real Escape, e.g. to interrupt Claude.  A single Esc stays a
;; Meta prefix (see init.el); Esc Esc used to send a stray ESC[91;7u.
(define-key vterm-mode-map (kbd "ESC ESC") #'vterm-send-escape)
(define-key vterm-mode-map (kbd "C-c C-s") #'my/vterm-search)

;; --- Alerts from background agents -------------------------------------------
;; Claude Code can say when it needs you ("needs your permission", "waiting
;; for your input") with an OSC 9 message once its notification channel is
;; iterm2:  claude config set -g preferredNotifChannel iterm2
;; vterm drops OSC 9, so pick it up here: show it in the echo area unless that
;; buffer is the one you're looking at, and as a macOS notification while
;; Emacs isn't focused.

(defvar-local my/vterm--osc-tail ""
  "Unterminated OSC 9 sequence carried over from the previous output chunk.")

(defun my/vterm--alert (buf msg)
  "Tell the user that vterm buffer BUF said MSG."
  (let ((focused (eq (frame-focus-state) t)))
    (unless (and focused (eq (window-buffer (selected-window)) buf))
      (message "[%s] %s" (buffer-name buf) msg)
      (when (and (not focused) (eq system-type 'darwin))
        (let ((osascript (executable-find "osascript")))
          (when osascript
            (condition-case err
                (call-process osascript nil 0 nil
                              "-e" "on run {msg, title}"
                              "-e" "display notification msg with title title"
                              "-e" "end run"
                              "--" msg (concat "Emacs: " (buffer-name buf)))
              (error
               (message "vterm alert error: %s"
                        (error-message-string err))))))))))

(defun my/vterm--alert-filter (process input)
  "Before advice for `vterm--filter': report OSC 9 notifications."
  (condition-case err
      (let ((buf (process-buffer process)))
        (when (buffer-live-p buf)
          (with-current-buffer buf
            (let ((s (concat my/vterm--osc-tail input)) (from 0) open)
              (when (string-search "\e]9;" s)
                (while (string-match "\e]9;\\([^\a\e]*\\)\\(?:\a\\|\e\\\\\\)" s from)
                  (let ((msg (match-string 1 s)))
                    (setq from (match-end 0))
                    ;; OSC 9;4 is a progress report, not a notification.
                    (unless (string-prefix-p "4;" msg)
                      (my/vterm--alert
                       buf
                       (if (multibyte-string-p msg)
                           msg
                         (decode-coding-string msg 'utf-8)))))))
              ;; Carry an unterminated OSC 9 over to the next chunk; otherwise
              ;; just the last 3 bytes, in case "ESC]9;" itself was split.
              (setq open (string-search "\e]9;" s from)
                    my/vterm--osc-tail
                    (if (and open (< (- (length s) open) 4096))
                        (substring s open)
                      (substring s (max from (- (length s) 3)))))))))
    (error
     (message "vterm alert filter error: %s" (error-message-string err)))))

(advice-add 'vterm--filter :before #'my/vterm--alert-filter)

(provide 'my-vterm)
;;; my-vterm.el ends here
