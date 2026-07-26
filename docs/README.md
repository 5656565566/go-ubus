# go-ubus

[简体中文](README_CN.md) | English

`go-ubus` is a native Go wrapper around OpenWrt `libubus`. It uses the system
`ubusd`, preserves native object and status semantics, and does not implement a
second ubus wire protocol.

The module requires Go 1.26.5 or newer, Linux, cgo, and the development headers
and shared libraries for `libubus`, `libubox`, `libblobmsg-json`, and `json-c`.
Only one `Conn` may be active in a process because native uloop state is
process-global.

## Capabilities

- connection lifecycle and automatic reconnection;
- object lookup and synchronous Go-style invocation over native async calls;
- object publication, method policies, deferred replies, and status codes;
- ubus events;
- object subscriptions and notifications;
- request and reply file descriptor passing;
- privileged raw monitor records.

HTTP JSON-RPC, rpcd sessions and ACL file management, UCI, Web management, and
`sy` command semantics are intentionally outside this module.

## Build

The source owns its cgo bridge and native link requirements. The caller owns
the compiler, sysroot, include paths, and library search paths.

```sh
make check
```

`make check` builds and runs against libraries available on the build host.
`make test-nocgo` checks the unsupported-platform build without native headers.

For an OpenWrt cross build, pass the target compiler and staging paths:

```sh
make cross-check \
  CC="$TARGET_CC" \
  STAGING_DIR="$STAGING_DIR" \
  GOARCH=amd64 \
  CGO_CFLAGS="-I$STAGING_DIR/usr/include" \
  CGO_LDFLAGS="-L$STAGING_DIR/usr/lib"
```

The consuming OpenWrt package must depend on `libubus`, `libubox`,
`libblobmsg-json`, `libjson-c`, and `ubusd`.

SankayouOS provides the OpenWrt Go package helpers under
`package/lang/golang`. A consuming service should use `golang/host` as a build
dependency and include `golang-package.mk`; this library is source-only and
does not install a separate target shared library.

## Connection

```go
conn, err := ubus.Dial(ctx, ubus.Options{Reconnect: true})
if err != nil {
	return err
}
defer conn.Close()

var response struct {
	Result string `json:"result"`
}
err = conn.Invoke(ctx, "service.example", "status", map[string]any{}, &response)
```

The context passed to `Dial`, `Lookup`, `Invoke`, and other one-shot operations
controls that operation. For `Listen`, `Subscribe`, and `Monitor`, it controls
registration only. The returned resource remains active until its `Close`
method or connection shutdown.

## Notifications

`Notify` keeps subscriber statuses separate from reply payloads because the
native libubus data callback does not identify which subscriber sent a reply.

```go
report, err := publication.Notify(ctx, "changed", payload)
for _, result := range report.Results {
	log.Printf("subscriber=%08x status=%s", result.Subscriber, result.Status)
}
for _, reply := range report.Replies {
	log.Printf("unattributed reply=%s", reply)
}
```

`Results` are associated with native subscriber IDs. `Replies` preserve native
arrival order but must not be paired with `Results` by slice index.

## File descriptors

- A descriptor passed to `InvokeWithFD` remains owned by the caller.
- A descriptor returned by `InvokeWithFD` is owned by the caller and must be
  closed.
- `Request.TakeFD` transfers an incoming descriptor to the handler. Without
  `TakeFD`, the library closes it after the handler returns.
- Returning `Reply.FD` transfers ownership to the library. The library closes
  the original after the native bridge duplicates it, or after completion
  fails.

All bridge-owned duplicates use close-on-exec and are closed on completion,
cancellation, disconnect, or shutdown.

## Reconnection

With `Options.Reconnect`, a temporary disconnect fails in-flight calls without
retrying them. After reconnect, the library restores published objects, event
patterns, subscriptions by target name, and an active raw monitor. Mutating
calls are never replayed automatically.

## Raw monitor

Raw monitoring is a privileged diagnostic facility. Records can contain
credentials and configuration data. Delivery uses a bounded queue, and the
library never logs record bodies automatically.
