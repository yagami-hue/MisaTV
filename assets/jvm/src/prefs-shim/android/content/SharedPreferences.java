package android.content;

import java.io.IOException;
import java.io.StringReader;
import java.io.StringWriter;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.Map;
import java.util.Properties;

public interface SharedPreferences {
    Editor edit();
    String getString(String key, String fallback);
    int getInt(String key, int fallback);
    boolean getBoolean(String key, boolean fallback);
    long getLong(String key, long fallback);
    Map<String, ?> getAll();
    boolean contains(String key);

    interface Editor {
        Editor putString(String key, String value);
        Editor putInt(String key, int value);
        Editor putBoolean(String key, boolean value);
        Editor putLong(String key, long value);
        Editor remove(String key);
        Editor clear();
        boolean commit();
        void apply();
    }

    class Mem implements SharedPreferences {
        private static final Map<String, Mem> INSTANCES = new HashMap<>();
        private final Map<String, Object> data = new HashMap<>();
        private Path store;

        public static synchronized Mem get(String name) {
            return INSTANCES.computeIfAbsent(name, Mem::open);
        }

        private static Mem open(String name) {
            Mem prefs = new Mem();
            Path directory = Context.getBaseDir().toPath().resolve("shared_prefs");
            Path seed = directory.resolve("seed.txt");
            try {
                if (Files.exists(seed)) {
                    for (String line : Files.readAllLines(seed, StandardCharsets.UTF_8)) {
                        String[] fields = line.split("\t", 3);
                        if (fields.length == 3 && name.equals(fields[0])) prefs.data.put(fields[1], fields[2]);
                    }
                }
                if (Boolean.getBoolean("misatv.spider.persistPreferences")) {
                    byte[] hash = MessageDigest.getInstance("SHA-256").digest(name.getBytes(StandardCharsets.UTF_8));
                    prefs.store = directory.resolve(HexFormat.of().formatHex(hash) + ".dpapi");
                    prefs.data.putAll(prefs.readStore());
                }
            } catch (Exception e) {
                System.err.println("[SpiderPrefs] Could not read preferences: " + e.getClass().getSimpleName());
            }
            return prefs;
        }

        private Map<String, Object> readStore() throws Exception {
            Map<String, Object> values = new HashMap<>();
            if (!Files.exists(store)) return values;
            Properties properties = new Properties();
            byte[] bytes = protect("unprotectPreferences", Files.readAllBytes(store));
            try {
                properties.load(new StringReader(new String(bytes, StandardCharsets.UTF_8)));
            } finally {
                java.util.Arrays.fill(bytes, (byte) 0);
            }
            for (String key : properties.stringPropertyNames()) {
                String value = properties.getProperty(key);
                String body = value.substring(1);
                values.put(key, switch (value.charAt(0)) {
                    case 'i' -> Integer.valueOf(body);
                    case 'l' -> Long.valueOf(body);
                    case 'b' -> Boolean.valueOf(body);
                    default -> body;
                });
            }
            return values;
        }

        private void writeStore(Map<String, Object> values) throws Exception {
            Properties properties = new Properties();
            values.forEach((key, value) -> {
                String type = value instanceof Integer ? "i" : value instanceof Long ? "l"
                        : value instanceof Boolean ? "b" : "s";
                properties.setProperty(key, type + value);
            });
            StringWriter contents = new StringWriter();
            properties.store(contents, null);
            byte[] bytes = contents.toString().getBytes(StandardCharsets.UTF_8);
            byte[] encrypted;
            try {
                encrypted = protect("protectPreferences", bytes);
            } finally {
                java.util.Arrays.fill(bytes, (byte) 0);
            }
            Path pending = Files.createTempFile(store.getParent(), "spider-prefs-", ".tmp");
            try {
                Files.write(pending, encrypted);
                Files.move(pending, store, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } finally {
                Files.deleteIfExists(pending);
            }
        }

        private static byte[] protect(String method, byte[] bytes) throws Exception {
            return (byte[]) Class.forName("WindowsCredentialStore")
                    .getMethod(method, byte[].class).invoke(null, (Object) bytes);
        }

        private synchronized <T> T get(String key, T fallback, Class<T> type) {
            Object value = data.get(key);
            return type.isInstance(value) ? type.cast(value) : fallback;
        }
        public String getString(String key, String fallback) { return get(key, fallback, String.class); }
        public int getInt(String key, int fallback) { return get(key, fallback, Integer.class); }
        public boolean getBoolean(String key, boolean fallback) { return get(key, fallback, Boolean.class); }
        public long getLong(String key, long fallback) { return get(key, fallback, Long.class); }
        public synchronized Map<String, ?> getAll() { return new HashMap<>(data); }
        public synchronized boolean contains(String key) { return data.containsKey(key); }
        public Editor edit() { return new Transaction(); }

        private final class Transaction implements Editor {
            private final Map<String, Object> changes = new HashMap<>();
            private boolean clear;

            public Editor putString(String key, String value) { changes.put(key, value); return this; }
            public Editor putInt(String key, int value) { changes.put(key, value); return this; }
            public Editor putBoolean(String key, boolean value) { changes.put(key, value); return this; }
            public Editor putLong(String key, long value) { changes.put(key, value); return this; }
            public Editor remove(String key) { changes.put(key, null); return this; }
            public Editor clear() { clear = true; return this; }

            private void update(Map<String, Object> values) {
                if (clear) values.clear();
                changes.forEach((key, value) -> {
                    if (value == null) values.remove(key);
                    else values.put(key, value);
                });
            }

            public boolean commit() {
                synchronized (Mem.this) {
                    update(data);
                    try {
                        if (store != null) {
                            Files.createDirectories(store.getParent());
                            Path lockFile = store.resolveSibling(store.getFileName() + ".lock");
                            try (var channel = FileChannel.open(lockFile, StandardOpenOption.CREATE,
                                    StandardOpenOption.WRITE); var lock = channel.lock()) {
                                Map<String, Object> persisted = readStore();
                                update(persisted);
                                writeStore(persisted);
                            }
                        }
                        return true;
                    } catch (Exception e) {
                        System.err.println("[SpiderPrefs] Could not save preferences: " + e.getClass().getSimpleName());
                        return false;
                    } finally {
                        changes.clear();
                        clear = false;
                    }
                }
            }
            public void apply() { commit(); }
        }
    }
}
