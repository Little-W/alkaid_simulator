#ifndef CLINT_H
#define CLINT_H

#ifdef __cplusplus
extern "C" {
#endif

#include "csr_features.h"
#include "sys_defs.h"

#define CLINT_MSIP_OFFSET       0x0000UL
#define CLINT_MTIMECMP_OFFSET   0x4000UL
#define CLINT_MTIME_OFFSET      0xBFF8UL
#define CLINT_MSIP_STRIDE       4UL
#define CLINT_MTIMECMP_STRIDE   8UL
#define CLINT_MSIP_MSIP_MSK     1UL
#define CLINT_MTIMER_MSK        0xFFFFFFFFFFFFFFFFULL
#define CLINT_MTIMECMP_MSK     0xFFFFFFFFFFFFFFFFULL
#define CLINT_MSIP_MSK          0xFFFFFFFFUL

#define CLINT_REG32(offset) \
    (*(volatile uint32_t *)(uintptr_t)(ALKAID_CLINT_BASE + (offset)))

__STATIC_FORCEINLINE uint32_t CLINT_GetHartId(void)
{
    return (uint32_t)__RV_CSR_READ(CSR_MHARTID);
}

__STATIC_FORCEINLINE uint64_t CLINT_Read64(uintptr_t offset)
{
    uint32_t high0;
    uint32_t low;
    uint32_t high;

    do {
        high0 = CLINT_REG32(offset + 4UL);
        low = CLINT_REG32(offset);
        high = CLINT_REG32(offset + 4UL);
    } while (high0 != high);
    return ((uint64_t)high << 32) | low;
}

__STATIC_FORCEINLINE void CLINT_Write64(uintptr_t offset, uint64_t value)
{
    CLINT_REG32(offset) = (uint32_t)value;
    CLINT_REG32(offset + 4UL) = (uint32_t)(value >> 32);
}

__STATIC_FORCEINLINE uintptr_t CLINT_MtimecmpOffset(uint32_t hart_id)
{
    return CLINT_MTIMECMP_OFFSET + (uintptr_t)hart_id * CLINT_MTIMECMP_STRIDE;
}

__STATIC_FORCEINLINE uintptr_t CLINT_MsipOffset(uint32_t hart_id)
{
    return CLINT_MSIP_OFFSET + (uintptr_t)hart_id * CLINT_MSIP_STRIDE;
}

__STATIC_FORCEINLINE void CLINT_SetLoadValue(uint64_t value)
{
    CLINT_Write64(CLINT_MTIME_OFFSET, value);
}

__STATIC_FORCEINLINE uint64_t CLINT_GetLoadValue(void)
{
    return CLINT_Read64(CLINT_MTIME_OFFSET);
}

__STATIC_FORCEINLINE void CLINT_SetCompareValueForHart(uint32_t hart_id,
                                                       uint64_t value)
{
    uintptr_t offset = CLINT_MtimecmpOffset(hart_id);

    /* Avoid a transient compare match while RV32 updates two words. */
    CLINT_REG32(offset + 4UL) = 0xFFFFFFFFUL;
    CLINT_REG32(offset) = (uint32_t)value;
    CLINT_REG32(offset + 4UL) = (uint32_t)(value >> 32);
}

__STATIC_FORCEINLINE uint64_t CLINT_GetCompareValueForHart(uint32_t hart_id)
{
    return CLINT_Read64(CLINT_MtimecmpOffset(hart_id));
}

__STATIC_FORCEINLINE void CLINT_SetCompareValue(uint64_t value)
{
    CLINT_SetCompareValueForHart(CLINT_GetHartId(), value);
}

__STATIC_FORCEINLINE uint64_t CLINT_GetCompareValue(void)
{
    return CLINT_GetCompareValueForHart(CLINT_GetHartId());
}

__STATIC_FORCEINLINE void CLINT_SetMsipValueForHart(uint32_t hart_id,
                                                    uint32_t msip)
{
    CLINT_REG32(CLINT_MsipOffset(hart_id)) = msip & CLINT_MSIP_MSK;
}

__STATIC_FORCEINLINE uint32_t CLINT_GetMsipValueForHart(uint32_t hart_id)
{
    return CLINT_REG32(CLINT_MsipOffset(hart_id)) & CLINT_MSIP_MSK;
}

__STATIC_FORCEINLINE void CLINT_SetSWIRQForHart(uint32_t hart_id)
{
    CLINT_SetMsipValueForHart(hart_id, CLINT_MSIP_MSIP_MSK);
}

__STATIC_FORCEINLINE void CLINT_ClearSWIRQForHart(uint32_t hart_id)
{
    CLINT_SetMsipValueForHart(hart_id, 0U);
}

__STATIC_FORCEINLINE void CLINT_SetSWIRQ(void)
{
    CLINT_SetSWIRQForHart(CLINT_GetHartId());
}

__STATIC_FORCEINLINE void CLINT_ClearSWIRQ(void)
{
    CLINT_ClearSWIRQForHart(CLINT_GetHartId());
}

__STATIC_FORCEINLINE uint32_t CLINT_GetMsipValue(void)
{
    return CLINT_GetMsipValueForHart(CLINT_GetHartId());
}

__STATIC_FORCEINLINE void CLINT_SetMsipValue(uint32_t msip)
{
    CLINT_SetMsipValueForHart(CLINT_GetHartId(), msip);
}

__STATIC_INLINE uint32_t SysTick_ConfigForHart(uint32_t hart_id, uint64_t ticks)
{
    CLINT_SetCompareValueForHart(hart_id, CLINT_GetLoadValue() + ticks);
    __enable_timer_irq();
    return 0UL;
}

__STATIC_INLINE uint32_t SysTick_Config(uint64_t ticks)
{
    return SysTick_ConfigForHart(CLINT_GetHartId(), ticks);
}

__STATIC_FORCEINLINE uint32_t SysTick_ReloadForHart(uint32_t hart_id,
                                                    uint64_t ticks)
{
    uint64_t current = CLINT_GetLoadValue();
    uint64_t reload = current + ticks;

    if (reload <= current) {
        CLINT_SetLoadValue(0);
        reload = ticks;
    }
    CLINT_SetCompareValueForHart(hart_id, reload);
    return 0UL;
}

__STATIC_FORCEINLINE uint32_t SysTick_Reload(uint64_t ticks)
{
    return SysTick_ReloadForHart(CLINT_GetHartId(), ticks);
}

#ifdef __cplusplus
}
#endif

#endif
