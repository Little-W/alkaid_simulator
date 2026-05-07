#include "dhry.h"
#include "../../bsp/include/sim_ctrl.h"

Rec_Pointer Ptr_Glob;
Rec_Pointer Next_Ptr_Glob;
int Int_Glob;
Boolean Bool_Glob;
char Ch_1_Glob;
char Ch_2_Glob;
int Arr_1_Glob[50];
int Arr_2_Glob[50][50];

static Rec_Type Rec_Glob_Store;
static Rec_Type Next_Rec_Glob_Store;

int dhry_strcmp(const char *left, const char *right)
{
    while (*left != '\0' && *left == *right) {
        left++;
        right++;
    }

    return (unsigned char)*left - (unsigned char)*right;
}

void dhry_strcpy(char *dst, const char *src)
{
    while ((*dst++ = *src++) != '\0') {
    }
}

uint32_t dhry_strlen(const char *str)
{
    const char *ptr = str;

    while (*ptr != '\0') {
        ptr++;
    }

    return (uint32_t)(ptr - str);
}

static uint32_t dhry_u32_div_round(uint32_t num, uint32_t den)
{
    if (den == 0) {
        return 0;
    }

    return (num + (den / 2U)) / den;
}

static uint32_t dhry_u64_div_round(uint64_t num, uint32_t den)
{
    uint64_t rem = 0;
    uint32_t quot = 0;
    int bit;

    if (den == 0) {
        return 0;
    }

    num += den / 2U;

    for (bit = 63; bit >= 0; bit--) {
        rem = (rem << 1) | ((num >> bit) & 1U);
        if (rem >= den) {
            rem -= den;
            if (bit < 32) {
                quot |= 1UL << bit;
            } else {
                return 0xffffffffUL;
            }
        }
    }

    return quot;
}

static uint32_t cycles_to_us(uint32_t cycles)
{
    uint32_t cycles_per_us = CPU_FREQ_HZ / Mic_secs_Per_Second;

    if (cycles_per_us == 0) {
        cycles_per_us = 1;
    }

    return dhry_u32_div_round(cycles, cycles_per_us);
}

static void print_check_s(const char *name, const char *value, const char *expected)
{
    printf("%s%s\n", name, value);
    printf("        should be:   %s\n", expected);
}

static void print_check_i(const char *name, int value, int expected)
{
    printf("%s%d\n", name, value);
    printf("        should be:   %d\n", expected);
}

