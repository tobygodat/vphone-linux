#include "Start.h"
#include <cairo-svg.h>
#include <fontconfig/fontconfig.h>

extern void vphone_install(void);
__attribute__((constructor)) static void start(void) { vphone_install(); }

void vphone_add_font(const char *path) { FcConfigAppFontAddFile(0, (const FcChar8 *)path); }

void *vphone_svg_begin(const char *path, double width, double height) {
    cairo_surface_t *surface = cairo_svg_surface_create(path, width, height);
    cairo_t *context = cairo_create(surface);
    cairo_surface_destroy(surface);
    cairo_set_source_rgb(context, 1, 1, 1);
    cairo_paint(context);
    return context;
}

void vphone_svg_end(void *context) {
    cairo_surface_finish(cairo_get_target(context));
    cairo_destroy(context);
}
