# Build the mydemo Emacs dynamic module.
# Emacs modules on macOS are .dylib shared libraries loaded at runtime.

EMACS_INCLUDE := /Applications/Emacs.app/Contents/Resources/include
CC            := cc
CFLAGS        := -std=c99 -Wall -Wextra -fPIC -I$(EMACS_INCLUDE)
MODULE        := mydemo.dylib

$(MODULE): mydemo.c
	$(CC) $(CFLAGS) -shared -o $(MODULE) mydemo.c

clean:
	rm -f $(MODULE)

.PHONY: clean
