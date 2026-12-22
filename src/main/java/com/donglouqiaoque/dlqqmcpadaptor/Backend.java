// Copyright (c) 2026 鸫楼桥鹊
// SPDX-License-Identifier: MIT

package com.donglouqiaoque.dlqqmcpadaptor;

import java.io.IOException;
import java.util.function.Consumer;

/** 每次连接对应一个独立实例。事件携带来源，旧连接的延迟响应不会进入新连接。 */
interface Backend extends AutoCloseable {
    interface Factory {
        Backend open(Consumer<Event> events) throws IOException;
    }

    sealed interface Event {}
    record Input(String line) implements Event {}
    record Message(Backend source, Rpc rpc) implements Event {}
    record Ready(Backend source) implements Event {}
    record Disconnected(Backend source, String reason) implements Event {}
    record Failed(Backend source, Rpc request, String reason) implements Event {}

    void send(Rpc rpc) throws IOException;
    default boolean confirmsInitialized() { return false; }
    default void endInput() {}
    @Override void close();
}
