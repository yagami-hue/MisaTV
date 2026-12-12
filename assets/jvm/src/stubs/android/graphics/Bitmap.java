package android.graphics;

import java.awt.image.BufferedImage;
import java.io.IOException;
import java.io.OutputStream;
import javax.imageio.ImageIO;

/**
 * 桌面端 Bitmap stub（带像素缓冲）。
 *
 * <p>原 stub 只有宽高、{@code createBitmap} 还直接抛异常。加固壳配置中心（wex 的
 * {@code PanConfig}）要画二维码，需要像素读写与压缩；这里给一个 ARGB 像素数组支撑的实现：
 * 绘制代码写像素不崩，{@link #getPixels} 能取出内容（后续可序列化给 Flutter 显示）。
 */
public class Bitmap {

    public enum Config {
        ALPHA_8,
        RGB_565,
        ARGB_4444,
        ARGB_8888,
    }

    public enum CompressFormat {
        JPEG,
        PNG,
        WEBP,
    }

    private final int width;
    private final int height;
    private final int[] pixels;
    private boolean recycled = false;

    public Bitmap() {
        this(0, 0);
    }

    public Bitmap(int width, int height) {
        this.width = Math.max(0, width);
        this.height = Math.max(0, height);
        this.pixels = new int[this.width * this.height];
    }

    public static Bitmap createBitmap(int width, int height, Config config) {
        return new Bitmap(width, height);
    }

    public static Bitmap createBitmap(int width, int height, Config config, boolean hasAlpha) {
        return new Bitmap(width, height);
    }

    public static Bitmap createBitmap(int[] colors, int width, int height, Config config) {
        return createBitmap(colors, 0, width, width, height, config);
    }

    public static Bitmap createBitmap(
            int[] colors, int offset, int stride, int width, int height, Config config) {
        if (colors == null || width < 0 || height < 0 || stride < width) {
            throw new IllegalArgumentException("Invalid bitmap pixels");
        }
        Bitmap bitmap = new Bitmap(width, height);
        bitmap.setPixels(colors, offset, stride, 0, 0, width, height);
        return bitmap;
    }

    public static Bitmap createBitmap(Bitmap source) {
        Bitmap b = new Bitmap(source.width, source.height);
        System.arraycopy(source.pixels, 0, b.pixels, 0, Math.min(source.pixels.length, b.pixels.length));
        return b;
    }

    public static Bitmap createBitmap(Bitmap source, int x, int y, int width, int height) {
        return new Bitmap(width, height);
    }

    public static Bitmap createScaledBitmap(Bitmap source, int dstWidth, int dstHeight, boolean filter) {
        return new Bitmap(dstWidth, dstHeight);
    }

    public int getWidth() {
        return width;
    }

    public int getHeight() {
        return height;
    }

    public Config getConfig() {
        return Config.ARGB_8888;
    }

    public int getByteCount() {
        return pixels.length * 4;
    }

    public int getAllocationByteCount() {
        return getByteCount();
    }

    public int getRowBytes() {
        return width * 4;
    }

    public boolean isMutable() {
        return true;
    }

    public boolean hasAlpha() {
        return true;
    }

    public void setHasAlpha(boolean hasAlpha) {}

    public boolean isRecycled() {
        return recycled;
    }

    public void recycle() {
        recycled = true;
    }

    public void eraseColor(int color) {
        java.util.Arrays.fill(pixels, color);
    }

    public int getPixel(int x, int y) {
        if (x < 0 || y < 0 || x >= width || y >= height) return 0;
        return pixels[y * width + x];
    }

    public void setPixel(int x, int y, int color) {
        if (x < 0 || y < 0 || x >= width || y >= height) return;
        pixels[y * width + x] = color;
    }

    public void getPixels(int[] pixelsOut, int offset, int stride, int x, int y, int w, int h) {
        if (pixelsOut == null) return;
        for (int row = 0; row < h; row++) {
            int srcRow = y + row;
            if (srcRow < 0 || srcRow >= height) continue;
            for (int col = 0; col < w; col++) {
                int srcCol = x + col;
                if (srcCol < 0 || srcCol >= width) continue;
                int dst = offset + row * stride + col;
                if (dst < 0 || dst >= pixelsOut.length) continue;
                pixelsOut[dst] = pixels[srcRow * width + srcCol];
            }
        }
    }

    public void setPixels(int[] pixelsIn, int offset, int stride, int x, int y, int w, int h) {
        if (pixelsIn == null) return;
        for (int row = 0; row < h; row++) {
            int dstRow = y + row;
            if (dstRow < 0 || dstRow >= height) continue;
            for (int col = 0; col < w; col++) {
                int dstCol = x + col;
                if (dstCol < 0 || dstCol >= width) continue;
                int src = offset + row * stride + col;
                if (src < 0 || src >= pixelsIn.length) continue;
                pixels[dstRow * width + dstCol] = pixelsIn[src];
            }
        }
    }

    public Bitmap copy(Config config, boolean isMutable) {
        return createBitmap(this);
    }

    /** Encode pixel-backed bitmaps so a desktop player can display QR images. */
    public boolean compress(CompressFormat format, int quality, OutputStream stream) {
        if (format != CompressFormat.PNG || stream == null || width <= 0 || height <= 0) return false;
        BufferedImage image = new BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB);
        image.setRGB(0, 0, width, height, pixels, 0, width);
        try {
            return ImageIO.write(image, "png", stream);
        } catch (IOException ignored) {
            return false;
        }
    }

    /** 供桥接层取出整幅像素（用于把二维码等图传给 Flutter 显示）。 */
    public int[] rawPixels() {
        return pixels;
    }
}
