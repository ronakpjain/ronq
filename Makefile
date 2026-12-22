BLOOD ?= blood

ifeq ($(shell uname -s),Darwin)
BLOOD_CC ?= /usr/bin/clang
export BLOOD_CC
endif

BLOOD_FLAGS ?= --dev
BIN := ronq
SOURCES := package.blood $(wildcard src/*.blood src/*/*.blood src/*/*/*.blood)

.PHONY: all build clean test blood-test

all: build

build: $(BIN)

test: build
	$(BLOOD) test
	./tests/run.sh

blood-test:
	$(BLOOD) test

$(BIN): $(SOURCES)
	$(BLOOD) build ronq.main -o $@ $(BLOOD_FLAGS)

clean:
	rm -f $(BIN)
	rm -rf ronq.dSYM .blood
