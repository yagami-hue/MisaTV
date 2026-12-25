#include "my_application.h"

#include <X11/Xlib.h>
#include <X11/Xresource.h>

#include <cstdlib>
#include <string>

namespace {

// Flutter's GTK embedder derives devicePixelRatio from GDK_SCALE. Qt-based
// desktops often only set Xft.dpi, so Flutter would otherwise run at 1x on a
// HiDPI screen and render tiny UI. Set GDK_SCALE before GTK is initialized.
void configureHiDpiScale() {
  if (g_getenv("GDK_SCALE") != nullptr) return;

  int scale = 1;
  if (const char* override = g_getenv("MISA_UI_SCALE")) {
    scale = std::atoi(override);
  } else if (Display* display = XOpenDisplay(nullptr)) {
    if (char* resources = XResourceManagerString(display)) {
      XrmDatabase database = XrmGetStringDatabase(resources);
      char* type = nullptr;
      XrmValue value = {0, nullptr};
      if (XrmGetResource(database, "Xft.dpi", "Xft.Dpi", &type, &value) &&
          value.addr != nullptr) {
        const int dpi = std::atoi(static_cast<char*>(value.addr));
        if (dpi >= 288) {
          scale = 3;
        } else if (dpi >= 144) {
          scale = 2;
        }
      }
      XrmDestroyDatabase(database);
    }
    XCloseDisplay(display);
  }

  if (scale < 1) scale = 1;
  if (scale > 3) scale = 3;
  g_setenv("GDK_SCALE", std::to_string(scale).c_str(), TRUE);
}

}  // namespace

int main(int argc, char** argv) {
  configureHiDpiScale();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
