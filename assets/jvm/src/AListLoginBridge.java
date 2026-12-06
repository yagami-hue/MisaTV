import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.net.URI;
import java.net.JarURLConnection;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Locale;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.Callable;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.FieldVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/** Supplies Windows login for spiders implementing the supported AList contract. */
public final class AListLoginBridge {
    private static final String SPIDER = "com.github.catvod.spider.";
    private static final String LOGIN = SPIDER + "AListSh";
    private static final String BASE_LOGIN = SPIDER + "AList";
    private static final String LOGGER = SPIDER + "Logger";
    private static final String DRIVE = SPIDER + "merge.b.d";
    private static final String DRIVE_INTERNAL = DRIVE.replace('.', '/');
    private static final String DRIVE_LOGIN = "(Lcom/github/catvod/spider/merge/b/d;)Z";
    private static final String AUTHENTICATE = "(Lcom/github/catvod/spider/merge/b/d;Lorg/json/JSONObject;Ljava/lang/String;)Z";

    private AListLoginBridge() {}

    static String invoke(Object spider, Callable<String> operation)
            throws Exception {
        if (!supportsLogin(spider)) return operation.call();
        Session session = new Session(spider);

        session.restore();
        String result = operation.call();
        if (denied(result) && session.renew()) result = operation.call();
        if (denied(result)) throw new IOException("AList拒绝访问（403）。请检查权限或到AList首页重新登录。");
        return result;
    }

    private static boolean supportsLogin(Object spider) {
        return spider.getClass().getName().equals(LOGIN)
                && spider.getClass().getClassLoader() instanceof AListLoader loader
                && loader.supported;
    }

    static String setup(Object spider, PrintStream out) throws Exception {
        if (!supportsLogin(spider)) throw new IOException("此版本的AList Spider 暂不支持 Windows 登录");
        return new Session(spider).setup(out);
    }

    private static boolean denied(String result) {
        if (result == null || !result.stripLeading().startsWith("{")) return false;
        JSONObject body;
        try {
            body = new JSONObject(result);
        } catch (JSONException e) {
            return false; // Leave unrelated parser failures to the normal source pipeline.
        }
        int code = body.optInt("code");
        if (code == 401 || code == 403) return true;
        JSONArray entries = body.optJSONArray("list");
        if (entries == null || entries.length() != 1) return false;
        JSONObject entry = entries.optJSONObject(0);
        if (entry == null) return false;
        String name = entry.optString("vod_name");
        return "403 Forbidden".equalsIgnoreCase(name) || "401 Unauthorized".equalsIgnoreCase(name);
    }

    private static final class Session {
        private final Class<?> type;
        private final List<?> drives;
        private final Object primary;
        private final Object selected;
        private final Class<?> driveType;
        private final java.lang.reflect.Method server;
        private final String origin;
        private boolean authenticated;

        Session(Object spider) throws ReflectiveOperationException, IOException {
            type = spider.getClass();
            var sources = type.getDeclaredField("b");
            sources.setAccessible(true);
            drives = (List<?>) sources.get(spider);
            var defaultDrive = type.getDeclaredField("c");
            defaultDrive.setAccessible(true);
            primary = defaultDrive.get(spider);
            if (drives.isEmpty()) throw new IOException("AList订阅未配置服务器");
            selected = drives.get(0);
            driveType = selected.getClass();
            server = driveType.getMethod("o");
            origin = originOf(selected);
            if (origin.isEmpty()) throw new IOException("AList订阅缺少有效服务器地址");
            for (Object drive : drives) {
                if (!origin.equals(originOf(drive))) {
                    throw new IOException("此AList订阅包含多个服务器，无法共用登录凭据");
                }
            }
        }

        private String originOf(Object drive) throws ReflectiveOperationException {
            URI uri = URI.create((String) server.invoke(drive));
            if (uri.getHost() == null) return "";
            String scheme = uri.getScheme().toLowerCase(Locale.ROOT);
            String host = uri.getHost().toLowerCase(Locale.ROOT);
            int port = uri.getPort();
            if (port == -1 || (port == 443 && scheme.equals("https"))
                    || (port == 80 && scheme.equals("http"))) return scheme + "://" + host;
            return scheme + "://" + host + ":" + port;
        }

        String setup(PrintStream out) throws Exception {
            JSONObject saved = WindowsCredentialStore.read(origin);
            if (saved != null && authenticate(saved)) return "ready";
            out.println("[AListLogin] " + origin);
            out.flush();
            var input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
            String reply = input.readLine();
            if (reply == null || "null".equals(reply)) return "cancelled";
            JSONObject credentials = new JSONObject(reply);
            if (!authenticate(credentials)) {
                throw new IOException("AList登录失败，请检查用户名和密码后重试");
            }
            WindowsCredentialStore.write(origin, credentials);
            return "ready";
        }

        void restore() throws Exception {
            String token = (String) driveType.getMethod("r").invoke(selected);
            if (!token.isBlank()) return;
            renew();
        }

        boolean renew() throws Exception {
            if (authenticated) return false;
            JSONObject credentials = WindowsCredentialStore.read(origin);
            if (credentials == null) return false;
            if (!authenticate(credentials)) {
                throw new IOException("AList登录已失效，请返回AList首页重试");
            }
            authenticated = true;
            return true;
        }

        private boolean authenticate(JSONObject credentials) throws ReflectiveOperationException {
            var login = type.getDeclaredMethod("e", driveType, JSONObject.class, String.class);
            login.setAccessible(true);
            if (!Boolean.TRUE.equals(login.invoke(null, selected, credentials, "MisaTV"))) {
                return false;
            }
            String token = (String) driveType.getMethod("r").invoke(selected);
            if (token.isBlank()) return false;
            var setToken = driveType.getMethod("D", String.class);
            for (Object drive : drives) setToken.invoke(drive, token);
            if (primary != null && origin.equals(originOf(primary))) setToken.invoke(primary, token);
            return true;
        }
    }

