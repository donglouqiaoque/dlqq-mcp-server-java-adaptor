# 鸫楼桥鹊 MCP 适配器

[English](README.en.md)

当 MCP 客户端在服务端重启后无法自行重连时，让客户端通过 stdio 启动适配器。适配器保持客户端的标准输入和输出连接，向一个后端转发 MCP 消息。每次启动选择一种后端。

| 启动参数 | 后端 | 断开后 |
| --- | --- | --- |
| `--stdio <程序> [参数...]` | 由适配器启动的 stdio 子进程 | 等旧子进程退出后按原命令重新启动 |
| `--http <URL>` | 独立运行的 Streamable HTTP 服务，原样转发 | 重新连接原地址，按需恢复会话与 SSE 流 |
| `--stdio-http <URL>` | 多个 stdio 适配器共享 HTTP 服务，补充工作区和会话标识 | 恢复 HTTP 连接并保留适配器生成的会话标识 |

## 使用 Windows x64 发行包

当前版本为 `dmsja-v0.1.0-alpha.1`。解压压缩包或运行安装程序，找到同时包含 `java\bin\java.exe` 和 `dlqq_mcp_adaptor.jar` 的目录。发行包自带精简 Java 运行环境，后端单独部署。

在 MCP 客户端中把启动命令设为该目录下的 `java\bin\java.exe` 完整路径，按下文对应模式的示例逐项填写参数。安装程序提供安装目录和第三方许可清单入口，客户端配置由你管理。两份 README 仅保存在源码工程中。

## 从源码构建和部署

在适配器根目录打开 Windows PowerShell 5.1 或 PowerShell 7，运行构建脚本 `script\build.ps1`。

```powershell
.\script\build.ps1
```

脚本根据自身路径定位 `.runtime\maven\bin\mvn.cmd` 和 `.runtime\java` 中的 JDK 25，执行 `mvn package`。可从其他目录通过脚本完整路径调用。依赖已缓存时可以加 `-Offline` 离线构建，自动化调用可加 `-Ai` 使用批处理模式。构建失败时返回非零退出码。

