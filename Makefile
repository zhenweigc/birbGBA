ROC ?= roc
ROCFLAGS ?= --opt=speed

FRONTEND := frontend/main.roc
HEADLESS := headless/main.roc

FRONTENDBIN := window
HEADLESSBIN := runner

.PHONY: all check debug watch frontend headless fmt clean

all: frontend headless

check:
	$(ROC) check --verbose $(FRONTEND)
	$(ROC) check --verbose $(HEADLESS)

debug:
	$(ROC) build --opt=speed --debug --output=$(FRONTENDBIN).debug $(FRONTEND)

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
