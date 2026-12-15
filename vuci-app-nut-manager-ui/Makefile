NPM ?= npm
DESTDIR ?= /
DL_DIR ?= ../../tmp/vuci
FILES_DIR := files
COMPILED_DIR := dest
define setup_node_modules
	mkdir -p "$(DL_DIR)/node_modules"
	cp -f "./"package*.json "$(DL_DIR)"
	@$(NPM) install --prefix "$(DL_DIR)"
endef
all: build
$(DL_DIR)/node_modules:
	$(call setup_node_modules)
build: $(DL_DIR)/node_modules
	rm -rf "./node_modules"
	ln -s "$(DL_DIR)/node_modules" "./node_modules"
	@$(NPM) run compile
install: build
	cp -af $(FILES_DIR)/* $(DESTDIR)
	install -d $(DESTDIR)/www/views
	cp -af $(COMPILED_DIR)/* $(DESTDIR)/www/views/
clean:
	rm -rf $(COMPILED_DIR)
.PHONY: all build install clean
