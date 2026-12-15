SLANGC ?= slangc

.PHONY: test gc-test

test:
	$(SLANGC) test src/sentry

gc-test:
	SLANG_GC_VERIFY_MINOR=1 SLANG_GC_NURSERY_KB=16 $(SLANGC) test src/sentry
