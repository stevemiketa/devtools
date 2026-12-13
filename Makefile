# Shortcuts only. Everything works without make: run the scripts directly.
.PHONY: install uninstall check

install:
	./install

uninstall:
	./install --uninstall

check:
	./check