    static URLClassLoader loader(URL[] urls, ClassLoader parent) {
        return System.getProperty("os.name").startsWith("Windows")
                && System.getProperty("misatv.spider.credentialsDir") != null
                ? new AListLoader(urls, parent) : new URLClassLoader(urls, parent);
    }

    private static final class AListLoader extends URLClassLoader {
        private final boolean supported;

        AListLoader(URL[] urls, ClassLoader parent) {
            super(urls, parent);
            supported = supportsLogin();
        }

        private boolean supportsLogin() {
            try {
                URL spider = resource(LOGIN);
                if (spider == null || !(spider.openConnection() instanceof JarURLConnection jar)) {
                    return false;
                }
                URL source = jar.getJarFileURL();
                return contract(source, LOGIN).containsAll(Set.of(
                        "b:Ljava/util/List;", "c:L" + DRIVE_INTERNAL + ";",
                        "static e" + AUTHENTICATE, "token setter"))
                        && contract(source, DRIVE).containsAll(Set.of(
                                "o()Ljava/lang/String;", "r()Ljava/lang/String;",
                                "D(Ljava/lang/String;)V", "x()Ljava/lang/String;", "auth endpoint"))
                        && contract(source, LOGGER).contains("static log(Ljava/lang/Object;)V")
                        && contract(source, BASE_LOGIN).contains("static j" + DRIVE_LOGIN);
            } catch (IOException | IllegalArgumentException e) {
                return false;
            }
        }

        private URL resource(String name) {
            return findResource(name.replace('.', '/') + ".class");
        }

        private Set<String> contract(URL source, String name) throws IOException {
            URL url = resource(name);
            if (url == null || !(url.openConnection() instanceof JarURLConnection jar)
                    || !source.toExternalForm().equals(jar.getJarFileURL().toExternalForm())) {
                return Set.of();
            }
            Set<String> members = new HashSet<>();
            try (InputStream input = url.openStream()) {
                new ClassReader(input).accept(new ClassVisitor(Opcodes.ASM9) {
                    @Override
                    public FieldVisitor visitField(int access, String field, String descriptor,
                            String signature, Object value) {
                        members.add(field + ":" + descriptor);
                        return null;
                    }

                    @Override
                    public MethodVisitor visitMethod(int access, String method, String descriptor,
                            String signature, String[] exceptions) {
                        members.add(((access & Opcodes.ACC_STATIC) != 0 ? "static " : "")
                                + method + descriptor);
                        boolean login = name.equals(LOGIN) && method.equals("e")
                                && descriptor.equals(AUTHENTICATE);
                        boolean endpoint = name.equals(DRIVE) && method.equals("x")
                                && descriptor.equals("()Ljava/lang/String;");
                        if (!login && !endpoint) return null;
                        return new MethodVisitor(Opcodes.ASM9) {
                            @Override
                            public void visitLdcInsn(Object value) {
                                if (endpoint && "/api/auth/login".equals(value)) members.add("auth endpoint");
                            }

                            @Override
                            public void visitMethodInsn(int opcode, String owner, String member,
                                    String type, boolean isInterface) {
                                if (login && owner.equals(DRIVE_INTERNAL) && member.equals("D")
                                        && type.equals("(Ljava/lang/String;)V")) members.add("token setter");
                            }
                        };
                    }
                }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
            }
            return members;
        }

        @Override
        protected Class<?> findClass(String name) throws ClassNotFoundException {
            if (!supported || (!name.equals(LOGIN) && !name.equals(BASE_LOGIN) && !name.equals(LOGGER))) {
                return super.findClass(name);
            }
            URL resource = findResource(name.replace('.', '/') + ".class");
            if (resource == null) throw new ClassNotFoundException(name);
            try (InputStream input = resource.openStream()) {
                byte[] bytes = adapt(name, input);
                return defineClass(name, bytes, 0, bytes.length);
            } catch (IOException e) {
                throw new ClassNotFoundException(name, e);
            }
        }
    }

    private static byte[] adapt(String name, InputStream input) throws IOException {
        ClassReader reader = new ClassReader(input);
        ClassWriter writer = new ClassWriter(reader, 0);
        reader.accept(new ClassVisitor(Opcodes.ASM9, writer) {
            @Override
            public MethodVisitor visitMethod(int access, String method, String descriptor,
                    String signature, String[] exceptions) {
                MethodVisitor target = super.visitMethod(access, method, descriptor, signature, exceptions);
                boolean legacyLogin = descriptor.equals(DRIVE_LOGIN)
                        && (name.equals(LOGIN) && List.of("n", "o", "p").contains(method)
                        || name.equals(BASE_LOGIN) && List.of("h", "i", "j").contains(method));
                // This logger can send credentials to a file or to the server's debug log.
                boolean unsafeLog = name.equals(LOGGER) && method.equals("log")
                        && descriptor.equals("(Ljava/lang/Object;)V");
                if (!legacyLogin && !unsafeLog) return target;
                target.visitCode();
                if (legacyLogin) target.visitInsn(Opcodes.ICONST_0);
                target.visitInsn(legacyLogin ? Opcodes.IRETURN : Opcodes.RETURN);
                target.visitMaxs(legacyLogin ? 1 : 0, 1);
                target.visitEnd();
                return null;
            }
        }, 0);
        return writer.toByteArray();
    }

}
