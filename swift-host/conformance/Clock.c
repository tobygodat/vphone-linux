/* Prepares Combine's clock before a program without a view runs, and serves its main thread once the program waits. */
extern void conformance_start(void);
extern void conformance_serve(void);

typedef __attribute__((swiftcall)) void (*drain)(void);
extern __attribute__((swiftcall)) void (*swift_task_asyncMainDrainQueue_hook)(drain original, drain override);

static __attribute__((swiftcall)) void serve(drain original, drain override) {
    (void)original;
    (void)override;
    conformance_serve();
}

__attribute__((constructor)) static void start(void) {
    conformance_start();
    swift_task_asyncMainDrainQueue_hook = serve;
}