int main(void)
{
    One_Fifty Int_1_Loc;
    REG One_Fifty Int_2_Loc;
    One_Fifty Int_3_Loc;
    REG char Ch_Index;
    Enumeration Enum_Loc;
    Str_30 Str_1_Loc;
    Str_30 Str_2_Loc;
    REG int Run_Index;
    REG int Number_Of_Runs;
    uint32_t begin_cycles;
    uint32_t end_cycles;
    uint32_t total_cycles;
    uint32_t user_time_us;
    uint32_t us_per_run_x100;
    uint32_t dhrystones_per_second;
    uint32_t dmips_x1000;

    Next_Ptr_Glob = &Next_Rec_Glob_Store;
    Ptr_Glob = &Rec_Glob_Store;

    Ptr_Glob->Ptr_Comp = Next_Ptr_Glob;
    Ptr_Glob->Discr = Ident_1;
    Ptr_Glob->variant.var_1.Enum_Comp = Ident_3;
    Ptr_Glob->variant.var_1.Int_Comp = 40;
    dhry_strcpy(Ptr_Glob->variant.var_1.Str_Comp, "DHRYSTONE PROGRAM, SOME STRING");
    dhry_strcpy(Str_1_Loc, "DHRYSTONE PROGRAM, 1'ST STRING");

    Arr_2_Glob[8][7] = 10;

    printf("\n");
    printf("Dhrystone Benchmark, Version 2.1 (Language: C)\n");
    printf("\n");
    printf("Program compiled without 'register' attribute\n");
    printf("\n");

    Number_Of_Runs = DHRYSTONE_RUNS;
    printf("Execution starts, %d runs through Dhrystone\n", Number_Of_Runs);

    begin_cycles = dhry_cycle32();

    for (Run_Index = 1; Run_Index <= Number_Of_Runs; ++Run_Index) {
        Proc_5();
        Proc_4();
        Int_1_Loc = 2;
        Int_2_Loc = 3;
        dhry_strcpy(Str_2_Loc, "DHRYSTONE PROGRAM, 2'ND STRING");
        Enum_Loc = Ident_2;
        Bool_Glob = !Func_2(Str_1_Loc, Str_2_Loc);

        while (Int_1_Loc < Int_2_Loc) {
            Int_3_Loc = 5 * Int_1_Loc - Int_2_Loc;
            Proc_7(Int_1_Loc, Int_2_Loc, &Int_3_Loc);
            Int_1_Loc += 1;
        }

        Proc_8(Arr_1_Glob, Arr_2_Glob, Int_1_Loc, Int_3_Loc);
        Proc_1(Ptr_Glob);

        for (Ch_Index = 'A'; Ch_Index <= Ch_2_Glob; ++Ch_Index) {
            if (Enum_Loc == Func_1(Ch_Index, 'C')) {
                Proc_6(Ident_1, &Enum_Loc);
                dhry_strcpy(Str_2_Loc, "DHRYSTONE PROGRAM, 3'RD STRING");
                Int_2_Loc = Run_Index;
                Int_Glob = Run_Index;
            }
        }

        Int_2_Loc = Int_2_Loc * Int_1_Loc;
        Int_1_Loc = Int_2_Loc / Int_3_Loc;
        Int_2_Loc = 7 * (Int_2_Loc - Int_3_Loc) - Int_1_Loc;
        Proc_2(&Int_1_Loc);
    }

    end_cycles = dhry_cycle32();
    total_cycles = end_cycles - begin_cycles;

    printf("Execution ends\n");
    printf("\n");
    printf("Final values of the variables used in the benchmark:\n");
    printf("\n");
    print_check_i("Int_Glob:            ", Int_Glob, 5);
    print_check_i("Bool_Glob:           ", Bool_Glob, 1);
    printf("Ch_1_Glob:           %c\n", Ch_1_Glob);
    printf("        should be:   %c\n", 'A');
    printf("Ch_2_Glob:           %c\n", Ch_2_Glob);
    printf("        should be:   %c\n", 'B');
    print_check_i("Arr_1_Glob[8]:       ", Arr_1_Glob[8], 7);
    printf("Arr_2_Glob[8][7]:    %d\n", Arr_2_Glob[8][7]);
    printf("        should be:   Number_Of_Runs + 10\n");
    printf("Ptr_Glob->\n");
    printf("  Ptr_Comp:          0x%x\n", (unsigned int)Ptr_Glob->Ptr_Comp);
    printf("        should be:   (implementation-dependent)\n");
    print_check_i("  Discr:             ", Ptr_Glob->Discr, 0);
    print_check_i("  Enum_Comp:         ", Ptr_Glob->variant.var_1.Enum_Comp, 2);
    print_check_i("  Int_Comp:          ", Ptr_Glob->variant.var_1.Int_Comp, 17);
    print_check_s("  Str_Comp:          ", Ptr_Glob->variant.var_1.Str_Comp,
                  "DHRYSTONE PROGRAM, SOME STRING");
    printf("Next_Ptr_Glob->\n");
    printf("  Ptr_Comp:          0x%x\n", (unsigned int)Next_Ptr_Glob->Ptr_Comp);
    printf("        should be:   (implementation-dependent), same as above\n");
    print_check_i("  Discr:             ", Next_Ptr_Glob->Discr, 0);
    print_check_i("  Enum_Comp:         ", Next_Ptr_Glob->variant.var_1.Enum_Comp, 1);
    print_check_i("  Int_Comp:          ", Next_Ptr_Glob->variant.var_1.Int_Comp, 18);
    print_check_s("  Str_Comp:          ", Next_Ptr_Glob->variant.var_1.Str_Comp,
                  "DHRYSTONE PROGRAM, SOME STRING");
    print_check_i("Int_1_Loc:           ", Int_1_Loc, 5);
    print_check_i("Int_2_Loc:           ", Int_2_Loc, 13);
    print_check_i("Int_3_Loc:           ", Int_3_Loc, 7);
    print_check_i("Enum_Loc:            ", Enum_Loc, 1);
    print_check_s("Str_1_Loc:           ", Str_1_Loc, "DHRYSTONE PROGRAM, 1'ST STRING");
    print_check_s("Str_2_Loc:           ", Str_2_Loc, "DHRYSTONE PROGRAM, 2'ND STRING");
    printf("\n");

    user_time_us = cycles_to_us(total_cycles);
    if (user_time_us == 0) {
        user_time_us = 1;
    }

    us_per_run_x100 = dhry_u32_div_round(user_time_us * 100U, (uint32_t)Number_Of_Runs);
    dhrystones_per_second = dhry_u64_div_round((uint64_t)Number_Of_Runs *
                                               Mic_secs_Per_Second, user_time_us);
    dmips_x1000 = dhry_u64_div_round((uint64_t)dhrystones_per_second * 1000U, 1757U);

    printf("Total cycles:                              %d\n", total_cycles);
    printf("Total time (us):                           %d\n", user_time_us);
    printf("Microseconds for one run through Dhrystone: %d.%02d\n",
           us_per_run_x100 / 100U, us_per_run_x100 % 100U);
    printf("Dhrystones per Second:                      %d\n", dhrystones_per_second);
    printf("Dhrystones MIPS:                            %d.%03d\n",
           dmips_x1000 / 1000U, dmips_x1000 % 1000U);
    printf("\n");

    sim_end();

    return 0;
}

