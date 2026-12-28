#include "Start.h"
#include <cairo-ft.h>
#include <cairo-svg.h>
#include <fontconfig/fontconfig.h>
#include <hb-ft.h>
#include <hb-ot.h>
#include <stdlib.h>

extern void vphone_install(void);
__attribute__((constructor)) static void start(void) { vphone_install(); }

void vphone_add_font(const char *path) { FcConfigAppFontAddFile(0, (const FcChar8 *)path); }

struct vphone_font {
    cairo_font_face_t *face;
    hb_font_t *font;
    double em;
};

static void release_face(void *face) { FT_Done_Face(face); }

struct vphone_font *vphone_open_font(const char *path) {
    static FT_Library library;
    if (!library && FT_Init_FreeType(&library)) return NULL;
    FT_Face face;
    if (FT_New_Face(library, path, 0, &face)) return NULL;
    static cairo_user_data_key_t key;
    cairo_font_face_t *drawing = cairo_ft_font_face_create_for_ft_face(face, FT_LOAD_NO_HINTING);
    if (cairo_font_face_set_user_data(drawing, &key, face, release_face)) {
        cairo_font_face_destroy(drawing);
        FT_Done_Face(face);
        return NULL;
    }
    struct vphone_font *result = malloc(sizeof(*result));
    if (!result) {
        cairo_font_face_destroy(drawing);
        return NULL;
    }
    hb_face_t *source = hb_ft_face_create_referenced(face);
    result->face = drawing;
    result->font = hb_font_create(source);
    result->em = hb_face_get_upem(source);
    hb_ot_font_set_funcs(result->font);
    hb_face_destroy(source);
    return result;
}

void vphone_close_font(struct vphone_font *font) {
    hb_font_destroy(font->font);
    cairo_font_face_destroy(font->face);
    free(font);
}

int vphone_has_glyph(struct vphone_font *font, unsigned code) {
    hb_codepoint_t glyph;
    return hb_font_get_nominal_glyph(font->font, code, &glyph);
}

double vphone_shape(struct vphone_font *font, const char *text, double size, int tabular,
                    void *context, double x, double y, double spacing) {
    hb_buffer_t *buffer = hb_buffer_create();
    hb_buffer_add_utf8(buffer, text, -1, 0, -1);
    hb_buffer_guess_segment_properties(buffer);
    hb_feature_t digits = {HB_TAG('t','n','u','m'), 1, 0, HB_FEATURE_GLOBAL_END};
    hb_shape(font->font, buffer, &digits, tabular ? 1 : 0);
    unsigned count;
    hb_glyph_info_t *info = hb_buffer_get_glyph_infos(buffer, &count);
    hb_glyph_position_t *positions = hb_buffer_get_glyph_positions(buffer, NULL);
    cairo_glyph_t *glyphs = context ? cairo_glyph_allocate(count) : NULL;
    double scale = size / font->em, width = 0;
    for (unsigned i = 0; i < count; i++) {
        if (glyphs) {
            glyphs[i].index = info[i].codepoint;
            glyphs[i].x = x + width + positions[i].x_offset * scale;
            glyphs[i].y = y - positions[i].y_offset * scale;
        }
        width += positions[i].x_advance * scale + spacing;
    }
    if (glyphs) {
        cairo_save(context);
        cairo_font_options_t *options = cairo_font_options_create();
        cairo_set_font_options(context, options);
        cairo_font_options_destroy(options);
        cairo_set_font_face(context, font->face);
        cairo_set_font_size(context, size);
        cairo_show_glyphs(context, glyphs, count);
        cairo_restore(context);
        cairo_glyph_free(glyphs);
    }
    hb_buffer_destroy(buffer);
    return width;
}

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
