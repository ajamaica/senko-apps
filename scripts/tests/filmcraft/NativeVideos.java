package com.usesenko.app.videos;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import java.util.UUID;

// Host fixture for the production JNI constructor and method descriptors.
class VideoReply {
    final int status;
    final long session, revision;
    final byte[] bytes;
    VideoReply(int status, long session, long revision, byte[] bytes) {
        this.status = status; this.session = session; this.revision = revision; this.bytes = bytes;
    }
}
public class NativeVideos {
    static { System.loadLibrary("senko_core_jni"); }
    native VideoReply call(int action, long session, long revision, byte[] bytes);
    native long transfer(int action, long token, long done, long total);
    private VideoReply run(int action, long session, long revision, String json) {
        return call(action, session, revision, json.getBytes(StandardCharsets.UTF_8));
    }
    private static void check(boolean condition) { if (!condition) throw new AssertionError(); }
    public static void main(String[] args) throws Exception {
        var root = Path.of(args[0], UUID.randomUUID().toString());
        var importedRoot = Path.of(args[0], UUID.randomUUID().toString());
        var bridge = new NativeVideos();
        long handle = 0;
        long transfer = 0;
        try {
            transfer = bridge.transfer(0, 0, 0, 0);
            check(transfer > 0);
            check(bridge.transfer(5, transfer, 17, 41) == 0);
            check(bridge.transfer(2, transfer, 0, 0) == 17);
            check(bridge.transfer(3, transfer, 0, 0) == 41);
            bridge.transfer(1, transfer, 0, 0);
            check(bridge.transfer(5, transfer, 18, 41) == 1);
            bridge.transfer(4, transfer, 0, 0);
            check(bridge.transfer(5, transfer, 0, 0) == 1);
            transfer = 0;
            var opened = bridge.run(1, 0, 0, "{\"root\":\"" + root + "\",\"params\":{\"name\":\"JNI bridge\",\"width\":160,\"height\":90,\"fps\":24}}");
            check(opened.status == 0 && opened.session > 0); handle = opened.session;
            for (int i = 0; i < 100; i++) {
                var reply = bridge.run(3, handle, opened.revision, "{}"); check(reply.status == 0 && reply.bytes.length > 0);
                reply = bridge.run(5, handle, opened.revision, "{\"id\":\"file.open\"}"); check(reply.status == 1);
            }
            var image = bridge.run(6, handle, opened.revision, "{\"frame\":0}"); check(image.status == 0 && image.bytes[0] == (byte)137);
            var agentHelp = bridge.run(16, 0, 0, "{\"library\":\"" + root.getParent() + "\",\"args\":[\"--help\"]}");
            check(agentHelp.status == 0 && new String(agentHelp.bytes, java.nio.charset.StandardCharsets.UTF_8).contains("senko-videos"));
            check(bridge.run(10, handle, opened.revision, "{}").status == 0); handle = 0;
            opened = bridge.run(2, 0, 0, "{\"root\":\"" + root + "\"}"); check(opened.status == 0); handle = opened.session;
            check(bridge.run(14, handle, opened.revision, "{}").status == 0);
            Files.createDirectory(importedRoot);
            try (var files = Files.list(root.resolve("exports"))) {
                Files.copy(files.filter(file -> file.toString().endsWith(".senkovideo.zip")).findFirst().orElseThrow(), importedRoot.resolve("incoming.zip"));
            }
            check(bridge.run(10, handle, opened.revision, "{}").status == 0); handle = 0;
            opened = bridge.run(15, 0, 0, "{\"root\":\"" + importedRoot + "\"}"); check(opened.status == 0 && opened.session > 0); handle = opened.session;
            var transferred = bridge.run(6, handle, opened.revision, "{\"frame\":0}");
            check(transferred.status == 0 && java.util.Arrays.equals(transferred.bytes, image.bytes));
            System.out.println("Production JNI: handles, byte copies, error buffers, preview, reopen and project transfer passed.");
        } finally {
            if (transfer != 0) bridge.transfer(4, transfer, 0, 0);
            if (handle != 0) bridge.run(10, handle, 0, "{}");
            if (Files.exists(root)) try (var files = Files.walk(root)) {
                for (var path : files.sorted(Comparator.reverseOrder()).toList()) Files.delete(path);
            }
            if (Files.exists(importedRoot)) try (var files = Files.walk(importedRoot)) {
                for (var path : files.sorted(Comparator.reverseOrder()).toList()) Files.delete(path);
            }
        }
    }
}