void Proc_1(Rec_Pointer Ptr_Val_Par)
{
    REG Rec_Pointer Next_Record = Ptr_Val_Par->Ptr_Comp;

    structassign(*Ptr_Val_Par->Ptr_Comp, *Ptr_Glob);
    Ptr_Val_Par->variant.var_1.Int_Comp = 5;
    Next_Record->variant.var_1.Int_Comp = Ptr_Val_Par->variant.var_1.Int_Comp;
    Next_Record->Ptr_Comp = Ptr_Val_Par->Ptr_Comp;
    Proc_3(&Next_Record->Ptr_Comp);

    if (Next_Record->Discr == Ident_1) {
        Next_Record->variant.var_1.Int_Comp = 6;
        Proc_6(Ptr_Val_Par->variant.var_1.Enum_Comp,
               &Next_Record->variant.var_1.Enum_Comp);
        Next_Record->Ptr_Comp = Ptr_Glob->Ptr_Comp;
        Proc_7(Next_Record->variant.var_1.Int_Comp, 10,
               &Next_Record->variant.var_1.Int_Comp);
    } else {
        structassign(*Ptr_Val_Par, *Ptr_Val_Par->Ptr_Comp);
    }
}

void Proc_2(One_Fifty *Int_Par_Ref)
{
    One_Fifty Int_Loc;
    Enumeration Enum_Loc = Ident_1;

    Int_Loc = *Int_Par_Ref + 10;

    do {
        if (Ch_1_Glob == 'A') {
            Int_Loc -= 1;
            *Int_Par_Ref = Int_Loc - Int_Glob;
            Enum_Loc = Ident_1;
        }
    } while (Enum_Loc != Ident_1);
}

void Proc_3(Rec_Pointer *Ptr_Ref_Par)
{
    if (Ptr_Glob != Null) {
        *Ptr_Ref_Par = Ptr_Glob->Ptr_Comp;
    }

    Proc_7(10, Int_Glob, &Ptr_Glob->variant.var_1.Int_Comp);
}

void Proc_4(void)
{
    Boolean Bool_Loc;

    Bool_Loc = Ch_1_Glob == 'A';
    Bool_Glob = Bool_Loc | Bool_Glob;
    Ch_2_Glob = 'B';
}

void Proc_5(void)
{
    Ch_1_Glob = 'A';
    Bool_Glob = false;
}
