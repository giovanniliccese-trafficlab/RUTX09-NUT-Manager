DESTDIR ?= /
FILES_DIR := files
all: build
build:
	@echo "Nothing to build."
install: build
	cp -af $(FILES_DIR)/* $(DESTDIR)
	chmod 755 $(DESTDIR)/usr/libexec/*.sh 2>/dev/null || true
	chmod 755 $(DESTDIR)/usr/libexec/*.lua 2>/dev/null || true
	chmod 755 $(DESTDIR)/etc/init.d/* 2>/dev/null || true
	chmod 755 $(DESTDIR)/etc/uci-defaults/* 2>/dev/null || true
clean:
	@echo "Nothing to clean."
.PHONY: all install clean
