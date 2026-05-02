#if __riscv_xlen == 64
#define REGBYTES 8
#define STORE sd
#define LOAD ld
#define PTR .quad
#define PTRSHIFT 3
#define MCAUSE_INT_SHIFT 63
#else
#define REGBYTES 4
#define STORE sw
#define LOAD lw
#define PTR .word
#define PTRSHIFT 2
#define MCAUSE_INT_SHIFT 31
#endif

    .section .text.vector
    .align   2
    .global  trap_entry
    .weak    trap_entry
    .global  vector_table

vector_table:
    PTR      instruction_addr_misaligned_handler // 0 指令地址不对齐
    PTR      instruction_access_fault_handler // 1 指令访问错误
    PTR      illegal_instruction_handler // 2 非法指令
#ifdef RTOS_RTTHREAD
    PTR      cause3_handler // 3 软件中断/断点分流
#else
    PTR      cause3_handler // 3 软件中断/断点分流
#endif
    PTR      load_misaligned_handler // 4 加载地址不对齐
    PTR      load_access_fault_handler // 5 加载访问错误
    PTR      store_misaligned_handler // 6 存储/AMO地址不对齐
    PTR      cause7_handler // 7 定时器中断/存储访问错误分流
    PTR      environment_call_from_u_mode_handler // 8 ECALL来自U模式
    PTR      environment_call_from_s_mode_handler // 9 ECALL来自S模式
    PTR      reserved_handler // 10 保留
    PTR      cause11_handler // 11 外部中断/ECALL来自M模式分流
    PTR      instruction_page_fault_handler // 12 指令页错误
    PTR      load_page_fault_handler // 13 加载页错误
    PTR      reserved_handler // 14 保留
    PTR      store_page_fault_handler // 15 存储/AMO页错误
    PTR      timer0_event_handler // 16
    PTR      timer1_event_handler // 17
    PTR      timer2_event_handler // 18
    PTR      timer3_event_handler // 19
    PTR      spi_event_handler // 20
    PTR      i2c0_interrupt_handler // 21
    PTR      i2c1_interrupt_handler // 22
    PTR      uart0_event_handler // 23
    PTR      uart1_event_handler // 24
    PTR      gpio0_int_handler // 25
    PTR      gpio1_int_handler // 26


    //       异常处理函数弱符号声明
    .weak    instruction_addr_misaligned_handler
    .weak    instruction_access_fault_handler
    .weak    illegal_instruction_handler
    .weak    ebreak_handler
    .weak    load_misaligned_handler
    .weak    load_access_fault_handler
    .weak    store_misaligned_handler
    .weak    store_access_fault_handler
    .weak    environment_call_from_u_mode_handler
    .weak    environment_call_from_s_mode_handler
    .weak    reserved_handler
    .weak    ecall_handler
    .weak    instruction_page_fault_handler
    .weak    load_page_fault_handler
    .weak    store_page_fault_handler
    .weak    machine_software_interrupt_handler
    .weak    machine_timer_interrupt_handler
    .weak    machine_external_interrupt_handler

handle_exception_unknown:
    j        handle_exception_unknown

illegal_instruction_handler:
#ifdef SIMULATION
    call     sim_ctrl_init
    la       a0, illegal_instruction_msg
    jal      ra, xputs
#endif
illegal_instruction_loop:
    j        illegal_instruction_loop

instruction_addr_misaligned_handler:
    j        instruction_addr_misaligned_handler

ecall_handler:
    j        ecall_handler

ebreak_handler:
    j        ebreak_handler

load_misaligned_handler:
    j        load_misaligned_handler

store_misaligned_handler:
    j        store_misaligned_handler

instruction_access_fault_handler:
    j        instruction_access_fault_handler

load_access_fault_handler:
    j        load_access_fault_handler

store_access_fault_handler:
    j        store_access_fault_handler

environment_call_from_u_mode_handler:
    j        environment_call_from_u_mode_handler

environment_call_from_s_mode_handler:
    j        environment_call_from_s_mode_handler

instruction_page_fault_handler:
    j        instruction_page_fault_handler

load_page_fault_handler:
    j        load_page_fault_handler

store_page_fault_handler:
    j        store_page_fault_handler

reserved_handler:
    j        reserved_handler

    //       cause=3分流handler
