# go-ubus

简体中文 | [English](README.md)

`go-ubus` 是 OpenWrt 原生 `libubus` 的 Go 封装。它连接系统中的 `ubusd`，
保留原生对象、状态码和消息语义，不会在 Go 中重新实现一套 ubus 传输协议。

模块要求 Go 1.26.5 或更高版本、Linux 和 cgo。编译环境还需要 `libubus`、
`libubox`、`libblobmsg-json` 与 `json-c` 的开发头文件和库。由于原生 uloop
状态是进程全局的，同一进程当前只允许存在一个活动的 `Conn`。

## 功能范围

- 连接生命周期与自动重连；
- 对象查找，以及基于原生异步调用实现的 Go 风格同步调用；
- 对象发布、方法参数策略、延迟回复和原生状态码；
- ubus 事件发送与监听；
- 对象订阅、通知发送及订阅者状态；
- 请求与回复两个方向的文件描述符传递；
- 特权 raw monitor 消息流。

HTTP JSON-RPC、rpcd 会话和 ACL 文件管理、UCI、Web 管理以及 `sy` 命令语义
不属于本模块。

## 构建要求

源码包含自身的 cgo 桥接层和原生链接要求。调用方负责提供编译器、sysroot、
头文件路径和库搜索路径。

```sh
make check
```

`make check` 使用构建主机上可用的原生库编译并运行测试。主机没有 ubus 开发库
时，可以执行下面的命令检查禁用 cgo 时的平台兜底实现：

```sh
make test-nocgo
```

OpenWrt 交叉编译需要显式传入目标编译器和 staging 路径：

```sh
make cross-check \
  CC="$TARGET_CC" \
  STAGING_DIR="$STAGING_DIR" \
  GOARCH=amd64 \
  CGO_CFLAGS="-I$STAGING_DIR/usr/include" \
  CGO_LDFLAGS="-L$STAGING_DIR/usr/lib"
```

实际的 OpenWrt 软件包需要依赖 `libubus`、`libubox`、`libblobmsg-json`、
`libjson-c` 和 `ubusd`。

SankayouOS 的 OpenWrt Go 构建辅助文件位于 `package/lang/golang`。使用本库的
服务软件包应添加 `golang/host` 构建依赖并引入 `golang-package.mk`。本模块采用
源码方式参与 Go 程序编译，不安装独立的目标共享库。

## 建立连接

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

传给 `Dial`、`Lookup`、`Invoke` 等一次性操作的 context 只控制对应操作。
传给 `Listen`、`Subscribe` 和 `Monitor` 的 context 只控制注册或启动过程；注册成功
后，返回的资源会持续工作，直到调用其 `Close` 方法或连接关闭。

`Options.Reconnect` 启用后，临时断线会让正在执行的调用失败，但不会自动重放
调用。连接恢复后，库会重新注册已发布对象、事件监听、按对象名恢复订阅，并恢复
活动的 raw monitor。

## 发布方法

`NewMethod` 用于定义类型化方法，库负责 JSON 解码和编码：

```go
type StatusRequest struct {
	Verbose bool `json:"verbose"`
}

type StatusResponse struct {
	State string `json:"state"`
}

method := ubus.NewMethod(
	"status",
	ubus.MethodOptions{},
	func(ctx context.Context, request StatusRequest) (StatusResponse, error) {
		return StatusResponse{State: "running"}, nil
	},
)

publication, err := conn.Publish(ctx, ubus.Object{
	Name:    "service.example",
	Methods: []ubus.Method{method},
})
```

需要直接处理原始 JSON、调用方信息或请求文件描述符时，使用 `NewRawMethod` 和
`Request`。处理函数返回 `StatusError` 可以控制发送给调用方的原生 ubus 状态码。

## 通知

`Notify` 分开返回订阅者状态和回复载荷，因为原生 libubus 的数据回调不提供回复
来源的订阅者 ID。

```go
report, err := publication.Notify(ctx, "changed", payload)
for _, result := range report.Results {
	log.Printf("subscriber=%08x status=%s", result.Subscriber, result.Status)
}
for _, reply := range report.Replies {
	log.Printf("unattributed reply=%s", reply)
}
```

`Results` 与原生订阅者 ID 关联；`Replies` 只保留原生到达顺序。不能按照切片下标
把 `Replies` 与 `Results` 配对。无需等待订阅者回复时使用 `NotifyNow`。

## 文件描述符所有权

- 传给 `InvokeWithFD` 的描述符仍归调用方所有；
- `InvokeWithFD` 返回的描述符归调用方所有，调用方必须关闭；
- `Request.TakeFD` 把收到的描述符所有权转移给处理函数，处理函数必须关闭；
- 未调用 `Request.TakeFD` 时，库会在处理函数返回后关闭收到的描述符；
- 返回 `Reply.FD` 会把所有权转移给库。原生桥接层完成复制或回复失败后，库都会
  关闭原始描述符。

桥接层拥有的所有副本都会设置 close-on-exec，并在完成、取消、断线或关闭连接时
释放。

## 事件、订阅和队列

事件与通知处理函数不会在原生 uloop 线程中执行。库使用有界队列隔离 Go 回调，
避免慢处理函数阻塞 ubus。队列满时会丢弃新消息，并可通过 `Dropped` 查询丢弃数。

`Subscription.Changes` 报告目标出现、移除和重连后的状态变化。目标暂时消失不会
关闭该通道，只有关闭订阅或连接时才会结束其生命周期。

## Raw monitor

raw monitor 是特权诊断功能，记录中可能包含凭据和配置数据。`MonitorOptions` 可以
按收发方向和原生消息类型过滤，`Records` 使用有界通道交付。库不会自动记录消息
正文。

生产环境应只向受信任组件开放该能力，并避免把 monitor 内容直接写入普通日志。

## 错误处理

原生状态通过 `StatusError` 返回，可使用 `errors.Is` 判断 `ErrTimeout`、
`ErrNotFound`、`ErrPermissionDenied` 等包级错误。错误文本不会包含请求、回复或
monitor 正文，以避免意外泄露敏感数据。

所有导出的类型、函数、方法和字段都带有 Go 文档注释，可通过下面的命令查看完整
API：

```sh
go doc -all github.com/5656565566/go-ubus
```
