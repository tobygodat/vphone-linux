void swift_host_start(void) {}
int swift_host_settle(int elapsed) { (void)elapsed; return 0; }
const char *swift_host_note(int kind) { (void)kind; return 0; }

/* Nothing waits here: compile refuses apps with asynchronous work. */
int swift_host_rest(void)
{
    return 0;
}
