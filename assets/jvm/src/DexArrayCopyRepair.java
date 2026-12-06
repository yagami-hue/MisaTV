import java.nio.file.Files;
import java.nio.file.Path;
import java.util.jar.JarEntry;
import java.util.jar.JarFile;
import java.util.jar.JarOutputStream;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.LdcInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/** Repairs reversed array copies emitted when dex2jar lowers fill-array-data. */
public final class DexArrayCopyRepair {
    public static void main(String[] args) throws Exception {
        try (JarFile input = new JarFile(args[0]);
             JarOutputStream output = new JarOutputStream(Files.newOutputStream(Path.of(args[1])))) {
            var entries = input.entries();
            while (entries.hasMoreElements()) {
                var entry = entries.nextElement();
                byte[] bytes;
                try (var stream = input.getInputStream(entry)) {
                    bytes = stream.readAllBytes();
                }
                output.putNextEntry(new JarEntry(entry.getName()));
                output.write(entry.getName().endsWith(".class") ? repairClass(bytes) : bytes);
                output.closeEntry();
            }
        }
    }

    private static byte[] repairClass(byte[] bytes) {
        ClassReader reader = new ClassReader(bytes);
        ClassNode type = new ClassNode();
        reader.accept(type, 0);
        boolean changed = false;
        for (MethodNode method : type.methods) {
            for (AbstractInsnNode node : method.instructions.toArray()) {
                if (!(node instanceof MethodInsnNode copy)
                        || !copy.owner.equals("java/lang/System") || !copy.name.equals("arraycopy")
                        || !copy.desc.equals("(Ljava/lang/Object;ILjava/lang/Object;II)V")) continue;
                AbstractInsnNode size = copy.getPrevious();
                if (size == null) continue;
                AbstractInsnNode sourceOffset = size.getPrevious();
                if (sourceOffset == null || sourceOffset.getOpcode() != Opcodes.ICONST_0
                        || !(sourceOffset.getPrevious() instanceof MethodInsnNode decoder)
                        || decoder.getOpcode() != Opcodes.INVOKESTATIC
                        || !decoder.owner.equals(type.name) || !decoder.name.startsWith("$d2j$hex$")
                        || !decoder.desc.startsWith("(Ljava/lang/String;)[")
                        || !(decoder.getPrevious() instanceof LdcInsnNode literal)
                        || !(literal.cst instanceof String)) continue;
                AbstractInsnNode destOffset = literal.getPrevious();
                if (destOffset == null || destOffset.getOpcode() != Opcodes.ICONST_0
                        || destOffset.getPrevious() == null
                        || destOffset.getPrevious().getOpcode() != Opcodes.ALOAD) continue;

                // The generated decoder allocates the source. Load it before the destination.
                AbstractInsnNode destination = destOffset.getPrevious();
                method.instructions.remove(destination);
                method.instructions.remove(destOffset);
                method.instructions.insertBefore(size, destination);
                method.instructions.insertBefore(size, destOffset);
                changed = true;
            }
        }
        if (!changed) return bytes;
        ClassWriter writer = new ClassWriter(reader, 0);
        type.accept(writer);
        return writer.toByteArray();
    }
}
