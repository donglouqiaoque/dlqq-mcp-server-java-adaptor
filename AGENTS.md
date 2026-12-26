# AGENTS.md — dlqq-mcp-server-java-adaptor 工程约定

[English](AGENTS.en.md) · [使用说明](README.md) · [English README](README.en.md)

本工程是 Java 25 的 MCP 适配器，面向无法自行恢复连接的 MCP 客户端。客户端始终通过 stdio 通信，适配器负责透传消息和重连一个后端。Maven 工程名为 `dlqq-mcp-server-java-adaptor`，启动文件固定为 `dlqq_mcp_adaptor.jar`，发行包前缀为 `dmsja-`。

## 一、工作区和修改规则

1. 先读工作区根 `AGENTS.md`、本文件及英文版、两份 README。进入子目录时检查离目标最近的规则。服务端和 DSH 插件是独立工程，跨工程任务分别遵循各自的规则。
2. 所有文件、搜索、编辑、命令和构建操作均走 `dlqq_*` MCP 工具。用 `dlqq_workspace_get` 确认当前工作区，跨工作区请求按根指引拒绝。工具不可用时说明具体阻塞，遵循用户明确授权的处理方式。
3. 新建文件前先列目录。用 `dlqq_read_file` 确认原文，再逐文件用 `dlqq_replace_text_in_file`、`dlqq_replace_lines_in_file`、`dlqq_create_file` 等编辑。禁止用 shell 重定向或脚本批量改写源码。构建生成的文件由构建脚本管理。
4. 禁止执行 Git 命令。用户要求撰写提交信息时，按工作区指引和用户提供的差异写入本工程 `.ai_res\git_log\`。发布记录放 `.ai_res\release_log\`。不得修改任何 `.dlqq\` 下的配置、日志或缓存。
5. 脚本放 `script\`，开发工具链放 `.runtime\`，临时文件放 `.ai_res\tmp\`。不把机器专属路径写进源码或脚本。Java 优先在文件顶部 import，避免在代码中写全限定类名。保留项目版权及 SPDX 标识。
6. 用户仅询问时先回答，遵循用户的语言。修改需求应同步完成相关代码、配置、文档和验证。`README.md` 与 `README.en.md`、`AGENTS.md` 与 `AGENTS.en.md` 分别保持章节、参数、示例和限制一致。
7. 遵守审批要求，避免未授权的安装、发布到外部或停止其他进程。改代码后重新构建，用真实脚本入口测试。自动化调用传 `-Ai`，检查退出码，不能仅凭输出中出现 Maven 的成功提示判断发布成功。

## 二、入口与源码

默认包为 `com.donglouqiaoque.dlqqmcpadaptor`，源码在 `src/main/java/com/donglouqiaoque/dlqqmcpadaptor/`。

| 文件 | 职责 |
| --- | --- |
| `McpAdaptor.java` | `main` 解析后端参数，参数无效时向 stderr 输出用法并返回 2 |
| `Relay.java` | 单一事件循环维护连接、握手、未完成请求、等待队列及退避 |
| `Backend.java` | 定义后端接口、工厂和带连接来源的事件 |
| `StdioBackend.java` | 用 `ProcessBuilder` 启动原命令，双向按序转发，关闭并回收自己的子进程 |
| `HttpBackend.java` | 处理 POST、GET、DELETE、协议头、会话及 SSE 恢复 |
| `SseStream.java` | 解析 SSE 事件、事件 ID 和重试时间 |
| `Rpc.java` | 读取路由字段，保留无需改写的原始 JSON 文本并构造本地错误 |
| `StdioWorkspace.java` | 仅在 `--stdio-http` 模式中为客户端请求补充工作区与会话标识 |

## 三、传输和重连约定

- 每次启动选择一种模式。`--stdio <程序> [参数...]` 使用独立参数启动子进程，继承工作目录和环境。`--http <URL>` 原样转发到独立运行的 HTTP 或 HTTPS MCP 端点。`--stdio-http <URL>` 复用同一 HTTP 传输和重连逻辑，让每个客户端会话启动一个适配器，共享一个独立服务端。客户端示例见 [README](README.md)。
- `--stdio-http` 在入队前为请求补充 `params._meta`。工作区依次取 `dsh/workspace`、`workspace`、`cwd`、握手给出的默认值或适配器进程的绝对 cwd。保留已有的 `dsh/sessionId` 和 `dsh/agentId`。缺少会话 ID 时按适配器进程和工作区生成，重连保持稳定。服务端只在会话首次请求时绑定工作区。不要把 HTTP 协议会话 ID 当作工作区标识，不改写工具参数、通知或反向请求的响应。
- 标准输入输出使用 UTF-8，一行一条 JSON-RPC 消息。stdout 只写协议帧，英文诊断写 stderr。除上述元数据补充外保留原始消息、数字或字符串 ID、未知方法、`_meta`、`structuredContent`、进度通知、取消和反向请求。后端负责工具清单、审批、权限和业务状态。
- 连接更换后丢弃旧连接迟到的事件。仅重放已记录的 `initialize` 和 `notifications/initialized`，内部握手响应由适配器消化。逐请求声明协议的模式保持无握手，按消息处理 `MCP-Protocol-Version`、`Mcp-Method` 和适用的 `Mcp-Name`。
- HTTP 会话失效时重新获取会话 ID。优先单独恢复 GET 通知流，保留执行中的 POST。服务端提供 SSE 事件 ID 时，使用 `Last-Event-ID` 续传，禁止重新 POST 已发送的业务请求。
- 重连退避从 200 毫秒到 5 秒。最多暂存 128 条尚未交付的消息，每条最多等待 10 秒。结果不确定的请求返回 `-32001`，不得自动重放。超时、队列已满或传输失败返回 `-32002`。收到客户端 EOF 后停止重连并清理当前后端资源。
- 替换后端时保持适配器和客户端的 stdio 连接。更新适配器自身时先关闭对应客户端连接，再替换文件并重新启动。避免覆盖使用中的 JAR。客户端可能需要手动刷新缓存的工具列表。

## 四、构建与发布

从工程根目录使用 Windows PowerShell 5.1 或 PowerShell 7。通过 `dlqq_run_command` 调用 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\script\release.ps1 -Ai` 等真实入口。下面的命令可按任务分别执行。

