// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import com.google.gson.Gson;
import com.google.gson.GsonBuilder;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParseException;
import com.google.gson.Strictness;

import java.io.IOException;

/** 未补充工作区元数据时透传原文，保留未知字段、数字和 _meta。 */
record Rpc(String wire, String id, String method, String version, String name,
           String cancelledId, boolean error) {
    private static final Gson JSON = new GsonBuilder().setStrictness(Strictness.STRICT).create();

    static Rpc parse(String wire) throws IOException {
        return parse(wire, null);
    }

    static Rpc parse(String wire, StdioWorkspace workspace) throws IOException {
        try {
            JsonObject object = JSON.fromJson(wire, JsonObject.class);
            if (object == null || !"2.0".equals(string(object, "jsonrpc"))) {
                throw new IOException("Invalid JSON-RPC envelope");
            }
            String method = string(object, "method");
            boolean error = object.has("error");
            if (method == null && !object.has("result") && !error) {
                throw new IOException("Missing JSON-RPC method or response");
            }
            String id = id(object, "id");
            // 仅在客户端请求入队前补充一次。重连时复用原握手，通知和反向调用的响应不改写。
            boolean changed = workspace != null && method != null && id != null
                    && workspace.apply(object, method);
            JsonObject params = child(object, "params");
            String version = method == null ? string(child(object, "result"), "protocolVersion")
                    : string(child(params, "_meta"), "io.modelcontextprotocol/protocolVersion");
            String name = switch (method) {
                case "tools/call", "prompts/get" -> string(params, "name");
                case "resources/read" -> string(params, "uri");
                case null, default -> null;
            };
            String cancelled = "notifications/cancelled".equals(method) ? id(params, "requestId") : null;
            // HTTP 允许格式化 JSON，stdio 每条消息必须只占一行。
            if (changed || wire.indexOf('\n') >= 0 || wire.indexOf('\r') >= 0) wire = object.toString();
            return new Rpc(wire, id, method, version, name, cancelled, error);
        } catch (JsonParseException | IllegalStateException e) {
            throw new IOException("Invalid JSON-RPC message", e);
        }
    }

    boolean request() { return method != null && id != null; }
    boolean response() { return method == null; }
    boolean initialize() { return "initialize".equals(method) && request(); }
    boolean initialized() { return "notifications/initialized".equals(method) && id == null; }

    static String failure(String id, int code, String message) {
        return "{\"jsonrpc\":\"2.0\",\"id\":" + id + ",\"error\":{\"code\":" + code
                + ",\"message\":" + JSON.toJson(message) + "}}";
    }

    private static JsonObject child(JsonObject object, String key) {
        return object != null && object.get(key) instanceof JsonObject value ? value : null;
    }

    static String string(JsonObject object, String key) {
        if (object == null) return null;
        JsonElement value = object.get(key);
        return value != null && value.isJsonPrimitive() && value.getAsJsonPrimitive().isString()
                ? value.getAsString() : null;
    }

    // 保存 JSON 形式，字符串 "1" 与数字 1 不会混淆，大整数也不会转成 double。
    private static String id(JsonObject object, String key) throws IOException {
        JsonElement value = object == null ? null : object.get(key);
        if (value == null || value.isJsonNull()) return null;
        if (!value.isJsonPrimitive() || value.getAsJsonPrimitive().isBoolean()) {
            throw new IOException("Invalid JSON-RPC id");
        }
        return value.toString();
    }
}
