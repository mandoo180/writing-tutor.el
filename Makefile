EMACS ?= emacs
SRC   := $(wildcard writing-tutor*.el)
TESTS := $(wildcard tests/*-test.el)

.PHONY: all test compile clean

all: compile test

compile:
	@$(EMACS) -Q --batch -L . \
	  --eval "(setq byte-compile-error-on-warn t)" \
	  -f batch-byte-compile $(SRC)

test:
	@$(EMACS) -Q --batch -L . -L tests -l ert \
	  $(foreach f,$(TESTS),-l $(f)) \
	  -f ert-run-tests-batch-and-exit

clean:
	@rm -f *.elc tests/*.elc
