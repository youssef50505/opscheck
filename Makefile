PREFIX ?= /usr/local

.PHONY: all test lint report install uninstall check

all: lint test

check: all

test:
	bash tests/run.sh

lint:
	shellcheck -x bin/opscheck lib/*.sh tests/run.sh

report:
	./bin/opscheck --format html --out opscheck-report.html

install:
	install -d $(DESTDIR)$(PREFIX)/bin
	install -d $(DESTDIR)$(PREFIX)/lib/opscheck/lib
	install -m 0755 bin/opscheck $(DESTDIR)$(PREFIX)/bin/opscheck
	install -m 0644 lib/common.sh lib/checks.sh lib/report.sh $(DESTDIR)$(PREFIX)/lib/opscheck/lib/
	sed -i 's|^ROOT=.*|ROOT=$(PREFIX)/lib/opscheck|' $(DESTDIR)$(PREFIX)/bin/opscheck

uninstall:
	rm -f $(DESTDIR)$(PREFIX)/bin/opscheck
	rm -rf $(DESTDIR)$(PREFIX)/lib/opscheck
	-rmdir $(DESTDIR)$(PREFIX)/bin 2>/dev/null || true
