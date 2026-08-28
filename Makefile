EMACS ?= emacs
SRC   := $(wildcard writing-tutor*.el)
TESTS := $(wildcard tests/*-test.el)

.PHONY: all test compile clean

all: compile test

compile:
	@$(EMACS) -Q --batch -L . \
	  --eval "(setq byte-compile-error-on-warn t)" \
	  -f batch-byte-compile $(SRC)

# load-prefer-newer 가 없으면 앞선 `make compile' 이 남긴 .elc 를 읽는다 --
# 소스를 고쳐도 테스트가 낡은 바이트코드를 검사하게 된다.
test:
	@$(EMACS) -Q --batch -L . -L tests \
	  --eval "(setq load-prefer-newer t)" -l ert \
	  $(foreach f,$(TESTS),-l $(f)) \
	  -f ert-run-tests-batch-and-exit

clean:
	@rm -f *.elc tests/*.elc
