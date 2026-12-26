// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.util.ArrayDeque;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;

import static com.donglouqiaoque.dlqqmcpadaptor.Backend.*;
import static java.nio.charset.StandardCharsets.UTF_8;

/** 连接状态只在事件循环中修改。I/O 线程以连接实例标识消息来源。 */
final class Relay {
    private static final int MAX_WAITING = 128;
    private static final int WAIT_MS = 10_000;
    private static final int MIN_RETRY_MS = 200;
    private static final long NEVER = Long.MAX_VALUE;
    private record Waiting(Rpc rpc, long until) {}

    private final Factory factory;
    private final StdioWorkspace workspace;
    private final ArrayBlockingQueue<Event> events = new ArrayBlockingQueue<>(256);
    private final BufferedWriter out = new BufferedWriter(new OutputStreamWriter(
            new FileOutputStream(FileDescriptor.out), UTF_8));
    private final ArrayDeque<Waiting> waiting = new ArrayDeque<>();
    private final Set<String> inFlight = new LinkedHashSet<>();
    private final Set<String> serverRequests = new HashSet<>();
    private volatile Backend backend;
    private int retryMs = MIN_RETRY_MS;
    private long reconnectAt = now();
    private long quitAt = NEVER;

    // 仅保留握手，不缓存工具列表、业务请求或工具结果。
    private Waiting firstInit;
    private Rpc initialize;
    private Rpc initialized;
    private String negotiatedVersion;
    private enum Gate { OPEN, REPLAYING, CONFIRMING }
    private Gate gate = Gate.OPEN;
    private long handshakeDeadline = NEVER;

    Relay(Factory factory, StdioWorkspace workspace) {
        this.factory = factory;
        this.workspace = workspace;
    }

    void run() throws IOException, InterruptedException {
        Thread shutdown = new Thread(() -> {
            Backend active = backend;
            if (active != null) active.close();
        });
        Runtime.getRuntime().addShutdownHook(shutdown);
        Thread.startVirtualThread(this::readClient);
        try {
            for (;;) {
                long now = now();
                if (quitAt != NEVER && (backend == null || now >= quitAt
                        || (inFlight.isEmpty() && firstInit == null && waiting.isEmpty()))) return;
                if (now >= reconnectAt) connect();
                if (firstInit != null && now >= firstInit.until()) {
                    reject(firstInit.rpc(), "Backend initialization timed out");
                    firstInit = null;
                    disconnect("initialize timeout");
                }
                if (now >= handshakeDeadline) disconnect("handshake timeout");
                while (!waiting.isEmpty() && now >= waiting.getFirst().until()) {
                    reject(waiting.removeFirst().rpc(), "Backend unavailable; request not sent");
                }
                drain();
                long next = Math.min(quitAt, Math.min(handshakeDeadline, reconnectAt));
                if (firstInit != null) next = Math.min(next, firstInit.until());
                if (!waiting.isEmpty()) next = Math.min(next, waiting.getFirst().until());
                Event event = next == NEVER ? events.take() :
                        events.poll(Math.max(0, next - now()), TimeUnit.MILLISECONDS);
                switch (event) {
                    case Input(var line) -> client(line);
                    case Message(var source, var rpc) when source == backend -> server(rpc);
                    case Ready(var source) when source == backend && gate == Gate.CONFIRMING -> gate(Gate.OPEN);
                    case Disconnected(var source, var why) when source == backend -> disconnect(why);
                    case Failed(var source, var request, var why) when source == backend -> failed(request, why);
                    case null, default -> { /* 定时唤醒或旧连接事件 */ }
                }
            }
        } finally {
            if (backend != null) backend.close();
            backend = null;
            Runtime.getRuntime().removeShutdownHook(shutdown);
        }
    }

    private void readClient() {
        var input = new BufferedReader(new InputStreamReader(System.in, UTF_8));
        try {
            for (String line; (line = input.readLine()) != null;) {
                if (!line.isBlank()) enqueue(new Input(line));
            }
        } catch (IOException ignored) {
            // 管道关闭与 EOF 一样终止本次适配器会话。
        } finally {
            enqueue(new Input(null));
        }
    }

