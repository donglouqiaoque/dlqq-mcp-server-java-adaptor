# AGENTS.en.md — dlqq-mcp-server-java-adaptor engineering conventions

[简体中文](AGENTS.md) · [使用说明](README.md) · [English README](README.en.md)

This Java 25 MCP adaptor serves clients that cannot recover connections on their own. The client always uses stdio. The adaptor relays messages to one backend and reconnects it. The Maven project is `dlqq-mcp-server-java-adaptor`, the executable JAR is always `dlqq_mcp_adaptor.jar`, and the release prefix is `dmsja-`.

## 1. Workspace and editing rules

1. Read the workspace `AGENTS.md`, both language versions of this guide and both READMEs first. Check for more specific rules in subdirectories. The server and DSH plugin are separate projects. Follow each project's rules when a task spans projects.
2. Use `dlqq_*` MCP tools for all file operations, searches, edits, commands and builds. Verify the workspace with `dlqq_workspace_get` and decline cross-workspace requests as directed by the root guide. If tools are unavailable, explain the blocker and follow the user's explicit authorization.
3. List the directory before creating files. Verify original text with `dlqq_read_file` and edit individual files with tools such as `dlqq_replace_text_in_file`, `dlqq_replace_lines_in_file` and `dlqq_create_file`. Avoid shell redirection and scripted bulk rewrites of source files. Build scripts manage generated files.
4. Never run Git commands. When asked to draft a commit message, follow the workspace guide and use the user-provided changes to write it under this project's `.ai_res\git_log\`. Release notes belong in `.ai_res\release_log\`. Never modify configuration, logs or caches under any `.dlqq\` directory.
5. Keep scripts in `script\`, development tools in `.runtime\` and temporary files in `.ai_res\tmp\`. Keep machine-specific paths out of code and scripts. Prefer Java imports over fully qualified names in code. Preserve the copyright and SPDX identifiers.
6. Answer questions before taking action and use the user's language. Complete code, configuration, documentation and validation together. Keep the sections, parameters, examples and limitations aligned between `README.md` and `README.en.md` and between `AGENTS.md` and `AGENTS.en.md`.
7. Respect approvals. Avoid unauthorized installation, external publication or stopping other processes. Rebuild after code changes. Exercise the actual script entry points, pass `-Ai` in automation and check exit codes. Maven success alone does not establish that packaging succeeded.

## 2. Entry point and code

The default package is `com.donglouqiaoque.dlqqmcpadaptor` under `src/main/java/com/donglouqiaoque/dlqqmcpadaptor/`.

| File | Responsibility |
| --- | --- |
| `McpAdaptor.java` | `main` parses backend arguments, writes usage to stderr and exits with code 2 for invalid arguments |
| `Relay.java` | A single event loop manages connections, handshakes, pending requests, the queue and backoff |
| `Backend.java` | Backend interface, factory and events identifying their source connection |
| `StdioBackend.java` | Starts the original command using `ProcessBuilder`, relays both directions in order and reaps its own child |
| `HttpBackend.java` | Handles POST, GET, DELETE, protocol headers, sessions and SSE recovery |
| `SseStream.java` | Parses SSE events, event IDs and retry intervals |
| `Rpc.java` | Reads routing fields, keeps unchanged JSON text and constructs local errors |
| `StdioWorkspace.java` | Supplies workspace and session metadata for client requests in `--stdio-http` mode only |

## 3. Transport and recovery

- Choose one mode per launch. `--stdio <program> [args...]` passes distinct arguments to a child that inherits the working directory and environment. `--http <URL>` forwards unchanged requests to an independent HTTP or HTTPS MCP endpoint. `--stdio-http <URL>` reuses the HTTP transport and recovery logic so each client session can run its own adaptor and share an independent server. See the [README](README.en.md) for client examples.
- `--stdio-http` supplements `params._meta` before queueing a request. Use `dsh/workspace`, `workspace`, `cwd`, the default from the handshake, then the adaptor's absolute working directory, in that order. Keep supplied `dsh/sessionId` and `dsh/agentId` values. Generate missing session IDs per adaptor process and workspace and keep them stable across reconnects. The server binds the workspace on the first request in a session. Keep HTTP protocol session IDs separate. Leave tool arguments, notifications and replies to server requests untouched.
- Use UTF-8 with one JSON-RPC message per line. Reserve stdout for protocol frames and send English diagnostics to stderr. Apart from the metadata additions above, preserve the wire text, numeric or string IDs, unknown methods, `_meta`, `structuredContent`, progress, cancellation and reverse calls. The backend owns tools, approvals, permissions and business state.
- Ignore late events from replaced connections. Replay only recorded `initialize` and `notifications/initialized` messages and consume internal handshake responses. Per-request protocol mode stays free of handshakes. Handle `MCP-Protocol-Version`, `Mcp-Method` and applicable `Mcp-Name` headers for each message.
- Reacquire a session ID when the HTTP session expires. Prefer recovering the GET notification stream independently while keeping active POSTs. When SSE event IDs are present, resume with `Last-Event-ID`. Never repeat a POST for an already dispatched business request.
- Reconnect backoff ranges from 200 ms to 5 s. Hold at most 128 undelivered messages for up to 10 s each. Return `-32001` for uncertain outcomes without replay. Return `-32002` for timeout, queue overflow or transport failure. Stop reconnecting and clean up backend resources on client EOF.
- Keep the adaptor and client stdio connection alive when replacing the backend. For adaptor updates, close the relevant client connection before replacing the files, then restart it. Avoid overwriting an active JAR. Clients may require a manual refresh of cached tool lists.

## 4. Build and release

Use Windows PowerShell 5.1 or PowerShell 7 in the project root. Run actual entry points such as `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\script\release.ps1 -Ai` through `dlqq_run_command`. Select the appropriate commands for the task.

```powershell
.\script\build.ps1 -Ai
.\script\release.ps1 -Ai -CheckLicensesOnly
.\script\release.ps1 -Ai
```

- `script\build.ps1` uses `.runtime\maven\bin\mvn.cmd` and the JDK 25 in `.runtime\java`. `mvn package` produces `target\dlqq_mcp_adaptor.jar`, `target\libs\` and notices. Both scripts support `-Offline` with cached dependencies.
- Default builds, including `-Ai`, automatically deploy verified outputs to `.runtime`. Copy only manifest dependencies, licenses and notices, then replace the main JAR last. Use SHA-256 to skip unchanged files and verify deployed content. Preserve the toolchain and unrelated files. Close client connections using this JAR before deployment. Use `-SkipRuntimeSync` to build only or leave a running adaptor in place. Never force an overwrite of locked files.
- `<revision>` in `pom.xml` controls the version, currently `v0.1.0-alpha.1`. Packaging adds `dmsja-`. Update example paths when bumping the version and check the project name, version, build time and `Class-Path` in the JAR manifest.
- `script\release.ps1` invokes `build.ps1 -SkipRuntimeSync` by default to leave the deployed `.runtime` intact. `-BuildScript` accepts a compatible script. `-SkipBuild` reuses matching outputs in `target`. Select dependencies from the JAR manifest. Both READMEs stay in the source project. Exclude stale dependencies, the full `.runtime` tree, Maven, Python, the server launcher and workspace data from the package.
- `jlink` uses the bundled JDK's `jmods` to create a Windows x64 runtime. Recheck with `jdeps` after code or dependency changes. Keep modules needed for HTTPS and reflection. Preserve the entire `java\legal\` tree, `java\release`, `java\LICENSE` and project notices.
- `tar.exe` creates a `tar.xz` with the versioned directory at its root. ZIP is the fallback when the command is missing. Inno Setup uses `script\installer.iss.template`, `script\logo.ico` and the Simplified Chinese language file. Select a compiler with `-Iscc`. Keep the release script ASCII and localized text in the UTF-8 template. The generated `.iss` has a BOM. Edit only the template.
- `-SkipZip` and `-SkipInstaller` preserve their respective previous outputs. Use both to update only `bin`. Stage and verify the requested outputs in the project temporary directory before replacing them. Check rollback messages and retained recovery paths after failure. `-CheckLicensesOnly` checks inputs without writing, building or packaging.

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

## 5. Verification and handoff

1. After changing `pom.xml`, scripts or dependencies, check `LICENSE`, `THIRD-PARTY-NOTICES.txt` and `licenses/` in the build output and under `META-INF/`. Review redistribution terms, versions, copyright holders and license texts before adding dependencies. Update both build and release checks as needed.
2. Local checks live in `src/test/java/com/donglouqiaoque/dlqqmcpadaptor/AdaptorCheck.java`. The project currently ignores `src/test`. This standalone black-box test is separate from `mvn package`. When present, run the first group after building and the second after packaging. The test driver and simulated backend use the full JDK. The second group starts the adaptor using the release runtime.

```powershell
$check = 'com.donglouqiaoque.dlqqmcpadaptor.AdaptorCheck'
$jdk = '.runtime\java\bin\java.exe'
& $jdk '-Djava.io.tmpdir=.ai_res\tmp' -cp 'target\test-classes;target\classes;target\libs\*' $check
if ($LASTEXITCODE -ne 0) { throw 'Build checks failed' }

$bin = '.release\dmsja-v0.1.0-alpha.1\bin'
& $jdk '-Djava.io.tmpdir=.ai_res\tmp' "-Dadaptor.java=$bin\java\bin\java.exe" "-Dadaptor.jar=$bin\dlqq_mcp_adaptor.jar" -cp "target\test-classes;$bin\dlqq_mcp_adaptor.jar;$bin\libs\*" $check
if ($LASTEXITCODE -ne 0) { throw 'Release checks failed' }
```

3. Verify message fidelity, reverse calls, reconnects, handshakes, timeouts, cancellation, SSE and shutdown across all three modes. Pass `--stdio-http` to `AdaptorCheck` to test shared HTTP, default cwd, explicit workspace, session isolation and recovery separately. Check the archive root, installer version and notices. Distinguish compilation of the installer from an actual installation test.
4. Report actual outputs, test results and any decisions still required. Preserve the existing client configuration. Never commit, push or publish externally without explicit authorization.
