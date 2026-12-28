void *vphone_svg_begin(const char *path, double width, double height);
void vphone_svg_end(void *context);
void vphone_add_font(const char *path);
struct vphone_font;
struct vphone_font *vphone_open_font(const char *path);
void vphone_close_font(struct vphone_font *font);
int vphone_has_glyph(struct vphone_font *font, unsigned code);
double vphone_shape(struct vphone_font *font, const char *text, double size, int tabular,
                    void *context, double x, double y, double spacing);
