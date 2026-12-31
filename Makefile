ROC ?= roc

FRONTEND := frontend/main.roc
HEADLESS := headless/main.roc

FRONTENDBIN := window
HEADLESSBIN := runner

MODES := speed size dev
MODE := $(filter $(MODES),$(MAKECMDGOALS))

ifneq ($(word 2,$(MODE)),)
$(error Choose only one of: $(MODES))
endif

ifneq ($(filter regression,$(MAKECMDGOALS)),)
ifneq ($(filter prev,$(MAKECMDGOALS)),)
$(error No regression test with prev, I dont wanna sh more)
endif
endif

ROCFLAGS ?= --opt=$(or $(MODE),speed)

.PHONY: all check debug watch frontend headless fmt clean regression

all: frontend headless

.PHONY: $(MODES)
$(MODES): $(if $(word 2,$(MAKECMDGOALS)),,all)
	@:

check:
	$(ROC) check --verbose $(HEADLESS)
	$(ROC) check --verbose $(FRONTEND)

debug:
	$(ROC) build $(ROCFLAGS) --debug --output=$(FRONTENDBIN).debug $(FRONTEND)

watch:
	$(ROC) check --watch $(FRONTEND)

REV ?= HEAD

.PHONY: prev
prev:
	@:

frontend: ENTRY := $(FRONTEND)
frontend: BIN := $(FRONTENDBIN)
headless: ENTRY := $(HEADLESS)
headless: BIN := $(HEADLESSBIN)

frontend headless:
ifeq ($(filter prev,$(MAKECMDGOALS)),)
	$(ROC) build $(ROCFLAGS) --output=$(BIN) $(ENTRY)
else
	@set -eu; tmp=$$(mktemp -d ./.prev.XXXXXXXX); trap 'rm -rf "$$tmp"' EXIT; \
	git archive --format=tar -o "$$tmp/src.tar" "$(REV)"; \
	tar -xf "$$tmp/src.tar" -C "$$tmp"; \
	(cd "$$tmp" && $(ROC) build $(ROCFLAGS) --output=$(BIN) $(ENTRY)); \
	mv -v "$$tmp/$(BIN)" "$(BIN).old"
endif

fmt:
	$(ROC) fmt .

clean:
	rm -f $(FRONTENDBIN) $(FRONTENDBIN).debug $(FRONTENDBIN).old
	rm -f $(HEADLESSBIN) $(HEADLESSBIN).old

regression: headless
	sh tests/rom_runner.sh