    private void enqueue(Event event) {
        try {
            events.put(event);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    private void gate(Gate state) {
        gate = state;
        handshakeDeadline = state == Gate.OPEN ? NEVER : now() + WAIT_MS;
    }

    private void connect() throws IOException {
        reconnectAt = NEVER;
        try {
            backend = factory.open(this::enqueue);
            if (initialize != null) {
                gate(Gate.REPLAYING);
                backend.send(initialize);
            }
        } catch (IOException e) {
            disconnect("backend could not start");
        }
    }

    private void client(String line) throws IOException {
        if (line == null) {
            quitAt = now() + 2_000;
            if (backend != null && waiting.isEmpty()) backend.endInput();
            return;
        }
        Rpc rpc;
        try {
            rpc = Rpc.parse(line, workspace);
        } catch (IOException e) {
            write(Rpc.failure(null, -32700, "Invalid JSON-RPC message"));
            return;
        }
        // 服务端反向请求只属于发出它的连接，重连后不转交旧的响应。
        if (rpc.response()) {
            if (serverRequests.remove(rpc.id())) sendDirect(rpc);
            return;
        }
        if (rpc.cancelledId() != null) {
            if (waiting.removeIf(w -> rpc.cancelledId().equals(w.rpc().id()))) return;
            if ((inFlight.remove(rpc.cancelledId()) || gate == Gate.OPEN) && backend != null) sendDirect(rpc);
            return;
        }
        if (waiting.size() >= MAX_WAITING) {
            reject(rpc, "Reconnect queue full; request not sent");
            return;
        }
        waiting.addLast(new Waiting(rpc, now() + WAIT_MS));
    }

    private void drain() throws IOException {
        while (backend != null && gate == Gate.OPEN && firstInit == null && !waiting.isEmpty()) {
            Waiting next = waiting.getFirst();
            Rpc rpc = next.rpc();
            // send 抛出异常表示未被后端接收。已入发送通道的调用在断线时只报错，不重放。
            if (!sendDirect(rpc)) return;
            waiting.removeFirst();
            if (rpc.initialize()) {
                firstInit = next;
            } else if (rpc.initialized() && initialize != null) {
                initialized = rpc;
            } else if (rpc.request()) {
                inFlight.add(rpc.id());
            }
            if (quitAt != NEVER && waiting.isEmpty()) backend.endInput();
        }
    }

    private boolean sendDirect(Rpc rpc) throws IOException {
        try {
            backend.send(rpc);
            // HTTP 的 initialized 需要 202 确认。收到前仍由本层持有未交付的请求。
            if (rpc.initialized() && backend.confirmsInitialized()) gate(Gate.CONFIRMING);
            return true;
        } catch (IOException e) {
            disconnect("backend write failed");
            return false;
        }
    }

    private void server(Rpc rpc) throws IOException {
        if (rpc.response()) {
            if (gate == Gate.REPLAYING && initialize.id().equals(rpc.id())) {
                if (rpc.error() || (negotiatedVersion != null && !negotiatedVersion.equals(rpc.version()))) {
                    disconnect("handshake rejected or protocol version changed");
                    return;
                }
                gate(Gate.OPEN);
                if (initialized != null) sendDirect(initialized);
                return; // 适配器发起的握手响应只在内部消费。
            }
            if (firstInit != null && firstInit.rpc().id().equals(rpc.id())) {
                if (!rpc.error()) {
                    initialize = firstInit.rpc();
                    initialized = null;
                    negotiatedVersion = rpc.version();
                }
                firstInit = null;
            } else if (rpc.id() != null && !inFlight.remove(rpc.id())) {
                return; // 已取消或已结束的请求。
            }
            retryMs = MIN_RETRY_MS;
        } else if (rpc.request()) {
            serverRequests.add(rpc.id());
        } else if (rpc.cancelledId() != null) {
            serverRequests.remove(rpc.cancelledId());
        }
        write(rpc.wire());
    }

    private void failed(Rpc request, String why) throws IOException {
        if (gate != Gate.OPEN || request.initialized()) {
            disconnect(why);
        } else if (firstInit != null && request == firstInit.rpc()) {
            firstInit = null;
            reject(request, why);
        } else if (request.request() && inFlight.remove(request.id())) {
            reject(request, why);
        }
    }

    private void disconnect(String reason) throws IOException {
        Backend old = backend;
        backend = null;
        gate(Gate.OPEN);
        serverRequests.clear();
        if (firstInit != null) {
            // 首次握手尚未收到响应，允许在原截止时间内重试。
            waiting.addFirst(firstInit);
            firstInit = null;
        }
        try {
            for (String id : inFlight) {
                write(Rpc.failure(id, -32001, "Backend disconnected; outcome unknown, request not replayed"));
            }
            inFlight.clear();
        } finally {
            if (old != null) old.close();
        }
        if (quitAt != NEVER) return;
        System.err.println("MCP adaptor: " + reason + ", reconnecting in " + retryMs + " ms");
        reconnectAt = now() + retryMs;
        retryMs = Math.min(5_000, retryMs * 2);
    }

    private void reject(Rpc rpc, String message) throws IOException {
        if (rpc.request()) write(Rpc.failure(rpc.id(), -32002, message));
    }

    private void write(String line) throws IOException {
        out.write(line);
        out.write('\n');
        out.flush();
    }

    private static long now() {
        return System.nanoTime() / 1_000_000;
    }
}
