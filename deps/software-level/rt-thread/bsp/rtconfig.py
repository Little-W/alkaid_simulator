import os
import platform

# toolchains options
ARCH='risc-v'
CPU='alkaid'
CROSS_TOOL='gcc'

if os.getenv('RTT_CC'):
    CROSS_TOOL = os.getenv('RTT_CC')

if CROSS_TOOL == 'gcc':
    PLATFORM 	= 'gcc'
    # 优先从环境变量获取SOTFWARE_TOOLS_DIR
    SOFTWARE_TOOLS_DIR = os.getenv(
        'SOFTWARE_TOOLS_DIR',
        os.path.abspath(os.path.join(os.path.dirname(__file__), '../../bin'))
    )
    USE_OPEN_GNU_GCC = os.getenv('USE_OPEN_GNU_GCC', '1')
    if USE_OPEN_GNU_GCC == '0':
        GCC_ROOT = os.path.join(SOFTWARE_TOOLS_DIR, 'gcc')
    else:
        GCC_ROOT = os.path.join(SOFTWARE_TOOLS_DIR, 'gcc_open')
    EXEC_PATH = os.path.join(GCC_ROOT, 'bin')
    if not os.path.exists(EXEC_PATH):
        print("Warning: Toolchain path %s doesn't exist, assume it is already in PATH" % EXEC_PATH)
        EXEC_PATH = '' # Don't set path if not exist
else:
    print("CROSS_TOOL = %s not yet supported" % CROSS_TOOL)

if os.getenv('RTT_EXEC_PATH'):
	EXEC_PATH = os.getenv('RTT_EXEC_PATH')

BUILD = ''
# Fixed configurations below

# BSP_DIR从环境变量获得，未设置则使用默认值 ../../bsp
if os.getenv('BSP_DIR'):
    BSP_DIR = os.path.abspath(os.getenv('BSP_DIR'))
elif os.getenv('SIM_ROOT_DIR'):
    BSP_DIR = os.path.abspath(os.path.join(os.getenv('SIM_ROOT_DIR'), 'deps', 'software-level', 'bsp'))
else:
    BSP_DIR = os.path.abspath(os.path.join(os.getcwd(), '../../bsp'))

# Configurable options below
if PLATFORM == 'gcc':
    ENABLE_C = os.getenv('ALKAID_RTTHREAD_ENABLE_C', '1')
    if ENABLE_C not in ('0', '1'):
        raise ValueError('ALKAID_RTTHREAD_ENABLE_C must be 0 or 1')
    RISCV_ARCH = (
        'rv32imac_zicsr_zba_zbb_zbs_zbc'
        if ENABLE_C == '1'
        else 'rv32ima_zicsr_zba_zbb_zbs_zbc'
    )
    # toolchains
    PREFIX  = 'riscv64-unknown-elf-'
    CC      = PREFIX + 'gcc'
    CXX     = PREFIX + 'g++'
    AS      = PREFIX + 'gcc'
    AR      = PREFIX + 'ar'
    LINK    = PREFIX + 'gcc'
    GDB     = PREFIX + 'gdb'
    TARGET_EXT = 'elf'
    SIZE    = PREFIX + 'size'
    OBJDUMP = PREFIX + 'objdump'
    OBJCPY  = PREFIX + 'objcopy'
    DEVICE = f' -march={RISCV_ARCH} -mabi=ilp32 -DSDK_BANNER=1 -DRTOS_RTTHREAD=1 \
            -mcmodel=medany -ffunction-sections -fdata-sections \
            -fno-builtin-printf -fno-builtin-malloc \
            -L.  -nostartfiles -nostdlib -lc'
    CFLAGS = DEVICE
    AFLAGS  = CFLAGS
    LFLAGS = DEVICE
    LFLAGS += ' -Wl,--gc-sections'
    # The toolchain has no dedicated rv32ima multilib.  A-enabled no-C code
    # can safely link against the rv32im libraries because those libraries do
    # not emit atomics; application code still uses the selected rv32ima ISA.
    MULTILIB_ARCH = 'rv32imac' if ENABLE_C == '1' else 'rv32im'
    GCC_VERSION_ROOT = os.path.join(GCC_ROOT, 'lib', 'gcc',
                                    'riscv64-unknown-elf')
    GCC_VERSION = sorted(os.listdir(GCC_VERSION_ROOT))[-1]
    LFLAGS += f' -L{GCC_ROOT}/riscv64-unknown-elf/lib/{MULTILIB_ARCH}/ilp32'
    LFLAGS += (f' -L{GCC_VERSION_ROOT}/{GCC_VERSION}/'
               f'{MULTILIB_ARCH}/ilp32')
    # UP/SMP 性能对比使用完全相同的链接 flag。两者均预留两个
    # hart 栈，实际启动数只由 Env/Kconfig 生成的 RT_CPUS_NR 决定。
    LFLAGS += ' -Wl,--defsym=__alkaid_hart_count=2'
    # 添加链接脚本
    LFLAGS += f' -T{BSP_DIR}/link.lds'
    # LFLAGS += ' -Wl,-cref,-Map=rtthread.map'
    # LFLAGS  += ' -u _isatty -u _write -u _sbrk -u _read -u _close -u _fstat -u _lseek '
    CPATH   = ''
    LPATH   = ''
    # 推荐顺序：c库、gcc库、stdc++库
    LIBS = ['c', 'gcc', 'stdc++']
    AFLAGS += ' -D"irq_entry=SW_handler" '

    if BUILD == 'debug':
        CFLAGS += ' -O2 -ggdb'
        AFLAGS += ' -ggdb'
    else:
        CFLAGS += ' -O2 -Os'

    CXXFLAGS = CFLAGS

DUMP_ACTION = OBJDUMP + ' -D -S $TARGET > rtt.asm\n'
POST_ACTION = OBJCPY + ' -O binary $TARGET rtthread.bin\n' + SIZE + ' $TARGET \n'

def dist_handle(BSP_ROOT, dist_dir):
    import sys
    cwd_path = os.getcwd()
    sys.path.append(os.path.join(os.path.dirname(BSP_ROOT), 'tools'))
    from sdk_dist import dist_do_building
    dist_do_building(BSP_ROOT, dist_dir)
