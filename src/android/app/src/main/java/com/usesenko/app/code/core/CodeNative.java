package com.usesenko.app.code.core;

import androidx.annotation.Keep;
import java.nio.charset.StandardCharsets;

/**
 * The only caller of {@code se_call} (src/shared/core/include/senko_code.h), through cpp/code_jni.c. The shim copies
 * every answer into a Java array and releases the core's buffer ({@code SE_RELEASE}) on every path, so no buffer
 * outlives a call. A failing status, a panic included, or a failure of the JNI call itself is thrown as
 * {@link BridgeException}; nothing here crashes the app. Calls on one project are serialized by its
 * {@link CodeSession}'s lock or run outside it (senko_code.h "Threads"); clones, which belong to no project, are safe from any thread. iOS twin:
 * Code/Core/CodeNative.swift.
 */
public final class CodeNative {
    static {
        System.loadLibrary("senko_core_jni");
    }

    public static final int OPEN_PROJECT = 1;
    public static final int CLOSE_PROJECT = 2;
    public static final int RELEASE = 3;
    public static final int OPEN_FILE = 4;
    public static final int CLOSE_FILE = 5;
    public static final int INFO = 6;
    public static final int LINES = 7;
    public static final int EDIT = 8;
    public static final int UNDO = 9;
    public static final int REDO = 10;
    public static final int SAVE = 11;
    public static final int LIST_DIR = 12;
    public static final int RESCAN = 13;
    public static final int CREATE = 14;
    public static final int RENAME = 15;
    public static final int DELETE = 16;
    public static final int SEARCH = 17;
    public static final int SEARCH_CANCEL = 18;
    public static final int REPLACE_ALL = 19;
    public static final int BRACKET = 20;
    public static final int FOLDS = 21;
    public static final int EXPAND_SELECTION = 22;
    public static final int CLONE_START = 23;
    public static final int CLONE_POLL = 24;
    public static final int CLONE_CANCEL = 25;
    public static final int COMMAND = 26;
    public static final int FIND = 27;
    public static final int FIND_FILES = 28;
    public static final int SEARCH_START = 29;
    public static final int SEARCH_POLL = 30;
    public static final int SEARCH_STOP = 31;
    public static final int SAVE_COPY = 32;
    /** SE_TEXT_DIFF: a line diff of two texts (no project needed). */
    public static final int TEXT_DIFF = 40;
    /** SE_CLASSIFY_COMMAND: the risks of a shell command; with a project, scripts it runs are read from there. */
    public static final int CLASSIFY_COMMAND = 41;
    /** Phase 5: language servers on a build machine (SE_LSP_*; 63 to 65 stay reserved) and the device's own word
     * completion and outline. Only CodeLanguageService calls them (through CodeSession.lsp), never on the main thread. */
    public static final int LSP_SERVERS = 60;
    public static final int LSP_START = 61;
    public static final int LSP_STOP = 62;
    public static final int LSP_WAIT = 66;
    public static final int LSP_REQUEST = 67;
    public static final int LSP_CANCEL = 68;
    public static final int LSP_DIAGNOSTICS = 69;
    public static final int LSP_APPLY = 70;
    public static final int LSP_LOG = 71;
    public static final int LSP_PEEK = 72;
    public static final int WORD_COMPLETE = 73;
    public static final int OUTLINE = 74;
    public static final int LSP_PLAN = 75;
    public static final int LSP_SYNC_RESTART = 76;
    public static final int LSP_PREVIEW_EDIT = 77;
    /** SE_CONFIGURE: the state folder (project 0), once at launch. */
    public static final int CONFIGURE = 90;
    /** SE_JOB_WAIT: a job's next update; poll on the job's own thread, never the shared Code IO worker. */
    public static final int JOB_WAIT = 91;
    /** SE_JOB_CANCEL: asks a job to stop. */
    public static final int JOB_CANCEL = 92;
    /** SE_JOB_INPUT: typed bytes for a run job ({@code {"job","data":base64}}, at most 64 KiB); bytes sent before its {@code running} phase are dropped. */
    public static final int JOB_INPUT = 93;
    /** SE_JOB_RESIZE: a run job's terminal size ({@code {"job","cols","rows"}}). */
    public static final int JOB_RESIZE = 94;
    /** SE_SSH_PUBLIC_KEY: the device key's public half; asks the credential provider for the seed on the calling thread (call it off
     * the main thread). */
    public static final int SSH_PUBLIC_KEY = 112;
    /** SE_SSH_TRUST: pins a build machine's host key ({@code {"host","port","fingerprint"}}), only from the person's tap. */
    public static final int SSH_TRUST = 113;
    /** SE_SSH_FORGET: drops a pinned host key ({@code {"host","port"}}). */
    public static final int SSH_FORGET = 114;
    /** SE_SSH_TEST: a connection test job ({@code {"machine":{…}}} → {@code {"job":n}}); the job asks for the seed on its thread. */
    public static final int SSH_TEST = 115;
    /** SE_SYNC: mirrors the open project to a build machine (a job; Phase 4 Task 8). */
    public static final int SYNC = 116;
    /** SE_RUN_REMOTE: syncs the open project to a build machine and runs one command there on a terminal (a job; Task 9). Only from a person's tap. */
    public static final int RUN_REMOTE = 117;
    /** SE_RUN_SUGGEST: run suggestions read from the open project's files ({@code {}} → a list; nothing runs). */
    public static final int RUN_SUGGEST = 118;
    /** SE_SSH_RUN: one command in a build machine's work folder, with no project and no sync ({@code {"machine":{…},"command","cols","rows"}} →
     * {@code {"job":n}}; project 0). The main chat's senko-machines, only after the person's answer on its sheet. */
    public static final int SSH_RUN = 121;
    /** SE_GIT_* (Phase 4 Task 5): a project's git actions; 106 to 108 start jobs. Keep them off the main thread. */
    public static final int GIT_STATUS = 95;
    public static final int GIT_DIFF = 96;
    public static final int GIT_STAGE = 97;
    public static final int GIT_UNSTAGE = 98;
    public static final int GIT_COMMIT = 99;
    public static final int GIT_BRANCHES = 100;
    public static final int GIT_BRANCH_CREATE = 101;
    public static final int GIT_CHECKOUT = 102;
    public static final int GIT_STASH = 103;
    public static final int GIT_LOG = 104;
    public static final int GIT_REMOTES = 105;
    public static final int GIT_FETCH = 106;
    public static final int GIT_PULL = 107;
    public static final int GIT_PUSH = 108;
    public static final int GIT_CONFLICTS = 109;
    public static final int GIT_RESOLVE = 110;
    public static final int GIT_ABORT_MERGE = 111;
    /** SE_GIT_OUTGOING (Phase 4 Task 10): what a push would send, from the remote's own answer (a job). Only from a person's tap. */
    public static final int GIT_OUTGOING = 119;
    /** SE_GIT_DISCARD_MERGE: clears a merge started outside Senko (MERGE_HEAD, MERGE_MSG, MERGE_MODE). Only from a person's tap. */
    public static final int GIT_DISCARD_MERGE = 120;
    /** SE_GIT_INIT: the project folder becomes a repository on main with nothing committed. Only from a person's tap. */
    public static final int GIT_INIT = 122;