cause3_handler:
    csrr     t0, mcause
    srli     t1, t0, MCAUSE_INT_SHIFT // 取Interrupt位
    beqz     t1, ebreak_handler // Interrupt=0，异常，跳转断点
#ifdef RTOS_RTTHREAD
    j        SW_handler // Interrupt=1，RT-Thread下跳转SW_handler
#else
    j        machine_software_interrupt_handler // Interrupt=1，中断
#endif

    //       cause=7分流handler
cause7_handler:
    csrr     t0, mcause
    srli     t1, t0, MCAUSE_INT_SHIFT // 取Interrupt位
    beqz     t1, store_access_fault_handler // Interrupt=0，异常，跳转存储/AMO访问错误
    j        machine_timer_interrupt_handler // Interrupt=1，中断
    j        machine_software_interrupt_handler // Interrupt=1，中断

    //       cause=11分流handler
cause11_handler:
    csrr     t0, mcause
    srli     t1, t0, MCAUSE_INT_SHIFT // 取Interrupt位
    beqz     t1, ecall_handler // Interrupt=0，异常，跳转ECALL来自M模式
    j        machine_external_interrupt_handler // Interrupt=1，中断


#ifdef SIMULATION
    .section .rodata
illegal_instruction_msg:
    .string  "illegal instruction exception handler entered\n"
#endif

    /*       异常和中断总入口 */
trap_entry:
    addi     sp, sp, -(REGBYTES*17)
    STORE    x1, 0*REGBYTES(sp)
    STORE    x5, 1*REGBYTES(sp)
    STORE    x6, 2*REGBYTES(sp)
    STORE    x7, 3*REGBYTES(sp)
    STORE    x10, 4*REGBYTES(sp)
    STORE    x11, 5*REGBYTES(sp)
    STORE    x12, 6*REGBYTES(sp)
    STORE    x13, 7*REGBYTES(sp)
    STORE    x14, 8*REGBYTES(sp)
    STORE    x15, 9*REGBYTES(sp)
    STORE    x16, 10*REGBYTES(sp)
    STORE    x17, 11*REGBYTES(sp)
    STORE    x28, 12*REGBYTES(sp)
    STORE    x29, 13*REGBYTES(sp)
    STORE    x30, 14*REGBYTES(sp)
    STORE    x31, 15*REGBYTES(sp)
    /*       保存异常(中断)返回地址 */
    csrr     x10, mepc
    STORE    x10, 16*REGBYTES(sp)

    /*       读取异常(中断)号 */
    csrr     a1, mcause
    li       t2, -1
    srli     t2, t2, 1
    and      a1, a1, t2
/* 计算偏移地址:
    id       * PTRSIZE */
    slli     a1, a1, PTRSHIFT
    la       a0, vector_table
    add      a1, a0, a1
    /*       读取异常(中断)处理函数地址 */
    LOAD     a1, 0(a1)
    /*       跳转到异常(中断)处理函数 */
    jalr     ra, 0(a1)

    /*       恢复异常(中断)返回地址 */
    LOAD     x10, 16*REGBYTES(sp)
    csrw     mepc, x10
    LOAD     x1, 0*REGBYTES(sp)
    LOAD     x5, 1*REGBYTES(sp)
    LOAD     x6, 2*REGBYTES(sp)
    LOAD     x7, 3*REGBYTES(sp)
    LOAD     x10, 4*REGBYTES(sp)
    LOAD     x11, 5*REGBYTES(sp)
    LOAD     x12, 6*REGBYTES(sp)
    LOAD     x13, 7*REGBYTES(sp)
    LOAD     x14, 8*REGBYTES(sp)
    LOAD     x15, 9*REGBYTES(sp)
    LOAD     x16, 10*REGBYTES(sp)
    LOAD     x17, 11*REGBYTES(sp)
    LOAD     x28, 12*REGBYTES(sp)
    LOAD     x29, 13*REGBYTES(sp)
    LOAD     x30, 14*REGBYTES(sp)
    LOAD     x31, 15*REGBYTES(sp)
    addi     sp, sp, REGBYTES*17
    mret

#ifdef SIMULATION
    .section .rodata
illegal_instruction_msg:
    .string  "illegal instruction exception handler entered\n"
#endif
