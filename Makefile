GO ?= go
GOFMT ?= gofmt
GO_MIN_VERSION := go1.26.5
GOOS ?= linux
GOARCH ?= $(shell $(GO) env GOARCH)
CROSS_OUTPUT ?= /tmp/go-ubus-cross.test

.PHONY: all check fmt test test-nocgo vet cross-check version-check

all: check

version-check:
	@actual=`$(GO) env GOVERSION`; \
	first=`printf '%s\n%s\n' "$(GO_MIN_VERSION)" "$$actual" | sort -V | head -n1`; \
	test "$$first" = "$(GO_MIN_VERSION)" || { \
		echo "go-ubus requires $(GO_MIN_VERSION) or newer (found $$actual)" >&2; \
		exit 1; \
	}

fmt: version-check
	@test -z "`$(GOFMT) -l .`" || { $(GOFMT) -d .; exit 1; }

test: version-check
	CGO_ENABLED=1 $(GO) test ./...

test-nocgo: version-check
	CGO_ENABLED=0 $(GO) test ./...

vet: version-check
	CGO_ENABLED=1 $(GO) vet ./...

check: fmt test vet

# OpenWrt supplies CC, CGO_CFLAGS, and CGO_LDFLAGS from its target staging
# environment. Compiling the test binary checks cgo without trying to run it.
cross-check: version-check
	@test "$(origin CC)" != "default" || { echo "an explicit target CC is required" >&2; exit 1; }
	@test -n "$(STAGING_DIR)" || { echo "an explicit target STAGING_DIR is required" >&2; exit 1; }
	STAGING_DIR="$(STAGING_DIR)" CGO_ENABLED=1 GOOS="$(GOOS)" GOARCH="$(GOARCH)" CC="$(CC)" \
		CGO_CFLAGS="$(CGO_CFLAGS)" CGO_LDFLAGS="$(CGO_LDFLAGS)" \
		$(GO) test -c . -o "$(CROSS_OUTPUT)"