    /** se_set_credential_provider kinds (senko_code.h). */
    public static final int CRED_GITHUB_TOKEN = 1;
    public static final int CRED_SSH_SEED = 2;

    public static final int OK = 0;
    public static final int INVALID = 1;
    public static final int HANDLE = 2;
    public static final int STALE = 3;
    public static final int LIMIT = 4;
    public static final int IO = 5;
    public static final int DISK_CHANGED = 6;
    public static final int PANIC = 7;

    /** The core refuses inputs over 64 MiB; the shim and this class check before anything is copied. */
    public static final int MAX_INPUT = 64 * 1024 * 1024;

    private CodeNative() {}

    /** One raw answer, built by code_jni.c through the {@code (IJJ[B)V} constructor. */
    @Keep
    public static final class Output {
        public final int status;
        public final long project;
        public final long revision;
        public final byte[] bytes;

        @Keep
        Output(int status, long project, long revision, byte[] bytes) {
            this.status = status;
            this.project = project;
            this.revision = revision;
            this.bytes = bytes == null ? new byte[0] : bytes;
        }

        public String text() {
            return new String(bytes, StandardCharsets.UTF_8);
        }
    }

    /**
     * A refused call: the bridge's status, its stable failure {@link #code} (the body's {@code "code"}; null for a
     * status-only answer or a failure of this class), its English text ({@link #detail}, the body's {@code "message"}:
     * for nothing but tests, never logged or shown, and never in a crash report: {@link #getMessage()} carries the
     * status only), and the revision.
     */
    public static final class BridgeException extends Exception {
        public final int status;
        public final String code;
        public final String detail;
        public final long revision;
        /** The failure body's {@code "detail"} object as JSON (git's paths, kept files), or null when it had none. */
        public final String detailJson;

        public BridgeException(int status, String code, String detail, long revision, String detailJson) {
            super("se_call status " + status);
            this.status = status;
            this.code = code;
            this.detail = detail;
            this.revision = revision;
            this.detailJson = detailJson;
        }

        public BridgeException(int status, String code, String detail, long revision) {
            this(status, code, detail, revision, null);
        }

        public BridgeException(int status, String detail, long revision) {
            this(status, null, detail, revision);
        }
    }

    @Keep
    private static native Output call(int action, long project, long revision, byte[] input);

    /**
     * Where the engine gets a credential at the moment of use (senko_code.h, se_set_credential_provider): called on an
     * engine job thread with the kind and the request JSON; returns the credential's bytes, or null for none. The
     * returned array is zeroed by the shim once copied, so return a fresh array and keep no other copy. Never log the
     * request's URL or the answer.
     */
    public interface CredentialProvider {
        byte[] credential(int kind, byte[] request);
    }

    private static volatile CredentialProvider credentialProvider;

    /** Sets the provider (null: every credential is none) and registers the shim's trampoline with the core. */
    public static boolean setCredentialProvider(CredentialProvider provider) {
        credentialProvider = provider;
        try {
            return registerCredentialProvider();
        } catch (LinkageError failure) {
            return false;
        }
    }

    @Keep
    private static native boolean registerCredentialProvider();

    /** Called by code_jni.c's trampoline only. A provider that throws answers none. */
    @Keep
    private static byte[] credential(int kind, byte[] request) {
        CredentialProvider provider = credentialProvider;
        if (provider == null) return null;
        try {
            return provider.credential(kind, request);
        } catch (RuntimeException failure) {
            return null;
        }
    }

    /** One call; a status other than OK is thrown. */
    public static Output run(int action, long project, long revision, byte[] input) throws BridgeException {
        if (input != null && input.length > MAX_INPUT) throw new BridgeException(LIMIT, "input too large", 0);
        final Output out;
        try {
            out = call(action, project, revision, input);
        } catch (RuntimeException failure) {
            throw new BridgeException(PANIC, "bridge call failed", 0);
        }
        if (out == null) throw new BridgeException(PANIC, "bridge call failed", 0);
        if (out.status != OK) throw CodeFailures.bridgeFailure(out.status, out.bytes, out.revision);
        return out;
    }
}
