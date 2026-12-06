BIN = $(HOME)/.local/bin/shazam-spotify

install:
	mkdir -p $(dir $(BIN))
	swiftc -O main.swift -o $(BIN)

uninstall:
	rm -f $(BIN)
