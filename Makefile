PYTHON ?= python3
JOBS ?= 2
RUN_ARGS ?=

.PHONY: setup doctor repo-check lint test-unit test-uvm-smoke uvm-dpi formal-smoke formal-rtl synth-smoke frontends formal-symbols multi-egress-declarations ci regression coverage benchmark synthesis sta
setup:
	bash tools/setup.sh --jobs $(JOBS)

.PHONY: setup-bitwuzla formal-smoke-bitwuzla
setup-bitwuzla:
	$(PYTHON) tools/setup_bitwuzla.py --jobs $(JOBS)

formal-smoke-bitwuzla:
	$(PYTHON) tools/formal_smoke_bitwuzla.py

doctor repo-check lint test-unit test-uvm-smoke uvm-dpi formal-smoke formal-rtl synth-smoke frontends formal-symbols multi-egress-declarations ci regression coverage benchmark synthesis sta:
	$(PYTHON) tools/run.py $@ --jobs $(JOBS) $(RUN_ARGS)

.PHONY: multi-egress-pools-preparation multi-egress-pools-candidate multi-egress-pools-formal
multi-egress-pools-preparation multi-egress-pools-candidate multi-egress-pools-formal:
	$(PYTHON) tools/run.py $@ --jobs $(JOBS) $(RUN_ARGS)

.PHONY: multi-egress-queues-preparation multi-egress-queues-compact-preparation multi-egress-queues-candidate multi-egress-queues-formal
multi-egress-queues-preparation multi-egress-queues-compact-preparation multi-egress-queues-candidate multi-egress-queues-formal:
	$(PYTHON) tools/run.py $@ --jobs $(JOBS) $(RUN_ARGS)

.PHONY: multi-egress-scheduler-preparation multi-egress-scheduler-candidate multi-egress-scheduler-formal
multi-egress-scheduler-preparation multi-egress-scheduler-candidate multi-egress-scheduler-formal:
	$(PYTHON) tools/run.py $@ --jobs $(JOBS) $(RUN_ARGS)
