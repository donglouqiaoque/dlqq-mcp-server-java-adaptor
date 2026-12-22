// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import java.io.IOException;
import java.io.InputStream;
import java.net.ConnectException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Base64;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

import static java.nio.charset.StandardCharsets.UTF_8;
import static java.net.http.HttpResponse.BodyHandlers;

/** Streamable HTTP。一次 POST 对应一条消息，允许多个请求并发和响应乱序。 */
final class HttpBackend implements Backend {
    private static final String SESSION = "Mcp-Session-Id";
    private static final String VERSION = "MCP-Protocol-Version";
    private final URI endpoint;
    private final Consumer<Event> events;
    private final HttpClient client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(2))
            .version(HttpClient.Version.HTTP_1_1).build();
    private final ExecutorService workers = Executors.newVirtualThreadPerTaskExecutor();
    private final Map<String, FutureTask<Void>> modernCalls = new ConcurrentHashMap<>();
    private volatile String session;
    private volatile String version;
    private boolean ending;

    HttpBackend(URI endpoint, Consumer<Event> events) {
        this.endpoint = endpoint;
        this.events = events;
    }

    @Override public boolean confirmsInitialized() { return true; }

    @Override public void send(Rpc rpc) {
        if (rpc.cancelledId() != null) {
            var call = modernCalls.remove(rpc.cancelledId());
            if (call != null) {
                call.cancel(true); // 按请求声明版本的 HTTP 调用通过关闭响应流取消。
                return;
            }
        }
        boolean modern = rpc.request() && rpc.version() != null;
        var task = new FutureTask<Void>(() -> {
            try {
                if (post(rpc) && rpc.initialized()) {
                    events.accept(new Ready(this));
                    listen();
                }
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            } catch (IOException e) {
                if (!Thread.currentThread().isInterrupted() && !workers.isShutdown()) {
                    if (modern) {
                        events.accept(new Failed(this, rpc, "HTTP connection lost; request not replayed"));
                    } else {
                        events.accept(new Disconnected(this, "HTTP connection lost"));
                    }
                }
            } catch (IllegalArgumentException e) {
                events.accept(new Failed(this, rpc, "Invalid MCP HTTP headers"));
            }
            return null;
        }) {
            @Override protected void done() {
                if (modern) modernCalls.remove(rpc.id(), this);
            }
        };
        if (modern) modernCalls.put(rpc.id(), task);
        workers.execute(task);
    }

    private HttpRequest.Builder legacy() {
        var builder = HttpRequest.newBuilder(endpoint);
        if (session != null) builder.header(SESSION, session);
        if (version != null) builder.header(VERSION, version);
        return builder;
    }

    private HttpRequest.Builder headers(Rpc rpc) {
        if (rpc.initialize()) return HttpRequest.newBuilder(endpoint);
        if (rpc.response() || rpc.version() == null) return legacy();
        var builder = HttpRequest.newBuilder(endpoint)
                .header(VERSION, rpc.version()).header("Mcp-Method", rpc.method());
        if (rpc.name() != null) {
            String value = rpc.name();
            if (!value.equals(value.strip()) || value.chars().anyMatch(c -> c < 0x20 || c > 0x7e)
                    || (value.startsWith("=?base64?") && value.endsWith("?="))) {
                value = "=?base64?" + Base64.getEncoder().encodeToString(value.getBytes(UTF_8)) + "?=";
            }
            builder.header("Mcp-Name", value);
        }
        return builder;
    }

    private boolean post(Rpc rpc) throws IOException, InterruptedException {
        var request = headers(rpc).header("Accept", "application/json, text/event-stream")
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(rpc.wire(), UTF_8)).build();
        var response = connect(request);
        int status = response.statusCode();
        if (status == 200 && rpc.request() && isStream(response)) {
            if (!readEvents(response, rpc)) throw new IOException("Missing SSE response");
            return true;
        }
        try (var body = response.body()) {
            if (status == 404 && request.headers().firstValue(SESSION).isPresent()) {
                // 会话失效时也可能附带对应的 JSON-RPC 错误，优先保留服务端的诊断。
                if (rpc.request()) {
                    try {
                        Rpc error = Rpc.parse(new String(body.readAllBytes(), UTF_8));
                        if (error.error() && rpc.id().equals(error.id())) deliver(rpc, error, response);
                    } catch (IOException ignored) {
                        // 无错误对象时由断连处理统一结束挂起的请求。
                    }
                }
                events.accept(new Disconnected(this, "HTTP session expired"));
                return false;
            }
            boolean ok = status >= 200 && status < 300;
            if (ok && !rpc.request()) return true;
            // 现代 MCP 会把合法的 JSON-RPC 错误放在 HTTP 4xx/5xx 中，保留原错误码与 data。
            String wire = new String(body.readAllBytes(), UTF_8);
            Rpc result;
            try {
                result = Rpc.parse(wire);
            } catch (IOException malformed) {
                events.accept(new Failed(this, rpc, "HTTP " + status + " without a JSON-RPC response"));
                return false;
            }
            if (!rpc.request() || !result.response() || !rpc.id().equals(result.id())) {
                events.accept(new Failed(this, rpc, "HTTP " + status + " with mismatched response"));
                return false;
            }
            deliver(rpc, result, response);
            return true;
        }
    }

    private HttpResponse<InputStream> connect(HttpRequest request) throws IOException, InterruptedException {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(8);
        int delay = 200;
        for (;;) {
            try {
                return client.send(request, BodyHandlers.ofInputStream());
            } catch (ConnectException refused) {
                // 只在 TCP 建连失败、请求尚未发出时重试。断流和读取超时都不重发 POST。
                if (session != null || System.nanoTime() >= deadline) throw refused;
                Thread.sleep(delay);
                delay = Math.min(1_000, delay * 2);
            }
        }
    }

    private void deliver(Rpc request, Rpc result, HttpResponse<?> response) {
        if (request != null && request.initialize() && result.response() && !result.error()) {
            session = response.headers().firstValue(SESSION).orElse(null);
            version = result.version();
        }
        events.accept(new Message(this, result));
    }

    /** 只有旧版握手完成后才建立独立的 GET 通知通道。允许后端用 405 表示不支持。 */
    private void listen() throws IOException, InterruptedException {
        var get = legacy().header("Accept", "text/event-stream").GET().build();
        int delay = 200;
        while (!workers.isShutdown()) {
            var response = client.send(get, BodyHandlers.ofInputStream());
            int status = response.statusCode();
            if (status != 200 || !isStream(response)) {
                response.body().close();
                if (status == 404 && session != null) {
                    events.accept(new Disconnected(this, "SSE session expired"));
                }
                if (status < 500) return; // 包括仅支持 POST 的服务端返回的 405。
            } else {
                // 仅 GET 结束时先重开通知流，让并行 POST 继续。无法建连或会话失效才重新握手。
                try {
                    readEvents(response, null);
                } catch (IOException closed) {
                    if (workers.isShutdown()) return;
                }
            }
            Thread.sleep(delay);
            delay = Math.min(5_000, delay * 2);
        }
    }

    private static boolean isStream(HttpResponse<?> response) {
        String type = response.headers().firstValue("Content-Type").orElse("");
        return type.split(";", 2)[0].strip().equalsIgnoreCase("text/event-stream");
    }

    /** 旧版 SSE 提供事件 ID 时，通过 GET 续传该条流。绝不重新 POST 原工具调用。 */
    private boolean readEvents(HttpResponse<InputStream> first, Rpc request)
            throws IOException, InterruptedException {
        var stream = new SseStream();
        var response = first;
        while (true) {
            try (var input = response.body()) {
                if (response.statusCode() != 200 || !isStream(response)) {
                    throw new IOException("SSE resume failed");
                }
                if (stream.read(input, request == null ? null : request.id(),
                        rpc -> deliver(request, rpc, first))) return true;
            }
            if (stream.lastId() == null || (request != null && request.version() != null)) return false;
            Thread.sleep(stream.retryMillis());
            var resume = legacy().header("Accept", "text/event-stream")
                    .header("Last-Event-ID", stream.lastId()).GET().build();
            response = client.send(resume, BodyHandlers.ofInputStream());
        }
    }

    @Override public void endInput() {
        ending = true;
    }

    @Override public void close() {
        workers.shutdownNow();
        if (ending && session != null) {
            try {
                var delete = legacy().timeout(Duration.ofSeconds(1)).DELETE().build();
                client.send(delete, BodyHandlers.discarding());
            } catch (IOException | IllegalArgumentException ignored) {
                // 服务已经关闭，或不支持显式销毁会话。
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
        client.shutdownNow();
    }
}
