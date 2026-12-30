NVIM ?= nvim
RUN = $(NVIM) --clean --headless -l tests/run.lua

# Four groups side by side; every test uses its own temporary repository.
test:
	@$(MAKE) -j4 --no-print-directory test-1 test-2 test-3 test-4

test-%:
	@$(RUN) $*/4

# make only T="commit"
only:
	@$(RUN) "$(T)"

.PHONY: test only
