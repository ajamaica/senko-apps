package com.usesenko.app.crash;

import android.system.Os;

import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;

import dalvik.system.PathClassLoader;

/**
 * Entry point of the throwaway process that NativeCrashHandlerContractTest starts with
 * /system/bin/app_process. A fatal signal cannot be raised inside the instrumented process, so
 * this process loads the app's real crash library, installs the handler and then dies on purpose.
 *
 * Plain Java with platform classes only: the process is started with the test APK alone on its
 * class path, and the app's classes come from a class loader built here.
 *
 * Arguments: appApk, nativeLibrarySearchPath, factsFile, then a list of steps run in order.
 * Steps:
 *   load                 load the library, call nothing
 *   install=DIR          NativeCrashHandler.install(File(DIR)), the app's own entry point
 *   native=DIR           call the JNI entry point directly with DIR
 *   native-null          call the JNI entry point directly with a null directory
 *   ignore=SIG           set SIG to "ignore", through the debug build's test support library
 *   ignore-extended=SIG  the same as an extended-form action whose handler value is "ignore"
 *   send=SIG             send SIG to this process and carry on; notes that it is still alive
 *   kill=SIG             send SIG to this process from the main thread
 *   thread-kill=SIG      the same from a second thread
 *   fault                write to an unmapped address on the main thread
 *   thread-fault         the same on a second thread
 *   abort                free one native block twice, which the allocator answers with abort()
 *   fault-then-kill=SIG,DIR  fault on a second thread; a third sends SIG once, as soon as it
 *                        sees the record of the fault appear in DIR
 *   exit=CODE            leave normally
 * A step that should have killed the process and did not ends it with status 42.
 */
public final class NativeCrashHelperMain {
    /** Below the lowest mappable address and above the runtime's null-check page. */
    static final long UNMAPPED_ADDRESS = 0x7ff0L;
    static final int SURVIVED = 42;

    private static final String OWNER = "com.usesenko.app.crash.NativeCrashHandler";
    private static ClassLoader appLoader;
    private static FileOutputStream facts;

    private NativeCrashHelperMain() {}

    public static void main(String[] args) throws Throwable {
        appLoader = new PathClassLoader(args[0], args[1], NativeCrashHelperMain.class.getClassLoader());
        facts = new FileOutputStream(args[2], true);
        fact("pid", String.valueOf(Os.getpid()));
        fact("mainThreadName", firstLine("/proc/self/comm"));
        fact("uid", String.valueOf(Os.getuid()));
        for (int i = 3; i < args.length; i++) {
            String step = args[i];
            int split = step.indexOf('=');
            String name = split < 0 ? step : step.substring(0, split);
            String value = split < 0 ? "" : step.substring(split + 1);
            run(name, value);
            fact("done", step);
        }
        System.exit(0);
    }

    private static void run(String name, String value) throws Throwable {
        switch (name) {
            case "load":
                loadLibraryFor(appLoader.loadClass(OWNER));
                break;
            case "install": {
                Class<?> owner = appLoader.loadClass(OWNER);
                Object instance = owner.getField("INSTANCE").get(null);
                owner.getMethod("install", File.class).invoke(instance, new File(value));
                break;
            }
            case "native":
            case "native-null": {
                Class<?> owner = appLoader.loadClass(OWNER);
                Object instance = owner.getField("INSTANCE").get(null);
                loadLibraryFor(owner);
                Method entry = owner.getDeclaredMethod("nativeInstall", String.class);
                entry.setAccessible(true);
                entry.invoke(instance, new Object[] {name.equals("native") ? value : null});
                break;
            }
            case "ignore":
            case "ignore-extended":
                // The library reads the list when it is loaded, so one such step per process.
                Os.setenv(name.equals("ignore") ? "SENKO_CRASH_TEST_IGNORE" : "SENKO_CRASH_TEST_IGNORE_EXTENDED", value, true);
                loadLibrary(appLoader.loadClass(OWNER), "senko_crash_test_signals");
                fact("ignored", value);
                break;
            case "send":
                Os.kill(Os.getpid(), Integer.parseInt(value));
                // A signal that is not ignored ends the process well within this.
                Thread.sleep(1_500);
                fact("sentAndAlive", value);
                break;
            case "kill":
                signalThreadFacts();
                Os.kill(Os.getpid(), Integer.parseInt(value));
                survived();
                break;
            case "thread-kill":
                onSecondThread(() -> {
                    signalThreadFacts();
                    Os.kill(Os.getpid(), Integer.parseInt(value));
                });
                survived();
                break;
            case "fault":
                signalThreadFacts();
                fault();
                survived();
                break;
            case "thread-fault":
                onSecondThread(() -> {
                    signalThreadFacts();
                    fault();
                });
                survived();
                break;
            case "abort": {
                signalThreadFacts();
                doubleFree();
                survived();
                break;
            }
            case "fault-then-kill": {
                final int signal = Integer.parseInt(value.substring(0, value.indexOf(',')));
                final File folder = new File(value.substring(value.indexOf(',') + 1));
                Thread sender = new Thread(() -> {
                    try {
                        // The record's file is opened after the handler has marked the process as
                        // handling its one signal, so from here on the first signal is in hand.
                        // No sleep between looks: the send has to fall before the system's
                        // reporter starts stopping the threads.
                        long giveUp = System.nanoTime() + 20_000_000_000L;
                        while (!holdsRecord(folder)) {
                            if (System.nanoTime() > giveUp) return;
                        }
                        // Left unsynced on purpose: the line outlives the process either way, and
                        // nothing slow may stand between it and the send.
                        quickFact("secondSignalSending", String.valueOf(Os.gettid()));
                        Os.kill(Os.getpid(), signal);
                        quickFact("secondSignalReturned", String.valueOf(Os.gettid()));
                    } catch (Throwable ignored) {
                        // Reported through the missing fact.
                    }
                }, "second-signal");
                Thread faulting = new Thread(() -> {
                    try {
                        signalThreadFacts();
                        sender.start();
                        Thread.sleep(40);
                        fault();
                    } catch (Throwable ignored) {
                        // The process is expected to be gone before this matters.
                    }
                }, "first-signal");
                faulting.start();
                // A normal death takes about a second. When the system's reporter stalls on the
                // stray signal it stalls for much longer than any test should wait.
                faulting.join(8_000);
                System.exit(SURVIVED);
                break;
            }
            case "exit":
                System.exit(Integer.parseInt(value));
                break;
            default:
                throw new IllegalArgumentException(name);
        }
    }

