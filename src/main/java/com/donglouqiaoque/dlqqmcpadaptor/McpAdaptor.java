// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import java.io.IOException;
import java.net.URI;
import java.util.Arrays;

/** 客户端始终使用 stdio。后端地址或进程参数只来自启动命令。 */
public final class McpAdaptor {
    private McpAdaptor() {}

    public static void main(String[] args) {
        Backend.Factory factory;
        try {
            factory = parse(args);
        } catch (IllegalArgumentException e) {
            System.err.println("Usage: java -jar dlqq_mcp_adaptor.jar --stdio <program> [args...]");
            System.err.println("   or: java -jar dlqq_mcp_adaptor.jar --http <http(s)://host/path>");
            System.exit(2);
            return;
        }
        try {
            new Relay(factory).run();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (IOException e) {
            System.err.println("MCP adaptor: client output closed");
        }
    }

    private static Backend.Factory parse(String[] args) {
        if (args.length >= 2 && args[0].equals("--stdio") && !args[1].isBlank()) {
            var command = Arrays.asList(args).subList(1, args.length);
            return events -> new StdioBackend(command, events);
        }
        if (args.length == 2 && args[0].equals("--http")) {
            URI endpoint = URI.create(args[1]);
            if (("http".equalsIgnoreCase(endpoint.getScheme()) || "https".equalsIgnoreCase(endpoint.getScheme()))
                    && endpoint.getHost() != null && endpoint.getRawUserInfo() == null
                    && endpoint.getRawFragment() == null && endpoint.getPort() <= 65535) {
                return events -> new HttpBackend(endpoint, events);
            }
        }
        throw new IllegalArgumentException();
    }
}
