package com.usesenko.app.images.core;

import java.nio.charset.StandardCharsets;

/** Bytes-only native ownership. Call on a worker thread; close deterministically. */
public final class PhotoCraftSession implements AutoCloseable {
    static { System.loadLibrary("senko_core_jni"); }
    public static final class Output {
        public final int status, width, height;
        public final long session, revision;
        public final byte[] bytes;
        public Output(int status, int width, int height, long session, long revision, byte[] bytes) {
            this.status = status; this.width = width; this.height = height;
            this.session = session; this.revision = revision; this.bytes = bytes;
        }
    }
    public static final class BridgeException extends RuntimeException {
        private static final long serialVersionUID = 1L;
        public final int status;
        BridgeException(Output output) {
            super(new String(output.bytes, StandardCharsets.UTF_8));
            status = output.status;
        }
    }
    private static native Output nativeCall(int action, long id, long revision, byte[] input);
    private long id;
    public PhotoCraftSession(byte[] bytes, boolean nativeFormat) {
        id = checked(nativeCall(nativeFormat ? 2 : 1, 0, 0, bytes)).session;
    }
    private PhotoCraftSession(Output output) { id = checked(output).session; }
    public static PhotoCraftSession create(String paramsJson) {
        return new PhotoCraftSession(nativeCall(9, 0, 0, paramsJson.getBytes(StandardCharsets.UTF_8)));
    }
    public static PhotoCraftSession importFile(byte[] bytes, String name) {
        byte[] encoded = name.getBytes(StandardCharsets.UTF_8);
        if (encoded.length == 0 || encoded.length > 240) throw new IllegalArgumentException("Choose a shorter file name.");
        byte[] packet = new byte[2 + encoded.length + bytes.length];
        packet[0] = (byte)encoded.length; packet[1] = (byte)(encoded.length >> 8);
        System.arraycopy(encoded, 0, packet, 2, encoded.length);
        System.arraycopy(bytes, 0, packet, 2 + encoded.length, bytes.length);
        return new PhotoCraftSession(nativeCall(10, 0, 0, packet));
    }
    public synchronized Output place(byte[] bytes, String name, long expectedRevision) { return place(bytes,name,expectedRevision,false); }
    public synchronized Output preparePlace(byte[] bytes, String name, long expectedRevision) { return place(bytes,name,expectedRevision,true); }
    private Output place(byte[] bytes, String name, long expectedRevision, boolean prepared) {
        byte[] encoded = name.getBytes(StandardCharsets.UTF_8);
        if (encoded.length == 0 || encoded.length > 240) throw new IllegalArgumentException("Choose a shorter file name.");
        byte[] packet = new byte[2 + encoded.length + bytes.length];
        packet[0] = (byte)encoded.length; packet[1] = (byte)(encoded.length >> 8);
        System.arraycopy(encoded, 0, packet, 2, encoded.length);
        System.arraycopy(bytes, 0, packet, 2 + encoded.length, bytes.length);
        return checked(nativeCall(prepared ? 20 : 19, id, expectedRevision, packet));
    }
    private static Output checked(Output output) {
        if (output.status != 0) throw new BridgeException(output);
        return output;
    }
    public synchronized Output apply(String json, long expectedRevision) {
        return checked(nativeCall(3, id, expectedRevision, json.getBytes(StandardCharsets.UTF_8)));
    }
    public synchronized Output preview() { return checked(nativeCall(4, id, 0, null)); }
    public synchronized Output projectPreview() { return checked(nativeCall(22, id, 0, null)); }
    /** RGBA of {@code stepsJson} ([{id,params}], as for edits) staged privately; never commits. */
    public synchronized Output stagePreview(byte[] stepsJson, long revision) { return checked(nativeCall(23, id, revision, stepsJson)); }
    /** RGBA of one layer (mask applied) alone, at most {@code size} (1..256) px on its longer side; read-only. */
    public synchronized Output layerThumbnail(long layer, int size) {
        String json = "{\"layer\":" + Long.toUnsignedString(layer) + ",\"size\":" + size + "}";
        return checked(nativeCall(24, id, 0, json.getBytes(StandardCharsets.UTF_8)));
    }
    /**
     * RGBA of one layer alone at most {@code size} (1..256) px on its longer side with {@code stepsJson} ([{id,params}], at most
     * 16, adjustments and filters only) applied to that small copy; read-only (action 25). Adjust's look tiles.
     */
    public synchronized Output layerPreview(long layer, int size, byte[] stepsJson) {
        String steps = new String(stepsJson, StandardCharsets.UTF_8);
        String json = "{\"layer\":" + Long.toUnsignedString(layer) + ",\"size\":" + size + ",\"steps\":" + steps + "}";
        return checked(nativeCall(25, id, 0, json.getBytes(StandardCharsets.UTF_8)));
    }
    /**
     * {@code stepsJson} ([{id,params}], 1..100) as ONE undo step labelled {@code label} (1..64 bytes, no control characters,
     * not "Senko Edit") at {@code revision}; atomic, stale when the revision moved (action 26). Returns the JSON
     * {@code {revision, results, undoLabel}}. {@code label} must be plain text: it is JSON-escaped here.
     */
    public synchronized Output commitSteps(String label, byte[] stepsJson, long revision) {
        String steps = new String(stepsJson, StandardCharsets.UTF_8);
        String json = "{\"label\":" + org.json.JSONObject.quote(label) + ",\"steps\":" + steps + "}";
        return checked(nativeCall(26, id, revision, json.getBytes(StandardCharsets.UTF_8)));
    }
    public synchronized Output saveNative() { return checked(nativeCall(5, id, 0, null)); }
    public synchronized Output exportPNG() { return checked(nativeCall(6, id, 0, null)); }
    public synchronized Output inspect() { return checked(nativeCall(11, id, 0, null)); }
    public synchronized Output inspectContents(String paths) { return checked(nativeCall(21, id, 0, paths.getBytes(StandardCharsets.UTF_8))); }
    public synchronized Output commands() { return checked(nativeCall(12, id, 0, null)); }
    public synchronized Output run(String json, long revision) { return checked(nativeCall(13, id, revision, json.getBytes(StandardCharsets.UTF_8))); }
    public synchronized Output edit(String json, long revision) { return checked(nativeCall(14, id, revision, json.getBytes(StandardCharsets.UTF_8))); }
    public synchronized Output export(String format) { return checked(nativeCall(15, id, 0, format.getBytes(StandardCharsets.UTF_8))); }
    public synchronized Output prepareEdit(String json, long revision) { return checked(nativeCall(16, id, revision, json.getBytes(StandardCharsets.UTF_8))); }
    public synchronized Output commitEdit(long revision) { return checked(nativeCall(17, id, revision, null)); }
    public synchronized void cancelEdit() { checked(nativeCall(18, id, 0, null)); }
    @Override public synchronized void close() {
        checked(nativeCall(7, id, 0, null));
        id = 0;
    }
}
