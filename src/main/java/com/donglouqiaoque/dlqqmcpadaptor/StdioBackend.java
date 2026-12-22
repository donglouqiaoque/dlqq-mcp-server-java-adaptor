// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import java.io.IOException;
import java.util.List;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

import static java.nio.charset.StandardCharsets.UTF_8;

/** 直接启动原命令，继承工作目录、环境变量和 stderr。每个方向各自按序读写。 */
final class StdioBackend implements Backend {
    private final Process process;
    private final ArrayBlockingQueue<String> output = new ArrayBlockingQueue<>(128);
    private final Thread writer;
    private final Thread reader;
    private volatile boolean ending;

    StdioBackend(List<String> command, Consumer<Event> events) throws IOException {
        process = new ProcessBuilder(command).redirectError(ProcessBuilder.Redirect.INHERIT).start();
        writer = Thread.startVirtualThread(() -> {
            try (var out = process.outputWriter(UTF_8)) {
                for (;;) {
                    String line = output.take();
                    if (line.isEmpty()) break;
                    out.write(line);
                    out.write('\n');
                    out.flush();
                }
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            } catch (IOException e) {
                events.accept(new Disconnected(this, "child stdin closed"));
            }
        });
        reader = Thread.startVirtualThread(() -> {
            try (var in = process.inputReader(UTF_8)) {
                for (String line; (line = in.readLine()) != null;) {
                    if (!line.isBlank()) events.accept(new Message(this, Rpc.parse(line)));
                }
                events.accept(new Disconnected(this, "child stdout closed"));
            } catch (IOException e) {
                events.accept(new Disconnected(this, "invalid or interrupted child output"));
            }
        });
    }

    @Override public void send(Rpc rpc) throws IOException {
        if (!process.isAlive() || !output.offer(rpc.wire())) {
            throw new IOException("child unavailable or input queue full");
        }
    }

    @Override public void endInput() {
        if (!ending) ending = output.offer("");
    }

    @Override public void close() {
        boolean clientClosed = ending;
        endInput();
        try {
            // 客户端正常关闭时留出排空时间。重连前必须等自己启动的旧进程真正结束。
            if (!process.waitFor(clientClosed ? 2_000 : 500, TimeUnit.MILLISECONDS)) {
                process.destroyForcibly().waitFor();
            }
            if (!clientClosed) {
                System.err.printf("MCP adaptor: child %d exited with status %d%n", process.pid(), process.exitValue());
            }
        } catch (InterruptedException e) {
            process.destroyForcibly();
            Thread.currentThread().interrupt();
        } finally {
            writer.interrupt();
            reader.interrupt();
        }
    }
}
