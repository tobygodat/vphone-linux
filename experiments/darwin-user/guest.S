.text
.global _start
.p2align 2
_start:
    sub sp, sp, #32
#ifdef __APPLE__
    mov x16, #-28
    svc #0x80
    cbz w0, fail
    mov w19, w0
    mov x16, #-27
    svc #0x80
    cbz w0, fail
    cmp w19, w0
    b.eq fail
    mov x0, sp
    mov x16, #-89
    svc #0x80
    cbnz w0, fail
    ldp w0, w1, [sp]
    cbz w0, fail
    cbz w1, fail
    mov x0, #42
    mov x1, sp
    mov x2, #1
    mov x16, #4
    svc #0x80
    b.cc fail
    cmp x0, #9
    b.ne fail
    mov x16, #20
    svc #0x80
    b.cs fail
    cbz x0, fail
#else
    mov x8, #172
    svc #0
    cbz x0, fail
#endif
#ifdef CHECKOUT
    bl _checkout_checks
    cbnz w0, finish
    adr x1, message
    mov x2, #21
#else
#ifdef RULE
    mov x19, #0
read_input:
    mov x0, #0
    add x1, sp, x19
    mov x2, #1
    mov x16, #3
    svc #0x80
    b.cs fail
    cmp x0, #1
    b.ne fail
    add x19, x19, #1
    cmp x19, #4
    b.ne read_input
    ldr w0, [sp]
    bl _compare_rule
    mov w0, w0
#else
    mov x0, #7
    mov x1, #31337
    mov x2, #1
#ifdef COMPUTE
    lsl x2, x2, #25
#endif
work:
    madd x0, x0, x1, x2
    eor x0, x0, x0, lsr #21
    ror x0, x0, #7
    subs x2, x2, #1
    b.ne work
#endif
    mov w3, #10
    strb w3, [sp, #16]
    mov x1, #16
digits:
    and w3, w0, #15
    add w4, w3, #48
    add w5, w3, #87
    cmp w3, #10
    csel w3, w4, w5, lo
    sub x1, x1, #1
    strb w3, [sp, x1]
    lsr x0, x0, #4
    cbnz x1, digits
    mov x1, sp
    mov x2, #17
#endif
    mov x19, x2
    mov x0, #1
#ifdef __APPLE__
    mov x16, #4
    svc #0x80
    b.cs fail
#else
    mov x8, #64
    svc #0
#endif
    cmp x0, x19
    b.ne fail
#ifdef HOLD
    mov x0, #0
    mov x1, sp
    mov x2, #1
#ifdef __APPLE__
    mov x16, #3
    svc #0x80
    b.cs fail
#else
    mov x8, #63
    svc #0
#endif
    cmp x0, #1
    b.ne fail
#endif
    mov x0, #0
    b finish
fail:
    mov x0, #70
finish:
#ifdef __APPLE__
    mov x16, #1
    svc #0x80
#else
    mov x8, #93
    svc #0
#endif
    brk #0
#ifdef CHECKOUT
message:
    .ascii "checkout: 6/6 passed\n"
#endif
