import com.sun.jna.Native;
import com.sun.jna.Pointer;
import com.sun.jna.Structure;
import com.sun.jna.win32.StdCallLibrary;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Arrays;
import java.util.HexFormat;

/** Shares per-server credentials between desktop spider processes using Windows DPAPI. */
public final class WindowsCredentialStore {
    private static final int CRYPTPROTECT_UI_FORBIDDEN = 1;
    private static final int MAX_BLOB_BYTES = 64 * 1024;
    @Structure.FieldOrder({"size", "data"})
    public static class Blob extends Structure {
        public int size;
        public Pointer data;
    }

    public interface Crypt32 extends StdCallLibrary {
        int CryptProtectData(Blob input, Pointer description, Pointer entropy, Pointer reserved,
                Pointer prompt, int flags, Blob output);
        int CryptUnprotectData(Blob input, Pointer description, Pointer entropy, Pointer reserved,
                Pointer prompt, int flags, Blob output);
    }

    public interface Kernel32 extends StdCallLibrary {
        Pointer LocalFree(Pointer value);
    }

    private static final class Windows {
        static final Crypt32 CRYPT = Native.load("crypt32", Crypt32.class);
        static final Kernel32 MEMORY = Native.load("kernel32", Kernel32.class);
    }

    private WindowsCredentialStore() {}

    /** Protects spider-native SharedPreferences written after a desktop QR authorization. */
    public static byte[] protectPreferences(byte[] bytes) throws IOException {
        return transform(bytes, true);
    }

    /** Restores spider-native SharedPreferences written after a desktop QR authorization. */
    public static byte[] unprotectPreferences(byte[] bytes) throws IOException {
        return transform(bytes, false);
    }

    static JSONObject read(String origin) {
        try {
            Path path = fileFor(origin);
            if (Files.exists(path)) return decode(path);
            Path previous = path.getParent().resolveSibling("xiaoya-credentials").resolve(path.getFileName());
            if (!Files.exists(previous)) return null;
            JSONObject credentials = decode(previous);
            try {
                write(origin, credentials);
            } catch (IOException | RuntimeException | LinkageError e) {
                System.err.println("[AListLogin] Could not migrate stored credentials: " + e.getClass().getSimpleName());
            }
            return credentials;
        } catch (IOException | RuntimeException | LinkageError e) {
            System.err.println("[AListLogin] Could not read stored credentials: " + e.getClass().getSimpleName());
            return null;
        }
    }

    private static JSONObject decode(Path path) throws IOException {
        byte[] decrypted = transform(Files.readAllBytes(path), false);
        try {
            return new JSONObject(new String(decrypted, StandardCharsets.UTF_8));
        } finally {
            Arrays.fill(decrypted, (byte) 0);
        }
    }

    static void write(String origin, JSONObject credentials) throws IOException {
        Path path = fileFor(origin);
        byte[] plaintext = credentials.toString().getBytes(StandardCharsets.UTF_8);
        byte[] encrypted;
        try {
            encrypted = transform(plaintext, true);
        } finally {
            Arrays.fill(plaintext, (byte) 0);
        }
        Files.createDirectories(path.getParent());
        Path pending = Files.createTempFile(path.getParent(), "login-", ".tmp");
        try {
            Files.write(pending, encrypted);
            Files.move(pending, path, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(pending);
        }
    }

    private static Path fileFor(String origin) throws IOException {
        Path root = Path.of(System.getProperty("misatv.spider.credentialsDir"));
        try {
            byte[] hash = MessageDigest.getInstance("SHA-256").digest(origin.getBytes(StandardCharsets.UTF_8));
            return root.resolve(HexFormat.of().formatHex(hash) + ".dpapi");
        } catch (NoSuchAlgorithmException e) {
            throw new AssertionError(e);
        }
    }

    private static byte[] transform(byte[] bytes, boolean encrypt) throws IOException {
        if (bytes.length == 0 || bytes.length > MAX_BLOB_BYTES) throw new IOException("Invalid blob");
        Blob input = new Blob();
        Blob output = new Blob();
        long address = Native.malloc(bytes.length);
        if (address == 0) throw new IOException("Could not allocate input buffer");
        Pointer buffer = new Pointer(address);
        try {
            buffer.write(0, bytes, 0, bytes.length);
            input.size = bytes.length;
            input.data = buffer;
            try {
                int success = encrypt
                        ? Windows.CRYPT.CryptProtectData(input, null, null, null, null,
                                CRYPTPROTECT_UI_FORBIDDEN, output)
                        : Windows.CRYPT.CryptUnprotectData(input, null, null, null, null,
                                CRYPTPROTECT_UI_FORBIDDEN, output);
                if (success == 0 || output.data == null || output.size <= 0
                        || output.size > MAX_BLOB_BYTES) {
                    throw new IOException("DPAPI operation failed");
                }
                return output.data.getByteArray(0, output.size);
            } finally {
                buffer.clear(bytes.length);
                if (output.data != null) {
                    if (!encrypt && output.size > 0 && output.size <= MAX_BLOB_BYTES) {
                        output.data.clear(output.size);
                    }
                    Windows.MEMORY.LocalFree(output.data);
                }
            }
        } finally {
            Native.free(address);
        }
    }
}
