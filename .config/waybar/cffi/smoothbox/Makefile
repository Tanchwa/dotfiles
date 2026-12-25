CFLAGS ?= -O2 -Wall -Wextra -Wno-unused-parameter
PKGS = gtk+-3.0

libsmoothbox.so: smoothbox.c waybar_cffi_module.h
	$(CC) $(CFLAGS) -shared -fPIC $$(pkg-config --cflags $(PKGS)) -o $@ smoothbox.c $$(pkg-config --libs $(PKGS)) -lm

clean:
	rm -f libsmoothbox.so

.PHONY: clean
