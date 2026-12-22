// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.util.function.Consumer;

import static java.nio.charset.StandardCharsets.UTF_8;

/** 每条 SSE 流单独记录已完整收到的事件位置。中途断开时丢弃未完成的事件。 */
final class SseStream {
    private String lastId;
    private long retryMillis = 200;

    String lastId() { return lastId; }
    long retryMillis() { return retryMillis; }

    boolean read(InputStream input, String expectedId, Consumer<Rpc> deliver) throws IOException {
        var reader = new BufferedReader(new InputStreamReader(input, UTF_8));
        var data = new StringBuilder();
        String eventId = lastId;
        boolean firstLine = true;
        while (true) {
            String line;
            try {
                line = reader.readLine();
            } catch (IOException e) {
                if (lastId != null && !Thread.currentThread().isInterrupted()) return false;
                throw e;
            }
            if (line == null) return false;
            if (firstLine && line.startsWith("\uFEFF")) line = line.substring(1);
            firstLine = false;
            if (line.isEmpty()) {
                lastId = eventId;
                if (data.isEmpty()) continue;
                Rpc rpc = Rpc.parse(data.toString());
                data.setLength(0);
                if (rpc.response() && (expectedId == null || !expectedId.equals(rpc.id()))) {
                    throw new IOException("Unexpected SSE response id");
                }
                deliver.accept(rpc);
                if (rpc.response()) return true;
                continue;
            }
            if (line.startsWith(":")) continue;
            int colon = line.indexOf(':');
            String field = colon < 0 ? line : line.substring(0, colon);
            String value = colon < 0 ? "" : line.substring(colon + 1);
            if (value.startsWith(" ")) value = value.substring(1);
            switch (field) {
                case "data" -> {
                    if (!data.isEmpty()) data.append('\n');
                    data.append(value);
                }
                case "id" -> {
                    if (value.indexOf('\0') < 0) eventId = value.isEmpty() ? null : value;
                }
                case "retry" -> {
                    if (value.matches("[0-9]{1,18}")) retryMillis = Math.max(100, Long.parseLong(value));
                }
                default -> { }
            }
        }
    }
}
