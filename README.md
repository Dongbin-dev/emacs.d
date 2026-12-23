# Emacs Configuration

A lightweight, self-bootstrapping GNU Emacs configuration (Emacs 29+, tested on Emacs 31) with `vterm` tuned for Claude Code, `vertico` + `orderless` + `marginalia` + `consult` completion/search, `magit`, `org-tree-slide` presentations, `tabbar`, `dired-single`, and TRAMP.

## Quick Start (New Machine)

1. Install **GNU Emacs 29+** (e.g. on macOS: `brew install --cask emacs-app`).
2. Clone this repository to `~/.emacs.d`:
   ```bash
   git clone <your-repo-url> ~/.emacs.d
   ```
3. Run the bootstrap script to install system dependencies (`cmake`, `libtool`, `ripgrep`), download all ELPA/MELPA packages, and compile `vterm`:
   ```bash
   ~/.emacs.d/setup.sh
   ```
   *(Alternatively, you can launch Emacs directly — all packages auto-install on first run via `use-package :ensure t`, and `vterm` compiles its C module automatically on first open as long as `cmake` and `libtool` are installed.)*

### Optional Extras
- **Nerd Font for `vterm`**: `brew install --cask font-meslo-lg-nerd-font` (used automatically when installed)
- **Markdown live preview (`C-c C-c v`)**: `brew install pandoc` or `cmark-gfm`

## Structure

- `early-init.el` — Pre-frame UI chrome removal, maximized startup, GC/startup tuning, macOS native-comp workaround
- `init.el` — Package setup (`use-package`), `vterm`, completion stack, `magit`, `org-tree-slide`, persistent `*scratch*.txt`
- `settings/`
  - `my-ui.el` — `deeper-blue` theme, zero-padded `linum` + `hlinum`, `tabbar`, grouped `ibuffer`, `dired-single`, `highlight-symbol`
  - `my-vterm.el` — Synchronized output (OSC 2026), resize/compaction handling, Claude Code keys, OSC 9 notifications
  - `my-tramp.el` — Fast SSH TRAMP defaults + `C-c f` host picker from `~/.ssh/config`
  - `key-bindings.el` — Global key bindings
  - `my-misc.el` — Whitespace style, Makefile tabs, Unicode `C-x 8` shortcuts, terminal mouse
- `site-lisp/` — Vendored `linum.el` and `tabbar.el`
- `custom/` — `shell-toggle.el`, `dired/dired-single.el`, and `local.el.example`
- `c-modules/` — Optional disabled demo Emacs C dynamic module

## Machine-Local Settings

Copy `custom/local.el.example` to `custom/local.el` (gitignored) for private or machine-specific settings (SSH workspaces, font-size overrides, `my/vterm-default-directory`, etc.). Emacs's `M-x customize` output is automatically written to `custom/custom-local.el` (also gitignored) so it never dirties `git status`.

## Key Highlights

| Key | Action |
| --- | --- |
| `C-c t` | Open/name a `vterm` buffer (`vterm#1`, `vterm#2`, ...) |
| `C-c C-s` (in vterm) | Search scrollback with `consult-line` |
| `C-o` | Switch windows (`ace-window`, also works inside `vterm`) |
| `C-x b` / `M-s l` / `M-s r` | `consult-buffer` / `consult-line` / `consult-ripgrep` |
| `C-x g` | `magit-status` |
| `C-c f` | Open remote file via TRAMP (`~/.ssh/config` host picker) |
| `C-x d` / `C-x C-b` | Single-buffer Dired / grouped `ibuffer` |
| `C-@` (macOS) / `C-'` (other) | `expand-region` |
| `C->` / `C-<` / `C-c C-<` | `multiple-cursors` |
| `<f8>` (in Org) | Toggle `org-tree-slide` presentation mode |
| `M-n` / `M-p` / `C-TAB` | Next / previous tab (`tabbar`) |
| `<f5>` | Revert buffer from disk |