```powershell
.\script\build.ps1 -Ai
.\script\release.ps1 -Ai -CheckLicensesOnly
.\script\release.ps1 -Ai
```

- 构建入口 `script\build.ps1` 固定使用 `.runtime\maven\bin\mvn.cmd` 和 `.runtime\java` 的 JDK 25。`mvn package` 输出 `target\dlqq_mcp_adaptor.jar`、`target\libs\` 和许可文件。已有本地缓存时可为两个脚本添加 `-Offline`。
- 默认构建（含 `-Ai`）校验成功后自动同步到 `.runtime`。只复制清单列出的依赖、许可和声明，最后替换主 JAR。按 SHA-256 跳过相同文件并校验写入结果，保留工具链和无关文件。部署前关闭使用该 JAR 的客户端连接。仅编译或保留运行中的适配器时加 `-SkipRuntimeSync`，不要强制覆盖被占用的文件。
- `pom.xml` 的 `<revision>` 是版本来源，当前为 `v0.1.0-alpha.1`。发布时自动添加 `dmsja-`。同步更新文档示例并核对 JAR 清单中的项目名、版本、构建时间和 `Class-Path`。
- `script\release.ps1` 默认调用 `build.ps1 -SkipRuntimeSync`，保持已部署的 `.runtime` 不变。`-BuildScript` 可指定兼容脚本。`-SkipBuild` 复用当前版本的 `target`。按 JAR 清单选择依赖，两份 README 只保存在源码工程中。禁止把旧依赖、整个 `.runtime`、Maven、Python、服务端启动器或工作区数据打入包内。
- `jlink` 从随附 JDK 的 `jmods` 生成 Windows x64 运行环境。变更代码或依赖后用 `jdeps` 复查，保留 HTTPS 和反射需要的模块。保留完整的 `java\legal\`、`java\release`、`java\LICENSE` 及项目声明。
- `tar.exe` 生成以版本目录为根的 `tar.xz`，缺少该命令时改用 ZIP。Inno Setup 使用 `script\installer.iss.template`、`script\logo.ico` 和简体中文语言文件，可用 `-Iscc` 指定编译器。保持发布脚本为 ASCII，中文文案放 UTF-8 模板中，生成的 `.iss` 带 BOM。只改模板。
- `-SkipZip`、`-SkipInstaller` 保留各自的旧产物，同时使用只刷新 `bin`。发布时先在工程临时目录生成并校验，再替换所选产物。失败时检查回滚提示和保留的恢复路径。`-CheckLicensesOnly` 执行只读检查，跳过构建和发布。

```text
.release\
├── dmsja-v0.1.0-alpha.1\
│   ├── bin\
│   │   ├── dlqq_mcp_adaptor.jar
│   │   ├── java\  libs\  licenses\
│   │   ├── LICENSE
│   │   └── THIRD-PARTY-NOTICES.txt
│   ├── zip\dmsja-v0.1.0-alpha.1-win-x86_64-bin.tar.xz
│   └── exe\dmsja-v0.1.0-alpha.1-win-x86_64-installer.exe
└── .iss_files\dmsja-v0.1.0-alpha.1-installer.iss
```

## 五、验证与交付

1. 在 `pom.xml`、脚本或依赖变更后，核对构建产物与 `META-INF/` 下的 `LICENSE`、`THIRD-PARTY-NOTICES.txt` 和 `licenses/`。新增依赖前核实分发条件、版本、版权人及完整许可，按需同时更新构建和发布校验。
2. 本地测试位于 `src/test/java/com/donglouqiaoque/dlqqmcpadaptor/AdaptorCheck.java`，`src/test` 在当前忽略清单中。该类是独立黑盒程序，`mvn package` 不自动执行。存在此测试时，构建后运行第一组命令，发行后再运行第二组。测试驱动和模拟后端使用完整 JDK，第二组用发行版 Java 启动适配器。

```powershell
$check = 'com.donglouqiaoque.dlqqmcpadaptor.AdaptorCheck'
$jdk = '.runtime\java\bin\java.exe'
& $jdk '-Djava.io.tmpdir=.ai_res\tmp' -cp 'target\test-classes;target\classes;target\libs\*' $check
if ($LASTEXITCODE -ne 0) { throw 'Build checks failed' }

$bin = '.release\dmsja-v0.1.0-alpha.1\bin'
& $jdk '-Djava.io.tmpdir=.ai_res\tmp' "-Dadaptor.java=$bin\java\bin\java.exe" "-Dadaptor.jar=$bin\dlqq_mcp_adaptor.jar" -cp "target\test-classes;$bin\dlqq_mcp_adaptor.jar;$bin\libs\*" $check
if ($LASTEXITCODE -ne 0) { throw 'Release checks failed' }
```

3. 核对三种模式的消息保真、反向调用、断线恢复、握手、超时、取消、SSE 和退出。给 `AdaptorCheck` 传 `--stdio-http` 可单独检查共享 HTTP、默认 cwd、显式工作区、会话隔离及重连。检查压缩包根目录、安装程序版本和许可清单。明确区分已编译安装程序与已实际安装验证。
4. 报告实际产物、测试结果和仍需用户决定的事项。保留现有客户端配置，未经明确授权不得提交、推送或对外发布。
