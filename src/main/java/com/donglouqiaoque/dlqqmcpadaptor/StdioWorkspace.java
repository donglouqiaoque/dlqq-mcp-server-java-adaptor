// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import com.google.gson.JsonObject;

import java.nio.file.Path;
import java.util.UUID;

import static java.nio.charset.StandardCharsets.UTF_8;

/** 每条 stdio 连接持有一个实例，只在 Relay 事件循环中访问，独立于 HTTP 连接的生命周期。 */
final class StdioWorkspace {
    private static final String WORKSPACE = "dsh/workspace";
    private static final String SESSION = "dsh/sessionId";
    private final String namespace = UUID.randomUUID().toString();
    private String defaultWorkspace = Path.of("").toAbsolutePath().normalize().toString();

    /** 只补充请求元数据，不读取工具 arguments 里的 cwd 或路径。返回是否需要重新序列化。 */
    boolean apply(JsonObject request, String method) {
        JsonObject params = objectField(request, "params");
        if (params == null) return false;
        JsonObject meta = objectField(params, "_meta");
        if (meta == null) return false;

        String workspace = Rpc.string(meta, WORKSPACE);
        boolean changed = workspace == null || workspace.isBlank();
        if (changed) {
            workspace = Rpc.string(meta, "workspace");
            if (workspace == null || workspace.isBlank()) workspace = Rpc.string(meta, "cwd");
            if (workspace == null || workspace.isBlank()) workspace = defaultWorkspace;
            meta.addProperty(WORKSPACE, workspace);
        }
        if ("initialize".equals(method) || "server/discover".equals(method)) {
            defaultWorkspace = workspace;
        }

        var session = meta.get(SESSION);
        if (session == null || session.isJsonNull()
                || (session.isJsonPrimitive() && session.getAsString().isBlank())) {
            // 服务端只在会话首个请求应用工作区。工具调用晚于发现阶段指定另一目录时，
            // 它需要自己的会话；相同进程和目录重连后则应继续使用原会话。
            var id = UUID.nameUUIDFromBytes((namespace + workspace).getBytes(UTF_8));
            meta.addProperty(SESSION, "stdio-http-" + id);
            changed = true;
        }
        return changed;
    }

    // 兼容缺省 params 的 ping 等请求。扩展方法的数组参数不能强制转成对象。
    private static JsonObject objectField(JsonObject parent, String key) {
        var field = parent.get(key);
        if (field == null || field.isJsonNull()) {
            var created = new JsonObject();
            parent.add(key, created);
            return created;
        }
        return field.isJsonObject() ? field.getAsJsonObject() : null;
    }
}
