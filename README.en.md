# DLQQ MCP Adaptor

[简体中文](README.md)

When a client cannot reconnect after its MCP server restarts, configure the client to launch this adaptor over stdio. It keeps the client's stdin and stdout open and relays MCP messages to one backend. Select one mode per process.

| Arguments | Backend | On disconnect |
| --- | --- | --- |
| `--stdio <program> [args...]` | A stdio child launched by the adaptor | Wait for the old process to exit, then start the same command |
| `--http <URL>` | Transparent forwarding to an independent Streamable HTTP service | Reconnect to the same endpoint and restore the session and SSE streams as needed |
| `--stdio-http <URL>` | A shared HTTP service with workspace and session metadata supplied by each stdio adaptor | Restore the HTTP connection and keep generated session IDs |

## Use the Windows x64 release

The current package is `dmsja-v0.1.0-alpha.1`. Extract the archive or run the installer. Find the directory containing both `java\bin\java.exe` and `dlqq_mcp_adaptor.jar`. The package includes a trimmed Java runtime. Deploy the backend separately.

In the MCP client, use the full path of this `java\bin\java.exe` as the command. Enter the arguments from the example for your chosen mode below. The installer provides shortcuts to the installation directory and third-party notices. You manage the client configuration. Both README files stay in the source project.

## Build and deploy from source

Run `script\build.ps1` from the adaptor project root in Windows PowerShell 5.1 or PowerShell 7.

```powershell
.\script\build.ps1
```

The script resolves `.runtime\maven\bin\mvn.cmd` and the JDK 25 in `.runtime\java` relative to its own location and runs `mvn package`. You can also invoke it by its full path from another directory. Use `-Offline` when dependencies are cached and `-Ai` for Maven batch mode in automation. Build failures return a nonzero exit code.

