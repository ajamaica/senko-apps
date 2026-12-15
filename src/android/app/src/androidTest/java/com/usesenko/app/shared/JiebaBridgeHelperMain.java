package com.usesenko.app.shared;

import android.content.Context;
import android.content.ContextWrapper;
import android.system.Os;

import java.io.FileOutputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.atomic.AtomicBoolean;

import dalvik.system.PathClassLoader;

/**
 * Entry point of the throwaway process that JiebaBridgeContractTest starts with
 * /system/bin/app_process. The bridge keeps its loaded dictionaries for the life of the process,
 * so "nothing loaded yet", a failed load and a first load can only be seen in a process of their
 * own. This one loads the app's real library through the app's real JiebaEngine class and calls
 * its four JNI entry points directly.
 *
 * Plain Java with platform classes only: the process is started with the test APK alone on its
 * class path, and the app's classes come from a class loader built here.
 *
 * Arguments: appApk, nativeLibrarySearchPath, factsFile, then a list of steps run in order.
 * Text travels as UTF-16 code units, four hex digits each, so that any string (unpaired
 * surrogates, U+0000) survives the command line.
 * Steps, each writing one fact line "step-name=result":
 *   init=DIR              nativeInit(DIR)                       -> true | false
 *   init-null             nativeInit(null)                      -> true | false
 *   segment=HEX           nativeSegment(text)                   -> array, see encode()
 *   search=HEX            nativeSegmentForSearch(text)          -> array
 *   tag=HEX               nativePosTag(text)                    -> array
 *   segment-null, search-null, tag-null   the same with a null string
 *   init-race=DIR         two threads call nativeInit(DIR) at the same moment -> "true,true"
 *   load-race=DIR|HEX     one thread loads while another keeps calling nativeSegment(text);
 *                         -> every distinct array the second thread saw, joined by '|'
 *   exit=CODE             leave normally
 * An array is written as its length, ':' and its elements in hex joined by ','.
 */
public final class JiebaBridgeHelperMain {
    private static final String OWNER = "com.usesenko.app.shared.JiebaEngine";
    private static Object engine;
    private static Class<?> owner;
    private static FileOutputStream facts;

    private JiebaBridgeHelperMain() {}

    public static void main(String[] args) throws Throwable {
        ClassLoader appLoader = new PathClassLoader(args[0], args[1], JiebaBridgeHelperMain.class.getClassLoader());
        facts = new FileOutputStream(args[2], true);
        fact("pid", String.valueOf(Os.getpid()));
        // Loading the class loads the library (its companion does that); the constructor only
        // asks the context for the application context.
        owner = appLoader.loadClass(OWNER);
        Constructor<?> constructor = owner.getDeclaredConstructor(Context.class);
        constructor.setAccessible(true);
        engine = constructor.newInstance(new ContextWrapper(null) {
            @Override
            public Context getApplicationContext() {
                return this;
            }
        });
        fact("loaded", "true");
        for (int i = 3; i < args.length; i++) {
            String step = args[i];
            int split = step.indexOf('=');
            String name = split < 0 ? step : step.substring(0, split);
            String value = split < 0 ? "" : step.substring(split + 1);
            fact("begin", step);
            fact(name, run(name, value));
        }
        System.exit(0);
    }

    private static String run(String name, String value) throws Throwable {
        switch (name) {
            case "init":
                return String.valueOf(call("nativeInit", value));
            case "init-null":
                return String.valueOf(call("nativeInit", null));
            case "segment":
                return encode((String[]) call("nativeSegment", text(value)));
            case "search":
                return encode((String[]) call("nativeSegmentForSearch", text(value)));
            case "tag":
                return encode((String[]) call("nativePosTag", text(value)));
            case "segment-null":
                return encode((String[]) call("nativeSegment", null));
            case "search-null":
                return encode((String[]) call("nativeSegmentForSearch", null));
            case "tag-null":
                return encode((String[]) call("nativePosTag", null));
            case "init-race": {
                final CyclicBarrier gate = new CyclicBarrier(2);
                final String[] results = new String[2];
                Thread[] threads = new Thread[2];
                for (int i = 0; i < 2; i++) {
                    final int slot = i;
                    threads[i] = new Thread(() -> {
                        try {
                            gate.await();
                            results[slot] = String.valueOf(call("nativeInit", value));
                        } catch (Throwable failure) {
                            results[slot] = "threw " + failure;
                        }
                    }, "init-race-" + i);
                    threads[i].start();
                }
                for (Thread thread : threads) thread.join(60_000);
                return results[0] + "," + results[1];
            }
            case "load-race": {
                int bar = value.lastIndexOf('|');
                final String directory = value.substring(0, bar);
                final String sentence = text(value.substring(bar + 1));
                final Set<String> seen = new LinkedHashSet<>();
                final AtomicBoolean loaded = new AtomicBoolean(false);
                final CyclicBarrier gate = new CyclicBarrier(2);
                Thread reader = new Thread(() -> {
                    try {
                        gate.await();
                        int after = 0;
                        while (after < 3) {
                            if (loaded.get()) after++;
                            String result = encode((String[]) call("nativeSegment", sentence));
                            synchronized (seen) {
                                seen.add(result);
                            }
                        }
                    } catch (Throwable failure) {
                        synchronized (seen) {
                            seen.add("threw " + failure);
                        }
                    }
                }, "load-race-reader");
                reader.start();
                gate.await();
                String result = String.valueOf(call("nativeInit", directory));
                loaded.set(true);
                reader.join(60_000);
                fact("load-race-init", result);
                synchronized (seen) {
                    return String.join("|", seen);
                }
            }
            case "exit":
                System.exit(Integer.parseInt(value));
                return "";
            default:
                throw new IllegalArgumentException(name);
        }
    }

    private static Object call(String method, String argument) throws Throwable {
        Method entry = owner.getDeclaredMethod(method, String.class);
        entry.setAccessible(true);
        try {
            return entry.invoke(engine, new Object[] {argument});
        } catch (InvocationTargetException wrapped) {
            throw wrapped.getCause();
        }
    }

    static String text(String hex) {
        StringBuilder out = new StringBuilder();
        for (int i = 0; i + 4 <= hex.length(); i += 4) {
            out.append((char) Integer.parseInt(hex.substring(i, i + 4), 16));
        }
        return out.toString();
    }

    static String hex(String text) {
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < text.length(); i++) {
            out.append(String.format("%04x", (int) text.charAt(i)));
        }
        return out.toString();
    }

    static String encode(String[] array) {
        if (array == null) return "null";
        StringBuilder out = new StringBuilder().append(array.length).append(':');
        for (int i = 0; i < array.length; i++) {
            if (i > 0) out.append(',');
            out.append(array[i] == null ? "null" : hex(array[i]));
        }
        return out.toString();
    }

    private static synchronized void fact(String key, String value) throws Exception {
        facts.write((key + "=" + value + "\n").getBytes(StandardCharsets.UTF_8));
        facts.getFD().sync();
    }
}
