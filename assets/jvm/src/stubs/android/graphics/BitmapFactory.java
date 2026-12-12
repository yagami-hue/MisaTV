package android.graphics;

import android.content.res.Resources;
import android.util.TypedValue;

import java.io.ByteArrayInputStream;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.awt.image.BufferedImage;
import javax.imageio.ImageIO;

/** Image decoders used by the QR login views in desktop spider payloads. */
public final class BitmapFactory {
    private BitmapFactory() {}

    public static class Options {
        public boolean inJustDecodeBounds;
        public boolean inMutable;
        public boolean inScaled = true;
        public int inSampleSize = 1;
        public int outWidth;
        public int outHeight;
        public Bitmap.Config inPreferredConfig;
        public String outMimeType;
        public void requestCancelDecode() {}
    }

    public static Bitmap decodeStream(InputStream stream) {
        return decodeStream(stream, null, null);
    }

    public static Bitmap decodeStream(InputStream stream, Rect padding, Options options) {
        if (stream == null) return null;
        try {
            BufferedImage image = ImageIO.read(stream);
            if (image == null) return null;
            if (options != null) {
                options.outWidth = image.getWidth();
                options.outHeight = image.getHeight();
                options.outMimeType = "image/png";
                if (options.inJustDecodeBounds) return null;
            }
            int sample = options == null ? 1 : Math.max(1, options.inSampleSize);
            int width = Math.max(1, image.getWidth() / sample);
            int height = Math.max(1, image.getHeight() / sample);
            int[] pixels = new int[width * height];
            for (int y = 0; y < height; y++) {
                for (int x = 0; x < width; x++) {
                    pixels[y * width + x] = image.getRGB(x * sample, y * sample);
                }
            }
            Bitmap bitmap = new Bitmap(width, height);
            bitmap.setPixels(pixels, 0, width, 0, 0, width, height);
            return bitmap;
        } catch (IOException | RuntimeException ignored) {
            return null;
        }
    }

    public static Bitmap decodeFile(String path) {
        return decodeFile(path, null);
    }

    public static Bitmap decodeFile(String path, Options options) {
        if (path == null) return null;
        try (InputStream stream = new FileInputStream(path)) {
            return decodeStream(stream, null, options);
        } catch (IOException ignored) {
            return null;
        }
    }

    public static Bitmap decodeByteArray(byte[] data, int offset, int length) {
        return decodeByteArray(data, offset, length, null);
    }

    public static Bitmap decodeByteArray(byte[] data, int offset, int length, Options options) {
        if (data == null || offset < 0 || length < 0 || offset > data.length - length) return null;
        return decodeStream(new ByteArrayInputStream(data, offset, length), null, options);
    }

    public static Bitmap decodeResource(Resources resources, int id) {
        return decodeResource(resources, id, null);
    }

    public static Bitmap decodeResource(Resources resources, int id, Options options) {
        return null;
    }

    public static Bitmap decodeResourceStream(
            Resources resources, TypedValue value, InputStream stream, Rect padding, Options options) {
        return decodeStream(stream, padding, options);
    }
}