构建并校验成功后，脚本默认从 `target` 自动同步到 `.runtime`，包括 `dlqq_mcp_adaptor.jar`、JAR 清单列出的 `libs\` 依赖、`LICENSE`、`THIRD-PARTY-NOTICES.txt` 和 `licenses\` 中的许可正文。脚本按 SHA-256 跳过内容相同的文件，最后替换主 JAR，保留已有的 JDK、Maven 和其他文件。同步失败会尝试恢复已替换的文件并返回非零退出码。

更新适配器前先关闭使用这份 JAR 的客户端连接，构建成功后重新连接。只需编译或适配器仍在使用时，可运行 `.\script\build.ps1 -SkipRuntimeSync`，仅更新 `target`。更新后端服务时可保持适配器运行。

## 从源码制作发行包

在 `dlqq-mcp-server-java-adaptor` 根目录运行。第一条命令只读检查项目声明和 Java 模块许可。第二条命令调用 `script\build.ps1 -SkipRuntimeSync` 重新构建，从 `target` 提取当前版本的 JAR 和清单列出的依赖，再用自带 JDK 的 `jlink` 生成精简运行环境。

```powershell
.\script\release.ps1 -Ai -CheckLicensesOnly
.\script\release.ps1 -Ai
```

脚本从 `pom.xml` 的 `<revision>` 读取 `v0.1.0-alpha.1`，自动添加 `dmsja-` 前缀。压缩包与安装程序共用 `bin\` 的内容。

```text
.release\
├── dmsja-v0.1.0-alpha.1\
│   ├── bin\
│   ├── zip\dmsja-v0.1.0-alpha.1-win-x86_64-bin.tar.xz
│   └── exe\dmsja-v0.1.0-alpha.1-win-x86_64-installer.exe
└── .iss_files\dmsja-v0.1.0-alpha.1-installer.iss
```

| 参数 | 用途 |
| --- | --- |
| `-Ai` | 自动化调用，跳过结束暂停 |
| `-Offline` | 使用已缓存的 Maven 依赖离线构建 |
| `-SkipBuild` | 复用 `target` 中的产物，仍校验 JAR 版本、依赖及声明 |
| `-BuildScript <路径>` | 指定兼容的构建脚本，须支持 `-Ai` 和所用的 `-Offline`，产物写入 `target` |
| `-SkipZip`、`-SkipInstaller` | 分别跳过压缩包、安装程序并保留此前对应产物。两项同时使用时只更新 `bin\` |
| `-Iscc <路径>` | 指定 Inno Setup 的 `ISCC.exe`。默认搜索 PATH 和常见安装目录，需要简体中文语言文件 |
| `-CheckLicensesOnly` | 只读检查，无需已构建的 JAR 或安装程序编译器 |

优先用 `tar.exe` 生成 `tar.xz`，系统没有该命令时生成同名 `.zip`。安装模板位于 `script\installer.iss.template`。各项产物在临时目录生成并通过检查后才替换对应的输出。发布失败返回非零退出码，替换中断时尝试恢复旧产物。发布流程不改动已部署的 `.runtime`。

## 方式一　启动 stdio 后端

在客户端保留 stdio 类型和原有工作目录。将适配器放在原启动命令前面。下面假设适配器部署在 `D:\MCP\adaptor`，服务端部署在 `D:\MCP\server`。

```bat
D:\MCP\adaptor\java\bin\java.exe -jar D:\MCP\adaptor\dlqq_mcp_adaptor.jar --stdio D:\MCP\server\java\bin\java.exe -jar D:\MCP\server\dlqq_mcp_server.jar -json
```

如果客户端分别填写启动命令和参数，启动命令填第一项 `java.exe` 的完整路径。其余参数每行一项，路径含空格时也作为单独一项填写。

```text
-jar
D:\MCP\adaptor\dlqq_mcp_adaptor.jar
--stdio
D:\MCP\server\java\bin\java.exe
-jar
D:\MCP\server\dlqq_mcp_server.jar
-json
```

`--stdio` 后面是完整的原始启动命令及参数。子进程继承适配器的工作目录和环境变量，直接启动，无需 shell。示例的 `-json` 由鸫楼桥鹊服务端处理，保留或去掉均可。后端退出或其标准输出关闭时，适配器重建子进程。检测 JAR 变化并退出仍由后端负责。

## 方式二　连接 HTTP 后端

先独立启动 HTTP 服务，然后让客户端执行以下命令。URL 必须指向完整的 MCP 端点，支持 HTTP 和 HTTPS。

```bat
D:\MCP\adaptor\java\bin\java.exe -jar D:\MCP\adaptor\dlqq_mcp_adaptor.jar --http http://127.0.0.1:49129/mcp
```

HTTP 服务重启后应继续使用同一地址。适配器只连接该服务。首次切换启动配置时，请让客户端重新连接一次，以便启动适配器。

## 方式三　多个 stdio 会话共享一个 HTTP 服务端

先单独启动一次鸫楼桥鹊 HTTP 服务端，保持它运行。每个 Codex 会话只启动一个适配器。适配器使用 stdio 连接客户端，通过 Streamable HTTP 访问同一服务端。关闭一个会话时，其他适配器和共享服务端可以继续运行。

```bat
D:\MCP\server\java\bin\java.exe -jar D:\MCP\server\dlqq_mcp_server.jar --transport http --port 49129 --path /mcp
```

在 Codex 中选择 stdio，启动命令填 `D:\MCP\adaptor\java\bin\java.exe`，参数逐行填写。

```text
-jar
D:\MCP\adaptor\dlqq_mcp_adaptor.jar
--stdio-http
http://127.0.0.1:49129/mcp
```

从源码按默认方式构建后，启动命令和 JAR 参数分别使用适配器工程内 `.runtime\java\bin\java.exe` 和 `.runtime\dlqq_mcp_adaptor.jar` 的绝对路径。保留客户端为当前工程设置的工作目录。若手动固定工作目录，所有未显式指定工作区的会话都会使用该目录。

- **工作区**　优先保留请求的 `params._meta["dsh/workspace"]`，其次读取同一 `_meta` 内的 `workspace`、`cwd`，忽略空字符串。缺省时使用适配器启动时的绝对工作目录。`initialize` 或 `server/discover` 显式指定的目录会成为后续请求的默认值。工具的 `arguments` 不参与判断。
- **会话隔离**　保留客户端提供的 `dsh/sessionId` 和 `dsh/agentId`。缺少会话 ID 时，同一适配器内的同一工作区使用稳定的 ID，重连时保持不变。不同适配器即使工作目录相同也有独立会话。HTTP 的 `Mcp-Session-Id` 只管理协议连接。
- **服务端约定**　沿用鸫楼桥鹊服务端的默认元数据键。服务端只在会话首次请求时初始化工作区，显式复用同一个会话 ID 时，请从首个请求起提供正确目录。切换已绑定的工作区仍走服务端审批流程。
- **路径与验证**　工作区绝对路径会发送到指定端点，仅连接可信服务，并确保该路径在服务端可访问。用 `dlqq_workspace_get` 核对工作区、来源和会话标识。若只需要原样转发且不希望自动发送工作目录，使用 `--http`。

## 透传和重连约定

- 客户端使用 UTF-8，每行一条 JSON-RPC 消息。请求、响应、错误、进度通知和反向请求按原协议转发，保留数字和字符串 ID、`_meta`、`content`、`structuredContent` 和扩展字段。诊断信息写入 stderr。
- 对使用 [initialize 握手](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle) 的客户端，重连时只重发已记录的 `initialize` 和 `notifications/initialized`。内部握手响应不会重复交给客户端。HTTP 后端重新获取会话 ID，恢复服务端支持的 GET 通知流。单独的 GET 通知流关闭时，优先重开该流，保留仍在执行的 POST。旧版 SSE 流提供事件 ID 时，使用 `Last-Event-ID` 续传。
- 对[逐请求声明版本的客户端](https://modelcontextprotocol.io/specification/draft/basic/lifecycle)，沿用请求自身的元数据。HTTP 模式按消息填写 `MCP-Protocol-Version`、`Mcp-Method` 和适用的 `Mcp-Name`，同时支持 JSON 和 SSE 响应。
- 重启或重新握手的失败重试从 200 毫秒起递增，最长间隔 5 秒。等待恢复期间最多暂存 128 条未交付消息，每条最多等待 10 秒。无会话的 HTTP 请求在 TCP 建连失败时可短暂重试建连。
- 已发送但结果不确定的调用不会自动重放。连接中断时，未完成的请求按原 ID 返回错误。`-32001` 表示连接中断且执行结果未知，`-32002` 表示适配器等待超时、队列已满或 HTTP 传输失败。涉及写入等操作时，先核实执行结果再决定是否重试。
- 客户端关闭标准输入后，适配器停止重连并退出。它会关闭自己启动的子进程，对有会话的 HTTP 服务尝试结束本次会话。工具目录、权限、后台任务和业务状态仍由后端管理。客户端若缓存工具列表，工具定义变化后可能需要手动刷新。

## 许可证与版权

Copyright (c) 2026 鸫楼桥鹊。适配器自身代码采用 [MIT 许可证](LICENSE)。Gson 和 Error Prone Annotations 采用 [Apache 许可证 2.0](licenses/APACHE-2.0.txt)。各组件的版本、版权人和许可文件位置见[第三方声明](THIRD-PARTY-NOTICES.txt)。

Maven 将上述声明和 [`licenses/`](licenses/) 中的许可正文同时放入 `target` 和适配器 JAR 的 `META-INF/`。构建脚本会核对两处文件与原件是否一致。更新依赖、JDK 或 Maven 时，请同步核对第三方声明。

- 随附 JDK 时，保留 `java/release` 和完整的 `java/legal/` 目录。分发前核对[对应版本的 OpenJDK 源码](https://github.com/microsoft/openjdk-jdk25u/tree/release/jdk-25.0.5.0.2_1)提供方式和 Windows 运行库的再分发条件。
- Maven 仅用于构建。若随附 Maven，保留 `maven/LICENSE`、`maven/NOTICE`、`boot` 和 `lib` 中的许可文件及各 JAR 内的原始声明。