    private interface Body {
        void run() throws Throwable;
    }

    private static void onSecondThread(Body body) throws InterruptedException {
        Thread thread = new Thread(() -> {
            try {
                body.run();
            } catch (Throwable ignored) {
                // Reported through the exit status.
            }
        }, "contract-second");
        thread.start();
        thread.join(20_000);
    }

    /** Loads the library on behalf of the class that declares the native method, without calling it. */
    private static void loadLibraryFor(Class<?> owner) throws Exception {
        loadLibrary(owner, "senko_crash_handler");
    }

    private static void loadLibrary(Class<?> owner, String name) throws Exception {
        Method find = ClassLoader.class.getDeclaredMethod("findLibrary", String.class);
        find.setAccessible(true);
        Object path = find.invoke(appLoader, name);
        if (path == null) throw new IllegalStateException("library not in the app: " + name);
        Method load = Runtime.class.getDeclaredMethod("load0", Class.class, String.class);
        load.setAccessible(true);
        load.invoke(Runtime.getRuntime(), owner, path);
    }

    private static Object unsafe() throws Exception {
        Field holder = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe");
        holder.setAccessible(true);
        return holder.get(null);
    }

    private static void fault() throws Exception {
        Object unsafe = unsafe();
        unsafe.getClass().getMethod("putInt", long.class, int.class).invoke(unsafe, UNMAPPED_ADDRESS, 1);
    }

    private static void doubleFree() throws Exception {
        Object unsafe = unsafe();
        Object block = unsafe.getClass().getMethod("allocateMemory", long.class).invoke(unsafe, 64L);
        Method free = unsafe.getClass().getMethod("freeMemory", long.class);
        free.invoke(unsafe, block);
        free.invoke(unsafe, block);
    }

    private static void survived() throws Exception {
        // A signal passed on to the system's reporter can take a moment to end the process.
        Thread.sleep(15_000);
        System.exit(SURVIVED);
    }

    /** The id and the kernel's own name of the thread about to receive the signal. */
    private static void signalThreadFacts() throws Exception {
        int thread = Os.gettid();
        fact("signalThread", String.valueOf(thread));
        fact("signalThreadName", firstLine("/proc/self/task/" + thread + "/comm"));
    }

    private static synchronized void fact(String key, String value) throws Exception {
        quickFact(key, value);
        facts.getFD().sync();
    }

    private static synchronized void quickFact(String key, String value) throws Exception {
        facts.write((key + "=" + value + "\n").getBytes(StandardCharsets.UTF_8));
    }

    private static boolean holdsRecord(File folder) {
        String[] names = folder.list();
        if (names == null) return false;
        for (String name : names) {
            if (name.startsWith("native-crash-")) return true;
        }
        return false;
    }

    private static String firstLine(String path) throws Exception {
        byte[] bytes = java.nio.file.Files.readAllBytes(new File(path).toPath());
        String text = new String(bytes, StandardCharsets.UTF_8);
        int end = text.indexOf('\n');
        return end < 0 ? text : text.substring(0, end);
    }
}
