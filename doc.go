// Package ubus provides a Go interface to OpenWrt's native libubus API.
//
// A Conn owns one native ubus connection and serializes all libubus calls on
// its uloop thread. Public methods are safe for concurrent use unless their
// documentation says otherwise.
package ubus
