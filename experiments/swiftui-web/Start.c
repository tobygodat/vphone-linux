extern void vphone_install(void);
__attribute__((constructor)) static void start(void) { vphone_install(); }
void vphone_anchor(void) {}
