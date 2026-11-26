IMAGE_NAME ?= pia-wg-refresh

.PHONY: test test-download test-bundled test-unit test-server-names test-docker-recreate-args
test: test-unit
	@./scripts/self-test.sh

test-unit: test-server-names test-docker-recreate-args

test-server-names:
	@./scripts/test-server-names.sh

test-docker-recreate-args:
	@./scripts/test-docker-recreate-args.sh

test-download:
	@./scripts/self-test.sh download

test-bundled:
	@./scripts/self-test.sh bundled
