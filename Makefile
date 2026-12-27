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

ROCFLAGS ?= --opt=$(or $(MODE),speed)

.PHONY: all check debug watch frontend headless fmt clean

all: frontend headless

.PHONY: $(MODES)
$(MODES): $(if $(word 2,$(MAKECMDGOALS)),,all)
	@:

check:
	$(ROC) check --verbose $(FRONTEND)
	$(ROC) check --verbose $(HEADLESS)

debug:
	$(ROC) build $(ROCFLAGS) --debug --output=$(FRONTENDBIN).debug $(FRONTEND)

watch:
	$(ROC) check --watch $(FRONTEND)

frontend:
	$(ROC) build $(ROCFLAGS) --output=$(FRONTENDBIN) $(FRONTEND)

headless:
	$(ROC) build $(ROCFLAGS) --output=$(HEADLESSBIN) $(HEADLESS)

fmt:
	$(ROC) fmt .

clean:
	rm -f $(HEADLESSBIN) $(FRONTENDBIN) $(FRONTENDBIN).debug
