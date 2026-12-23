#!/usr/bin/env bash
set -euo pipefail

EMACS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMACS_BIN="${EMACS:-$(command -v emacs || true)}"

if [[ -z "$EMACS_BIN" && -x "/Applications/Emacs.app/Contents/MacOS/Emacs" ]]; then
  EMACS_BIN="/Applications/Emacs.app/Contents/MacOS/Emacs"
fi

if [[ -z "$EMACS_BIN" ]]; then
  echo "Error: Emacs not found. Install Emacs 29+ first (e.g. brew install --cask emacs-app)." >&2
  exit 1
fi

echo "Using Emacs: $("$EMACS_BIN" --version | head -n 1)"

OS="$(uname -s)"
MISSING_REQUIRED=()
MISSING_OPTIONAL=()

command -v cmake >/dev/null 2>&1 || MISSING_REQUIRED+=("cmake")
if [[ "$OS" == "Darwin" ]]; then
  command -v glibtoolize >/dev/null 2>&1 || MISSING_REQUIRED+=("libtool")
else
  command -v libtoolize >/dev/null 2>&1 || MISSING_REQUIRED+=("libtool-bin")
fi
command -v rg >/dev/null 2>&1 || MISSING_OPTIONAL+=("ripgrep")

if [[ "$OS" == "Darwin" ]] && command -v brew >/dev/null 2>&1; then
  if [[ ${#MISSING_REQUIRED[@]} -gt 0 ]]; then
    echo "Installing required build tools via Homebrew: ${MISSING_REQUIRED[*]}"
    brew install "${MISSING_REQUIRED[@]}"
  fi
  if [[ ${#MISSING_OPTIONAL[@]} -gt 0 ]]; then
    echo "Installing recommended tools via Homebrew: ${MISSING_OPTIONAL[*]}"
    brew install "${MISSING_OPTIONAL[@]}"
  fi
elif [[ ${#MISSING_REQUIRED[@]} -gt 0 || ${#MISSING_OPTIONAL[@]} -gt 0 ]]; then
  echo "Note: some system tools are not installed:"
  [[ ${#MISSING_REQUIRED[@]} -gt 0 ]] && echo "  Required for vterm: ${MISSING_REQUIRED[*]}"
  [[ ${#MISSING_OPTIONAL[@]} -gt 0 ]] && echo "  Recommended:        ${MISSING_OPTIONAL[*]}"
  echo "  e.g. Debian/Ubuntu: sudo apt install cmake libtool-bin libvterm-dev ripgrep"
fi

echo "Bootstrapping ELPA/MELPA packages in $EMACS_DIR ..."
"$EMACS_BIN" --batch --init-directory="$EMACS_DIR" \
  -l "$EMACS_DIR/early-init.el" \
  -l "$EMACS_DIR/init.el" \
  --eval '(when (and (memq system-type (list (quote darwin) (quote gnu/linux)))
                     (executable-find "cmake"))
            (message "Ensuring vterm native module is compiled...")
            (require (quote vterm)))'

echo "Done! Start Emacs to use this configuration."
