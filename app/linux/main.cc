#include "my_application.h"

#include <fontconfig/fontconfig.h>
#include <glib/gstdio.h>
#include <stdio.h>

// Skia can loop indefinitely when a cached font lacks a family or charset.
// Remove this workaround once Flutter includes the fix for flutter/flutter#193732.
static bool exclude_incomplete_fonts(gchar** config_path) {
  const FcFontSet* fonts = FcConfigGetFonts(nullptr, FcSetSystem);
  if (!fonts) {
    return true;
  }

  // Fontconfig owns the font set. Apply exact file exclusions to this process
  // before GTK starts, without modifying the user's fonts or cache.
  g_autoptr(GString) rules = g_string_new(nullptr);
  for (int i = 0; i < fonts->nfont; ++i) {
    FcPattern* font = fonts->fonts[i];
    FcChar8* family;
    FcCharSet* charset;
    if (FcPatternGetString(font, FC_FAMILY, 0, &family) == FcResultMatch &&
        FcPatternGetCharSet(font, FC_CHARSET, 0, &charset) == FcResultMatch) {
      continue;
    }

    FcChar8* file;
    if (FcPatternGetString(font, FC_FILE, 0, &file) != FcResultMatch) {
      return false;
    }
    g_autofree gchar* pattern = g_markup_printf_escaped(
        "<pattern><patelt name=\"file\"><string>%s</string></patelt></pattern>",
        reinterpret_cast<const char*>(file));
    g_string_append(rules, pattern);
  }
  if (rules->len == 0) {
    return true;
  }

  // Skia loads a separate configuration. Include the user's original rules
  // in a temporary configuration that both GTK and Skia can load.
  FcChar8* original = FcConfigFilename(nullptr);
  if (!original) {
    return false;
  }
  g_autofree gchar* header = g_markup_printf_escaped(
      "<fontconfig><include>%s</include><selectfont><rejectfont>",
      reinterpret_cast<const char*>(original));
  FcStrFree(original);
  g_string_prepend(rules, header);
  g_string_append(rules, "</rejectfont></selectfont></fontconfig>");
  const int fd = g_file_open_tmp("stashi-fonts-XXXXXX", config_path, nullptr);
  if (fd < 0) {
    return false;
  }
  // Keep the file private since it contains local font paths.
  FILE* output = fdopen(fd, "w");
  if (!output) {
    g_close(fd, nullptr);
    return false;
  }
  const bool written = fwrite(rules->str, 1, rules->len, output) == rules->len;
  return fclose(output) == 0 && written &&
         g_setenv("FONTCONFIG_FILE", *config_path, TRUE) && FcInitReinitialize();
}

int main(int argc, char** argv) {
  g_autofree gchar* config_path = nullptr;
  int status = 1;
  if (exclude_incomplete_fonts(&config_path)) {
    g_autoptr(MyApplication) app = my_application_new();
    status = g_application_run(G_APPLICATION(app), argc, argv);
  } else {
    g_printerr("Failed to exclude incomplete Fontconfig entries.\n");
  }
  if (config_path) {
    g_unlink(config_path);
  }
  return status;
}