After a successful build and verification, the script automatically copies `dlqq_mcp_adaptor.jar`, the `libs\` dependencies listed in its manifest, `LICENSE`, `THIRD-PARTY-NOTICES.txt` and the license texts in `licenses\` from `target` to `.runtime`. It uses SHA-256 to skip unchanged files, replaces the main JAR last and preserves the JDK, Maven and other files. If deployment fails, the script attempts to restore replaced files and returns a nonzero exit code.

Close client connections using this adaptor JAR before updating it and reconnect after the build succeeds. To build only or keep the current adaptor running, use `.\script\build.ps1 -SkipRuntimeSync` to update only `target`. Backend updates can leave the adaptor running.

## Package a release from source

Run these commands from the `dlqq-mcp-server-java-adaptor` root. The first checks the project notices and Java module licenses without writing files. The second invokes `script\build.ps1 -SkipRuntimeSync`, takes the current JAR and its manifest dependencies from `target`, then creates a trimmed runtime with the bundled JDK's `jlink`.

```powershell
.\script\release.ps1 -Ai -CheckLicensesOnly
.\script\release.ps1 -Ai
```

The script reads `v0.1.0-alpha.1` from `<revision>` in `pom.xml` and adds the `dmsja-` prefix. The archive and installer use the same `bin\` payload.

```text
.release\
├── dmsja-v0.1.0-alpha.1\
│   ├── bin\
│   ├── zip\dmsja-v0.1.0-alpha.1-win-x86_64-bin.tar.xz
│   └── exe\dmsja-v0.1.0-alpha.1-win-x86_64-installer.exe
└── .iss_files\dmsja-v0.1.0-alpha.1-installer.iss
```

| Switch | Purpose |
| --- | --- |
| `-Ai` | Skip the final pause for automation |
| `-Offline` | Build offline with cached Maven dependencies |
| `-SkipBuild` | Reuse `target` and still verify the JAR version, dependencies and notices |
| `-BuildScript <path>` | Use a compatible build script that accepts `-Ai` and, when requested, `-Offline`, and writes to `target` |
| `-SkipZip`, `-SkipInstaller` | Skip the archive or installer respectively and retain the previous corresponding output. Use both to update only `bin\` |
| `-Iscc <path>` | Specify Inno Setup's `ISCC.exe`. The default search covers PATH and common install locations. The Simplified Chinese language file is required |
| `-CheckLicensesOnly` | Read-only checks without a previous JAR or installer compiler |

The script prefers `tar.exe` for `tar.xz` and creates a `.zip` instead when the command is unavailable. The installer template is `script\installer.iss.template`. The script stages and checks the requested outputs before replacing them. Failures return a nonzero exit code. If replacement fails, the script attempts to restore the previous outputs. Packaging leaves the deployed `.runtime` intact.

## Option 1. Launch a stdio backend

Keep the client's stdio transport and original working directory. Prepend the adaptor to the existing command. This example uses `D:\MCP\adaptor` for the adaptor and `D:\MCP\server` for the server.

```bat
D:\MCP\adaptor\java\bin\java.exe -jar D:\MCP\adaptor\dlqq_mcp_adaptor.jar --stdio D:\MCP\server\java\bin\java.exe -jar D:\MCP\server\dlqq_mcp_server.jar -json
```

If the client has separate command and argument fields, set the command to the full path of the first `java.exe`. Enter one argument per line, keeping each path as a single argument even if it contains spaces.

```text
-jar
D:\MCP\adaptor\dlqq_mcp_adaptor.jar
--stdio
D:\MCP\server\java\bin\java.exe
-jar
D:\MCP\server\dlqq_mcp_server.jar
-json
```

Everything after `--stdio` is the original program and its arguments. The child inherits the working directory and environment and runs directly without a shell. The optional `-json` in this example belongs to the DLQQ server. The adaptor restarts the child when it exits or closes stdout. The backend is responsible for detecting a JAR change and exiting.

## Option 2. Connect to an HTTP backend

Start the HTTP service independently. Have the client run the following command with the full MCP endpoint URL. Both HTTP and HTTPS are supported.

```bat
D:\MCP\adaptor\java\bin\java.exe -jar D:\MCP\adaptor\dlqq_mcp_adaptor.jar --http http://127.0.0.1:49129/mcp
```

Keep the HTTP endpoint stable across restarts. The adaptor only connects to this service. When switching the launch configuration for the first time, reconnect the client once to start the adaptor.

## Option 3. Share one HTTP server across stdio sessions

Start the DLQQ HTTP server once and leave it running. Each Codex session launches one adaptor. The adaptor speaks stdio to the client and Streamable HTTP to the shared server. Closing one session leaves the other adaptors and the shared server running.

```bat
D:\MCP\server\java\bin\java.exe -jar D:\MCP\server\dlqq_mcp_server.jar --transport http --port 49129 --path /mcp
```

Select stdio in Codex. Set the command to `D:\MCP\adaptor\java\bin\java.exe` and enter one argument per line.

```text
-jar
D:\MCP\adaptor\dlqq_mcp_adaptor.jar
--stdio-http
http://127.0.0.1:49129/mcp
```

After a default source build, use the absolute paths to `.runtime\java\bin\java.exe` and `.runtime\dlqq_mcp_adaptor.jar` in the adaptor project for the launch command and JAR argument. Keep the working directory the client chooses for the current project. If you pin it to a fixed directory, every session without an explicit workspace will use that directory.

- **Workspace.** The adaptor keeps a nonblank `params._meta["dsh/workspace"]`, then checks `workspace` and `cwd` in the same `_meta` object, in that order. It defaults to the absolute working directory of the adaptor at launch. An explicit directory in `initialize` or `server/discover` becomes the default for subsequent requests. Tool `arguments` never determine the workspace.
- **Session isolation.** Client-supplied `dsh/sessionId` and `dsh/agentId` are preserved. If the session ID is missing, the same workspace within an adaptor gets a stable ID across reconnects. Separate adaptors have independent sessions even in the same directory. The HTTP `Mcp-Session-Id` only manages the protocol connection.
- **Server behavior.** Use the default DLQQ metadata keys. The server initializes a workspace on the first request of a session. When reusing an explicit session ID, send the correct directory from the first request. Switching a bound workspace still follows the server's approval flow.
- **Paths and verification.** The endpoint receives absolute workspace paths. Use only trusted services and ensure the server can access those paths. Call `dlqq_workspace_get` to verify the workspace, source and session ID. Choose `--http` for transparent forwarding without automatically sending the working directory.

## Forwarding and recovery

- The client sends UTF-8 JSON-RPC messages, one per line. The adaptor relays requests, responses, errors, progress notifications and server requests. It preserves numeric and string IDs, `_meta`, `content`, `structuredContent` and extension fields. Diagnostics go to stderr.
- For clients using the [initialize handshake](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle), the adaptor replays only the recorded `initialize` and `notifications/initialized` messages. It consumes the internal handshake reply. HTTP recovery obtains a fresh session ID and reopens the GET notification stream if supported. If only the GET stream closes, the adaptor first reopens that stream and preserves active POSTs. Legacy SSE streams that provide an event ID resume with `Last-Event-ID`.
- For clients [declaring a version on each request](https://modelcontextprotocol.io/specification/draft/basic/lifecycle), the adaptor uses the request's own metadata. In HTTP mode it sets `MCP-Protocol-Version`, `Mcp-Method` and, where applicable, `Mcp-Name`. It accepts both JSON and SSE responses.
- Restart and handshake retries start at 200 ms and back off to a maximum interval of 5 seconds. During recovery, up to 128 undelivered messages can wait for up to 10 seconds each. Sessionless HTTP requests can briefly retry TCP connection establishment.
- Calls with an uncertain outcome are never replayed automatically. Interrupted requests receive an error with the original ID. `-32001` means the connection was lost and the outcome is unknown. `-32002` covers adaptor timeouts, a full queue and HTTP transport failures. Check for side effects before retrying a write.
- On client EOF the adaptor stops reconnecting and exits. It closes its child or attempts to end the current HTTP session. The backend owns the tool catalog, permissions, background tasks and application state. Clients that cache tool definitions may need a manual refresh when those definitions change.

## License and copyright

Copyright (c) 2026 鸫楼桥鹊. The adaptor code uses the [MIT License](LICENSE). Gson and Error Prone Annotations use the [Apache License, Version 2.0](licenses/APACHE-2.0.txt). See the [third-party notices](THIRD-PARTY-NOTICES.txt) for component versions, copyright holders and license locations.

Maven puts these notices and the license texts in [`licenses/`](licenses/) in both `target` and the adaptor JAR's `META-INF/`. The build script checks both copies against the originals. Review the notices when updating dependencies, the JDK or Maven.

- When including the JDK, retain `java/release` and the complete `java/legal/` tree. Before distribution, check how to provide the [corresponding OpenJDK source](https://github.com/microsoft/openjdk-jdk25u/tree/release/jdk-25.0.5.0.2_1) and review the Windows runtime redistribution terms.
- Maven is only needed for builds. When including Maven, retain `maven/LICENSE`, `maven/NOTICE`, the license files under `boot` and `lib`, and the original notices in each JAR.
